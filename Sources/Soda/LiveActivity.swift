import ActivityKit
import Foundation
import UIKit

/// Live Activity attributes for lyrics. Shared by the app target
/// and the widget extension target: this file's twin is a member
/// of both — it must not import any app-only module. The two
/// binaries each compile their own copy; ActivityKit matches them
/// by the attributes type. iOS 16.1+ (the app deploys 16.0):
/// every use is availability-gated.
@available(iOS 16.1, *)
struct SodaLyricsActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Song title.
        var title: String
        /// Artist names, joined.
        var artist: String
        /// The lyric line playing now ("" when the song has no lyrics
        /// or no line is active — the widget hides the line then).
        var lyricLine: String
        var isPlaying: Bool
        var progress: TimeInterval
        var duration: TimeInterval
        /// Downscaled cover JPEG (200px, set by the app controller).
        var artworkData: Data?
        /// The line for the compact island: the current lyric, falling
        /// back to the song title when there is no lyric.
        /// Defaults keep old payloads decoding.
        var compactText: String = ""
        /// Character offset into compactText where the compact scroll
        /// starts (0 = the line's start; this leg is static).
        var compactScrollOffset: Int = 0
        /// Scroll distance (pt) to reveal the end of compactText; nil
        /// while the text is static.
        var compactScrollDistance: Double? = nil
        /// The next lyric line, shown under the title in the expanded
        /// island; nil when there is none.
        var nextLyric: String? = nil
        /// Wall-clock start of playback (now - progress) while playing,
        /// so the widget progress bar advances on its own between
        /// pushes; nil when paused. Old payloads decode nil.
        var playbackStartDate: Date? = nil
        /// The cover's pressed tint as sRGB components, derived by
        /// the app from the artwork with the purple band already
        /// pushed out. The widget extension has no theme, so the
        /// colour travels as numbers. Nil until the artwork lands;
        /// old payloads decode nil.
        var tintRed: Double? = nil
        var tintGreen: Double? = nil
        var tintBlue: Double? = nil
    }

    /// The song this activity belongs to; a new song requests a new
    /// activity instead of updating the old one.
    var songID: String
}

/// Compact-island text layout.
///
/// The compact island has two narrow text slots — leading ~38pt and
/// trailing ~62pt — and a lyric line is usually longer than both. This
/// splits a line across the two slots by measured width (semibold 12pt,
/// the island's lyric size): a line that fits is balanced
/// across the slots; a longer line is cut at the scroll offset (0 for
/// now — the text is static in this leg; scrolling follows the offset).
/// Shared by the app target (the controller fills the split inputs)
/// and the widget target (which renders the two parts).
enum SodaCompactLayout {
    /// The two compact slots' text widths, in points.
    static let leadingTextWidth = 38.0
    static let trailingTextWidth = 62.0
    /// The island lyric's point size (this app has no size setting).
    static let textPointSize = 12.0

    static func requiresScrolling(text: String, pointSize: Double) -> Bool {
        width(of: text, pointSize: pointSize) > leadingTextWidth + trailingTextWidth
    }

    static func scrollDistanceToRevealEnd(text: String, pointSize: Double) -> Double {
        max(width(of: text, pointSize: pointSize) - leadingTextWidth - trailingTextWidth, 0)
    }

    static func characterOffset(text: String, pointSize: Double, travelDistance: Double) -> Int {
        let characters = Array(text)
        guard !characters.isEmpty else { return 0 }
        let distance = max(travelDistance, 0)
        var accumulatedWidth = 0.0
        for (index, character) in characters.enumerated() {
            accumulatedWidth += characterWidth(character, pointSize: pointSize)
            if accumulatedWidth > distance { return index }
        }
        return characters.count
    }

    static func travelDistance(text: String, pointSize: Double, characterOffset: Int) -> Double {
        let characters = Array(text)
        let endIndex = min(max(characterOffset, characters.startIndex), characters.endIndex)
        return characters[..<endIndex].reduce(0) { $0 + characterWidth($1, pointSize: pointSize) }
    }

