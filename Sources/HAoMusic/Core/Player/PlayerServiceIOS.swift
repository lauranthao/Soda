#if os(iOS)
import CarPlay
import Combine
import AVFoundation
import Foundation
import OSLog
import UIKit

enum RepeatMode: String, CaseIterable {
    case off, all, one

    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

/// B3: one pre-resolved official URL for the next track — the address the
/// playback resolve chain would find, captured while the current song is
/// ending so the advance installs it instead of resolving again.
struct PreresolvedURL {
    let trackID: Int
    let url: URL
    /// The quality the official chain actually served (NetEase tier), or
    /// nil when the address came from QQ / a platform `songURLs` call,
    /// which report no tier.
    let servedQuality: String?
    /// The source name the official branch would have published
    /// (`unblockSource`), so the pre-resolved install reads the same.
    let sourceName: String?
    /// Whether the address goes through the caching loader (`loadResolvedURL`,
    /// NetEase origin) or installs directly (`installResolvedAsset`, QQ /
    /// platform origin) — the two paths have different caching policies,
    /// and the pre-resolved install must keep the one its origin uses.
    let cacheable: Bool
    let durationMS: Int?
    let createdAt: Date
}

/// Where the current queue came from — used for playback reporting and UI affordances.
enum PlaySource: Codable, Equatable {
    case playlist(Int)
    case album(Int)
    case artist(Int)
    case daily
    case cloud
    case none
    case qishuiFeed(QishuiFeedState, playlistID: Int?)

    var sourceID: Int {
        switch self {
        case .playlist(let id), .album(let id), .artist(let id): return id
        case .qishuiFeed(_, let playlistID): return playlistID ?? 0
        default: return 0
        }
    }

    var qishuiFeed: QishuiFeedState? {
        if case .qishuiFeed(let feed, _) = self { return feed }
        return nil
    }

    func withQishuiFeed(_ feed: QishuiFeedState) -> Self {
        guard case .qishuiFeed(_, let playlistID) = self else { return self }
        return .qishuiFeed(feed, playlistID: playlistID)
    }
}

/// Where playback started from — listed under "Recently Played" in the Dock
/// menu, where picking one reloads it and starts playing again.
///
/// This is deliberately separate from `PlaySource`: heartbeat mode plays out
/// of the liked-songs playlist for playback-reporting purposes, but as a *place* it is
/// its own thing, and the recents page has no source at all.
struct PlayContext: Codable, Hashable {
    enum Kind: String, Codable {
        /// Reloaded by id.
        case playlist, album, artist
        /// Fixed per-account entry points, each reloaded from its own API.
        case daily, cloud, recents, heartbeat, fm
    }

    let kind: Kind
    /// Zero for the fixed entry points, which have no id of their own.
    let id: Int
    let name: String

    static func playlist(id: Int, name: String) -> PlayContext {
        .init(kind: .playlist, id: id, name: name)
    }

    static func album(id: Int, name: String) -> PlayContext {
        .init(kind: .album, id: id, name: name)
    }

    static func artist(id: Int, name: String) -> PlayContext {
        .init(kind: .artist, id: id, name: name)
    }

    static var daily: PlayContext { .init(kind: .daily, id: 0, name: String(localized: "每日推荐")) }
    static var cloud: PlayContext { .init(kind: .cloud, id: 0, name: String(localized: "音乐云盘")) }
    static var recents: PlayContext { .init(kind: .recents, id: 0, name: String(localized: "最近播放")) }
    static var heartbeat: PlayContext { .init(kind: .heartbeat, id: 0, name: String(localized: "心动模式")) }
    static var fm: PlayContext { .init(kind: .fm, id: 0, name: String(localized: "私人漫游")) }

    /// Identity is the place, not its current title — a renamed playlist is
    /// still the same entry in the recents list.
    static func == (lhs: PlayContext, rhs: PlayContext) -> Bool {
        lhs.kind == rhs.kind && lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(kind)
        hasher.combine(id)
    }
}

enum RightPanel {
    case lyrics, queue
}

/// The playback engine: queue, shuffle/repeat, personal FM, URL resolution,
/// lyrics, playback reporting. Modeled on YesPlayMusic's Player class, backed by AVPlayer.
/// High-frequency playback position, isolated so per-tick updates only
/// re-render the scrubbers/lyrics that observe it — not every view holding
/// the PlayerService.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var progress: TimeInterval = 0
}

/// Which lyric line is current.
///
/// Every lyric view used to derive this itself, which meant observing the clock
/// and re-rendering on every tick just to discover the line hadn't changed —
/// and for the now-playing page, whose body is the whole immersive layout, that
/// was five full re-evaluations a second. Computing it once here and publishing
/// only on a change turns that into one re-render per lyric line.
@MainActor
final class LyricsCursor: ObservableObject {
    @Published var activeIndex: Int?
    /// The set of active lines (a single line in practice); the lyrics
    /// column reads this so a row's active state is one lookup.
    var activeIndices: Set<Int> {
        activeIndex.map { [$0] } ?? []
    }
    /// Bumped on every seek, so a lyrics column can tell a seek apart
    /// from the cursor catching up to the line on its own.
    @Published var seekRevision: UInt = 0
}

@MainActor
final class PlayerService: ObservableObject {
    static let shared = PlayerService()

    // MARK: - Observable state

