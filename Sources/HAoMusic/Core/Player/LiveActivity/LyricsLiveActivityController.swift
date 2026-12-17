#if os(iOS)
import ActivityKit
import Foundation
import UIKit

/// Owns the lyrics Live Activity (iOS 16.2+).
///
/// One activity at a time, stale ones ended, artwork fetched async and
/// re-pushed, with a simpler state: the activity
/// carries the song, the current lyric line, play state and progress.
/// It updates only when the song, the line or the play state changes —
/// progress ticks do not re-push (the island shows the line, not a
/// clock), which also keeps the system update budget intact.
///
/// The setting gates it (`SettingsManager.liveActivityLyrics`,
/// default on): turning it off ends any running activity. The whole
/// class is iOS 16.2+ — `end(_:dismissalPolicy:)`,
/// `ActivityContent(state:staleDate:relevanceScore:)`, `update(_:)`
/// and `request(attributes:content:pushType:)` all arrived in 16.2
/// (build #28); callers gate with `if #available(iOS 16.2, *)`.
@available(iOS 16.2, *)
@MainActor
final class LyricsLiveActivityController {
    static let shared = LyricsLiveActivityController()

    private init() {
        // Recover a running activity after a
        // relaunch so the handle is not stranded and a second activity
        // is not started alongside it. A recovered activity for another
        // song is ended by push()'s song check.
        activity = Activity<HAoLyricsActivityAttributes>.activities.first
    }

    private struct State: Equatable {
        var songID: Int
        var title: String
        var artist: String
        var lyricLine: String
        var nextLyric: String?
        var isPlaying: Bool
        var progress: TimeInterval
        var duration: TimeInterval
    }

    private var activity: Activity<HAoLyricsActivityAttributes>?
    /// Latest state handed to sync(), whether pushed or not.
    private var currentState: State?
    /// The (song, line, play-state) key of the last push; progress
    /// alone never re-pushes.
    private var lastPushedKey: (songID: Int, lyricLine: String, nextLyric: String?, isPlaying: Bool, duration: TimeInterval)?
    private var artworkData: Data?
    /// The cover tint for the island waveform / progress (leg 4,
    /// item 5), derived with the artwork and cleared with it.
    private var tintRGB: (red: Double, green: Double, blue: Double)?
    private var artworkTask: Task<Void, Never>?
    /// Syncs serialize through a drain queue — one push at
    /// a time, always the latest state. Fire-and-forget Tasks could
    /// interleave two Activity.request calls and start duplicate
    /// activities; the drain loop awaits each push before the next.
    private var pendingState: State?
    private var drainTask: Task<Void, Never>?
    private var drainToken = 0
    /// Bumped by end(): a push that started before the end must not
    /// publish (or keep) an activity after it.
    private var generation = 0

    /// Push the current playback state. Cheap to call often: no-ops
    /// when the setting is off, when Live Activities are disabled,
    /// or when nothing changed since the last push. A nil track ends
    /// the activity. `force` bypasses the dedup: a seek jumps the
    /// progress without changing the song, line or play state, and
    /// without a forced push the island keeps the pre-seek progress.
    func sync(track: Track?, lyricLine: String, isPlaying: Bool,
              progress: TimeInterval, duration: TimeInterval,
              nextLyric: String? = nil, force: Bool = false) {
        guard SettingsManager.shared.liveActivityLyrics,
              ActivityAuthorizationInfo().areActivitiesEnabled else {
            end()
            return
        }
        guard let track else { end(); return }
        let state = State(songID: track.id, title: track.name, artist: track.artistNames,
                          lyricLine: lyricLine, nextLyric: nextLyric, isPlaying: isPlaying,
                          progress: progress, duration: duration)
        currentState = state
        // A system-killed activity must be re-requested, not silently
        // updated: if the stored activity is no longer usable, drop it
        // and the dedup key so this sync pushes a fresh request instead
        // of returning early on an unchanged key.
        if let activity, !isUsable(activity) {
            self.activity = nil
            lastPushedKey = nil
        }
        // Tuples do not conform to Equatable (same trap as the
        // CoverFlowTarget tuple in AGENTS.md), and an unlabeled
        // tuple cannot be compared with the labeled optional key —
        // compare field by field instead.
        let key: (songID: Int, lyricLine: String, nextLyric: String?, isPlaying: Bool, duration: TimeInterval) =
            (state.songID, state.lyricLine, state.nextLyric, state.isPlaying, state.duration)
        if !force {
            guard key.songID != lastPushedKey?.songID
                || key.lyricLine != lastPushedKey?.lyricLine
                || key.nextLyric != lastPushedKey?.nextLyric
                || key.isPlaying != lastPushedKey?.isPlaying
                || key.duration != lastPushedKey?.duration else { return }
        }
        if state.songID != lastPushedKey?.songID {
            artworkData = nil
            tintRGB = nil
            fetchArtwork(for: track)
        }
        pendingState = state
        kickDrain()
    }

    /// Whether a usable activity is currently running. The playback
    /// clock's self-check uses it: a system-killed activity is
    /// re-requested instead of waiting for the next lyric line.
    var hasUsableActivity: Bool {
        guard let activity else { return false }
        return isUsable(activity)
    }