    static func pageOffset(text: String, pointSize: Double, travelDistance: Double) -> Int {
        let desiredOffset = characterOffset(text: text, pointSize: pointSize, travelDistance: travelDistance)
        return pageOffsets(text: text, pointSize: pointSize)
            .last(where: { $0 <= desiredOffset }) ?? 0
    }

    /// Splits `text` into the leading/trailing compact parts at
    /// `scrollOffset`. Fits: balanced across the two slots. Longer:
    /// the leading slot takes what fits from the offset, the trailing
    /// slot takes what follows.
    static func visibleParts(text: String, pointSize: Double, scrollOffset: Int) -> (leading: String, trailing: String) {
        guard requiresScrolling(text: text, pointSize: pointSize) else {
            return balancedParts(of: text, pointSize: pointSize)
        }
        let characters = Array(text)
        guard !characters.isEmpty else { return ("", "") }
        var index = min(max(scrollOffset, characters.startIndex), characters.endIndex)
        let leading = segment(in: characters, index: &index, maximumWidth: leadingTextWidth, pointSize: pointSize)
        let trailing = segment(in: characters, index: &index, maximumWidth: trailingTextWidth, pointSize: pointSize)
        return (leading, trailing)
    }

    /// Measured width of `text` in the island lyric font.
    static func width(of text: String, pointSize: Double) -> Double {
        Double((text as NSString).size(
            withAttributes: [.font: UIFont.systemFont(ofSize: pointSize, weight: .semibold)]
        ).width)
    }