    @Published var queue: [Track] = []
    @Published var shuffledQueue: [Track] = []
    @Published var playNextList: [Track] = []
    @Published var currentIndex = -1
    @Published var currentTrack: Track? {
        didSet { syncWidgetSnapshot() }
    }
    var playbackAccountID: Int?
    @Published var source: PlaySource = .none
    @Published var isPlaying = false {
        didSet {
            updateLyricFrameLink()
            syncWidgetSnapshot()
        }
    }
    @Published var isBuffering = false
    /// B2: true while the current track's URL is still being resolved.
    /// `isPlaying` is set before any audio exists, so the transport and
    /// mini player show a spinner while this is set instead of a pause
    /// glyph over silence. Cleared when the resolve task returns; a
    /// superseding `startPlaying` sets it again for its own generation.
    @Published var isResolving = false
    @Published var duration: TimeInterval = 0
    @Published var servedQuality: String?
    @Published var unblockSource: String?
    @Published var isTrial = false
    let clock = PlaybackClock()
    let lyricsCursor = LyricsCursor()
    /// Playback time of the last lyric-cursor evaluation; see
    /// `updateLyricsCursor`.
    var lastLyricsCursorTime: TimeInterval = 0
    let sleepTimer = SleepTimer()
    /// Sleep-timer fade-out in flight (see startSleepFade in
    /// PlayerServiceIOS+EntryPoints.swift): the stepping task, the
    /// player level to restore when it ends or is cancelled, and
    /// whether finishing it also ends the track (the
    /// end-of-current-track pre-fade) or only pauses (countdown).
    var sleepFadeTask: Task<Void, Never>?
    var sleepFadeBaseVolume: Float?
    var sleepFadeEndsTrack = false
    /// Passthrough to the clock so existing `progress` reads/writes keep working.
    var progress: TimeInterval {
        get { clock.progress }
        set { clock.progress = newValue }
    }
    @Published var repeatMode: RepeatMode = .off {
        didSet { UserDefaults.standard.set(repeatMode.rawValue, forKey: "player.repeat") }
    }

    @Published var shuffleEnabled = false

    @Published var isFMMode = false
    /// True while an FM advance is running: a second "next" tap during
    /// it is a no-op, so a double-tap cannot drop two songs.
    var isFMAdvancing = false

    /// 05-F11: the latest FM fetch / advance failure, for the CarPlay
    /// Roaming tab to render as its error state (its empty view / retry
    /// row read this — the tab cannot see a phone toast). Set by
    /// `fmAdvance` / `handleUnplayable` in FM mode, cleared by the next
    /// FM advance attempt. Only meaningful while `isFMMode` is true.
    @Published var fmErrorMessage: String?
    @Published var fmUpcoming: [Track] = []
    /// The Qishui scene feed being walked by FM; nil when FM is NetEase
    /// 私人漫游 or not running. Cleared by any explicit play() / startFM().
    var qishuiFeedState: QishuiFeedState?
    /// One in-flight Qishui scene page fetch, shared by a manual next
    /// colliding with the background refill: the second caller awaits the
    /// same page instead of fetching the same cursor twice (the
    /// scenes are queues on the FM side, so the guard lives here, not in
    /// the continuation).
    var qishuiFMPageTask: Task<QishuiFeedPage, Error>?
    /// The Qishui queue continuation: single-flight feed loads + the
    /// recently-played history the feed uses to avoid repeats.
    let qishuiContinuation = QishuiQueueContinuation()
    /// True while a Qishui batch load is in flight: the next advance waits
    /// instead of firing a second load.
    var isLoadingQishuiFeed = false
    /// True after a Qishui batch ran dry: tapping play retries the load
    /// instead of replaying the spent tail.
    var qishuiFeedDrained = false
    /// The platform the current FM session draws from (Phase 4 FM
    /// roaming). Nil = the current account's platform. Published so
    /// the FM page's provider badge updates with it. Set by
    /// startFM(provider:); cleared by any explicit play() or an
    /// account change, so FM never silently keeps roaming on a
    /// platform the listener has left.
    @Published var fmProvider: MusicProvider?
    /// Where playback was most recently started from, newest first —
    /// surfaced as "Recently Played" in the Dock menu.
    @Published var recentContexts: [PlayContext] = []
    /// The place the current queue came from (batch leg A items 12/13):
    /// `.heartbeat` while 心动模式 runs, `.fm` while 私人漫游 runs, nil
    /// for ad-hoc plays. Set by play()/startFM(); a play() without a
    /// context clears it. Similar-autoplay (item 13) never fires while
    /// this is `.heartbeat` — the two must never overlap.
    var currentContext: PlayContext?
    /// Item 12 喜爱歌曲漫游：true while a liked-songs roam session runs.
    /// At a natural queue tail the session reshuffles and loops instead
    /// of draining. Set by startLikedRoam(); cleared by any explicit play().
    var isLikedRoam = false
    /// The queue a mode switch displaced (FM / listen-together room),
    /// so leaving the mode restores where the listener was instead of
    /// leaving them with an empty or foreign queue. Set once on entry;
    /// cleared when the mode is left or a fresh queue is played.
    struct DisplacedQueue {
        var queue: [Track]
        var shuffledQueue: [Track]
        var playNextList: [Track]
        var currentIndex: Int
        var source: PlaySource
        var currentContext: PlayContext?
        var shuffleEnabled: Bool
        var repeatMode: RepeatMode
        var currentTrack: Track?
        var progress: TimeInterval
        /// Whether the listener was playing when the mode took over:
        /// leaving restores playback only when this is true, so a
        /// paused listener is not resumed by leaving a room or FM.
        var wasPlaying: Bool
        /// The liked-roam state underneath: the mode stands it down on
        /// entry, and leaving restores it instead of always clearing it.
        var isLikedRoam: Bool
    }
    private var displacedQueue: DisplacedQueue?

