import AVFoundation
import Combine
import Foundation
import MediaPlayer
import os
#if os(iOS)
import UIKit
#endif

/// System Now Playing integration: media keys, Control Center, lock-screen metadata.
@MainActor
final class NowPlayingManager {
    static let shared = NowPlayingManager()

    /// Session lifecycle observability (Phase 8, 0.2.0): activation failure
    /// and the fallback to shared centers must not fail silently — the lock
    /// screen going dark on a re-signed build is otherwise undiagnosable.
    /// Same `Logger(subsystem:category:)` pattern as the other player
    /// subsystems (`CDNHost`, `PlaybackHistoryReporter`).
    private static let log = Logger(subsystem: "sb.moe.kumone", category: "now-playing")

    private weak var player: PlayerService?
    private var artworkTask: Task<Void, Never>?
    #if os(iOS)
    /// Real motion-cover lookup for the lock screen; cancelled on
    /// track change so a late match never lands on the next song.
    private var motionArtworkTask: Task<Void, Never>?
    /// Generation the motion lookup already started for (the
    /// artwork apply closure can run twice: cached, then final).
    private var motionLookupGeneration = -1
    #endif
    /// Monotonic token for the in-flight artwork fetch. A fetch that
    /// started for an older track (or before `clear()`) must not publish
    /// its artwork after newer metadata — or after the info was cleared,
    /// which would resurrect an artwork-only ghost entry on the lock screen.
    private var artworkGeneration = 0
    private var playbackStateCancellables: Set<AnyCancellable> = []
    private var info: [String: Any] = [:]
    /// The track `info` currently describes. `updateCurrentLyric` only
    /// rewrites the title/artist when the lyric belongs to this track —
    /// a stale line must never overwrite a newer song's metadata.
    private var representedTrackID: Int?
    #if os(iOS)
    /// Binds the app's Now Playing state to its AVPlayer. The system's Now
    /// Playing / lock-screen / Dynamic Island surface launches the app behind
    /// the session on a tap; publishing through the process-wide centers
    /// leaves that association implicit. `MPNowPlayingSession` is the iOS 16+
    /// API for it (macOS has no equivalent). This is the client-side
    /// hardening for #124/#40 — the launch itself is still controlled by the
    /// system and the installed app's signing identity.
    private var session: MPNowPlayingSession?
    /// The AVPlayer the session is bound to; re-attaching the same
    /// player must not rebuild the session (activation churn and a
    /// lock-screen flicker), while a deck swap must rebind.
    private weak var boundAVPlayer: AVPlayer?
    #endif

    /// Queue position for the lock screen / CarPlay queue display, read
    /// from the attached player. Nil when there is no current item
    /// (`currentIndex` -1), when the queue is empty, or in FM mode — radio
    /// has no queue position to show. Both platform `PlayerService`
    /// classes expose the same three members (`currentIndex`,
    /// `activeQueue`, `isFMMode`), so this reads identically on iOS/macOS.
    private var queuePosition: (index: Int, count: Int)? {
        guard let player, !player.isFMMode else { return nil }
        let count = player.activeQueue.count
        let index = player.currentIndex
        guard index >= 0, count > 0, index < count else { return nil }
        return (index, count)
    }

    /// Where metadata is published. With a session this must be the session's
    /// own center — the default center is not associated with it.
    private var infoCenter: MPNowPlayingInfoCenter {
        #if os(iOS)
        if let session { return session.nowPlayingInfoCenter }
        #endif
        return .default()
    }

    /// The center metadata is actually published to. Exposed for tests only:
    /// the test host launches the app, PlayerService attaches with a real
    /// AVPlayer, so a session exists and `.default()` is not where the
    /// metadata lands — a test reading `.default()` would always see
    /// stopped / nil. No behaviour change.
    var publishedInfoCenter: MPNowPlayingInfoCenter { infoCenter }

    /// Where remote commands are registered. The session owns its own
    /// command center; registering on `.shared()` would leave those commands
    /// outside the session.
    private var commandCenter: MPRemoteCommandCenter {
        #if os(iOS)
        if let session { return session.remoteCommandCenter }
        #endif
        return .shared()
    }

    private init() {}

    #if os(iOS)
    private var activationAttemptInFlight = false
    private var lastActivationAttempt: Date = .distantPast
    /// `updateElapsed` ticks several times a second; activation is retried
    /// no more often than this.
    private static let activationRetryInterval: TimeInterval = 2