    private static func balancedParts(of text: String, pointSize: Double) -> (leading: String, trailing: String) {
        let characters = Array(text)
        guard characters.count > 1 else { return ("", text) }
        let widths = characters.map { characterWidth($0, pointSize: pointSize) }
        let totalWidth = widths.reduce(0, +)
        let totalAvailableWidth = leadingTextWidth + trailingTextWidth
        let targetLeadingWidth = totalWidth * leadingTextWidth / totalAvailableWidth
        var accumulatedWidth = 0.0
        var bestIndex = 1
        var bestDistance = Double.greatestFiniteMagnitude
        for index in 1..<characters.count {
            accumulatedWidth += widths[index - 1]
            let distance = abs(accumulatedWidth - targetLeadingWidth)
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return (String(characters[..<bestIndex]), String(characters[bestIndex...]))
    }

    private static func segment(in characters: [Character], index: inout Int, maximumWidth: Double, pointSize: Double) -> String {
        var result = ""
        var resultWidth = 0.0
        var visitedCount = 0
        while index < characters.endIndex, visitedCount < characters.count {
            let character = characters[index]
            let width = characterWidth(character, pointSize: pointSize)
            if !result.isEmpty, resultWidth + width > maximumWidth { break }
            result.append(character)
            resultWidth += width
            index += 1
            visitedCount += 1
        }
        return result
    }

    private static func visibleEndIndex(in characters: [Character], startingAt startIndex: Int, pointSize: Double) -> Int {
        var index = startIndex
        index = endIndex(in: characters, startingAt: index, maximumWidth: leadingTextWidth, pointSize: pointSize)
        return endIndex(in: characters, startingAt: index, maximumWidth: trailingTextWidth, pointSize: pointSize)
    }

    private static func pageOffsets(text: String, pointSize: Double) -> [Int] {
        let characters = Array(text)
        guard !characters.isEmpty else { return [0] }
        var finalStartIndex = characters.startIndex
        for startIndex in characters.indices {
            if visibleEndIndex(in: characters, startingAt: startIndex, pointSize: pointSize) >= characters.endIndex {
                finalStartIndex = startIndex
                break
            }
        }
        var result = [characters.startIndex]
        var startIndex = characters.startIndex
        while startIndex < finalStartIndex {
            let visibleEnd = visibleEndIndex(in: characters, startingAt: startIndex, pointSize: pointSize)
            let nextStart = min(max(visibleEnd, startIndex + 1), finalStartIndex)
            result.append(nextStart)
            startIndex = nextStart
        }
        return result
    }

    private static func endIndex(in characters: [Character], startingAt startIndex: Int, maximumWidth: Double, pointSize: Double) -> Int {
        var index = startIndex
        var usedWidth = 0.0
        while index < characters.endIndex {
            let nextWidth = characterWidth(characters[index], pointSize: pointSize)
            if index > startIndex, usedWidth + nextWidth > maximumWidth { break }
            usedWidth += nextWidth
            index += 1
        }
        return index
    }

    private static func characterWidth(_ character: Character, pointSize: Double) -> Double {
        width(of: String(character), pointSize: pointSize)
    }
}

/// Cover tint for the island, pressed for the island's black
/// ground: the cover's average colour, lifted when too dark to
/// read, with the purple band pushed out. A neutral cover yields
/// nil and the widget falls back to the accent red.
enum SodaCoverTint {
    static func make(from image: UIImage) -> (red: Double, green: Double, blue: Double)? {
        let side = 24
        let size = CGSize(width: side, height: side)
        let small = UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cg = small.cgImage,
              let data = cg.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return nil }
        let bytesPerPixel = cg.bitsPerPixel / 8
        guard bytesPerPixel >= 3 else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, count = 0.0
        for y in 0..<cg.height {
            for x in 0..<cg.width {
                let offset = y * cg.bytesPerRow + x * bytesPerPixel
                let pr = Double(bytes[offset]) / 255
                let pg = Double(bytes[offset + 1]) / 255
                let pb = Double(bytes[offset + 2]) / 255
                let weight = 0.25 + (max(pr, pg, pb) - min(pr, pg, pb))
                r += pr * weight; g += pg * weight; b += pb * weight
                count += weight
            }
        }
        guard count > 0 else { return nil }
        r /= count; g /= count; b /= count
        let saturation = max(r, g, b) - min(r, g, b)
        guard saturation > 0.08 else { return nil }
        var hue: CGFloat = 0, sat: CGFloat = 0, bright: CGFloat = 0, alpha: CGFloat = 0
        UIColor(red: r, green: g, blue: b, alpha: 1)
            .getHue(&hue, saturation: &sat, brightness: &bright, alpha: &alpha)
        if hue > 0.70, hue < 0.90 { hue = 0.96 }
        sat = min(max(sat, 0.55), 0.95)
        bright = min(max(bright, 0.72), 1.0)
        let pressed = UIColor(hue: hue, saturation: sat, brightness: bright, alpha: 1)
        var pr: CGFloat = 0, pg: CGFloat = 0, pb: CGFloat = 0
        pressed.getRed(&pr, green: &pg, blue: &pb, alpha: &alpha)
        return (Double(pr), Double(pg), Double(pb))
    }
}

/// Owns the lyrics Live Activity (iOS 16.2+).
///
/// One activity at a time, stale ones ended, artwork fetched async and
/// re-pushed, with a simpler state: the activity
/// carries the song, the current lyric line, play state and progress.
/// It updates only when the song, the line or the play state changes —
/// progress ticks do not re-push (the island shows the line, not a
/// clock), which also keeps the system update budget intact.
///
/// The setting gates it (the player's island-lyrics toggle,
/// default on): turning it off ends any running activity. The whole
/// class is iOS 16.2+ — `end(_:dismissalPolicy:)`,
/// `ActivityContent(state:staleDate:relevanceScore:)`, `update(_:)`
/// and `request(attributes:content:pushType:)` all arrived in 16.2;
/// callers gate with `if #available(iOS 16.2, *)`.
@available(iOS 16.2, *)
@MainActor
final class LyricsLiveActivityController {
    static let shared = LyricsLiveActivityController()

    private init() {
        // Recover a running activity after a
        // relaunch so the handle is not stranded and a second activity
        // is not started alongside it. A recovered activity for another
        // song is ended by push()'s song check.
        activity = Activity<SodaLyricsActivityAttributes>.activities.first
    }