    /// Snapshots the current queue before a mode switch (FM /
    /// listen-together) replaces it. Only the first entry saves — a
    /// re-entry while already in the mode must not overwrite the
    /// original queue. An empty queue is saved too (with no current
    /// track), so leaving restores the empty state instead of leaving
    /// the room's queue behind.
    func saveDisplacedQueue() {
        guard displacedQueue == nil else { return }
        displacedQueue = DisplacedQueue(
            queue: queue,
            shuffledQueue: shuffledQueue,
            playNextList: playNextList,
            currentIndex: currentIndex,
            source: source,
            currentContext: currentContext,
            shuffleEnabled: shuffleEnabled,
            repeatMode: repeatMode,
            currentTrack: currentTrack,
            progress: progress,
            wasPlaying: isPlaying,
            isLikedRoam: isLikedRoam
        )
    }

    /// Restores the queue a mode switch displaced. Returns false when
    /// there is nothing to restore (the caller then just clears the
    /// mode state). Playback resumes only when the listener was
    /// playing on entry; a paused listener gets the track back at its
    /// position, installed but paused.
    @discardableResult
    func restoreDisplacedQueue() -> Bool {
        guard let saved = displacedQueue else { return false }
        displacedQueue = nil
        isFMMode = false
        fmProvider = nil
        qishuiFeedState = nil
        fmUpcoming = []
        isLikedRoam = saved.isLikedRoam
        currentContext = saved.currentContext
        queue = saved.queue
        shuffledQueue = saved.shuffledQueue
        playNextList = saved.playNextList
        currentIndex = saved.currentIndex
        source = saved.source
        shuffleEnabled = saved.shuffleEnabled
        repeatMode = saved.repeatMode
        guard let track = saved.currentTrack,
              saved.queue.contains(where: { $0.id == track.id }) else {
            // Nothing was playing on entry (empty queue or no current
            // track): restore the empty state, not the room's queue.
            currentTrack = nil
            isPlaying = false
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
            persistState()
            return true
        }
        if saved.wasPlaying {
            startPlaying(track, resumeAt: saved.progress, manual: true)
        } else {
            // Install the track, then pause at once: the install only
            // auto-plays while isPlaying is true, so the song comes
            // back at its position without sounding.
            startPlaying(track, resumeAt: saved.progress, manual: true)
            pause()
        }
        return true
    }

    /// Drops a saved displaced queue without restoring it — used when
    /// the listener plays a fresh queue instead of returning to the
    /// displaced one.
    func discardDisplacedQueue() {
        displacedQueue = nil
    }
    @Published var lyrics: ParsedLyrics? {
        didSet {
            chorusTime = lyrics.flatMap { ChorusDetector.chorusStart(in: $0.lines) }
        }
    }
    /// Every source's lyrics for the current track, kept so the vote
    /// can re-run when the audio's real duration lands (or changes on
    /// a source switch) without refetching. See
    /// PlayerServiceIOS+Lyrics.swift.
    var lyricCandidates: [LyricCandidate] = []
    /// The real duration of the audio now installed, from the player
    /// item's asset; nil until the item is ready. The lyric gate and
    /// vote judge against this, not the catalog duration.
    var actualAudioDuration: TimeInterval?
    /// Which source's lyrics are showing, for the offset cache key.
    var appliedLyricSource: LyricSourceKind?
    /// The measured whole-song lyric offset (first-vocal onset vs the
    /// first sung line), replacing the fixed advance this used to
    /// add. Zero until a confident measurement lands; the manual
    /// setting and the route-latency terms still apply on top.
    var autoLyricOffset: TimeInterval = 0
    /// The in-flight vocal-onset measurement for the current track.
    var lyricOnsetTask: Task<Void, Never>?
    /// The song + audio source + lyric source + duration the current
    /// automatic offset belongs to; a repeat apply with the same key
    /// does not measure again.
    var lyricOnsetKey: String?
    /// The vote could only pick a different-length recording: every
    /// candidate was past the mismatch gate against the real audio.
    /// One of the two triggers for the recognition pass.
    var lyricVoteMismatched = false
    /// The showing lyrics carry measured word timing, and whether
    /// they fit the real audio within the normal gate. Together
    /// they decide whether recognition could beat what is showing.
    var lyricWinnerWordTimed = false
    var lyricGateNormal = true
    /// Chorus entry for the progress-bar marker, from the lyrics.
    @Published var chorusTime: TimeInterval?
    @Published var activePanel: RightPanel?
    @Published var showNowPlaying = false

    /// The list the player is walking through (shuffled or ordered).
    var activeQueue: [Track] { shuffleEnabled ? shuffledQueue : queue }

    var upcomingTracks: [Track] {
        guard !activeQueue.isEmpty, currentIndex >= 0 else { return playNextList }
        let rest = activeQueue.suffix(from: min(currentIndex + 1, activeQueue.count))
        return playNextList + Array(rest.prefix(200))
    }

    var hasCurrentTrack: Bool { currentTrack != nil }

    // MARK: - Engine

    /// The deck now playing. A `var`, not a `let`: at the end of a
    /// hand-over the spare deck swaps into this slot and becomes the
    /// player the service reads, and the old deck becomes the spare.
    /// Everything that hangs off a player (the clock observer, the
    /// status observation, the lock screen) moves with it — see
    /// `installPlayerObservers` and `promoteSpareDeck`.
    var engine = AVPlayer()
    /// The spare deck: the second player a hand-over prepares on. At the
    /// end of a transition it swaps roles with `engine`.
    var sparePlayer = AVPlayer()

    // MARK: - AutoMix (dual-deck hand-over)