    /// Claims the session again when it has lost its active slot (another app
    /// took Now Playing while we were paused). While audio is audibly playing
    /// a refusal means this install cannot activate a session at all, which
    /// happens with some re-signed builds; the shared centers then take over
    /// so the lock screen and Control Center keep their controls.
    private func reclaimSessionIfNeeded(whilePlaying playing: Bool) {
        guard let session, !session.isActive, !activationAttemptInFlight,
              Date().timeIntervalSince(lastActivationAttempt) >= Self.activationRetryInterval
        else { return }
        activationAttemptInFlight = true
        lastActivationAttempt = Date()
        session.becomeActiveIfPossible { [weak self] success in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.activationAttemptInFlight = false
                if !success {
                    Self.log.error("Now Playing session activation failed (another app holds the slot, or this install cannot activate a session)")
                    if playing { self.fallBackToSharedCenters() }
                }
            }
        }
    }

    /// Gives up the session: commands move to `MPRemoteCommandCenter.shared()`
    /// and the current metadata is republished on the default info center.
    private func fallBackToSharedCenters() {
        guard let session, let player else { return }
        Self.log.error("Giving up the Now Playing session; republishing metadata and commands on the shared centers so the lock screen and Control Center keep working")
        // 05-F15: unregister every target from the session's own command
        // center before dropping the session. Whether the old center
        // releases its targets when the session is released is system
        // behaviour the code cannot prove — a leftover target would fire
        // the old handler alongside the new one on the shared center —
        // so do not rely on it. The session's center is ours alone, so
        // removing all targets on it cannot disturb anyone else.
        let oldCenter = session.remoteCommandCenter
        for command in [
            oldCenter.playCommand, oldCenter.pauseCommand,
            oldCenter.togglePlayPauseCommand, oldCenter.nextTrackCommand,
            oldCenter.previousTrackCommand, oldCenter.changePlaybackPositionCommand,
            oldCenter.likeCommand, oldCenter.changeShuffleModeCommand,
            oldCenter.changeRepeatModeCommand,
        ] as [MPRemoteCommand] {
            command.removeTarget(nil)
        }
        self.session = nil
        boundAVPlayer = nil
        registerRemoteCommands(for: player)
        let rate = info[MPNowPlayingInfoPropertyPlaybackRate] as? Double ?? 0
        infoCenter.nowPlayingInfo = info.isEmpty ? nil : info
        infoCenter.playbackState = info.isEmpty ? .stopped : (rate > 0 ? .playing : .paused)
        refreshLikeState()
    }
    #endif

    /// - Parameter avPlayer: the iOS AVPlayer backing playback. When supplied,
    ///   the Now Playing session is bound to it so the system can identify the
    ///   app behind the session.
    func attach(to player: PlayerService, avPlayer: AVPlayer? = nil) {
        self.player = player
        #if os(iOS)
        if let avPlayer, session != nil, boundAVPlayer === avPlayer {
            return
        }
        if let avPlayer {
            // Unregister the old session's targets before replacing it:
            // a leftover target on the old center fires alongside the
            // new one, so one lock-screen "next" would skip two tracks
            // (same cleanup as fallBackToSharedCenters).
            if let oldSession = session {
                let oldCenter = oldSession.remoteCommandCenter
                for command in [
                    oldCenter.playCommand, oldCenter.pauseCommand,
                    oldCenter.togglePlayPauseCommand, oldCenter.nextTrackCommand,
                    oldCenter.previousTrackCommand, oldCenter.changePlaybackPositionCommand,
                    oldCenter.likeCommand, oldCenter.changeShuffleModeCommand,
                    oldCenter.changeRepeatModeCommand,
                ] as [MPRemoteCommand] {
                    command.removeTarget(nil)
                }
            }
            let session = MPNowPlayingSession(players: [avPlayer])
            // We publish the full dictionary ourselves (elapsed time, queue
            // count, artwork), which the automatic publisher would omit.
            session.automaticallyPublishesNowPlayingInfo = false
            self.session = session
            boundAVPlayer = avPlayer
            session.becomeActiveIfPossible { success in
                if !success {
                    Self.log.error("Now Playing session activation failed at attach (another app holds the slot, or this install cannot activate a session); reclaim on the next metadata/elapsed publish will retry, then fall back to the shared centers")
                }
            }
        }
        #endif
        registerRemoteCommands(for: player)
    }

    /// Registers the remote commands on the current command center. Run again
    /// when that center changes, i.e. when the session is given up.
    private func registerRemoteCommands(for player: PlayerService) {
        playbackStateCancellables.removeAll()
        let center = commandCenter

        center.playCommand.addTarget { [weak player] _ in
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            if !player.isPlaying { player.togglePlayPause() }
            return .success
        }
        center.pauseCommand.addTarget { [weak player] _ in
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            if player.isPlaying { player.togglePlayPause() }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak player] _ in
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            player.togglePlayPause()
            return .success
        }
        center.nextTrackCommand.addTarget { [weak player] _ in
            // 05-F13: report "nothing to do" instead of success when there
            // is no track — the same guard play/pause already use.
            guard let player, player.hasCurrentTrack else { return .noActionableNowPlayingItem }
            player.next()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak player] _ in
            // 05-F13: same guard as next, plus FM has no previous track
            // (PlayerService.previous() returns immediately in FM mode),
            // so report that instead of a silent success.
            guard let player, player.hasCurrentTrack, !player.isFMMode else { return .noActionableNowPlayingItem }
            player.previous()
            return .success
        }
        center.changePlaybackPositionCommand.addTarget { [weak player] event in
            // 05-F13: with no current track there is no item to seek in —
            // report failure instead of a silent success. hasCurrentTrack
            // is the proxy available here; the AVPlayer itself is private
            // to PlayerService.
            guard let player, player.hasCurrentTrack,
                  let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            player.seek(to: event.positionTime)
            return .success
        }

        // Like feedback (Control Center long-press / CarPlay; isActive = hearted)
        center.likeCommand.isEnabled = true
        center.likeCommand.localizedTitle = String(localized: "喜欢")
        center.likeCommand.localizedShortTitle = String(localized: "喜欢")
        center.likeCommand.addTarget { [weak player] _ in
            guard let track = player?.currentTrack else { return .noActionableNowPlayingItem }
            Task { @MainActor in
                await AccountStore.shared.toggleLike(trackID: track.id)
                NowPlayingManager.shared.refreshLikeState()
            }
            return .success
        }

        // NB: we deliberately do NOT register skipForward/skipBackward (±15s).
        // Enabling those commands makes iOS show "back 15s / forward 15s" on the
        // lock screen and Dynamic Island *instead of* previous/next track — a
        // podcast-style layout that's wrong for a music player and hid the
        // skip-track buttons (#83, #87). Previous/next above stay the system
        // media buttons everywhere, including CarPlay.

        // Shuffle / Repeat — backs the shuffle and repeat buttons on the CarPlay Now Playing screen.
        center.changeShuffleModeCommand.addTarget { [weak player] event in
            guard let player,
                  let event = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            let wantOn = event.shuffleType != .off
            if player.shuffleEnabled != wantOn { player.toggleShuffle() }
            return .success
        }
        center.changeRepeatModeCommand.addTarget { [weak player] event in
            guard let player,
                  let event = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            // MPRepeatType: .off / .one / .all → RepeatMode: .off / .one / .all
            let target: RepeatMode? = switch event.repeatType {
                case .off:  .off
                case .one:  .one
                case .all:  .all
                default:    nil
            }
            if let target, player.repeatMode != target { player.repeatMode = target }
            return .success
        }

        #if os(macOS)
        // Shuffle is one of the queue orders on macOS (`shuffleEnabled` is
        // derived), so observe the order and map it back to on/off.
        player.$queueOrder
            .map { $0 == .shuffled }
            .removeDuplicates()
            .sink { enabled in
                center.changeShuffleModeCommand.currentShuffleType = enabled ? .items : .off
            }
            .store(in: &playbackStateCancellables)
        #else
        player.$shuffleEnabled
            .removeDuplicates()
            .sink { enabled in
                center.changeShuffleModeCommand.currentShuffleType = enabled ? .items : .off
            }
            .store(in: &playbackStateCancellables)
        #endif

        player.$repeatMode
            .removeDuplicates()
            .sink { mode in
                center.changeRepeatModeCommand.currentRepeatType = switch mode {
                case .off: .off
                case .one: .one
                case .all: .all
                }
            }
            .store(in: &playbackStateCancellables)
    }

    /// Reflects the current track's hearted state on the like command.
    func refreshLikeState() {
        guard let track = player?.currentTrack else {
            commandCenter.likeCommand.isActive = false
            return
        }
        commandCenter.likeCommand.isActive =
            AccountStore.shared.isLiked(track.id)
    }

    /// - Parameter playbackRate: the rate to declare on the lock screen.
    ///   Defaults to 1.0 (playing), preserving every existing call site.
    ///   Pass 0 while a track is still resolving (05-F10) or when restoring
    ///   a queue without resuming (05-F2): metadata is published but the
    ///   lock screen shows paused instead of claiming playback.
    /// - Parameter queueIndex/queueCount: queue position to publish
    ///   (`MPNowPlayingInfoPropertyPlaybackQueueIndex/Count` — the lock
    ///   screen / CarPlay "n of m"). Nil (the default, every production
    ///   call site) reads the position from the attached player instead,
    ///   so no call site needs to change; pass explicit values only to
    ///   override (tests).
    func updateMetadata(for track: Track, duration: TimeInterval, playbackRate: Double = 1.0,
                        queueIndex: Int? = nil, queueCount: Int? = nil) {
        #if os(iOS)
        // A session can lose its active slot while playback was stopped;
        // claim it again as soon as a new track is put up. The player may not
        // be audible yet, so a refusal here is not held against the session.
        reclaimSessionIfNeeded(whilePlaying: false)
        #endif
        representedTrackID = track.id
        info = [
            MPMediaItemPropertyTitle: track.name,
            MPMediaItemPropertyArtist: track.artistNames,
            MPMediaItemPropertyAlbumTitle: track.album.name,
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: 0.0,
            MPNowPlayingInfoPropertyPlaybackRate: playbackRate,
            // Declare the session as audio so system surfaces treat it as a
            // complete now-playing app (best-effort hardening for #36/#40).
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        // Queue position (Phase 8, 0.2.0): the `attach` comment always
        // claimed the published dictionary included the queue count — it
        // never did. Publish it now so the lock screen / CarPlay show
        // "n of m"; absent when there is no queue position (see
        // `queuePosition`), never a fabricated value.
        let resolvedQueueIndex = queueIndex ?? queuePosition?.index
        let resolvedQueueCount = queueCount ?? queuePosition?.count
        if let resolvedQueueIndex, let resolvedQueueCount {
            info[MPNowPlayingInfoPropertyPlaybackQueueIndex] = resolvedQueueIndex
            info[MPNowPlayingInfoPropertyPlaybackQueueCount] = resolvedQueueCount
        }
        infoCenter.nowPlayingInfo = info
        infoCenter.playbackState = playbackRate > 0 ? .playing : .paused
        refreshLikeState()

        artworkTask?.cancel()
        #if os(iOS)
        motionArtworkTask?.cancel()
        motionArtworkTask = nil
        #endif
        // A fetch started for an older track must not win over this one:
        // bump the generation and let the apply closure check it (the
        // cancel above is cooperative — a fetch that already passed its
        // guard could otherwise publish stale art after this metadata).
        artworkGeneration += 1
        let generation = artworkGeneration
        // 1024px: the lock screen's tap-to-fullscreen artwork presentation
        // needs high-resolution art to engage. R5: the full player, the
        // morph cover, FM and the artwork store fetch this same 1024px
        // URL, so ImageCache downloads each cover once — a different size
        // would be a second download, disk file and memory entry
        // (NetEase/Kugou size the URL; the cache does not dedup sizes).
        guard let url = track.album.picUrl?.resizedImageURL(1024) else { return }
        artworkTask = Task { [weak self] in
            let apply: ImageCache.CachedImageHandler = { [weak self] image in
                guard let self, !Task.isCancelled, generation == self.artworkGeneration else { return }
                let artwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.info[MPMediaItemPropertyArtwork] = artwork
                // iOS 26+ 锁屏动态封面：静态封面始终保留作兜底。
                // 先挂本地缓推（每种比例一个实例），匹配到真动态
                // 封面后再换成视频本身；开关关了只留静态封面。
                #if os(iOS)
                if #available(iOS 26.0, *), AnimatedArtworkController.isSupported,
                   Self.lockScreenMotionCoverEnabled {
                    for variant in [AnimatedArtworkController.Variant.square, .tall] {
                        if let animated = AnimatedArtworkController.shared
                            .localArtwork(for: track, cover: image, variant: variant) {
                            self.info[variant.infoKey] = animated
                        }
                    }
                    if generation != self.motionLookupGeneration {
                        self.motionLookupGeneration = generation
                        self.startMotionArtworkLookup(for: track, cover: image,
                                                      generation: generation)
                    }
                }
                #endif
                self.infoCenter.nowPlayingInfo = self.info
            }
            if let image = await ImageCache.shared.image(for: url, onCachedImage: apply) {
                apply(image)
            }
        }
    }

    #if os(iOS)
    /// 锁屏动态封面开关，默认开（设置 › 通用）。
    private static var lockScreenMotionCoverEnabled: Bool {
        UserDefaults.standard
            .object(forKey: SettingsManager.Keys.lockScreenMotionCoverEnabled)
            as? Bool ?? true
    }

    /// Matches the real motion cover in the background and swaps
    /// it into the animated-artwork slot when found. Every
    /// failure leaves the local slow-push (or static cover) in
    /// place and never touches playback.
    @available(iOS 26.0, *)
    private func startMotionArtworkLookup(for track: Track, cover: UIImage,
                                          generation: Int) {
        motionArtworkTask?.cancel()
        motionArtworkTask = Task { [weak self] in
            let store = MotionCoverStore.shared
            let found: URL?
            if let cached = store.cached(for: track) {
                found = cached
            } else {
                found = await store.video(for: track)
            }
            guard let found,
                  let prepared = await AnimatedArtworkController.shared
                    .prepareMotionVideo(found)
            else { return }
            let preview = await AnimatedArtworkController.shared
                .previewImage(forVideo: prepared.url)
                ?? AnimatedArtworkController.cropped(
                    cover, aspect: prepared.variant.aspect)
            guard let self, !Task.isCancelled,
                  generation == self.artworkGeneration,
                  self.representedTrackID == track.id,
                  Self.lockScreenMotionCoverEnabled,
                  let animated = AnimatedArtworkController.shared.motionArtwork(
                    for: track, preview: preview,
                    videoURL: prepared.url, variant: prepared.variant)
            else { return }
            self.info[prepared.variant.infoKey] = animated
            self.infoCenter.nowPlayingInfo = self.info
            RuntimeLog.shared.log(RuntimeLog.Category.playback,
                                  "锁屏动态封面已注入（\(prepared.variant.suffix)）")
        }
    }
    #endif

    /// (2026-12-06, chen: 锁屏和灵动岛还是不显示歌词):
    /// the lock screen's Now Playing title is the lyric line being
    /// sung, with "song – artist" as the subtitle.
    /// Before this, `updateMetadata` always published the song title,
    /// so the lock screen showed the song but never the lyric. Only
    /// the title/artist keys are rewritten here; the
    /// rest of `info` (elapsed, rate, artwork, queue) is untouched,
    /// and a nil/empty lyric falls back to the song title/artist.
    /// Called from `PlayerService.syncLyricOutputs` on line change,
    /// gated on the same "锁屏与灵动岛显示歌词" toggle as the island.
    func updateCurrentLyric(_ lyric: String?, for track: Track) {
        guard representedTrackID == track.id, !info.isEmpty else { return }
        let formatted = NowPlayingLyricsFormatter.metadata(
            songTitle: track.name, songArtist: track.artistNames, currentLyric: lyric)
        info[MPMediaItemPropertyTitle] = formatted.title
        info[MPMediaItemPropertyArtist] = formatted.artist
        infoCenter.nowPlayingInfo = info
    }

    private var lastElapsedWrite: (elapsed: TimeInterval, rate: Double, at: Date)?

    func updateElapsed(_ elapsed: TimeInterval, rate: Double) {
        // The system extrapolates progress from rate; rewriting the
        // whole info dictionary several times a second is pure IPC.
        // Skip when the extrapolated position already matches.
        if let last = lastElapsedWrite, last.rate == rate, rate > 0 {
            let expected = last.elapsed + Date().timeIntervalSince(last.at) * rate
            if abs(expected - elapsed) < 1.0 { return }
        }
        lastElapsedWrite = (elapsed, rate, Date())
        #if os(iOS)
        // Resuming the same track publishes through here, not updateMetadata.
        if rate > 0 { reclaimSessionIfNeeded(whilePlaying: true) }
        #endif
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        info[MPNowPlayingInfoPropertyPlaybackRate] = rate
        infoCenter.nowPlayingInfo = info
        infoCenter.playbackState = rate > 0 ? .playing : .paused
    }

    func clear() {
        artworkTask?.cancel()
        artworkTask = nil
        #if os(iOS)
        motionArtworkTask?.cancel()
        motionArtworkTask = nil
        #endif
        representedTrackID = nil
        // Bump the generation so a fetch that already passed its
        // cancellation guard cannot publish its artwork into the cleared
        // info and resurrect an artwork-only ghost entry.
        artworkGeneration += 1
        info = [:]
        infoCenter.nowPlayingInfo = nil
        infoCenter.playbackState = .stopped
        commandCenter.likeCommand.isActive = false
    }
}

/// Lock-screen lyric formatter: the lock
/// screen's title is the lyric line being sung; the subtitle carries
/// the song ("title – artist"). No lyric → the song title/artist,
/// exactly what `updateMetadata` publishes on its own.
private enum NowPlayingLyricsFormatter {
    static func metadata(songTitle: String, songArtist: String, currentLyric: String?) -> (title: String, artist: String) {
        guard let lyric = currentLyric?.trimmingCharacters(in: .whitespacesAndNewlines), !lyric.isEmpty else {
            return (songTitle, songArtist)
        }
        return (lyric, "\(songTitle) – \(songArtist)")
    }
}