    private struct State: Equatable {
        var songID: String
        var title: String
        var artist: String
        var lyricLine: String
        var nextLyric: String?
        var isPlaying: Bool
        var progress: TimeInterval
        var duration: TimeInterval
    }

    private var activity: Activity<SodaLyricsActivityAttributes>?
    /// Latest state handed to sync(), whether pushed or not.
    private var currentState: State?
    /// The (song, line, play-state) key of the last push; progress
    /// alone never re-pushes.
    private var lastPushedKey: (songID: String, lyricLine: String, nextLyric: String?, isPlaying: Bool, duration: TimeInterval)?
    private var artworkData: Data?
    /// The cover tint for the island, derived with the artwork and
    /// cleared with it.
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
    /// when Live Activities are disabled, or when nothing changed
    /// since the last push. A nil track ends the activity. `force`
    /// bypasses the dedup: a seek jumps the progress without changing
    /// the song, line or play state, and without a forced push the
    /// island keeps the pre-seek progress.
    func sync(song: Song?, lyricLine: String, isPlaying: Bool,
              progress: TimeInterval, duration: TimeInterval,
              nextLyric: String? = nil, force: Bool = false) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            end()
            return
        }
        guard let song else { end(); return }
        let state = State(songID: song.id, title: song.name, artist: song.artist,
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
        // Tuples do not conform to Equatable, and an unlabeled
        // tuple cannot be compared with the labeled optional key —
        // compare field by field instead.
        let key: (songID: String, lyricLine: String, nextLyric: String?, isPlaying: Bool, duration: TimeInterval) =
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
            fetchArtwork(for: song)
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
        let stale = Activity<SodaLyricsActivityAttributes>.activities
        self.activity = nil
        Task {
            for item in stale { await item.end(nil, dismissalPolicy: .immediate) }
        }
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
    private func isUsable(_ activity: Activity<SodaLyricsActivityAttributes>) -> Bool {
        if activity.activityState == .active { return true }
        // `.pending` (requested, not yet active) exists only from iOS 26;
        // the project targets iOS 16, so it must be availability-guarded.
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
        // Compact island text: the current lyric, falling
        // back to the song title when there is no lyric. The widget splits it across
        // its two slots; the offset stays 0 (static text this leg).
        let compactText = state.lyricLine.isEmpty ? state.title : state.lyricLine
        let contentState = SodaLyricsActivityAttributes.ContentState(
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
            // Orphaned activities from older builds render as an
            // empty black island beside the live one; end every
            // other activity so only this one stays on the island.
            for item in Activity<SodaLyricsActivityAttributes>.activities where item.id != activity.id {
                await item.end(nil, dismissalPolicy: .immediate)
            }
            await activity.update(content)
            return
        }
        let old = activity
        activity = nil
        if let old { await old.end(nil, dismissalPolicy: .immediate) }
        guard generation == self.generation, !Task.isCancelled else { return }
        do {
            let requested = try Activity.request(
                attributes: SodaLyricsActivityAttributes(songID: state.songID),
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
    private func fetchArtwork(for song: Song) {
        artworkTask?.cancel()
        let songID = song.id
        artworkTask = Task {
            guard let image = await CoverCache.shared.image(for: song.cover),
                  !Task.isCancelled,
                  let downsized = Self.downsizeArtwork(image) else { return }
            guard self.currentState?.songID == songID else { return }
            self.artworkData = downsized
            self.tintRGB = SodaCoverTint.make(from: image)
            // Same song, same line: force a re-push with the artwork.
            if let state = self.currentState {
                self.pendingState = state
                self.kickDrain()
            }
        }
    }

    /// Cover JPEG downscaled to 200px — a Live Activity update carries
    /// its payload with it, so the artwork must stay small.
    private static func downsizeArtwork(_ image: UIImage) -> Data? {
        let target = CGSize(width: 200, height: 200)
        let renderer = UIGraphicsImageRenderer(size: target)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return resized.jpegData(compressionQuality: 0.7)
    }
}