    /// What the AutoMix state machine is doing right now.
    var autoMixState: AutoMixState = .idle
    /// The armed hand-over for the current pair, if one was planned.
    var autoMixPlan: PlannedTransition?
    /// The track the armed plan hands over to.
    var autoMixNextTrackValue: Track?
    /// The track id a plan was made for, so a superseding track voids it.
    var autoMixPlannedForTrackID: Int?
    /// The analysis + planning task, if one is running.
    var autoMixPlanningTask: Task<Void, Never>?
    /// The 50 ms envelope task, live only during a transition.
    var autoMixEnvelopeTask: Task<Void, Never>?
    /// The rate glide back to unity after a promotion, if one is running.
    var autoMixRateGlideTask: Task<Void, Never>?
    /// The gain-ride release after a promotion, if one is running.
    /// It walks the promoted deck's ride back to unity on its own
    /// slope while the state machine is already idle.
    var autoMixRideReleaseTask: Task<Void, Never>?
    /// Whether the spare deck's item carries a tap: only then can the
    /// ride go through the tap's flat gain instead of the fader.
    var autoMixSpareHasTap = false
    /// The source name the spare deck's asset came from (the incoming
    /// track's own, from its pre-resolved entry or cache entry) —
    /// adopted as `unblockSource` at promotion.
    var autoMixSpareUnblockSource: String?
    /// Transition progress at the last envelope step; progress never walks
    /// backward, so a jittered position sample cannot rewind the blend.
    var autoMixLastProgress: Double = 0
    /// The spare deck's installed item, if one is prepared.
    var autoMixSpareItem: AVPlayerItem?
    /// True once the spare deck's item is ready to play.
    var autoMixSpareReady = false
    /// The listener asked for a hand-over right now (manual mix):
    /// preparation skips its lead window and the start skips the
    /// seam wait and the AutoMix switch. Cleared when the blend
    /// starts or the plan is dropped.
    var manualMixRequested = false
    /// The served quality of the spare deck's asset, adopted on promotion.
    var autoMixSpareServedQuality: String?
    /// The spare deck's resource loader and leases, held separately so the
    /// outgoing deck's are never released early.
    var autoMixSpareResourceLoader: CachingAudioResourceLoader?
    var autoMixSpareCacheLease: UUID?
    var autoMixSpareOfflineLease: OfflinePlaybackLease?
    /// The spare deck's item observations.
    var autoMixSpareStatusObservation: NSKeyValueObservation?
    var autoMixSpareEndObserver: NSObjectProtocol?

    // MARK: - Smart shuffle

    /// Track ids smart shuffle inserted into this queue, so an
    /// inserted recommendation is never counted as a queue song and
    /// the queue's growth stays attributable. The queue's
    /// `PlaySource` still names where the queue itself came from —
    /// an inserted song plays out of that queue, it does not replace
    /// its source. Not persisted: after a relaunch the inserted
    /// songs are ordinary queue songs.
    var smartShuffleInsertedIDs: Set<Int> = []
    /// Queue songs started since the last inserted recommendation
    /// (or since the queue / mode started counting).
    var smartShuffleQueueSongsSinceInsert = 0
    /// The last track the counter counted, so a resume / restore of
    /// the same song is not counted twice.
    var smartShuffleLastCountedTrackID: Int?
    /// The in-flight similar-songs fetch, if one is running. One at
    /// a time: a second trigger while a fetch runs is dropped, not
    /// queued.
    var smartShuffleFetchTask: Task<Void, Never>?
    /// Bumped on every fetch start and reset, so a superseded fetch
    /// finishing late cannot clear a newer fetch's slot.
    var smartShuffleFetchGeneration = 0
    /// Startup copy of the mix-with-others switch; the live session is only
    /// reconfigured when the switch moves away from this value.
    var sessionMixesWithOthers = SettingsManager.shared.mixWithOtherApps
    var mixSettingObservation: AnyCancellable?
    /// Live settings the player must react to the moment they move:
    /// AutoMix off drops an armed hand-over, the lock-screen/island
    /// lyric switch ends or restarts its outputs, and a script
    /// change re-pushes the showing line in the new script.
    var playerSettingObservations: Set<AnyCancellable> = []
    var lastPlaybackCheckpoint = ContinuousClock.now
    /// Last island self-check (see the 0.2 s tick): the system can kill
    /// the Live Activity mid-song, and nothing re-requests it until the
    /// next lyric line / track / play-state change.
    var lastLiveActivityCheck = ContinuousClock.now

    /// Live playback position straight from the player, for smooth per-frame
    /// karaoke highlighting (the published `progress` is intentionally coarse).
    var livePlaybackTime: TimeInterval {
        let t = engine.currentTime().seconds
        return t.isFinite ? t : progress
    }

    /// Seconds the lyrics run ahead of the audio: the measured
    /// automatic offset (first-vocal onset alignment; zero until a
    /// confident measurement lands) plus the manual calibration,
    /// minus the system's reported AirPlay output latency while the
    /// route is AirPlay, and minus a fixed 0.25 s estimate while the
    /// route is Bluetooth — the system reports no usable latency for
    /// a Bluetooth route, so that term is an estimate, not a
    /// measurement. Positive = lyrics show sooner. Audio is never
    /// shifted — only the lyric cursor and wipe.
    /// Each latency is SUBTRACTED, not added: the listener hears the
    /// audio late by that much, so the lyrics must be held back by the
    /// same amount — adding it made the lyrics run ahead by twice the
    /// latency on AirPlay.
    /// The offset's cache: this is read on every display frame by
    /// the cursor and the wipe, and the route read behind it
    /// (`currentRoute.outputs`) allocates. The cheap inputs are
    /// compared per read; the route term is re-read at most once a
    /// second, and immediately when the route-change handler bumps
    /// `lyricRouteGeneration` (plus its 0.5 s AirPlay re-check), so
    /// a route switch still re-aligns on the spot while steady
    /// playback pays one comparison per frame.
    private var lyricOffsetCache: (
        auto: TimeInterval, manualMs: Int, airPlaySwitch: Bool,
        routeGeneration: Int, stamp: TimeInterval, value: TimeInterval
    )?
    var lyricRouteGeneration = 0