    /// Ends any running activity immediately.
    func end() {
        artworkTask?.cancel()
        artworkTask = nil
        generation += 1
        drainToken += 1
        pendingState = nil
        drainTask?.cancel()
        drainTask = nil
        currentState = nil
        lastPushedKey = nil
        artworkData = nil
        tintRGB = nil
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    /// Starts the drain loop when none is running; it pushes the
    /// latest pending state, then the next, until the queue is empty.
    private func kickDrain() {
        guard drainTask == nil else { return }
        drainToken += 1
        let token = drainToken
        drainTask = Task { [weak self] in
            guard let self else { return }
            while let state = self.pendingState {
                self.pendingState = nil
                await self.push(state)
            }
            if self.drainToken == token { self.drainTask = nil }
        }
    }

    /// An activity is usable only while the system still
    /// counts it live (active or pending). A stale/ended one is ended
    /// and replaced instead of updated — updating it silently drops.
    private func isUsable(_ activity: Activity<HAoLyricsActivityAttributes>) -> Bool {
        if activity.activityState == .active { return true }
        // `.pending` (requested, not yet active) exists only from iOS 26;
        // the project targets iOS 16, so it must be availability-guarded
        // (build #38: "'pending' is only available in iOS 26.0 or newer").
        // On iOS 26 a pending activity still counts as usable; below it,
        // only .active does.
        if #available(iOS 26.0, *) {
            return activity.activityState == .pending
        }
        return false
    }

    private func push(_ state: State) async {
        let generation = generation
        lastPushedKey = (state.songID, state.lyricLine, state.nextLyric, state.isPlaying, state.duration)
        // Compact island text (2026-12-06): the current lyric, falling
        // back to the song title when there is no lyric — the compact
        // island showed only icons before. The widget splits it across
        // its two slots; the offset stays 0 (static text this leg).
        let compactText = state.lyricLine.isEmpty ? state.title : state.lyricLine
        let contentState = HAoLyricsActivityAttributes.ContentState(
            title: state.title, artist: state.artist, lyricLine: state.lyricLine,
            isPlaying: state.isPlaying, progress: state.progress, duration: state.duration,
            artworkData: artworkData, compactText: compactText,
            compactScrollOffset: 0, compactScrollDistance: nil,
            nextLyric: state.nextLyric,
            playbackStartDate: state.isPlaying && state.duration > 0
                ? Date().addingTimeInterval(-state.progress) : nil,
            tintRed: tintRGB?.red, tintGreen: tintRGB?.green,
            tintBlue: tintRGB?.blue)
        let content = ActivityContent(state: contentState, staleDate: nil, relevanceScore: 100)
        if let activity, activity.attributes.songID == state.songID, isUsable(activity) {
            await activity.update(content)
            return
        }
        let old = activity
        activity = nil
        if let old { await old.end(nil, dismissalPolicy: .immediate) }
        guard generation == self.generation, !Task.isCancelled else { return }
        do {
            let requested = try Activity.request(
                attributes: HAoLyricsActivityAttributes(songID: state.songID),
                content: content, pushType: nil)
            // An end() that landed while the request was in flight wins:
            // drop the fresh activity instead of keeping a zombie.
            guard generation == self.generation, !Task.isCancelled else {
                await requested.end(nil, dismissalPolicy: .immediate)
                return
            }
            self.activity = requested
        } catch {
            // A failed request clears the key so the next sync
            // retries instead of assuming the push landed.
            self.activity = nil
            self.lastPushedKey = nil
        }
    }

    /// Downloads the cover and re-pushes with it (the island shows
    /// text until the artwork lands — never a blocked first push).
    private func fetchArtwork(for track: Track) {
        artworkTask?.cancel()
        guard let urlString = track.album.picUrl, let url = URL(string: urlString) else { return }
        let songID = track.id
        artworkTask = Task {
            guard let (data, _) = try? await URLSession.shared.data(from: url),
                  !Task.isCancelled,
                  let downsized = Self.downsizeArtwork(data) else { return }
            guard self.currentState?.songID == songID else { return }
            self.artworkData = downsized
            // Same palette + pressing as the in-app chrome tint, on
            // the island's black ground (dark scheme band).
            if let image = UIImage(data: downsized) {
                let colors = await ArtworkPalette.extractAsync(
                    from: image, cacheKey: "live-activity-\(songID)")
                guard self.currentState?.songID == songID, !Task.isCancelled else { return }
                if let tint = DynamicArtworkTint.make(from: colors, darkScheme: true) {
                    self.tintRGB = (tint.red, tint.green, tint.blue)
                } else {
                    // Neutral cover: fall back to the chosen accent,
                    // the same fallback the in-app chrome uses.
                    self.tintRGB = Theme.accentComponents
                }
            }
            // Same song, same line: force a re-push with the artwork.
            if let state = self.currentState {
                self.pendingState = state
                self.kickDrain()
            }
        }
    }

    /// Cover JPEG downscaled to 200px — a Live Activity update carries
    /// its payload with it, so the artwork must stay small.
    private static func downsizeArtwork(_ data: Data) -> Data? {
        guard let image = ImageCache.decodeCapped(data, maxPixelSize: 200) else { return nil }
        let target = CGSize(width: 200, height: 200)
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.7)
    }
}
#endif