    var lyricTimeOffset: TimeInterval {
        let manualMs = SettingsManager.shared.lyricOffsetMs
        let airPlaySwitch = SettingsManager.shared.airPlayLyricLatency
        let now = CACurrentMediaTime()
        if let cache = lyricOffsetCache,
           cache.auto == autoLyricOffset,
           cache.manualMs == manualMs,
           cache.airPlaySwitch == airPlaySwitch,
           cache.routeGeneration == lyricRouteGeneration,
           now - cache.stamp < 1 {
            return cache.value
        }
        let manual = autoLyricOffset + TimeInterval(manualMs) / 1000
        let session = AVAudioSession.sharedInstance()
        let outputs = session.currentRoute.outputs
        // Bluetooth: the system reports no usable latency for a Bluetooth
        // route, so this is a fixed 0.25 s estimate, not a measurement.
        // It is not gated by the AirPlay switch below: that switch only
        // covers the AirPlay term.
        let bluetoothDelay = outputs.contains {
            $0.portType == .bluetoothA2DP || $0.portType == .bluetoothLE
        } ? 0.25 : 0
        let value: TimeInterval
        if !airPlaySwitch {
            value = manual - bluetoothDelay
        } else {
            let isAirPlay = outputs.contains { $0.portType == .airPlay }
            value = manual - bluetoothDelay - (isAirPlay ? session.outputLatency : 0)
        }
        lyricOffsetCache = (autoLyricOffset, manualMs, airPlaySwitch,
                            lyricRouteGeneration, now, value)
        return value
    }

    /// Playback time as the lyrics see it: live time plus the lyric offset.
    var lyricPlaybackTime: TimeInterval { livePlaybackTime + lyricTimeOffset }

    var timeObserver: Any?
    /// Per-frame lyric cursor (chen: 逐帧逐步同步): while playing,
    /// the shared lyric frame driver recomputes the active line
    /// from the live player time every frame, so the highlight
    /// lands on the exact frame the vocal crosses the line
    /// boundary — the same clock, and now the same single display
    /// link, the karaoke wipe rides. The cursor publishes only on
    /// a line change, so per-frame evaluation is cheap.
    func updateLyricFrameLink() {
        if isPlaying {
            LyricFrameDriver.shared.register(self) { [weak self] in
                guard let self, !self.isScrubbing else { return }
                self.updateLyricsCursor(at: self.livePlaybackTime)
            }
        } else {
            LyricFrameDriver.shared.unregister(self)
        }
    }
    var endObserver: NSObjectProtocol?
    var audioResourceLoader: CachingAudioResourceLoader?
    var pendingAudioResourceLoader: CachingAudioResourceLoader?
    var audioCacheLease: UUID?
    var statusObservation: NSKeyValueObservation?
    var itemStatusObservation: NSKeyValueObservation?
    var resolveGeneration = 0
    /// B11: the one waiter for an installed item's outcome, if any. The
    /// KVO callback on `item.status` (or the 12 s timeout) resumes it, so
    /// `waitForItemOutcome` no longer polls. At most one waiter exists:
    /// a superseding `startPlaying` resumes any pending one with
    /// `.superseded` before the new resolve begins.
    var pendingOutcomeContinuation: CheckedContinuation<ResolvedURLLoadResult, Never>?
    var pendingOutcomeGeneration: Int?
    /// B3: the next track's official URL, resolved while the current song
    /// is ending so the advance does not wait on the network. Keyed by
    /// track id and time-boxed (60 s); a stale entry is never installed.
    /// Only the official chain is pre-resolved — never the unlock chain,
    /// whose toasts and failure-memory writes belong to real playback.
    var preresolvedURL: PreresolvedURL?
    var preresolveTask: Task<Void, Never>?
    /// A seek made while no item is installed yet (resolving): the time
    /// observer would otherwise pull `progress` back to 0, and the load
    /// would start from the captured `resumeAt` (01-F09). The install
    /// consumes this once; a new `startPlaying` voids it.
    var pendingSeekPosition: TimeInterval?
    var consecutiveFailures = 0
    /// Stall watchdog (Phase 4 — the Phase 0 QQ gap: an installed item
    /// buffering forever had no switch trigger). The time observer
    /// feeds it the position every 0.2 s; when the position has not
    /// advanced for 10 s while a track is playing with an item
    /// installed, it fires openAnotherSource once for that track.
    /// Resolving (no item yet) has its own 12 s outcome timeout, and
    /// a paused or scrubbing track is not a stall.
    var stallLastPosition: TimeInterval = 0
    var stallSince: ContinuousClock.Instant?
    var stallTrackID: Int?
    var stallFallbackTrackID: Int?
    static let resolveLog = Logger(subsystem: "sb.moe.kumone", category: "playback")
    var attemptedUnblockSources: Set<AudioSourceID> = []
    var currentUnblockSourceID: AudioSourceID?
    /// The custom source the playing song was pinned to by a manual
    /// source choice (Phase 7, N15). A track change clears it; a retry
    /// re-asks the same pin. Nil = no pin (automatic).
    var pinnedSource: PinnedPlaybackSource?
    /// The official tier the listener last chose by hand for the
    /// playing song (Phase 7, N15): kept across a failed switch so a
    /// retry re-asks the same tier instead of losing the choice.
    /// A track change or a custom choice clears it.
    var manualOfficialQuality: AudioQuality?
    /// True while a manual source switch is resolving its new stream.
    /// The picker shows "正在切换音源…" while this is set.
    @Published var isSwitchingAudioQuality = false
    /// Failures the current track already hit, merged into the toast when
    /// the track finally cannot play: the official reason plus one line
    /// per source that was tried and failed.
    var playbackFailure: PlaybackFailure?
    /// The resolve generation whose third-party stream is being opened
    /// right now: while it is set, the engine's failure callback must not
    /// fire the ordinary failure path — the open loop owns the retry.
    var openingUnblockGeneration: Int?
    /// The resolve generation that already spent its one reload after a
    /// failed item, so a reload that fails too gives up instead of looping.
    var itemRetryGeneration: Int?
    /// Set when a failure skips to the next song, so that skip keeps counting
    /// toward the stop after five in a row instead of resetting it.
    var advancingAfterFailure = false
    /// Play reporting for the track now playing, one reporter per pipeline:
    /// NetEase clientlog, KuGou start/end + history, Qishui/Bodian history.
    /// The reporters guard provider and login themselves; `historySession`
    /// is the NetEase play in progress, if any.
    let historyReporter = PlaybackHistoryReporter()
    let kugouReporter = KugouPlaybackReporter()
    let cloudHistoryReporter = CloudHistoryReporter()
    /// Local 最近播放 (Phase 1): records a track into
    /// `LocalPlaybackHistory` once it has been audibly playing for
    /// 0.25 seconds, from the same sampling hook as the reporters
    /// above — no login, no network, trials excluded like the cloud
    /// reporter.
    let localHistoryRecorder = LocalHistoryRecorder()
    var historySession: PlaybackHistoryReporter.Session?

    // MARK: - Offline playback (downloads)

    /// The song that could not play because it is not on this device.
    @Published var offlineIssue: OfflinePlaybackIssue?
    /// Held while the player item reads a downloaded file, so the download
    /// cannot be deleted from under it.
    var offlinePlaybackLease: OfflinePlaybackLease?
    var offlineScan: Task<Void, Never>?
    var offlineScanID = UUID()
    var networkState = DownloadNetworkState.unknown
    var networkObservation: AnyCancellable?
    /// Set by an automatic advance and consumed by `startPlaying`: a song that
    /// turns out to be missing offline is skipped rather than reported.
    var pendingAutoAdvance = false
    var currentWasAdvanced = false

    // MARK: - Queue prefetch (song cache)

    /// Fills the cache with the next few songs while the network is free.
    let queuePrefetcher = QueuePrefetcher()
    var prefetchObservations: Set<AnyCancellable> = []
    var prefetchUpdateScheduled = false

    enum ResolvedURLLoadResult {
        case loaded
        case superseded
        /// The item was installed but its stream never opened.
        case failed
    }

    // MARK: - Stored state declared in the split-out sections
    //
    // These stored properties stay in this file with the rest of the
    // stored state (0.3.0 Phase 10 B-leg split); only the methods that
    // use them moved to the PlayerServiceIOS+<Area>.swift files.

    static let recentContextsLimit = 6

    /// 03-F19: while an account switch is clearing local state, sync
    /// publishing must see no session at all. `SyncService` reads this
    /// property through its `playbackContext` closure, so returning nil
    /// here is the explicit stop: no publish that reads the context from
    /// here on can pick up the old account's queue. Set first in
    /// `resetForMusicAccountChange`, cleared only after the cleared state
    /// is flushed to disk (see there). Never set on the normal cut-song /
    /// pause paths, so ordinary publishing is unaffected.
    var playbackSyncSuppressed = false

    /// R4 test seam: counts `persistState()` invocations so tests can
    /// assert a scrub seek persists nothing and an explicit seek persists
    /// once. Production never reads it. The 0.2 s observer can only add
    /// to it after a 20 s checkpoint gap, never between two synchronous
    /// reads on the main actor.
    var persistStateCallCount = 0

    static var stateFileURL: URL {
        HAoDirectories.applicationSupport().appendingPathComponent("player-state.json")
    }

    private init() {
        engine.actionAtItemEnd = .pause
        sleepTimer.onDeadlineReached = { [weak self] in
            self?.handleSleepDeadline()
        }
        // "Stop after this track" must drop an already-armed hand-over:
        // the transition discards the outgoing item, so its end event
        // never fires and the timer would only stop one song late.
        sleepTimer.onStateChange = { [weak self] state in
            guard let self else { return }
            // Re-setting (or cancelling) the timer while a fade is
            // running means the listener is awake and in charge:
            // the fade must not still pause playback seconds later
            // under the new setting. The deadline fire itself sets
            // `.inactive` before the handler starts its fade, so
            // this never cancels the fade it is about to start.
            cancelSleepFade()
            if state == .endOfCurrentTrack { cancelAutoMix() }
        }
        // The player volume row is the system volume (MPVolumeView,
        // 2026-12-06, chen: 播放页音量为什么不是真实的手机音量) — the
        // AVPlayer's own level stays at full so the system volume is
        // the single control. The old player-local `volume` property
        // and its persisted key are gone; the macOS service keeps its
        // own volume (PlayerService.swift).
        engine.volume = 1
        repeatMode = UserDefaults.standard.string(forKey: "player.repeat")
            .flatMap(RepeatMode.init) ?? .off

        #if os(iOS)
        // Category only: activating here would silence whatever another
        // app is playing the moment HAo Music opens, before the user
        // presses play. Activation happens at the first real playback
        // (activateAudioSession in the install/resume paths).
        do {
            try setSessionCategory(mixing: sessionMixesWithOthers)
        } catch {
            Self.resolveLog.error("Failed to set audio session category: \(String(describing: error), privacy: .public)")
        }

        // The mix switch takes effect immediately, without restarting playback.
        mixSettingObservation = SettingsManager.shared.$mixWithOtherApps
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.applyMixSetting() }
            }

        // Turning AutoMix off drops an armed or running hand-over at
        // once; without this the plan survived the switch and the
        // seam still blended into a song the listener had just
        // opted out of blending into. Turning it on lets the clock
        // tick plan the current pair.
        SettingsManager.shared.$automixEnabled
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] enabled in
                Task { @MainActor in
                    guard let self else { return }
                    if enabled { self.maybePlanAutoMix() } else { self.cancelAutoMix() }
                }
            }
            .store(in: &playerSettingObservations)

        // The lock-screen / island lyric switch takes effect the
        // moment it moves, playing or paused: off ends the island
        // and writes the song title back over the lyric title, on
        // re-pushes the current line. Waiting for the next line
        // change left a paused island up and a lyric as the title.
        SettingsManager.shared.$liveActivityLyrics
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in self?.syncLyricOutputs() }
            }
            .store(in: &playerSettingObservations)

        // A manual offset (or the AirPlay latency term) moving is a
        // deliberate re-alignment: recompute the cursor bypassing
        // the one-line hold, or a correction that steps back a line
        // is swallowed until playback crosses into it again.
        SettingsManager.shared.$lyricOffsetMs
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.updateLyricsCursor(at: self.livePlaybackTime, bypassingHold: true)
                }
            }
            .store(in: &playerSettingObservations)
        SettingsManager.shared.$airPlayLyricLatency
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.updateLyricsCursor(at: self.livePlaybackTime, bypassingHold: true)
                }
            }
            .store(in: &playerSettingObservations)

        // A script change re-pushes every lyric output in the new
        // script instead of waiting for the next line.
        SettingsManager.shared.$lyricScript
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in
                Task { @MainActor in
                    self?.syncLyricOutputs()
                    FloatingLyricsController.sharedIfCreated?
                        .refreshFrameForScriptChange()
                }
            }
            .store(in: &playerSettingObservations)

        // Resume after interruptions (phone calls, WeChat voice messages, …).
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                self?.handleAudioInterruption(note)
            }
        }
        // A notification sound ducks us without a full interruption:
        // when the system says secondary audio no longer needs
        // silencing, re-assert the session and level, or the duck
        // sticks and the music stays quiet.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.silenceSecondaryAudioHintNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying,
                      !AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
                else { return }
                self.restoreSessionAfterDucking()
            }
        }
        // The same hint through KVO: the notification alone did not
        // reliably lift the duck on device (the level stayed down
        // after a notification sound), so whichever signal reports
        // the hint clearing first starts the restore. The restore
        // coalesces its delayed retries, so both firing is harmless.
        let hintObserver = SecondaryAudioHintObserver()
        hintObserver.onChange = { [weak self] shouldSilence in
            guard !shouldSilence else { return }
            Task { @MainActor in
                guard let self, self.isPlaying, !self.isInterrupted else { return }
                self.restoreSessionAfterDucking()
            }
        }
        secondaryHintObserver = hintObserver
        AVAudioSession.sharedInstance().addObserver(
            hintObserver,
            forKeyPath: "secondaryAudioShouldBeSilencedHint",
            options: [.new], context: nil)
        // Pause when the output route disappears (headphones unplugged).
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Opt 3 (AirPlay 歌词延迟)：路由变化时立即按新 latency
                // 重算歌词游标（lyricTimeOffset 每次现算 outputLatency，
                // 但只靠 0.2s 定时器要等下一个 tick）；切到 AirPlay 后
                // 0.5s 再复核一次——outputLatency 在切换瞬间可能还未更新。
                // The offset itself just moved with the route, so
                // the correction bypasses the one-line hold — the
                // hold is for timer jitter, not for a deliberate
                // re-alignment that may step the cursor back a line.
                self.lyricRouteGeneration &+= 1
                self.updateLyricsCursor(at: self.livePlaybackTime, bypassingHold: true)
                if AVAudioSession.sharedInstance().currentRoute.outputs.contains(where: { $0.portType == .airPlay }) {
                    Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: 500_000_000)
                        guard let self else { return }
                        self.lyricRouteGeneration &+= 1
                        self.updateLyricsCursor(at: self.livePlaybackTime, bypassingHold: true)
                    }
                }
                // Any route change re-syncs the lyric outputs and the
                // lock-screen elapsed: the island, the notification
                // lyrics and the lock screen must follow the new output
                // (and its latency), not keep the previous route's state.
                self.syncLyricOutputs()
                NowPlayingManager.shared.updateElapsed(self.progress, rate: self.isPlaying ? 1 : 0)
                guard let reasonValue = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      let reason = AVAudioSession.RouteChangeReason(rawValue: reasonValue),
                      reason == .oldDeviceUnavailable, self.isPlaying else { return }
                self.pause()
            }
        }
        // The media server can die and restart under us (long background
        // sessions, repeated plug/unplug): the player then goes silently
        // dead while still claiming to play (05-F12). Rebuild the
        // session on either notice, and resume from the breakpoint once
        // the server is back.
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereLostNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.rebuildAudioSession()
            }
        }
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification,
            object: AVAudioSession.sharedInstance(), queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleMediaServicesReset()
            }
        }
        #endif

        installPlayerObservers()

        NowPlayingManager.shared.attach(to: self, avPlayer: engine)
        networkObservation = DownloadManager.shared.$network.removeDuplicates().sink { [weak self] network in
            self?.networkState = network
        }
        observePrefetchInputs()
        // The cache keeps its default limit until something writes to it, and
        // trims to that on every release; a cache-only session must not lose
        // songs on the way.
        if SettingsManager.shared.enableAudioCache {
            Task { try? await AudioCache.shared.enforce(maximumSizeMB: await SettingsManager.shared.effectiveAudioCacheSizeMB()) }
        }
        // Launch cache maintenance (build 34): drop abandoned temp files
        // and stale playlist snapshots, and apply the stored image-cache
        // limit. All three are idempotent directory scans.
        Task {
            HAoPaths.cleanTemporaryDirectory(olderThan: 7 * 24 * 3600)
            await PlaylistSnapshotStore.shared.prune(olderThan: 90 * 24 * 3600)
            await ImageCache.shared.setMaximumDiskBytes(Int64(SettingsManager.shared.imageCacheSizeMB) * 1_000_000)
        }
        restoreState()
    }

    /// (Re)install the observers that hang off the player: the 0.2 s clock
    /// and the buffering flag. Called once at startup and again whenever
    /// the spare deck is promoted to `engine`, because the observers
    /// belong to a player object, not to the service — a clock left on the
    /// old player would never fire once that player is paused, and a
    /// buffering flag left there would report the wrong deck.
    ///
    /// - Parameter previousEngine: the player the old clock was installed
    ///   on, if one exists. Nil at startup, where there is nothing to
    ///   remove.
    func installPlayerObservers(previousEngine: AVPlayer? = nil) {
        if let timeObserver, let previousEngine {
            previousEngine.removeTimeObserver(timeObserver)
        }
        // 50 ms tick: the lyric cursor moves on this clock, and a
        // 0.2 s tick left the highlight up to 200 ms behind the
        // vocal (chen: 歌词不同步). The heavier helpers below keep
        // their old 0.2 s cadence via the tick counter.
        var tickCount = 0
        timeObserver = engine.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.05, preferredTimescale: 600), queue: .main
        ) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, !self.isScrubbing else { return }
                let seconds = time.seconds
                guard seconds.isFinite else { return }
                tickCount += 1
                let heavyTick = tickCount % 4 == 0
                if heavyTick { self.samplePlaybackReporting() }

                // Lyrics need this cadence to stay in sync; the cursor itself
                // only publishes when the line actually changes.
                self.updateLyricsCursor(at: seconds)

                // The scrubber does not need every tick, but it must not
                // lag the lyric clock: the tick is 0.2 s and the lyrics
                // move on it, so publishing at 0.15 s keeps the bar at
                // most 0.15 s behind the words instead of 0.45 s.
                // With no item installed the clock reads 0: never let that
                // overwrite a position the listener just sought to while
                // the next song was still resolving (01-F09).
                if heavyTick, self.engine.currentItem != nil, abs(seconds - self.progress) > 0.15 {
                    self.progress = seconds
                    NowPlayingManager.shared.updateElapsed(seconds, rate: self.isPlaying ? 1 : 0)
                }
                // B3: the song is ending — resolve the next track's official
                // URL now, so the advance installs it instead of waiting on
                // the network. The helper no-ops outside the last 10 s.
                guard heavyTick else { return }
                // End-of-track sleep timer: ease the volume down
                // over the track's last seconds instead of cutting
                // at the seam (no-op unless that mode is armed).
                self.maybeStartSleepFadeAtTrackEnd(at: seconds)
                self.maybePreresolveNext()
                // Same-album gapless arms its hand-over here too. It
                // never arms while AutoMix is on (AutoMix owns the
                // seam), so the two planners cannot both claim the
                // spare deck for one pair.
                self.maybePlanAlbumGapless()
                // AutoMix: plan the pair, prepare the spare deck, and start
                // the transition at the seam. Each helper no-ops unless its
                // state and window say so.
                self.maybePlanAutoMix()
                self.maybePrepareAutoMix()
                if self.sleepFadeTask == nil { self.maybeStartAutoMix() }
                // AutoMix: glide the outgoing deck onto its matched rate
                // ahead of the seam.
                self.maybeRampOutgoingRate()
                // Stall watchdog (Phase 4): an installed item that stops
                // advancing gets one fallback attempt per track.
                self.checkPlaybackStall(at: seconds)
                if self.isPlaying, self.lastPlaybackCheckpoint.duration(to: .now) >= .seconds(20) {
                    self.persistState()
                }
                // Island self-check: the system can kill the Live
                // Activity mid-song, and nothing re-requests it until
                // the next lyric line / track / play-state change — so
                // a song with a long line (or no lyrics) leaves the
                // island dead for the rest of the song. While playing,
                // re-check every 30 s and force a re-request when it
                // is gone; when it is alive this does nothing.
                if SettingsManager.shared.liveActivityLyrics, self.isPlaying,
                   self.lastLiveActivityCheck.duration(to: .now) >= .seconds(30) {
                    self.lastLiveActivityCheck = ContinuousClock.now
                    if #available(iOS 16.2, *) {
                        if !LyricsLiveActivityController.shared.hasUsableActivity {
                            self.syncLiveActivity(force: true)
                        }
                    }
                }
            }
        }

        statusObservation?.invalidate()
        statusObservation = engine.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                let buffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                if self?.isBuffering != buffering { self?.isBuffering = buffering }
            }
        }
    }

    /// Set while the user drags the seek bar so the time observer doesn't fight the thumb.
    var isScrubbing = false

    var wasPlayingBeforeInterruption = false
    var interruptionBeganAt: Date?
    /// Delayed duck-restore retries (see restoreSessionAfterDucking):
    /// the pending task and a generation counter so a newer restore
    /// supersedes retries an older one scheduled.
    var duckRestoreTask: Task<Void, Never>?
    var duckRestoreGeneration = 0
    /// KVO bridge for the secondary-audio hint; held for the life of
    /// the service, which is the life of the app.
    var secondaryHintObserver: SecondaryAudioHintObserver?
    /// True from an interruption's `.began` to its `.ended`: while set,
    /// an explicit pause is the listener's decision not to resume, so
    /// it clears `wasPlayingBeforeInterruption` instead of being
    /// overwritten by the automatic resume.
    var isInterrupted = false
}
#endif
