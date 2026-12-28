import Foundation
import AVFoundation
import MediaPlayer
import UIKit

/// Playback clock, split out of Player: position/duration/lyric
/// index change several times a second, and every view observing
/// Player used to re-render on each tick (the whole TabView and
/// every song row). Only the scrubber and lyrics
/// observe the clock now.
@MainActor
final class PlaybackClock: ObservableObject {
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var activeLyricIndex: Int?
    var stamp = Date()
}

/// Whether an asynchronous start may still apply its result.
/// Generation alone decides: the same song started again is a
/// newer start, and the older one's lyrics, seek, or install
/// must not land on top of it just because the song id matches.
enum StartGate {
    static func isCurrent(generation: Int,
                          currentGeneration: Int,
                          songID: String,
                          currentSongID: String?) -> Bool {
        generation == currentGeneration && currentSongID == songID
    }
}

/// Keeps the selected track inside the active queue context. Views can pass a
/// filtered or stale result list; playback must still have a valid current
/// index so next/previous, queue display and playback restoration agree.
enum PlaybackQueue {
    static func includingCurrent(_ song: Song, in songs: [Song]) -> [Song] {
        songs.contains(where: { $0.id == song.id }) ? songs : [song] + songs
    }
}

/// One-shot completion box for a seek continuation. The seek
/// callback, a timeout, and task cancellation race to resume;
/// exactly the first one wins and the rest are ignored, so the
/// continuation always resumes and never resumes twice. A
/// resume that lands before the continuation is installed is
/// remembered and delivered on install.
final class SeekContinuationBox: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var finished = false
    private var result = false

    var isFinished: Bool {
        lock.lock()
        defer { lock.unlock() }
        return finished
    }

    func install(_ continuation: CheckedContinuation<Bool, Never>) {
        lock.lock()
        if finished {
            let value = result
            lock.unlock()
            continuation.resume(returning: value)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func resume(returning value: Bool) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        result = value
        let waiting = continuation
        continuation = nil
        lock.unlock()
        waiting?.resume(returning: value)
    }
}

/// A real timeout race for EQ track discovery. Unlike a task
/// group, this gate resumes the caller immediately on timeout
/// and cancels the unstructured attach task without waiting for
/// AVAsset.loadTracks to finish.
final class EQAttachRace: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var attachTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var finished = false
    private var timeoutWon = false
    private var attachedResult = false

    var didTimeout: Bool {
        lock.lock()
        defer { lock.unlock() }
        return timeoutWon
    }

    func install(_ continuation: CheckedContinuation<Bool, Never>) {
        lock.lock()
        if finished {
            let result = attachedResult
            lock.unlock()
            continuation.resume(returning: result)
            return
        }
        self.continuation = continuation
        lock.unlock()
    }

    func setAttachTask(_ task: Task<Void, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            task.cancel()
        } else {
            attachTask = task
            lock.unlock()
        }
    }

    func setTimeoutTask(_ task: Task<Void, Never>) {
        lock.lock()
        if finished {
            lock.unlock()
            task.cancel()
        } else {
            timeoutTask = task
            lock.unlock()
        }
    }

    func finish(attached: Bool, timedOut: Bool) {
        lock.lock()
        guard !finished else {
            lock.unlock()
            return
        }
        finished = true
        timeoutWon = timedOut
        attachedResult = attached
        let waiting = continuation
        continuation = nil
        let cancel = timedOut ? attachTask : timeoutTask
        attachTask = nil
        timeoutTask = nil
        lock.unlock()
        cancel?.cancel()
        waiting?.resume(returning: attached)
    }
}

@MainActor
final class Player: ObservableObject {
    let clock = PlaybackClock()
    var position: Double {
        get { clock.position }
        set { clock.position = newValue; clock.stamp = Date() }
    }
    var duration: Double {
        get { clock.duration }
        set { if clock.duration != newValue { clock.duration = newValue } }
    }
    var activeLyricIndex: Int? {
        get { clock.activeLyricIndex }
        set { if clock.activeLyricIndex != newValue { clock.activeLyricIndex = newValue } }
    }
    static let shared = Player()
    @Published var current: Song? {
        didSet {
            guard let old = oldValue?.id, let new = current?.id, old != new else { return }
            if shuffleHistory.last == new {
                shuffleHistory.removeLast()
            } else {
                shuffleHistory.append(old)
                if shuffleHistory.count > 200 { shuffleHistory.removeFirst() }
            }
        }
    }
    @Published var queue: [Song] = []
    /// Unified playback context (4.0): where the current queue
    /// came from. Every queue mutation refreshes it and the
    /// queueChanged event carries the same value.
    @Published private(set) var playbackContext =
        SodaPlaybackContext(source: "player")
    func contextSnapshot(source: String) -> SodaPlaybackContext {
        return SodaPlaybackContext(
            source: source, queueCount: queue.count,
            index: current.flatMap { song in
                queue.firstIndex { $0.id == song.id }
            } ?? -1,
            shuffle: shuffle, repeatOne: repeatOne)
    }
    @Published var isPlaying = false
    @Published var isLoading = false
    @Published var lyrics = SodaLyrics()
    @Published var lyricsLoading = false
    /// Manual lyric shift in seconds, stepped by 0.5 from
    /// Settings. Positive shows lines sooner. Applied in
    /// currentLyricTime / refreshActiveLyric, so highlight,
    /// scrolling, the word wipe and the lock-screen line all
    /// move together.
    @Published var lyricOffset: Double =
        UserDefaults.standard.double(forKey: "soda.lyricOffset")
    @Published var error: String? {
        didSet {
            if let error {
                SodaDiagnostics.shared.record(category: "播放", message: error)
            }
        }
    }
    @Published var shuffle = UserDefaults.standard.bool(forKey: "soda.shuffle") {
        didSet {
            UserDefaults.standard.set(shuffle, forKey: "soda.shuffle")
            if shuffle { repeatOne = false }
            if shuffle != oldValue { clearPreparedNext() }
        }
    }
    @Published var eqPreset: EQPreset = EQPreset(rawValue: UserDefaults.standard.string(forKey: "eqPreset") ?? "") ?? .off {
        didSet {
            UserDefaults.standard.set(eqPreset.rawValue, forKey: "eqPreset")
            if eqCustomName != nil {
                eqCustomName = nil
                UserDefaults.standard.removeObject(forKey: "eqCustomName")
            }
            eqState.set(eqPreset)
            // The tap is attached to every item from the start
            // (unity gains while off), so a preset switch only
            // moves the gain targets inside the running taps and
            // glides there. Rebuilding the item here re-resolved
            // the song and gapped the sound on every switch; the
            // prepared next deck carries its own tap on the same
            // state and picks the new preset up the same way.
        }
    }
    private let eqState = EQState()
    /// Name of the custom EQ curve in use, nil when a built-in
    /// preset drives the tap. Audio Lab writes through here so
    /// the running taps glide to the custom gains.
    @Published var eqCustomName: String? =
        UserDefaults.standard.string(forKey: "eqCustomName")
    @Published var eqCustomGains: [Double] =
        (UserDefaults.standard.array(forKey: "eqCustomGains") as? [Double])
        ?? [0, 0, 0, 0, 0]

    func applyCustomEQ(gains: [Double], name: String) {
        let clean = SodaEQPresetFile.sanitized(gains)
        eqCustomGains = clean
        eqCustomName = name
        UserDefaults.standard.set(clean, forKey: "eqCustomGains")
        UserDefaults.standard.set(name, forKey: "eqCustomName")
        let peak = clean.max() ?? 0
        eqState.set(gains: clean,
                    makeup: peak > 0 ? pow(10.0, -peak / 20.0) : 1.0)
    }

    func clearCustomEQ() {
        eqCustomName = nil
        UserDefaults.standard.removeObject(forKey: "eqCustomName")
        eqState.set(eqPreset)
    }
    @Published var repeatOne = UserDefaults.standard.bool(forKey: "soda.repeatOne") {
        didSet {
            UserDefaults.standard.set(repeatOne, forKey: "soda.repeatOne")
            if repeatOne { shuffle = false }
            if repeatOne != oldValue { clearPreparedNext() }
        }
    }
    /// Remote-command playback rate; 1 is normal speed.
    @Published var playbackRate: Double = { let r = UserDefaults.standard.double(forKey: "soda.playbackRate"); return r > 0 ? r : 1 }()
    private var seekTask: Task<Void, Never>?
    @Published var autoMix = UserDefaults.standard.bool(forKey: "autoMix") {
        didSet {
            UserDefaults.standard.set(autoMix, forKey: "autoMix")
            if !autoMix {
                cancelMix()
                // A staging download only serves the mix; a deck
                // already staged stays for the plain advance.
                if preparedNextPlayer == nil {
                    prepareTask?.cancel(); prepareTask = nil
                    prepareTaskID = nil
                    // The planned next survives: only the
                    // staging work is dropped.
                    if !mixing { preparedNextID = nil }
                }
            } else if preparedNextPlayer != nil, preparedFileURL == nil, !mixing {
                // Armed as a bare stream before AutoMix came on:
                // re-arm so the next song gets staged to a file.
                clearPreparedNext(preservingPlanned: true)
            }
        }
    }
    @Published var dynamicCover = UserDefaults.standard.object(forKey: "dynamicCover") as? Bool ?? true {
        didSet { UserDefaults.standard.set(dynamicCover, forKey: "dynamicCover"); updateNowPlaying() }
    }
    /// Lock-screen / Control Center lyrics (default on): the
    /// system card title carries the line being sung. Off writes
    /// the song title back over the lyric title.
    @Published var lockLyrics = UserDefaults.standard.object(forKey: "lockLyrics") as? Bool
        ?? UserDefaults.standard.object(forKey: "islandLyrics") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(lockLyrics, forKey: "lockLyrics")
            publishedLyric = nil
            updateNowPlaying()
        }
    }
    @Published var volume: Float = 1 { didSet { applyVolume() } }
    /// Loudness leveling across platforms: each source masters at
    /// a slightly different level, so a fixed per-platform gain
    /// keeps switches from jumping. Applied on top of the user
    /// volume, never touches the EQ tap.
    @Published var loudnessNormalize = UserDefaults.standard.object(forKey: "loudnessNormalize") as? Bool ?? true {
        didSet { UserDefaults.standard.set(loudnessNormalize, forKey: "loudnessNormalize"); applyVolume() }
    }
    var effectiveVolume: Float {
        guard loudnessNormalize, let current else { return volume }
        return min(volume * SmartAudioEngine.loudnessGain(
            platform: current.platform), 1)
    }
    /// Smart Audio Engine 2.0: adaptive quality fallback,
    /// buffer depth, stall recovery and line-health learning.
    /// On by default; off restores the plain fixed-tier path.
    @Published var smartAudio = UserDefaults.standard.object(
        forKey: "smartAudioEngine") as? Bool ?? true {
        didSet { UserDefaults.standard.set(smartAudio, forKey: "smartAudioEngine") }
    }
    /// Tier the current item actually resolved at. The picked
    /// tier stays the ceiling in `quality`; a fallback start
    /// records its lower tier here so cache names stay honest.
    @Published private(set) var activeQuality: Quality = .master
    /// Tier of the stream that actually arrived for the
    /// current start, nil while it is still resolving (or
    /// after a failure). The badge reads this, so a resolving
    /// song never wears the requested tier as if it had
    /// already been delivered at that tier.
    @Published private(set) var resolvedQuality: Quality?
    /// Measured bitrate of the arrived stream when the route
    /// reported one; nil means unknown and no number is shown.
    @Published private(set) var actualKbps: Int?
    /// Badge text: the tier that actually arrived, never the
    /// picked ceiling. A local file has no stream tier, so it
    /// says so instead of borrowing the picked label.
    var actualQualityLabel: String {
        if current?.isAppleMusic == true { return "Apple Music" }
        if current?.hasLocalFile == true { return "本地文件" }
        if let resolvedQuality { return resolvedQuality.name }
        return isLoading || starting ? "解析中" : "音质未知"
    }
    /// Badge detail with a bitrate only when one was measured.
    var actualQualityDetailLabel: String {
        guard let actualKbps, actualKbps > 0,
              current?.hasLocalFile != true, resolvedQuality != nil
        else { return actualQualityLabel }
        return "\(actualQualityLabel) · \(actualKbps) kbps"
    }

    /// Identity a stream/cache entry for this song must carry:
    /// exact catalog entry, current matching rules, current
    /// line configuration, and the tier that actually arrives.
    static func cacheIdentity(for song: Song, actualTier: Quality,
                              kbps: Int? = nil) -> StreamCache.Identity {
        StreamCache.Identity(
            fingerprint: StreamCache.fingerprint(
                platform: song.platform.rawValue, handle: song.handle,
                mediaMid: song.mediaMid, numericID: song.numericID,
                contentID: song.contentID, name: song.name,
                artist: song.artist, album: song.album,
                durationMS: song.durationMS),
            matchVersion: StreamCache.matchRuleVersion,
            configVersion: NativeSourceConfig.current.version,
            actualTier: actualTier.rawValue,
            kbps: (kbps ?? 0) > 0 ? kbps : nil)
    }

    /// Strict identity key for play statistics: same exact
    /// entry fingerprint the cache uses, so two entries that
    /// merely share an id shape never merge into one record.
    static func statsIdentityKey(for song: Song) -> String {
        cacheIdentity(for: song, actualTier: .standard).fingerprint
    }

    /// Offline means the listener's offline switch or no
    /// network path at all. Either way resolving is refused;
    /// local files, downloads and verified complete cache
    /// entries keep playing.
    var offlineModeOn: Bool {
        UserDefaults.standard.bool(forKey: "offlineMode")
    }
    var networkOffline: Bool { NetworkMonitor.shared.isOffline }
    var resolveBlockedOffline: Bool { offlineModeOn || networkOffline }

    /// Live playhead for a source switch: the player's own
    /// clock while it is bound to the current song, otherwise
    /// a seek the listener already asked for during resolving,
    /// otherwise the published position. A switch must resume
    /// where listening actually is, not where a stale publish
    /// left it.
    func currentPlaybackPosition() -> Double {
        if let pendingSeek, pendingSeek.generation == startGeneration {
            return pendingSeek.seconds
        }
        if current?.isAppleMusic == true, !starting {
            return appleMusicComputedPosition()
        }
        if !starting, let live = av?.currentTime().seconds,
           live.isFinite, live >= 0 {
            return live
        }
        return position
    }
    func applyVolume() { av?.volume = effectiveVolume }
    // Sleep timer: either a deadline or stop after this song.
    @Published var sleepEndsAt: Date?
    @Published var sleepAfterCurrent = false
    private var sleepTask: Task<Void, Never>?
    var sleepLabel: String? {
        if sleepAfterCurrent { return "播完这首停" }
        if let sleepEndsAt {
            let mins = max(Int(ceil(sleepEndsAt.timeIntervalSinceNow / 60)), 0)
            return "约 \(mins) 分钟后停"
        }
        return nil
    }
    /// Remaining sleep time as mm:ss (minutes may pass 59 on
    /// the 90-minute setting), for the live menu readout.
    func sleepRemainingText(at date: Date = Date()) -> String? {
        guard let sleepEndsAt else { return nil }
        let remaining = max(Int(ceil(sleepEndsAt.timeIntervalSince(date))), 0)
        return String(format: "%d:%02d", remaining / 60, remaining % 60)
    }
    func setSleep(minutes: Int?) {
        sleepAfterCurrent = false
        guard let minutes else {
            sleepTask?.cancel(); sleepTask = nil
            sleepEndsAt = nil
            return
        }
        scheduleSleep(deadline: Date().addingTimeInterval(Double(minutes) * 60))
    }
    /// Push a running sleep deadline out without losing the
    /// seconds already counted down.
    func extendSleep(minutes: Int = 10) {
        guard let sleepEndsAt else { return }
        scheduleSleep(deadline: sleepEndsAt.addingTimeInterval(Double(minutes) * 60))
    }
    private func scheduleSleep(deadline: Date) {
        sleepTask?.cancel(); sleepTask = nil
        sleepEndsAt = deadline
        let interval = max(deadline.timeIntervalSinceNow, 0)
        sleepTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(interval * 1_000_000_000))
            guard !Task.isCancelled, let self, self.sleepEndsAt == deadline else { return }
            await self.fadeOutAndPause()
            self.sleepEndsAt = nil
        }
    }
    /// Playback speed from the player menu; the same rate the
    /// remote command sets, applied live only while playing
    /// (setting AVPlayer.rate while paused would start it).
    func setPlaybackRate(_ rate: Double) {
        playbackRate = rate
        UserDefaults.standard.set(rate, forKey: "soda.playbackRate")
        if isPlaying { playAtRate() }
        publishProgress()
    }
    func setSleepAfterCurrent() {
        sleepTask?.cancel(); sleepTask = nil; sleepEndsAt = nil
        sleepAfterCurrent = true
    }
    func clearSleep() {
        sleepTask?.cancel(); sleepTask = nil; sleepEndsAt = nil; sleepAfterCurrent = false
    }
    private func fadeOutAndPause() async {
        if current?.isAppleMusic == true {
            guard isPlaying else { return }
            SodaAppleMusic.pausePlayback()
            isPlaying = false; wantsPlay = false; isLoading = false
            updateNowPlaying(); savePlaybackPosition(force: true)
            return
        }
        guard let av, isPlaying else { return }
        let songID = current?.id
        let from = av.volume
        let steps = 50
        for step in 1...steps {
            // A song change mid-fade must not inherit the fade:
            // the new song keeps its volume and keeps playing.
            guard current?.id == songID, wantsPlay else { applyVolume(); return }
            av.volume = from * Float(1 - Double(step) / Double(steps))
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        guard current?.id == songID else { applyVolume(); return }
        cancelMix(advanceIfEnded: false); av.pause(); isPlaying = false; wantsPlay = false; isLoading = false
        applyVolume(); updateNowPlaying(); savePlaybackPosition(force: true)
    }
    @Published var quality: Quality = Quality(rawValue: UserDefaults.standard.string(forKey: "quality") ?? "") ?? .master {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "quality") }
    }
    /// Download tier, chosen separately from the playback tier.
    /// First run follows the playback tier so nothing changes
    /// until the listener picks a different download tier.
    @Published var downloadQuality: Quality = Quality(
        rawValue: UserDefaults.standard.string(forKey: "downloadQuality")
            ?? UserDefaults.standard.string(forKey: "quality") ?? "") ?? .master {
        didSet { UserDefaults.standard.set(downloadQuality.rawValue, forKey: "downloadQuality") }
    }
    /// Coda-style in-player quality switch: re-resolve the current
    /// song at the new tier and resume at the same position.
    func setQuality(_ new: Quality) {
        // Tapping the already-picked tier after a downgrade
        // retries for that tier instead of doing nothing.
        if new == quality, activeQuality == new { return }
        quality = new
        // Apple Music playback is the system player's: no
        // tier to switch, the pick applies to line songs.
        if current?.isAppleMusic == true { return }
        // The prepared deck is at the old tier and goes;
        // the planned next song itself does not change.
        clearPreparedNext(preservingPlanned: true)
        guard let song = current, song.localFile == nil else { return }
        let resume = currentPlaybackPosition()
        // Intent, not instantaneous rate: a buffering song the
        // listener never paused must keep playing at the new
        // tier, and a pause during resolving must win (the
        // install re-reads wantsPlay).
        let wasPlaying = wantsPlay
        // The old item keeps sounding while the new tier
        // resolves; pausing first left a silent gap (and a
        // background kill) on every quality switch.
        launchStart(song, resumeAt: resume, autoplay: wasPlaying, countPlay: false)
    }
    var onPlay: ((Song) -> Void)?

    private var av: AVPlayer?
    private var fadePlayer: AVPlayer?
    private var mixing = false
    private var mixTask: Task<Void, Never>?
    /// The outgoing song reached its end while a mix was in
    /// flight. The end observer must not drop that signal: if
    /// the mix then aborts, nobody else would ever advance.
    private var mixOldEnded = false
    /// One mix attempt per song; a failed attempt falls back to
    /// the plain end-of-song advance instead of retrying on
    /// every time-observer tick.
    private var mixAttemptedFromID: String?
    private var mixGeneration = 0
    /// Incoming song/quality/file of a mix in flight, so a
    /// cancelled mix can hand its deck back to the prepared
    /// slot instead of throwing the staged song away.
    private var mixNextSong: Song?
    private var mixNextQuality: Quality?
    private var mixStagedFileURL: URL?
    /// Incoming deck prepared well ahead of the tail:
    /// resolve and stage the next song
    /// while this one still has time left, so the handover
    /// never waits on the network. A mix only starts from a
    /// prepared, playable deck; otherwise the plain
    /// end-of-song advance owns the switch.
    private var preparedNextID: String?
    private var preparedQuality: Quality?
    private var preparedNextItem: AVPlayerItem?
    private var preparedNextPlayer: AVPlayer?
    private var prepareTask: Task<Void, Never>?
    /// Identity of the running prepare task: its defer may
    /// only clear the slot it still owns. Clearing
    /// unconditionally let a cancelled old task wipe the
    /// handle of its replacement, after which the
    /// replacement could neither be cancelled nor seen
    /// as running (duplicate prepares, stale installs).
    private var prepareTaskID: UUID?
    private var prepareFailedID: String?
    private var prepareFailedAt = Date.distantPast
    private var plannedNextID: String?
    private var shuffleHistory: [String] = []
    /// Local file the prepared deck plays from, and the staged
    /// file the current deck is playing from. A paused network
    /// stream does not truly pre-buffer on iOS (readyToPlay is
    /// only metadata), so the seam waited on the network and
    /// paused; the next song is staged to a local file first.
    private var preparedFileURL: URL?
    private var activeStagedFileURL: URL?
    /// Stream-cache loaders behind the playing, prepared and
    /// fading decks. The asset keeps only a weak reference to
    /// its loader, so each deck's loader lives here for as long
    /// as that deck can be asked for bytes.
    private var currentLoader: StreamCacheLoader?
    private var preparedLoader: StreamCacheLoader?
    private var fadeLoader: StreamCacheLoader?
    private var observer: Any?
    private weak var observerPlayer: AVPlayer?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private var stallObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    /// Play intent, separate from the player's instantaneous rate:
    /// a buffering stall drops rate to 0 but the listener never
    /// paused, so recovery and the UI must key off intent.
    private var wantsPlay = false
    private var wasPlayingBeforeInterruption = false
    private var interruptionBeganAt: Date?
    /// Bumped on every start so a slow resolve from an earlier tap
    /// (or a recovery) cannot install its item over a newer one.
    private var startGeneration = 0
    // Stall watchdog state.
    private var lastAdvancePosition: Double = -1
    private var lastAdvanceAt = Date()
    private var lastNudgeAt = Date.distantPast
    private var lastStallTickAt = Date()
    /// Independent stall watchdog. The periodic time observer
    /// only fires while playback time advances, so a watchdog
    /// driven from it goes silent exactly when a song stalls:
    /// no nudge, no re-resolve, and in the background the silent
    /// process is suspended and never comes back.
    private var stallWatchdogTimer: Timer?
    /// Background assertion held across a silent stall or a
    /// buffering start, released once position advances again.
    private var stallAssertion: UIBackgroundTaskIdentifier = .invalid
    private var stallAssertionAt = Date.distantPast
    private var consecutiveStartFailures = 0
    private var timeControlObservation: NSKeyValueObservation?
    private var recoveryAttempts = 0
    private var recovering = false
    /// A failure that lands while a recovery is already running
    /// (the new item dies during its lyric load) used to be
    /// dropped by the recovering guard, leaving the song dead
    /// with no event left to revive it. Queue it instead.
    /// Failure queued while a recovery runs, with the song it
    /// belongs to. The old cross-only flag was dropped when
    /// the listener had meanwhile switched songs, leaving the
    /// new song dead with nobody left to revive it.
    private var pendingRecovery: (songID: String, cross: Bool)?
    /// Ownership token for the running recovery. A start that
    /// is not the recovery's own (the listener switched songs,
    /// replayed, changed tier) supersedes it: the token moves
    /// and the old recovery task can no longer clear state,
    /// reset baselines, or revive a song over the new one.
    private var recoveryGeneration = 0
    /// Recovery deferred because the network is gone: attempts
    /// are not burned offline, and the watchdog revives the
    /// song when a path returns instead of skipping through
    /// the queue into silence.
    private var offlineRecovery: (songID: String, cross: Bool)?
    /// Where the last recovery resumed. Attempts are forgiven
    /// once playback has moved well past that point, so a few
    /// network hiccups early in a song cannot spend the whole
    /// budget and leave a later drop with no recovery left.
    private var recoveryResumePosition: Double = -1
    /// First sighting of a stream far shorter than the catalog
    /// length (a preview or truncated address). Confirmed over
    /// a few seconds before acting, so a duration estimate
    /// that is still settling cannot trigger a needless switch.
    private var shortStreamSeen: (songID: String, at: Date)?
    private var shortStreamRecoverySongID: String?
    /// True only while start() resolves/installs; the time observer
    /// must not publish the old item over the new song then. Stall
    /// buffering uses isLoading for the spinner instead, so the
    /// watchdog keeps ticking through a stall.
    private var starting = false
    /// A launchStart task exists but start() has not run
    /// yet (it may be clearing failure memory first).
    /// Prepare/prefetch/mix and resume paths treat this
    /// like `starting`: the deck on hand is still the old
    /// song and must not be revived or prepared around.
    private var launchPending = false
    /// Seek asked for while the current start is still
    /// resolving. The start installs at this position instead
    /// of its own resume point overwriting the listener's seek.
    private var pendingSeek: (generation: Int, seconds: Double)?
    /// The listener-facing start task, so a newer tap cancels
    /// the superseded resolve instead of letting it run to
    /// completion behind the generation guard.
    private var startTask: Task<Void, Never>?
    /// Polls the system player while an Apple Music song
    /// is current: progress, lyric highlight and the
    /// end-of-song queue advance all ride on it.
    private var appleMusicPollTask: Task<Void, Never>?
    /// Song id the system player's queue currently holds.
    /// A paused start cues nothing, so resume must start
    /// the entry instead of resuming an empty queue.
    private var appleMusicCuedID: String?
    /// Local monotonic clock for Apple Music: on device the
    /// system player's readback time can freeze at 0 while
    /// the song plays, leaving scrubber/lyrics at 0:00.
    /// Anchor = known position at a wall-clock instant;
    /// poll advances from it and re-anchors whenever the
    /// readback proves trustworthy again.
    private var appleMusicAnchorPosition: Double?
    private var appleMusicAnchorAt = Date()
    private var appleMusicAnchorPlaying = false
    private var appleMusicSawPlaying = false
    private var appleMusicTrustSnapshotAfter = Date.distantPast

    private func anchorAppleMusic(at seconds: Double,
                                  playing: Bool,
                                  trustDelay: Double = 0) {
        appleMusicAnchorPosition = max(seconds, 0)
        appleMusicAnchorAt = Date()
        appleMusicAnchorPlaying = playing
        if trustDelay > 0 {
            appleMusicTrustSnapshotAfter =
                Date().addingTimeInterval(trustDelay)
        }
    }

    /// Computed Apple Music playhead: anchor + elapsed
    /// while actually playing, capped at duration.
    private func appleMusicComputedPosition() -> Double {
        guard let anchor = appleMusicAnchorPosition else {
            return position
        }
        var value = anchor
        if appleMusicAnchorPlaying, appleMusicSawPlaying,
           wantsPlay {
            value += max(Date().timeIntervalSince(
                appleMusicAnchorAt), 0)
        }
        if duration > 0 { value = min(value, duration) }
        return max(value, 0)
    }
    /// Wall-clock time of the latest user-initiated play request.
    /// The player-status observer closes this when audio starts.
    private var pendingAudibleStartAt: Date?
    private let resolver = NativeSourceProvider()
    private var artworkCache: [String: MPMediaItemArtwork] = [:]
    /// Now Playing session bound to the playing AVPlayer: the
    /// system surfaces (lock screen, Dynamic Island, animated
    /// artwork) associate with the app through it. Metadata and
    /// remote commands publish on the session's own centers;
    /// before a player exists (or if activation keeps failing on
    /// a re-signed install) the shared centers take over.
    private var nowPlayingSession: MPNowPlayingSession?
    private weak var boundAVPlayer: AVPlayer?
    private var sessionActivationInFlight = false
    private var lastSessionActivationAttempt = Date.distantPast
    private var infoCenter: MPNowPlayingInfoCenter {
        nowPlayingSession?.nowPlayingInfoCenter ?? .default()
    }
    private var commandCenter: MPRemoteCommandCenter {
        nowPlayingSession?.remoteCommandCenter ?? .shared()
    }
    private func attachSession(to player: AVPlayer) {
        if nowPlayingSession != nil, boundAVPlayer === player { return }
        removeRemoteTargets(from: commandCenter)
        let session = MPNowPlayingSession(players: [player])
        // We publish the full dictionary ourselves (elapsed,
        // artwork, animated artwork); the automatic publisher
        // would omit those.
        session.automaticallyPublishesNowPlayingInfo = false
        nowPlayingSession = session
        boundAVPlayer = player
        setupRemote()
        session.becomeActiveIfPossible { [weak self] success in
            Task { @MainActor in
                guard let self, !success, self.isPlaying else { return }
                self.reclaimSessionIfNeeded(whilePlaying: true)
            }
        }
        updateNowPlaying()
    }
    private func reclaimSessionIfNeeded(whilePlaying playing: Bool) {
        guard let session = nowPlayingSession, !session.isActive,
              !sessionActivationInFlight,
              Date().timeIntervalSince(lastSessionActivationAttempt) >= 2
        else { return }
        sessionActivationInFlight = true
        lastSessionActivationAttempt = Date()
        session.becomeActiveIfPossible { [weak self] success in
            Task { @MainActor in
                guard let self else { return }
                self.sessionActivationInFlight = false
                if !success, playing { self.fallBackToSharedCenters() }
            }
        }
    }
    private func fallBackToSharedCenters() {
        guard nowPlayingSession != nil else { return }
        removeRemoteTargets(from: commandCenter)
        nowPlayingSession = nil
        boundAVPlayer = nil
        setupRemote()
        updateNowPlaying()
    }
    private func removeRemoteTargets(from center: MPRemoteCommandCenter) {
        for command in [
            center.playCommand, center.pauseCommand,
            center.togglePlayPauseCommand, center.stopCommand,
            center.nextTrackCommand, center.previousTrackCommand,
            center.seekForwardCommand, center.seekBackwardCommand,
            center.changePlaybackPositionCommand,
            center.changePlaybackRateCommand,
            center.changeShuffleModeCommand,
            center.changeRepeatModeCommand, center.likeCommand,
        ] as [MPRemoteCommand] {
            command.removeTarget(nil)
        }
    }
    /// Animated-artwork entries per song, kept so every now-playing
    /// write carries the dynamic cover synchronously. Writing a
    /// fresh info dictionary without the animated keys first (then
    /// merging them back async) makes the system drop the dynamic
    /// cover and not pick it up again.
    private var animatedCache: [String: [String: Any]] = [:]
    /// Cover size the cached local entries were built from: a
    /// small peek must not pin a soft preview/video once the
    /// large cover lands.
    private var animatedCoverSide: [String: CGFloat] = [:]
    /// Real motion-cover entries per song, kept apart so a local
    /// rebuild never drops the matched video.
    private var motionCache: [String: [String: Any]] = [:]
    private var motionTask: Task<Void, Never>?
    /// Speculative dynamic-cover render, delayed so skipping
    /// through songs does not render loop videos for tracks
    /// that are already gone.
    private var dynamicPrepareTask: Task<Void, Never>?
    private var dynamicPrepareSongID: String?
    private var dynamicPreparedID: String?
    private var motionLookupSongID: String?
    private func animatedID(for song: Song) -> String {
        let safeID = song.id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        // The cover itself is part of the identity: a song whose
        // cover was filled in later must not keep the old video.
        var hash: UInt64 = 5381
        for byte in (song.cover ?? "").utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return String(safeID) + "-" + String(hash, radix: 16)
    }
    private func animatedEntries(for song: Song, cover: UIImage) -> [String: Any] {
        let side = max(cover.size.width, cover.size.height)
        if let cached = animatedCache[song.id],
           (animatedCoverSide[song.id] ?? 0) >= side * 0.9 {
            // Entries built while backgrounded never scheduled
            // their render; a foreground cache hit still can.
            scheduleDynamicPrepare(for: song, cover: cover)
            return cached
        }
        guard dynamicCover, #available(iOS 26.0, *), DynamicCover.isSupported else { return [:] }
        let id = animatedID(for: song)
        let entries = DynamicCover.shared.entries(id: id, cover: cover)
        if animatedCache.count > 8 { animatedCache.removeAll(); animatedCoverSide.removeAll() }
        animatedCache[song.id] = entries
        animatedCoverSide[song.id] = side
        scheduleDynamicPrepare(for: song, cover: cover)
        return entries
    }

    /// Render both loop videos in the background so the
    /// system's video request hits a finished file instead of
    /// waiting on (or timing out) a first-time render — but
    /// only after the song has stayed current for a couple of
    /// seconds. Rapid skipping used to queue a 180-frame
    /// render per skipped track.
    private func scheduleDynamicPrepare(for song: Song, cover: UIImage) {
        let id = animatedID(for: song)
        guard dynamicCover,
              UIApplication.shared.applicationState == .active,
              dynamicPrepareSongID != song.id,
              dynamicPreparedID != id else { return }
        dynamicPrepareTask?.cancel()
        dynamicPrepareSongID = song.id
        let songID = song.id
        dynamicPrepareTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled, let self else { return }
            let shouldPrepare = self.current?.id == songID
                && self.dynamicCover
                && UIApplication.shared.applicationState == .active
            // Clear the slot either way: leaving the song id
            // behind after a backgrounded wait would block
            // this song from ever scheduling again.
            if self.dynamicPrepareSongID == songID {
                self.dynamicPrepareSongID = nil
                self.dynamicPrepareTask = nil
            }
            guard shouldPrepare else { return }
            self.dynamicPreparedID = id
            if #available(iOS 26.0, *) {
                DynamicCover.shared.prepare(id: id, cover: cover)
            }
        }
    }
    /// Matches the real motion cover in the background and swaps
    /// it into the animated-artwork slot when found; the local
    /// slow-push stays until then and on every failure.
    private func startMotionLookup(for song: Song, cover: UIImage) {
        guard dynamicCover, #available(iOS 26.0, *),
              DynamicCover.isSupported,
              UIApplication.shared.applicationState == .active,
              motionLookupSongID != song.id,
              !song.album.isEmpty, !song.artist.isEmpty else { return }
        motionLookupSongID = song.id
        motionTask?.cancel()
        motionTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let store = MotionCoverStore.shared
            let found: URL?
            if let cached = store.cached(for: song) {
                found = cached
            } else {
                found = await store.video(for: song)
            }
            guard let found,
                  let prepared = await DynamicCover.shared.prepareMotionVideo(found)
            else { return }
            let preview = await DynamicCover.shared.previewImage(forVideo: prepared.url)
                ?? DynamicCover.cropped(cover, aspect: prepared.variant.aspect)
            guard !Task.isCancelled, self.current?.id == song.id,
                  self.dynamicCover,
                  let entry = DynamicCover.shared.motionEntry(
                    id: self.animatedID(for: song), preview: preview,
                    videoURL: prepared.url, variant: prepared.variant)
            else { return }
            if self.motionCache.count > 8 { self.motionCache.removeAll() }
            self.motionCache[song.id] = [prepared.variant.infoKey: entry]
            guard var info = self.infoCenter.nowPlayingInfo, !info.isEmpty else { return }
            info[prepared.variant.infoKey] = entry
            self.infoCenter.nowPlayingInfo = info
        }
    }
    private var publishedLyric: String?
    private var positionStamp = Date()
    private var lastPositionPublish: Double = -1
    private var lastProgressSave: Double = -1

    private struct SavedPlayback: Codable {
        var song: Song
        var queue: [Song]
        var position: Double
    }
    private static let savedPlaybackKey = "savedPlayback"
    private static let savedPositionKey = "savedPlaybackPosition"
    private static let savedPositionSongKey = "savedPlaybackPositionSongID"

    /// Persist the current song + queue (on track change) so the
    /// next launch restores exactly where playback left off.
    private var saveStateGeneration = 0
    private func savePlaybackState() {
        guard let current else { return }
        // Encoding the whole queue on the main actor sat
        // between the tap and resolving. Snapshot here,
        // encode and store off-main; only the newest
        // snapshot may land.
        saveStateGeneration += 1
        let generation = saveStateGeneration
        let saved = SavedPlayback(song: current,
                                  queue: queue.isEmpty ? [current] : queue,
                                  position: position)
        let key = Self.savedPlaybackKey
        Task.detached(priority: .utility) { [weak self] in
            guard let data = try? JSONEncoder().encode(saved) else { return }
            await MainActor.run {
                guard let self,
                      generation == self.saveStateGeneration else { return }
                UserDefaults.standard.set(data, forKey: key)
            }
        }
        savePlaybackPosition(force: true)
    }
    /// Position alone, throttled while playing; forced on pause,
    /// seek, background and termination.
    private func savePlaybackPosition(force: Bool = false) {
        guard let current else { return }
        let now = current.isAppleMusic
            ? appleMusicComputedPosition()
            : av?.currentTime().seconds
        let value = (now?.isFinite == true && (now ?? 0) > 0) ? (now ?? position) : position
        guard force || abs(value - lastProgressSave) >= 2 else { return }
        lastProgressSave = value
        UserDefaults.standard.set(value, forKey: Self.savedPositionKey)
        UserDefaults.standard.set(current.id, forKey: Self.savedPositionSongKey)
    }
    private func restorePlaybackState() {
        guard let data = UserDefaults.standard.data(forKey: Self.savedPlaybackKey),
              let saved = try? JSONDecoder().decode(SavedPlayback.self, from: data)
        else { return }
        current = saved.song
        queue = saved.queue.isEmpty ? [saved.song] : saved.queue
        duration = Double(saved.song.durationMS) / 1000
        var restored = saved.position
        if UserDefaults.standard.string(forKey: Self.savedPositionSongKey) == saved.song.id {
            restored = UserDefaults.standard.double(forKey: Self.savedPositionKey)
        }
        if !restored.isFinite || restored < 0 { restored = 0 }
        if duration > 0 {
            // Finished (or nearly): start over next time.
            restored = restored >= duration - 2 ? 0 : min(restored, duration)
        }
        position = restored
        positionStamp = Date()
        lastPositionPublish = restored
        lastProgressSave = restored
        isPlaying = false
        updateNowPlaying()
        // Lyrics ready for the restored song without waiting for play.
        lyricsLoading = true
        let song = saved.song
        Task { @MainActor [weak self] in
            let loaded = await SearchService.lyrics(for: song)
            guard let self, self.current?.id == song.id, self.av == nil else { return }
            self.lyrics = loaded
            self.lyricsLoading = false
            self.refreshActiveLyric(at: self.position)
        }
    }

    /// Playback time for the lyric wipe, interpolated between the
    /// position publishes so the sung characters light smoothly.
    /// Includes the manual lyric offset.
    func currentLyricTime() -> Double {
        guard isPlaying else { return position + lyricOffset }
        let advanced = position + min(Date().timeIntervalSince(positionStamp), 0.6)
        let capped = duration > 0 ? min(advanced, duration) : advanced
        return capped + lyricOffset
    }

    /// `time` is raw playback position; the offset is added here
    /// so every caller (observer, seek, toggle) shifts together.
    private func refreshActiveLyric(at time: Double) {
        let index = lyrics.activeIndex(at: time + lyricOffset)
        if index != activeLyricIndex { activeLyricIndex = index }
    }

    func setLyricOffset(_ value: Double) {
        let stepped = (value * 2).rounded() / 2
        lyricOffset = min(max(stepped, -5), 5)
        UserDefaults.standard.set(lyricOffset, forKey: "soda.lyricOffset")
        refreshActiveLyric(at: position)
        publishLyricIfChanged()
    }

    /// Reload lyrics for the current song after a failed load.
    func retryLyrics() {
        guard let song = current, !lyricsLoading else { return }
        lyricsLoading = true
        Task { @MainActor [weak self] in
            let loaded = await SearchService.lyrics(for: song)
            guard let self, self.current?.id == song.id else { return }
            self.lyrics = loaded
            self.lyricsLoading = false
            self.refreshActiveLyric(at: self.position)
        }
    }

    /// Current lyric line for Control Center / lock screen,
    /// the system card's title is
    /// the line being sung and its subtitle carries the song
    /// ("title – artist"); the album slot stays the real album.
    /// No active line (or the toggle off) falls back to the song
    /// title/artist exactly as plain metadata publishes them.
    private func currentLyricLine() -> String? {
        guard lockLyrics,
              let index = lyrics.activeIndex(at: currentLyricTime()),
              lyrics.lines.indices.contains(index) else { return nil }
        let trimmed = lyrics.lines[index].text
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    private func nowPlayingTitleArtist() -> (title: String, artist: String) {
        guard let current else { return ("", "") }
        guard let line = currentLyricLine() else {
            return (current.name, current.artist)
        }
        return (line, "\(current.name) – \(current.artist)")
    }
    private func publishLyricIfChanged() {
        let line = currentLyricLine()
        guard line != publishedLyric else { return }
        publishedLyric = line
        guard let current, var info = infoCenter.nowPlayingInfo, !info.isEmpty else {
            return
        }
        // Only title/artist are rewritten; elapsed, rate, artwork
        // and the real album title stay untouched.
        let formatted = nowPlayingTitleArtist()
        info[MPMediaItemPropertyTitle] = formatted.title
        info[MPMediaItemPropertyArtist] = formatted.artist
        info[MPMediaItemPropertyAlbumTitle] = current.album
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, duration > 0 ? min(position, duration) : position)
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? playbackRate : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = playbackRate
        infoCenter.playbackState = isPlaying ? .playing : .paused
        infoCenter.nowPlayingInfo = info
    }

    init() {
        if eqCustomName != nil {
            eqState.set(gains: SodaEQPresetFile.sanitized(eqCustomGains), makeup: 0.9)
        } else {
            eqState.set(eqPreset)
        }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        setupRemote()
        restorePlaybackState()
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.savePlaybackPosition(force: true)
                // Arm the assertion chain before any silent gap,
                // and drop heavy background work (motion-cover
                // matching/downloads, artwork caches) that gets
                // the process killed for memory while locked.
                if self.wantsPlay { self.holdStallAssertion() }
                self.motionTask?.cancel(); self.motionTask = nil
                self.motionLookupSongID = nil
                if let id = self.current?.id {
                    self.artworkCache = self.artworkCache.filter { $0.key == id }
                } else { self.artworkCache.removeAll() }
                CoverCache.shared.clearMemory()
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                // Woke up paused although intent is to play
                // (suspended during a stall): resume now.
                if self.wantsPlay, self.interruptionBeganAt == nil,
                   self.current?.isAppleMusic != true,
                   self.av != nil, self.av?.rate == 0,
                   !self.starting, !self.launchPending {
                    self.recoverAudio(); self.playAtRate(); self.holdStallAssertion()
                    self.isPlaying = true
                    self.lastAdvancePosition = self.position; self.lastAdvanceAt = Date(); self.lastStallTickAt = Date()
                }
                self.updateNowPlaying()
            }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.savePlaybackPosition(force: true) }
        }
        NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.artworkCache.removeAll()
                CoverCache.shared.clearMemory()
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            guard let self, let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            let optionsRaw = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: optionsRaw).contains(.shouldResume)
            Task { @MainActor in
                switch type {
                case .began:
                    self.wasPlayingBeforeInterruption = self.wantsPlay
                    self.interruptionBeganAt = Date()
                    self.cancelMix(advanceIfEnded: false)
                    self.av?.pause()
                    if self.current?.isAppleMusic == true {
                        let live = self.appleMusicComputedPosition()
                        SodaAppleMusic.pausePlayback()
                        self.position = live
                        self.anchorAppleMusic(at: live,
                                              playing: false)
                    }
                    self.isPlaying = false
                    if !self.starting { self.isLoading = false }
                    self.updateNowPlaying()
                case .ended:
                    // shouldResume is the system's word on
                    // whether audio should come back: a long
                    // interruption that ends without it (the
                    // listener started another app's audio)
                    // must not be fought. A short one
                    // (notification sound, brief Siri) often
                    // ends without it too, and treating that
                    // as a permanent pause killed background
                    // playback after the first alert, so a
                    // short interruption resumes anyway. An
                    // explicit play press during the
                    // interruption also resumes.
                    let beganAt = self.interruptionBeganAt
                    self.interruptionBeganAt = nil
                    let shortInterruption = beganAt.map {
                        Date().timeIntervalSince($0) < 15
                    } ?? false
                    let pressedPlayDuring =
                        !self.wasPlayingBeforeInterruption
                        && self.wantsPlay
                    let mayResume = shouldResume
                        || shortInterruption || pressedPlayDuring
                    if self.wantsPlay, mayResume {
                        self.lastAdvancePosition = self.position; self.lastAdvanceAt = Date(); self.lastStallTickAt = Date()
                        // Session reactivation only; isPlaying
                        // is false here, so recoverAudio does
                        // not sound the deck by itself.
                        self.recoverAudio()
                        if self.starting || self.launchPending {
                            // A switch is still resolving: the
                            // deck on hand is the old song and
                            // must not sound again. The install
                            // honours wantsPlay when it lands.
                            self.isPlaying = false
                        } else if self.current?.isAppleMusic == true {
                            self.isPlaying = true
                            self.anchorAppleMusic(
                                at: self.position, playing: true,
                                trustDelay: 2)
                            Task { @MainActor [weak self] in
                                try? await SodaAppleMusic.resumePlayback()
                                guard let self, self.wantsPlay,
                                      self.current?.isAppleMusic == true
                                else { return }
                                self.updateNowPlaying()
                            }
                        } else {
                            self.playAtRate(); self.holdStallAssertion()
                            self.isPlaying = true
                        }
                    } else {
                        // No resume: intent goes off too, or
                        // the watchdog/foreground handler
                        // would revive the song seconds later
                        // against the system's decision.
                        if self.wantsPlay, !mayResume {
                            self.wantsPlay = false
                        }
                        self.isPlaying = false
                        if !self.starting { self.isLoading = false }
                        self.endStallAssertion()
                    }
                    self.updateNowPlaying()
                    self.wasPlayingBeforeInterruption = false
                @unknown default:
                    break
                }
            }
        }
        // Media server restart leaves the player silently dead
        // while still claiming to play: rebuild the item at the
        // saved position once it is back.
        NotificationCenter.default.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, let song = self.current, self.av != nil else { return }
                let resume = self.position, wasPlaying = self.wantsPlay
                self.startTask?.cancel()
                self.av = nil
                await self.start(song, resumeAt: resume, autoplay: wasPlaying, countPlay: false, loadLyrics: false, fresh: true)
            }
        }
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            Task { @MainActor in
                guard let self, self.wantsPlay else { return }
                // Unplugging is a pause intent. If a start is
                // still resolving it installs paused (install
                // re-reads wantsPlay); the spinner belongs to
                // that start until it lands.
                self.wantsPlay = false
                self.cancelMix(advanceIfEnded: false)
                self.av?.pause()
                if self.current?.isAppleMusic == true {
                    SodaAppleMusic.pausePlayback()
                }
                self.isPlaying = false
                if !self.starting { self.isLoading = false }
                self.savePlaybackPosition(force: true)
                self.updateNowPlaying()
            }
        }
        startStallWatchdog()
    }

    /// Replace the queue outside play() (radio refill / exit):
    /// same queueChanged record as every other queue mutation,
    /// so the event stream sees the whole queue history.
    func setQueue(_ songs: [Song], source: String) {
        queue = songs
        refreshPreparedAfterQueueChange()
        shuffleHistory.removeAll { id in
            !songs.contains { $0.id == id }
        }
        playbackContext = contextSnapshot(source: source)
        SodaEventStore.shared.record(.queueChanged,
                                     detail: "\(songs.count)",
                                     source: source,
                                     context: playbackContext)
        savePlaybackState()
    }

    func play(_ song: Song, in list: [Song], source: String = "player") {
        queue = PlaybackQueue.includingCurrent(song, in: list)
        playbackContext = SodaPlaybackContext(
            source: source, queueCount: queue.count,
            index: queue.firstIndex { $0.id == song.id } ?? -1,
            shuffle: shuffle, repeatOne: repeatOne)
        SodaEventStore.shared.record(.queueChanged, song: song,
                                     detail: "\(queue.count)",
                                     source: source,
                                     context: playbackContext)
        // A new queue context: a planned next from the old
        // queue must not hijack this queue's advance.
        plannedNextID = nil
        // A manual tap clears failure memory: negative
        // entries and host cooldowns from an old outage must
        // not refuse a line that has recovered. The clear
        // is awaited inside the launch, before resolving.
        launchStart(song, clearFailureMemory: true)
    }

    /// Insert right after the current track.
    func playNext(_ song: Song) {
        // Queuing the playing song would pull it out of its
        // place and move it to the top of the queue.
        guard song.id != current?.id else { return }
        queue.removeAll { $0.id == song.id }
        if let i = queue.firstIndex(where: { $0.id == current?.id }) {
            queue.insert(song, at: i + 1)
        } else { queue.insert(song, at: 0) }
        SodaEventStore.shared.record(.queueChanged, song: song,
                                     detail: "playNext", source: "player")
        // Keep an already-prepared deck for this song; any
        // other prepared deck is no longer next.
        if preparedNextID != song.id { clearPreparedNext() }
        // Shuffle must honour an explicit "play next" too.
        plannedNextID = song.id
        savePlaybackState()
    }

    func moveQueue(from offsets: IndexSet, to destination: Int) {
        let valid = IndexSet(offsets.filter { queue.indices.contains($0) })
        guard !valid.isEmpty else { return }
        queue.move(fromOffsets: valid,
                   toOffset: min(max(destination, 0), queue.count))
        SodaEventStore.shared.record(.queueChanged,
                                     detail: "move", source: "player")
        refreshPreparedAfterQueueChange()
        savePlaybackState()
    }

    func removeFromQueue(at offsets: IndexSet) {
        for i in offsets.sorted(by: >)
        where queue.indices.contains(i) && queue[i].id != current?.id {
            queue.remove(at: i)
        }
        SodaEventStore.shared.record(.queueChanged,
                                     detail: "remove", source: "player")
        refreshPreparedAfterQueueChange()
        savePlaybackState()
    }

    /// Clear everything after / around the playing song. The
    /// current song keeps playing and stays as the only entry;
    /// stopping playback is the pause button's job, not this one.
    func clearQueue() {
        // The playing song stays the only entry even if it
        // was not in the queue being cleared.
        queue = current.map { [$0] } ?? []
        SodaEventStore.shared.record(.queueChanged,
                                     detail: "clear", source: "player")
        clearPreparedNext()
        savePlaybackState()
    }

    /// One-tap source switch: same song from another platform,
    /// tight matching with version markers excluded.
    func switchSource(_ target: Song? = nil, in list: [Song]? = nil) {
        guard let song = target ?? current, song.localFile == nil,
              !song.isAppleMusic else { return }
        if let list, !list.isEmpty {
            queue = PlaybackQueue.includingCurrent(song, in: list)
            plannedNextID = nil
        }
        let sameSong = song.id == current?.id
        let resume = sameSong ? currentPlaybackPosition() : 0
        error = nil
        launchStart(song, resumeAt: resume, autoplay: sameSong ? wantsPlay : true,
                    countPlay: false, loadLyrics: !sameSong, crossOnly: true,
                    clearFailureMemory: true)
    }

    /// Build the item for a resolved address. A remote address
    /// plays through the stream cache: bytes land in a local
    /// file as they arrive, so the song sounds immediately,
    /// replays from disk once complete, and a network drop
    /// resumes from cached bytes instead of going silent.
    /// The returned loader must be retained by the caller.
    /// Cache file a loader for this address would own, so the
    /// caller can stop a previous loader on the same file
    /// before creating its successor (deterministic order).
    private func prospectiveCacheFileName(
        url: URL, song: Song, tier: Quality,
        identity: StreamCache.Identity) -> String {
        let allowed = Set(["mp3", "flac", "m4a", "aac", "ogg", "wav", "ape"])
        var ext = url.pathExtension.lowercased()
        if !allowed.contains(ext) { ext = "mp3" }
        return StreamCache.fileName(
            songID: song.id, tier: tier.rawValue, ext: ext,
            fingerprint: identity.fingerprint)
    }

    private func makeItem(url: URL, song: Song, bypassCache: Bool = false, tier: Quality? = nil, identity: StreamCache.Identity? = nil) -> (item: AVPlayerItem, loader: StreamCacheLoader?) {
        let tier = tier ?? activeQuality
        let identity = identity
            ?? Self.cacheIdentity(for: song, actualTier: tier)
        if url.isFileURL {
            return (AVPlayerItem(url: url), nil)
        }
        // Recovery must not be handed the cached file it is
        // recovering from: a truncated stream marked complete
        // replayed and died at the same spot every attempt.
        // A verified complete entry for this exact identity
        // plays from disk; anything else streams and rewrites
        // the entry under the current identity.
        if !bypassCache,
           let cached = StreamCache.completeFile(
               songID: song.id, tier: tier.rawValue,
               identity: identity) {
            return (AVPlayerItem(url: cached), nil)
        }
        let loader = StreamCacheLoader(remoteURL: url, songID: song.id, tier: tier.rawValue,
                                       identity: identity,
                                       discardExisting: bypassCache)
        let item = AVPlayerItem(asset: loader.makeAsset())
        if smartAudio {
            item.preferredForwardBufferDuration =
                SmartAudioEngine.bufferSeconds(
                    quality: tier, recoveryAttempts: recoveryAttempts)
        }
        return (item, loader)
    }
    private func configure(_ player: AVPlayer) {
        // Start on the first bytes instead of waiting
        // for a comfortable buffer.
        player.automaticallyWaitsToMinimizeStalling = false
        player.volume = effectiveVolume
    }

    /// Keep the process alive across a silent gap (resolving the
    /// next song at the seam, recovering a dropped stream).
    /// Background audio only protects an app that is actually
    /// sounding; with nothing playing while the next address
    /// resolves, iOS suspends the app and playback never resumes.
    private func beginBackgroundAssertion() -> UIBackgroundTaskIdentifier {
        var identifier: UIBackgroundTaskIdentifier = .invalid
        identifier = UIApplication.shared.beginBackgroundTask(withName: "soda-playback") {
            UIApplication.shared.endBackgroundTask(identifier)
        }
        return identifier
    }
    private func endBackgroundAssertion(_ identifier: UIBackgroundTaskIdentifier) {
        if identifier != .invalid {
            UIApplication.shared.endBackgroundTask(identifier)
        }
    }

    /// Start through a tracked task: a newer listener action
    /// cancels the superseded start's resolve instead of
    /// letting it run behind the generation guard. Internal
    /// recovery/fallback starts await directly and supersede
    /// by generation + recovery token instead.
    private func launchStart(_ song: Song, resumeAt: Double = 0,
                             autoplay: Bool = true,
                             countPlay: Bool = true,
                             loadLyrics: Bool? = nil,
                             fresh: Bool = false,
                             crossOnly: Bool = false,
                             offlineWait: Bool = false,
                             clearFailureMemory: Bool = false) {
        startTask?.cancel()
        pendingAudibleStartAt = Date()
        // Intent is set synchronously, here, not when the
        // task gets to run: a pause pressed while the
        // launch waits (failure-memory clear, scheduling)
        // must win over the autoplay captured at tap time.
        wantsPlay = autoplay
        launchPending = true
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            if clearFailureMemory {
                // Awaited before resolving, so the resolve
                // cannot read a negative entry or cooldown
                // the manual tap was meant to clear.
                await self.resolver.clearFailureMemory()
                guard !Task.isCancelled else { return }
            }
            await self.start(song, resumeAt: resumeAt,
                             autoplay: autoplay, countPlay: countPlay,
                             loadLyrics: loadLyrics, fresh: fresh,
                             crossOnly: crossOnly,
                             offlineWait: offlineWait,
                             superseding: true)
        }
    }

    /// Apple Music start: no line resolving, no tier, no
    /// EQ tap — the system player sounds the song and a
    /// poll drives position, lyrics and queue advance.
    /// Lyrics still come from the strict same-song match,
    /// so the player and mini player behave as usual.
    private func startAppleMusic(_ song: Song, resumeAt: Double,
                                 countPlay: Bool,
                                 loadLyrics: Bool?,
                                 generation: Int) async {
        appleMusicPollTask?.cancel(); appleMusicPollTask = nil
        cancelMix(advanceIfEnded: false)
        // Hand audio fully to the system player, the way
        // EchoNest stops its own engine first: a paused
        // deck item left loaded plus Soda's long-form
        // session policy kept ApplicationMusicPlayer
        // paused on device. Clear the deck and put the
        // session back in the plain playback shape;
        // the system player activates it itself.
        av?.pause(); av?.replaceCurrentItem(with: nil)
        preparedNextPlayer?.pause()
        preparedNextPlayer?.replaceCurrentItem(with: nil)
        preparedNextPlayer = nil; preparedNextItem = nil
        fadePlayer?.pause(); fadePlayer?.replaceCurrentItem(with: nil)
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .default, options: [])
        resolvedQuality = nil
        actualKbps = nil
        let shouldPlay = wantsPlay && interruptionBeganAt == nil
        appleMusicSawPlaying = false
        anchorAppleMusic(at: resumeAt, playing: shouldPlay,
                         trustDelay: 2)
        do {
            if shouldPlay {
                try await SodaAppleMusic.play(handle: song.handle,
                                              startAt: resumeAt)
                appleMusicCuedID = song.id
            } else {
                appleMusicCuedID = nil
                // Paused start (restored state, paused queue
                // tap): cue nothing yet; toggle resumes by
                // starting the entry at the saved position.
                SodaAppleMusic.stopPlayback()
            }
        } catch {
            guard generation == startGeneration,
                  current?.id == song.id else { return }
            starting = false
            isLoading = false; isPlaying = false; wantsPlay = false
            lyricsLoading = false
            self.error = "Apple Music 播放失败："
                + error.localizedDescription
            updateNowPlaying()
            return
        }
        guard generation == startGeneration,
              current?.id == song.id else { return }
        // A pause pressed while the system player was
        // starting wins over the autoplay captured at tap.
        if shouldPlay, !wantsPlay {
            SodaAppleMusic.pausePlayback()
            anchorAppleMusic(
                at: appleMusicComputedPosition(),
                playing: false)
        }
        isPlaying = shouldPlay && wantsPlay
        isLoading = false
        starting = false
        lastAdvancePosition = resumeAt
        lastAdvanceAt = Date(); lastStallTickAt = Date()
        if countPlay { onPlay?(song) }
        updateNowPlaying()
        savePlaybackPosition(force: true)
        startAppleMusicPoll(songID: song.id, generation: generation)
        if loadLyrics ?? countPlay {
            let loaded = await SearchService.lyrics(for: song)
            guard generation == startGeneration,
                  current?.id == song.id else { return }
            lyrics = loaded; lyricsLoading = false
            refreshActiveLyric(at: position)
            updateNowPlaying(); publishLyricIfChanged()
        }
    }

    /// Half-second poll of the system player while an
    /// Apple Music song is current. Publishes position
    /// for the scrubber/mini player, keeps the lyric
    /// highlight and lock-screen line moving, and hands
    /// the end of the song to the same next(auto:) every
    /// other song uses, so shuffle/repeat/sleep rules
    /// stay identical in mixed queues.
    private func startAppleMusicPoll(songID: String, generation: Int) {
        appleMusicPollTask?.cancel()
        appleMusicPollTask = Task { @MainActor [weak self] in
            var silentTicks = 0
            var retriedSilent = false
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 250_000_000)
                guard let self, generation == self.startGeneration,
                      self.current?.id == songID,
                      self.current?.isAppleMusic == true else { return }
                let snapshot = SodaAppleMusic.playbackSnapshot()
                if snapshot.isPlaying {
                    if !self.appleMusicSawPlaying {
                        // First real sound: start the local
                        // clock from the anchor position.
                        self.appleMusicSawPlaying = true
                        self.appleMusicAnchorAt = Date()
                    }
                }
                if self.wantsPlay, !self.appleMusicSawPlaying {
                    silentTicks += 1
                    if silentTicks == 12, !retriedSilent {
                        retriedSilent = true
                        try? await SodaAppleMusic.resumePlayback()
                    } else if silentTicks >= 40 {
                        self.isPlaying = false
                        self.wantsPlay = false
                        self.isLoading = false
                        self.error = "Apple Music 没有开始播放"
                        self.updateNowPlaying()
                        return
                    }
                }
                // Re-anchor only on a trustworthy readback:
                // past the seek/start grace window, finite,
                // and either near the computed clock or a
                // genuine jump (external seek). A frozen
                // 0/stale value never drags the clock back.
                let computed = self.appleMusicComputedPosition()
                if self.appleMusicSawPlaying,
                   Date() >= self.appleMusicTrustSnapshotAfter,
                   snapshot.time.isFinite, snapshot.time > 0.25,
                   abs(snapshot.time - computed) <= 1.0
                    || (snapshot.isPlaying
                        && snapshot.time > computed + 1.0) {
                    self.anchorAppleMusic(
                        at: snapshot.time,
                        playing: snapshot.isPlaying && self.wantsPlay)
                }
                if self.wantsPlay {
                    let value = self.appleMusicComputedPosition()
                    if abs(value - self.position) > 0.05 {
                        self.position = value
                        self.lastPositionPublish = value
                    }
                    self.positionStamp = Date()
                    self.isPlaying = snapshot.isPlaying
                        || !self.appleMusicSawPlaying
                    self.refreshActiveLyric(at: value)
                    self.publishLyricIfChanged()
                    self.savePlaybackPosition()
                }
                let total = self.duration
                let value = self.appleMusicComputedPosition()
                if self.appleMusicSawPlaying, self.wantsPlay,
                   total > 0, value >= total - 0.5,
                   !snapshot.isPlaying || value >= total {
                    self.next(auto: true)
                    return
                }
            }
        }
    }

    private func start(_ song: Song, resumeAt: Double = 0, autoplay: Bool = true, countPlay: Bool = true, loadLyrics: Bool? = nil, fresh: Bool = false, crossOnly: Bool = false, qualityOverride: Quality? = nil, fallbackStep: Int = 0, nativeFallbackDone: Bool = false, recoveryToken: Int? = nil, offlineWait: Bool = false, superseding: Bool = false) async {
        let startQuality = qualityOverride ?? quality
        guard !Task.isCancelled else { return }
        launchPending = false
        // A previous start was still in flight and this
        // launch supersedes it: its item may already be
        // installed on the deck, and the rate it inherited
        // would sound that superseded song while this one
        // resolves. Pause it. A fallback/recovery recursion
        // (not superseding) keeps the sounding deck, and a
        // start that follows a finished song keeps the old
        // song sounding until the new item lands, as before.
        if superseding, starting { av?.pause() }
        // Snapshot for a same-song start that cannot land
        // (tier/source switch while offline or failing): the
        // deck already sounding is the fallback, and its
        // badge/intent are restored instead of the song being
        // paused, skipped, or relabelled.
        let previousSongID = current?.id
        let previousResolvedQuality = resolvedQuality
        let previousKbps = actualKbps
        let previousActiveQuality = activeQuality
        // A start that is not the running recovery's own
        // supersedes that recovery outright: the listener's
        // new song (or replay, tier switch, source switch)
        // must never be swallowed by, or overwritten by, a
        // recovery still resolving the previous song.
        if recovering, recoveryToken != recoveryGeneration {
            recoveryGeneration += 1
            recovering = false
            pendingRecovery = nil
        }
        if offlineRecovery?.songID != song.id {
            offlineRecovery = nil
        }
        let backgroundAssertion = beginBackgroundAssertion()
        defer { endBackgroundAssertion(backgroundAssertion) }
        cancelMix(advanceIfEnded: false)
        if preparedNextID != song.id {
            clearPreparedNext()
        } else if preparedNextPlayer == nil {
            // Still staging when the seam arrived: the plain
            // stream path owns this start, the staging download
            // must not install a deck for the song now playing.
            clearPreparedNext()
        }
        if song.id != current?.id {
            activeStagedFileURL = nil
            cleanupStagedFiles()
        }
        mixAttemptedFromID = nil
        startGeneration += 1
        let generation = startGeneration
        // Every asynchronous boundary below re-checks this
        // before touching shared state: a superseded start
        // (even of the same song) must never install its item,
        // seek, lyrics, or error over the newer start.
        let isCurrentStart = { [weak self] in
            guard let self else { return false }
            return StartGate.isCurrent(
                generation: generation,
                currentGeneration: self.startGeneration,
                songID: song.id,
                currentSongID: self.current?.id)
        }
        // wantsPlay is intent, owned by launchStart and
        // the listener's toggles; a fallback/recovery
        // recursion must not resurrect autoplay over a
        // pause pressed while resolving.
        starting = true
        // A seek recorded while this launch was pending
        // carries this generation and must survive; a
        // stale one from a superseded start goes.
        if pendingSeek?.generation != generation {
            pendingSeek = nil
        }
        // Nothing has arrived yet for a new song: the badge
        // must not wear the requested tier while resolving.
        // A same-song switch/recovery keeps the tier that
        // actually arrived last until its replacement lands.
        if previousSongID != song.id {
            resolvedQuality = nil
            actualKbps = nil
        }
        if countPlay {
            recoveryAttempts = 0; recoveryResumePosition = -1
            shortStreamSeen = nil; shortStreamRecoverySongID = nil
        }
        lastAdvancePosition = resumeAt; lastAdvanceAt = Date()
        current = song; isLoading = true; error = nil; position = resumeAt; positionStamp = Date(); lastPositionPublish = resumeAt
        duration = Double(song.durationMS) / 1000
        savePlaybackState()
        if loadLyrics ?? countPlay { lyrics = SodaLyrics(); lyricsLoading = true; activeLyricIndex = nil; publishedLyric = nil }
        if song.isAppleMusic {
            await startAppleMusic(song, resumeAt: resumeAt,
                                  countPlay: countPlay,
                                  loadLyrics: loadLyrics,
                                  generation: generation)
            return
        }
        // A line song takes over: the system player must
        // not keep sounding underneath it.
        appleMusicPollTask?.cancel(); appleMusicPollTask = nil
        appleMusicCuedID = nil
        SodaAppleMusic.stopPlayback()
        do {
            // A prepared incoming deck (AutoMix / gapless) is
            // already resolved and buffered: hand over to it
            // directly instead of resolving again at the tail.
            if !fresh, !crossOnly, resumeAt == 0, startQuality == quality,
               // A prepared deck backed by a network loader
               // must not hand over once offline begins; a
               // staged file (no loader) still may.
               !resolveBlockedOffline || preparedLoader == nil,
               preparedNextID == song.id, let preparedItem = preparedNextItem,
               let preparedPlayer = preparedNextPlayer, preparedItem.status != .failed {
                if let preparedQuality {
                    activeQuality = preparedQuality
                    resolvedQuality = preparedQuality
                }
                preparedNextID = nil; preparedNextItem = nil; preparedNextPlayer = nil
                preparedQuality = nil
                plannedNextID = nil
                currentLoader?.invalidate()
                currentLoader = preparedLoader; preparedLoader = nil
                activeStagedFileURL = preparedFileURL; preparedFileURL = nil
                cleanupStagedFiles()
                av?.pause()
                av = preparedPlayer
                attachSession(to: preparedPlayer)
                configure(preparedPlayer)
                // Watch before sounding: an item that fails or
                // ends in its first moments must still report.
                watch(preparedItem, generation: generation)
                // Intent at install time wins over the autoplay
                // captured when this start began: a pause, route
                // change or interruption during resolving is
                // never overwritten back into playing.
                let shouldPlay = wantsPlay && interruptionBeganAt == nil
                if shouldPlay { playAtRate(); holdStallAssertion() }
                else { preparedPlayer.pause() }
                isPlaying = shouldPlay
                isLoading = shouldPlay
                    && preparedItem.status != .readyToPlay
                starting = false
                lastAdvancePosition = 0; lastAdvanceAt = Date(); lastStallTickAt = Date()
                if countPlay, isCurrentStart() { onPlay?(song) }
                updateNowPlaying()
                savePlaybackPosition(force: true)
                if loadLyrics ?? countPlay {
                    let loaded = await SearchService.lyrics(for: song)
                    guard isCurrentStart(), !Task.isCancelled else { return }
                    lyrics = loaded; lyricsLoading = false
                    refreshActiveLyric(at: position)
                    updateNowPlaying(); publishLyricIfChanged()
                }
                return
            }
            // A song already complete in the stream cache plays
            // straight from disk, no resolve and no network —
            // but only when its recorded identity still matches
            // this exact entry under current matching and
            // configuration rules at this actual tier. Older or
            // unidentified bytes are re-resolved, never replayed
            // on trust. Recovery paths (fresh / crossOnly)
            // bypass it: they exist because the current address
            // or file failed.
            let url: URL
            var arrivedTier = startQuality
            var arrivedKbps: Int?
            let resolveStarted = Date()
            // Offline, a complete cache entry at any tier
            // beats refusing the song: the entry was recorded
            // under the tier that actually arrived, which is
            // often below the picked tier after a downgrade,
            // and asking only for the picked tier made a
            // fully cached song unplayable offline. The
            // badge reports the tier that really plays.
            // Online the picked tier still leads and a
            // lower-tier entry never silently downgrades.
            var offlineCached: (url: URL, tier: Quality)?
            if !fresh, !crossOnly, song.localFile == nil,
               resolveBlockedOffline {
                for tier in [startQuality]
                    + Quality.allCases.filter { $0 != startQuality } {
                    if let cached = StreamCache.completeFile(
                        songID: song.id, tier: tier.rawValue,
                        identity: Self.cacheIdentity(
                            for: song, actualTier: tier)) {
                        offlineCached = (cached, tier)
                        break
                    }
                }
            }
            let wantedIdentity = Self.cacheIdentity(
                for: song, actualTier: startQuality)
            if let offlineCached {
                url = offlineCached.url
                arrivedTier = offlineCached.tier
            } else if !fresh, !crossOnly, song.localFile == nil,
               let cached = StreamCache.completeFile(
                   songID: song.id, tier: startQuality.rawValue,
                   identity: wantedIdentity) {
                url = cached
            } else if song.hasLocalFile {
                // Downloaded/local playback never resolves and
                // is never blocked offline.
                let stream = try await resolver.resolveDetailed(
                    song: song, token: startQuality.rawValue, fresh: fresh)
                url = stream.url
            } else if resolveBlockedOffline {
                // Offline truly blocks resolving (the switch
                // used to only hide pages while playback kept
                // using the network). Background advances and
                // recoveries wait for a path instead of burning
                // attempts or skipping through the queue; a
                // direct tap gets a plain explanation.
                starting = false
                isLoading = false
                lyricsLoading = false
                if previousSongID == song.id, recoveryToken == nil,
                   let av, av.rate != 0,
                   av.currentItem?.status != .failed {
                    // Same song already sounding (tier/source
                    // switch): keep it playing at the tier it
                    // has; only the switch is refused offline.
                    resolvedQuality = previousResolvedQuality
                    actualKbps = previousKbps
                    activeQuality = previousActiveQuality
                    isPlaying = wantsPlay
                    // This start bumped the generation, so
                    // the still-playing deck's observers
                    // (bound to the old generation) would
                    // reject every callback: position, end
                    // and stall would go dead. Rebind them
                    // to this generation.
                    if let item = av.currentItem {
                        watch(item, generation: generation)
                    }
                    error = offlineModeOn
                        ? "离线模式下不能切换，继续播放当前歌曲"
                        : "当前没有网络，继续播放当前歌曲"
                    updateNowPlaying()
                } else if offlineWait || recoveryToken != nil, !offlineModeOn {
                    offlineRecovery = (song.id, crossOnly)
                    isLoading = wantsPlay
                    holdStallAssertion()
                } else {
                    av?.pause()
                    isPlaying = false
                    wantsPlay = false
                    error = offlineModeOn
                        ? "离线模式下只能播放已下载或已缓存的歌曲"
                        : "当前没有网络，只能播放已下载或已缓存的歌曲"
                    updateNowPlaying()
                }
                return
            } else if crossOnly {
                let stream = try await resolver.resolveCrossDetailed(
                    song: song, token: startQuality.rawValue)
                url = stream.url
                if let actual = Quality(rawValue: stream.actualToken) {
                    arrivedTier = actual
                }
                arrivedKbps = stream.kbps
            } else {
                let stream = try await resolver.resolveDetailed(
                    song: song, token: startQuality.rawValue, fresh: fresh)
                url = stream.url
                if let actual = Quality(rawValue: stream.actualToken) {
                    arrivedTier = actual
                }
                arrivedKbps = stream.kbps
            }
            // A superseded start writes nothing: no badge, no
            // line-health sample, no statistics. Only the
            // current start may publish what arrived.
            guard isCurrentStart(), !Task.isCancelled else { return }
            activeQuality = arrivedTier
            resolvedQuality = song.hasLocalFile ? nil : arrivedTier
            actualKbps = (arrivedKbps ?? 0) > 0 ? arrivedKbps : nil
            let resolveMilliseconds = Int(Date().timeIntervalSince(resolveStarted) * 1000)
            if resolveMilliseconds >= 800 {
                SodaDiagnostics.shared.record(
                    category: "播放耗时",
                    message: "线路与音源解析耗时 \(resolveMilliseconds)ms")
            }
            if smartAudio, song.localFile == nil {
                LineHealthStore.shared.record(
                    line: song.platform.rawValue, success: true,
                    latencyMS: Double(resolveMilliseconds))
            }
            guard isCurrentStart() else { return }
            // Sound immediately through the stream cache; the
            // old song kept playing while this resolved, and
            // bytes land on disk as they arrive. Waiting for a
            // whole download first made every tap sit silent.
            let playURL = url
            let identity = Self.cacheIdentity(
                for: song, actualTier: arrivedTier, kbps: arrivedKbps)
            if fresh || crossOnly {
                // Stop the old loader before its cache file is
                // discarded: left running, it would write old
                // bytes into the new file at old offsets.
                currentLoader?.invalidate(); currentLoader = nil
            } else if let currentLoader,
                      !playURL.isFileURL,
                      currentLoader.cacheFileName
                        == prospectiveCacheFileName(
                            url: playURL, song: song,
                            tier: arrivedTier, identity: identity) {
                // Deterministic loader order on one cache file:
                // the old loader stops before its successor is
                // created, so two loaders never write or save
                // metadata over each other in arrival order.
                currentLoader.invalidate()
                self.currentLoader = nil
            }
            let itemBuildStarted = Date()
            var made = makeItem(url: playURL, song: song,
                                bypassCache: fresh || crossOnly,
                                tier: arrivedTier, identity: identity)
            var item = made.item
            let itemBuildMilliseconds = Int(
                Date().timeIntervalSince(itemBuildStarted) * 1000)
            if itemBuildMilliseconds >= 80 {
                SodaDiagnostics.shared.record(
                    category: "播放耗时",
                    message: "缓存与播放器项目准备耗时 \(itemBuildMilliseconds)ms")
            }
            await applyEQBeforeInstall(to: item)
            guard isCurrentStart(), !Task.isCancelled else { made.loader?.invalidate(); return }
            if playURL.isFileURL {
                for _ in 0..<20 {
                    if item.status != .unknown { break }
                    if !isCurrentStart() { break }
                    try? await Task.sleep(nanoseconds: 20_000_000)
                }
                guard isCurrentStart(), !Task.isCancelled else { made.loader?.invalidate(); return }
                if item.status == .failed {
                    made.loader?.invalidate()
                    made = makeItem(url: playURL, song: song, bypassCache: fresh || crossOnly, tier: arrivedTier, identity: identity)
                    item = made.item
                    item.audioMix = nil
                }
            }
            currentLoader?.invalidate()
            currentLoader = made.loader
            var pruneKeep = Set([made.loader?.cacheFileName,
                                 preparedLoader?.cacheFileName,
                                 fadeLoader?.cacheFileName].compactMap { $0 })
            if playURL.deletingLastPathComponent().path
                == StreamCache.directory.path {
                pruneKeep.insert(playURL.lastPathComponent)
            }
            // Cache housekeeping lists the whole cache
            // directory; never on the tap-to-sound path.
            Task.detached(priority: .background) {
                StreamCache.prune(keep: pruneKeep)
            }
            // A seek asked for while resolving lands here
            // instead of the start's own resume point.
            let effectiveResume = (pendingSeek?.generation == generation)
                ? pendingSeek!.seconds : resumeAt
            // replaceCurrentItem inherits the deck's rate:
            // with a seek still to land, or no intent to
            // play, the new item would sound from the wrong
            // place (or against a pause) until the seek /
            // intent check below caught up. Pause first in
            // those cases; a plain autoplay switch keeps
            // the seamless rate handover.
            if effectiveResume > 0 || !wantsPlay
                || interruptionBeganAt != nil {
                av?.pause()
            }
            if let av { av.replaceCurrentItem(with: item) } else { av = AVPlayer(playerItem: item) }
            if let av { attachSession(to: av); configure(av) }
            // Observers bind to this item/generation before it
            // can sound, fail, or end — never after.
            watch(item, generation: generation)
            if effectiveResume > 0, let player = av {
                let sought = await seekPrecise(player: player, item: item,
                                               to: effectiveResume,
                                               generation: generation)
                guard isCurrentStart(), !Task.isCancelled,
                      av === player,
                      player.currentItem === item else {
                    // Superseded/cancelled mid-seek: this
                    // item must not keep sounding under the
                    // next start's resolve.
                    if av === player,
                       player.currentItem === item {
                        player.pause()
                    }
                    return
                }
                if sought {
                    position = effectiveResume
                } else {
                    let actual = player.currentTime().seconds
                    if actual.isFinite { position = actual }
                }
            }
            if pendingSeek?.generation == generation {
                pendingSeek = nil
            }
            // Intent at install time, not the autoplay captured
            // at start: pause / unplug / interruption during
            // resolving must not be overwritten into playing.
            guard isCurrentStart(), !Task.isCancelled else {
                av?.pause()
                return
            }
            let shouldPlay = wantsPlay && interruptionBeganAt == nil
            if shouldPlay { playAtRate(); holdStallAssertion() }
            else { av?.pause() }
            consecutiveStartFailures = 0
            isPlaying = shouldPlay; isLoading = false; starting = false
            lastAdvancePosition = position; lastAdvanceAt = Date(); lastStallTickAt = Date()
            if countPlay, isCurrentStart() { onPlay?(song) }
            updateNowPlaying()
            savePlaybackPosition(force: true)
            // Local songs imported before enrichment existed get
            // their cover / album / artist filled on first play.
            var effectiveSong = song
            if song.localFile != nil {
                let enriched = await SearchService.enrichLocal(song)
                guard isCurrentStart(), !Task.isCancelled else { return }
                if enriched != song {
                    effectiveSong = enriched
                    current = enriched
                    Library.shared.updateDownload(enriched)
                    updateNowPlaying()
                }
            }
            if loadLyrics ?? countPlay {
                let loaded = await SearchService.lyrics(for: effectiveSong)
                guard isCurrentStart(), !Task.isCancelled else { return }
                lyrics = loaded; lyricsLoading = false
                refreshActiveLyric(at: position)
                updateNowPlaying(); publishLyricIfChanged()
            }
        } catch {
            guard isCurrentStart(), !Task.isCancelled else { return }
            // The network went away mid-resolve: do not burn
            // the fallback ladder or skip through the queue.
            // Wait for a path and revive this song then.
            if networkOffline, !offlineModeOn, !song.hasLocalFile,
               wantsPlay {
                offlineRecovery = (song.id, crossOnly)
                starting = false
                isLoading = true
                holdStallAssertion()
                return
            }
            // A seek asked for during resolving survives a
            // fallback retry of the same start.
            let retryResume = (pendingSeek?.generation == generation)
                ? pendingSeek!.seconds : resumeAt
            if smartAudio, song.localFile == nil {
                LineHealthStore.shared.record(
                    line: song.platform.rawValue, success: false,
                    latencyMS: nil)
                // Smart fallback ladder: fresh address at the
                // picked tier first (a cached address can be
                // dead on arrival), then each lower tier. A
                // lower tier that plays always beats reporting
                // a dead song at the picked tier.
                // Deduplicated ladder: master / Hi-Res /
                // lossless ask the lines for the same stream,
                // so the whole chain runs once per real tier,
                // then 320k, then 128k.
                let ladder = SmartAudioEngine.fallbackLadder(from: quality)
                let nextStep = fresh ? fallbackStep + 1 : fallbackStep
                if nextStep < ladder.count {
                    await start(song, resumeAt: retryResume, autoplay: autoplay,
                                countPlay: countPlay, loadLyrics: loadLyrics,
                                fresh: true, crossOnly: crossOnly,
                                qualityOverride: ladder[nextStep],
                                fallbackStep: nextStep,
                                nativeFallbackDone: nativeFallbackDone,
                                recoveryToken: recoveryToken,
                                offlineWait: offlineWait)
                    return
                }
                // Same-song lines exhausted at the last tier:
                // one final fresh attempt on the song's own
                // line before reporting failure.
                if crossOnly, !nativeFallbackDone, song.localFile == nil {
                    await start(song, resumeAt: retryResume, autoplay: autoplay,
                                countPlay: countPlay, loadLyrics: loadLyrics,
                                fresh: true, crossOnly: false,
                                qualityOverride: ladder.last,
                                fallbackStep: ladder.count - 1,
                                nativeFallbackDone: true,
                                recoveryToken: recoveryToken,
                                offlineWait: offlineWait)
                    return
                }
            } else {
                // One silent fresh retry: a cached address can be dead
                // on arrival, and that must not read as a dead song.
                if !fresh, !crossOnly, song.localFile == nil {
                    await start(song, resumeAt: retryResume, autoplay: autoplay, countPlay: countPlay, loadLyrics: loadLyrics, fresh: true, recoveryToken: recoveryToken, offlineWait: offlineWait)
                    return
                }
                // A same-song recovery that finds nothing must not
                // strand the song: fall back to a fresh address on
                // its own line before reporting failure.
                if crossOnly, song.localFile == nil {
                    await start(song, resumeAt: retryResume, autoplay: autoplay, countPlay: countPlay, loadLyrics: loadLyrics, fresh: true, recoveryToken: recoveryToken, offlineWait: offlineWait)
                    return
                }
            }
            consecutiveStartFailures += 1
            // A dead song must not strand background playback
            // paused on an error nobody sees: skip it. Only a
            // queue that keeps failing (or nowhere to go) stops.
            if previousSongID == song.id, recoveryToken == nil,
               !countPlay, let av, av.rate != 0,
               av.currentItem?.status != .failed {
                // Tier/source switch failed but the song itself
                // is still sounding: keep it, restore its badge,
                // and say so plainly instead of skipping away.
                starting = false
                isLoading = false
                lyricsLoading = false
                resolvedQuality = previousResolvedQuality
                actualKbps = previousKbps
                activeQuality = previousActiveQuality
                isPlaying = wantsPlay
                // Same generation bump as the offline
                // keep-playing path: rebind the sounding
                // deck's observers or they go dead.
                if let item = av.currentItem {
                    watch(item, generation: generation)
                }
                SodaDiagnostics.shared.record(
                    category: "播放",
                    message: "switch failed: \(error.localizedDescription)")
                self.error = "切换没有成功，继续播放当前歌曲"
                updateNowPlaying()
                return
            }
            if wantsPlay, countPlay || recoveryToken != nil,
               queue.count > 1, !repeatOne,
               consecutiveStartFailures < min(queue.count, 5) {
                starting = false
                next(auto: true)
                return
            }
            av?.pause()
            isLoading = false; isPlaying = false; wantsPlay = false; lyricsLoading = false; starting = false
            endStallAssertion()
            // Detail (sanitized) goes to diagnostics only; the
            // listener gets a plain sentence with no internal
            // wording, addresses, or parameters.
            SodaDiagnostics.shared.record(
                category: "播放",
                message: "start failed: \(error.localizedDescription)")
            self.error = "这首歌暂时放不了，换一首试试"
            updateNowPlaying()
        }
    }

    /// Seek the exact player/item pair this start installed.
    /// The old version sought whatever `av` happened to hold
    /// (a newer song, after a superseding start) and, when
    /// `av` was nil, never resumed its continuation at all,
    /// hanging the start forever. Now the pair and the start
    /// generation are re-checked at every boundary, the
    /// continuation is resumed exactly once by whichever of
    /// callback, timeout, or cancellation lands first, and
    /// the result says whether the seek actually landed.
    private func seekPrecise(player: AVPlayer, item: AVPlayerItem,
                             to seconds: Double,
                             generation: Int) async -> Bool {
        guard seconds.isFinite, seconds >= 0 else { return false }
        func stillBound() -> Bool {
            !Task.isCancelled
                && generation == startGeneration
                && av === player
                && player.currentItem === item
        }
        for _ in 0..<15 {
            if item.status == .readyToPlay { break }
            if item.status == .failed { return false }
            guard stillBound() else { return false }
            do {
                try await Task.sleep(nanoseconds: 100_000_000)
            } catch {
                return false
            }
        }
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        for _ in 0..<3 {
            guard stillBound() else { return false }
            let ok = await seekOnce(player: player, item: item, to: target)
            guard stillBound() else { return false }
            let now = player.currentTime().seconds
            if ok && now.isFinite && abs(now - seconds) < 1.5 { return true }
            do {
                try await Task.sleep(nanoseconds: 200_000_000)
            } catch {
                return false
            }
        }
        return false
    }

    /// One seek attempt whose continuation cannot hang: a
    /// missing callback is covered by the timeout, a cancelled
    /// task resumes immediately, and a superseded item is
    /// never sought in the first place.
    private func seekOnce(player: AVPlayer, item: AVPlayerItem,
                          to target: CMTime) async -> Bool {
        let box = SeekContinuationBox()
        let timeout = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            box.resume(returning: false)
        }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                box.install(continuation)
                guard !box.isFinished else {
                    timeout.cancel()
                    return
                }
                guard player.currentItem === item else {
                    timeout.cancel()
                    box.resume(returning: false)
                    return
                }
                player.seek(to: target, toleranceBefore: .zero,
                            toleranceAfter: .zero) { finished in
                    timeout.cancel()
                    box.resume(returning: finished)
                }
            }
        } onCancel: {
            timeout.cancel()
            box.resume(returning: false)
        }
    }
    private func applyEQ(to item: AVPlayerItem) async -> Bool {
        // Attach before install only. A late audioMix mutation
        // can rebuild the render chain and strand a ready item.
        await AudioEQ.attach(to: item, state: eqState)
        return item.audioMix != nil
    }
    /// EQ before install, capped: attaching an audioMix
    /// mid-playback rebuilds the audio chain and can leave
    /// the item waiting forever (build 206 spun silent).
    /// If track loading is slow, install plain and never
    /// attach late; sound first, EQ only when it is ready
    /// before the first sound.
    private func applyEQBeforeInstall(to item: AVPlayerItem) async {
        let gate = EQAttachRace()
        let attached = await withCheckedContinuation { continuation in
            gate.install(continuation)
            let attachTask = Task { @MainActor [weak self] in
                guard let self else {
                    gate.finish(attached: false, timedOut: false)
                    return
                }
                let result = await self.applyEQ(to: item)
                gate.finish(attached: result, timedOut: false)
            }
            gate.setAttachTask(attachTask)
            let timeoutTask = Task {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
                gate.finish(attached: false, timedOut: true)
            }
            gate.setTimeoutTask(timeoutTask)
        }
        if !attached, gate.didTimeout, item.audioMix == nil {
            SodaDiagnostics.shared.record(
                category: "播放耗时",
                message: "EQ 音轨准备超过 200ms，跳过本曲 EQ 挂载以优先出声")
        }
    }
    /// Bind observers to one item of one start generation.
    /// Callbacks re-check both identities, so an observer
    /// left over from a superseded start (or a previous deck)
    /// can never advance, recover, or publish over the song
    /// now playing. Generation is nil only for the mix
    /// handoff, which does not bump the start generation.
    /// Drop every cached route to this song after its item
    /// died: resolved addresses and the remembered identity
    /// entry alike, so recovery cannot be handed the same
    /// dead address or the same wrong remembered match.
    private func invalidateResolveCache(song: Song) {
        resolver.invalidateCache(song: song)
        Task {
            await IdentityCache.shared.evict(
                name: song.name, artist: song.artist,
                durationMS: song.durationMS, songs: [song])
        }
    }

    private func watch(_ item: AVPlayerItem, generation: Int? = nil) {
        let boundGeneration = generation ?? startGeneration
        if let observer { observerPlayer?.removeTimeObserver(observer) }
        observerPlayer = av
        observer = av?.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self, weak item] time in
            Task { @MainActor in
                guard let self, !self.starting, let item,
                      boundGeneration == self.startGeneration,
                      self.av?.currentItem === item else { return }
                let now = time.seconds.isFinite ? time.seconds : 0
                // Position only advances once the new item is
                // actually producing playback time; this is a
                // more reliable end-to-end "first sound" marker
                // than AVPlayer's timeControlStatus alone.
                if now > 0.05, let requestedAt = self.pendingAudibleStartAt {
                    let totalMilliseconds = Int(
                        Date().timeIntervalSince(requestedAt) * 1000)
                    if totalMilliseconds >= 800 {
                        SodaDiagnostics.shared.record(
                            category: "播放耗时",
                            message: "点歌到开始出声耗时 \(totalMilliseconds)ms")
                    }
                    self.pendingAudibleStartAt = nil
                }
                // The lyric cursor follows at observer rate; the
                // published position (and the page it re-renders)
                // stays on its half-second cadence.
                self.refreshActiveLyric(at: now)
                if abs(now - self.lastPositionPublish) >= 0.45 || now < self.lastPositionPublish {
                    self.position = now
                    self.positionStamp = Date()
                    self.lastPositionPublish = now
                }
                if let d = self.av?.currentItem?.duration.seconds, d.isFinite, d > 0 {
                    // A stream can report a wildly wrong duration
                    // (remaining time then reads nonsense); the
                    // catalog length wins unless they roughly agree.
                    let catalog = Double(self.current?.durationMS ?? 0) / 1000
                    if catalog <= 0 || abs(d - catalog) <= max(10, catalog * 0.1) {
                        self.duration = d
                    } else {
                        self.duration = catalog
                    }
                    // A stream far shorter than the catalog song
                    // is a preview or truncated address: left
                    // alone it "ends" halfway and the queue
                    // cuts to the next track. Catch it while
                    // there is still song left and re-resolve
                    // through the same-song lines instead.
                    if catalog > 60, d < catalog - 20, d < catalog * 0.8,
                       now >= 2, now < d - 3, self.wantsPlay,
                       !self.recovering, !self.mixing,
                       self.current?.localFile == nil,
                       let songID = self.current?.id,
                       self.shortStreamRecoverySongID != songID {
                        if let seen = self.shortStreamSeen, seen.songID == songID {
                            if Date().timeIntervalSince(seen.at) >= 3 {
                                self.shortStreamSeen = nil
                                self.shortStreamRecoverySongID = songID
                                self.recoverPlayback(reason: nil, cross: true)
                            }
                        } else {
                            self.shortStreamSeen = (songID, Date())
                        }
                    } else if self.shortStreamSeen != nil {
                        self.shortStreamSeen = nil
                    }
                }
                if self.recoveryAttempts > 0, self.recoveryResumePosition >= 0,
                   now >= self.recoveryResumePosition + 15 {
                    self.recoveryAttempts = 0
                    self.recoveryResumePosition = -1
                }
                // Intent, not instantaneous rate: a stall zeroes
                // the rate, and flipping isPlaying there made the
                // UI (and every isPlaying gate) treat a buffering
                // song as paused.
                if self.isPlaying != self.wantsPlay { self.isPlaying = self.wantsPlay }
                if (self.duration > 0 && abs(self.duration - self.publishedDuration) > 0.5)
                    || self.publishedPlaying != self.isPlaying {
                    self.publishProgress()
                }
                self.publishLyricIfChanged()
                self.savePlaybackPosition()
                self.maybePrepareNext()
                self.maybeBeginMix()
                self.maybePrefetchNext()
            }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.av?.currentItem === item,
                      boundGeneration == self.startGeneration else { return }
                // During a mix the handoff owns the advance, but
                // record the end: an aborted mix must still move
                // to the next song instead of sitting in silence.
                if self.mixing { self.mixOldEnded = true; return }
                // A truncated or preview stream reaches its own
                // end halfway through the catalog song. That is a
                // dropped stream, not a finished song: re-resolve
                // and resume here instead of cutting to the next
                // track. Only after recovery is exhausted does
                // the queue move on, so background playback does
                // not sit dead on a song that will not complete.
                let rawEndedAt = item.currentTime().seconds
                let endedAt = rawEndedAt.isFinite ? max(rawEndedAt, self.position) : self.position
                let catalog = Double(self.current?.durationMS ?? 0) / 1000
                if catalog > 0,
                   catalog - endedAt > 15, endedAt < catalog * 0.92 {
                    if self.recoveryAttempts < 3 {
                        self.recoverPlayback(reason: nil)
                    } else {
                        self.next(auto: true)
                    }
                    return
                }
                self.next(auto: true)
            }
        }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self, weak item] note in
            let reason = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor in
                guard let self, let item, self.av?.currentItem === item,
                      boundGeneration == self.startGeneration,
                      self.mixing != true else { return }
                // The address died in the player (403 / expired
                // token): evict it from the resolve cache so
                // recovery cannot be handed the same corpse.
                if let song = self.current {
                    self.invalidateResolveCache(song: song)
                }
                // A mid-song drop (expired address, dead CDN node)
                // re-resolves fresh and resumes at the same spot;
                // only exhausted attempts surface as an error.
                self.recoverPlayback(reason: reason)
            }
        }
        if let stallObserver { NotificationCenter.default.removeObserver(stallObserver) }
        stallObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self, weak item] _ in
            Task { @MainActor in
                guard let self, let item, self.av?.currentItem === item,
                      boundGeneration == self.startGeneration,
                      self.wantsPlay else { return }
                self.isLoading = true
                self.playAtRate()
            }
        }
        timeControlObservation?.invalidate()
        timeControlObservation = av?.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor in
                // Identity first: a previous deck reporting
                // "waiting" must not spin the new song.
                guard let self, self.av === player,
                      boundGeneration == self.startGeneration
                else { return }
                if status == .waitingToPlayAtSpecifiedRate {
                    if self.wantsPlay {
                        self.isLoading = true
                        self.holdStallAssertion()
                    }
                } else if status == .playing {
                    if !self.starting { self.isLoading = false }
                } else if status == .paused {
                    // Paused clears the spinner only when the
                    // buffer is healthy; a stall-then-pause with
                    // an empty buffer keeps the honest spinner.
                    if !self.starting,
                       player.currentItem?.isPlaybackLikelyToKeepUp ?? false {
                        self.isLoading = false
                    }
                }
            }
        }
        statusObservation?.invalidate()
        // .initial matters after a mix handoff: an item that
        // already failed during the fade would otherwise never
        // report, and playback would sit dead on the new song.
        statusObservation = item.observe(\.status, options: [.initial, .new]) { [weak self, weak item] observed, _ in
            if observed.status == .readyToPlay,
               observed.isPlaybackLikelyToKeepUp {
                Task { @MainActor in
                    guard let self, let item,
                          self.av?.currentItem === item,
                          boundGeneration == self.startGeneration
                    else { return }
                    if !self.starting { self.isLoading = false }
                }
                return
            }
            guard observed.status == .failed else { return }
            let reason = observed.error?.localizedDescription
            Task { @MainActor in
                guard let self, let item, self.av?.currentItem === item,
                      boundGeneration == self.startGeneration,
                      self.mixing != true else { return }
                if let song = self.current {
                    self.invalidateResolveCache(song: song)
                }
                self.recoverPlayback(reason: reason)
            }
        }
    }

    private func startStallWatchdog() {
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.stallWatchdogTick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        stallWatchdogTimer = timer
    }
    private func stallWatchdogTick() {
        // A song deferred while offline revives as soon as a
        // network path returns, without burning attempts or
        // needing the listener to notice and tap again.
        if let deferred = offlineRecovery, !networkOffline,
           !offlineModeOn {
            offlineRecovery = nil
            if wantsPlay, current?.id == deferred.songID, !recovering {
                recoverPlayback(reason: nil, cross: deferred.cross)
            }
        }
        // The assertion bridges silent gaps only. Renewing it
        // every twenty seconds for a whole song, while audio is
        // already sounding and protecting the process, is the
        // kind of background-task abuse that ends with the
        // process being killed anyway.
        if wantsPlay, starting || recovering || mixing
            || (av?.rate ?? 0) == 0 {
            holdStallAssertion()
        }
        // The system player owns its own buffering and
        // recovery; the line watchdog must not read the
        // stale deck under it as a stall.
        if current?.isAppleMusic == true {
            lastAdvancePosition = position
            lastAdvanceAt = Date(); lastStallTickAt = Date()
            return
        }
        guard wantsPlay, interruptionBeganAt == nil else {
            // Paused by the listener or held by a system
            // interruption: never nudge or re-resolve, and keep
            // the baseline fresh so resuming is not read as a
            // stall that already lasted the whole interruption.
            if !wantsPlay {
                endStallAssertion()
                // Nothing is buffering toward playback
                // while intent is off; a spinner left over
                // from a stall/interruption must not stick.
                if !starting, !launchPending { isLoading = false }
            }
            lastAdvancePosition = position; lastAdvanceAt = Date(); lastStallTickAt = Date()
            return
        }
        guard !starting, !launchPending, !recovering, !mixing,
              let av, let item = av.currentItem, item.status != .failed else {
            // A resolve that takes over ten seconds must not be
            // read as a ten-second stall the moment it lands:
            // that fired an instant recovery over the just
            // started song and burned the attempt budget.
            lastAdvancePosition = position; lastAdvanceAt = Date(); lastStallTickAt = Date()
            return
        }
        let raw = av.currentTime().seconds
        let now = raw.isFinite ? raw : position
        if isPlaying != wantsPlay { isPlaying = wantsPlay }
        checkStall(at: now, item: item)
    }
    /// Hold (and keep renewing) a background assertion for as
    /// long as playback intent is on. One assertion only buys
    /// about half a minute; the watchdog renews it well before
    /// expiry, so a silent stall, a seam resolve or a recovery
    /// in the background still has a live process to run in
    /// instead of being suspended and never coming back.
    private func holdStallAssertion() {
        if stallAssertion != .invalid,
           Date().timeIntervalSince(stallAssertionAt) < 20 { return }
        let old = stallAssertion
        var identifier: UIBackgroundTaskIdentifier = .invalid
        identifier = UIApplication.shared.beginBackgroundTask(withName: "soda-stall") { [weak self] in
            UIApplication.shared.endBackgroundTask(identifier)
            Task { @MainActor in
                guard let self, self.stallAssertion == identifier else { return }
                self.stallAssertion = .invalid
                if self.wantsPlay { self.holdStallAssertion() }
            }
        }
        stallAssertion = identifier
        stallAssertionAt = Date()
        if old != .invalid { UIApplication.shared.endBackgroundTask(old) }
    }
    private func endStallAssertion() {
        if stallAssertion != .invalid {
            UIApplication.shared.endBackgroundTask(stallAssertion)
            stallAssertion = .invalid
        }
    }

    /// Stall watchdog: intent to play + ready item + position not
    /// advancing. A short stall just gets a play nudge (the deep
    /// buffer usually refills); a long one re-resolves fresh.
    private func checkStall(at now: Double, item: AVPlayerItem) {
        // A long gap between ticks means the process was
        // suspended, not that the stream stalled: reset the
        // baseline instead of firing an instant re-resolve
        // (which could fail or land on a different stream).
        let tickGap = Date().timeIntervalSince(lastStallTickAt)
        lastStallTickAt = Date()
        if tickGap > 5 {
            // The process was suspended and just woke: if intent
            // is still to play, sound again right away instead
            // of sitting paused until the listener notices.
            lastAdvancePosition = now; lastAdvanceAt = Date()
            if wantsPlay, av?.rate == 0 {
                recoverAudio(); playAtRate(); holdStallAssertion()
            }
            return
        }
        guard wantsPlay, !recovering, !mixing, item.status != .failed else {
            lastAdvancePosition = now; lastAdvanceAt = Date()
            return
        }
        if abs(now - lastAdvancePosition) >= 0.25 {
            lastAdvancePosition = now; lastAdvanceAt = Date()
            if isLoading { isLoading = false }
            // Sounding again: background audio protects the
            // process now, the silent-gap assertion can go.
            endStallAssertion()
            return
        }
        let stalledFor = Date().timeIntervalSince(lastAdvanceAt)
        let nearEnd = duration > 0 && duration - now < 2
        guard !nearEnd else { return }
        let thresholds = smartAudio
            ? SmartAudioEngine.stallThresholds(
                recoveryAttempts: recoveryAttempts)
            : (nudge: 3.0, recover: 10.0)
        if stalledFor >= thresholds.nudge {
            isLoading = true
            holdStallAssertion()
            if Date().timeIntervalSince(lastNudgeAt) >= thresholds.nudge {
                lastNudgeAt = Date()
                recoverAudio()
                playAtRate()
            }
        }
        if stalledFor >= thresholds.recover {
            lastAdvanceAt = Date()
            recoverPlayback(reason: nil)
        }
    }

    /// Re-resolve the current song fresh and resume where it
    /// dropped. Bounded attempts with the position preserved;
    /// a song that keeps dying finally reports instead of looping.
    private func recoverPlayback(reason: String?, cross: Bool = false) {
        guard let song = current, wantsPlay else {
            if !wantsPlay { isLoading = false }
            return
        }
        if recovering {
            // Queue with the song it belongs to. If the
            // listener switches songs while this recovery runs,
            // the queued failure transfers to that new song
            // instead of being dropped with the old one.
            if let queued = pendingRecovery, queued.songID == song.id {
                pendingRecovery = (song.id, cross || queued.cross)
            } else {
                pendingRecovery = (song.id, cross)
            }
            return
        }
        // No network: do not burn attempts or skip the queue.
        // The watchdog revives this song when a path returns;
        // the listener's offline switch instead stops here
        // with a plain explanation.
        if resolveBlockedOffline, !song.hasLocalFile {
            if offlineModeOn {
                isLoading = false; isPlaying = false; wantsPlay = false
                error = "离线模式下只能播放已下载或已缓存的歌曲"
                updateNowPlaying()
            } else {
                offlineRecovery = (song.id, cross)
                isLoading = true
                holdStallAssertion()
            }
            return
        }
        guard recoveryAttempts < 3 else {
            // A song that keeps dying must not strand playback
            // paused, least of all in the background where nobody
            // sees it: move on. Only a one-song queue (or repeat
            // one) has nowhere to go and reports instead.
            if queue.count > 1, !repeatOne {
                recoveryAttempts = 0; recoveryResumePosition = -1
                next(auto: true)
            } else {
                endStallAssertion()
                isPlaying = false; wantsPlay = false; isLoading = false
                if let reason {
                    SodaDiagnostics.shared.record(
                        category: "播放",
                        message: "recovery exhausted: \(reason)")
                }
                error = "这首歌暂时放不了，换一首试试"
                updateNowPlaying()
            }
            return
        }
        recoveryAttempts += 1
        holdStallAssertion()
        startTask?.cancel()
        recovering = true
        recoveryGeneration += 1
        let token = recoveryGeneration
        let generationAtStart = startGeneration
        isLoading = true
        let live = av?.currentTime().seconds ?? 0
        let resume = live.isFinite && live > position ? live : position
        recoveryResumePosition = resume
        let attempt = recoveryAttempts
        // Re-resolving the same line after it handed over a
        // preview or truncated stream just returns the same
        // short address, and the song dies at the same spot
        // until attempts run out and the queue skips. The
        // second attempt (and any short-stream recovery) goes
        // through the same-song lines for a full stream.
        let useCross = cross || attempt >= 2
        Task { @MainActor [weak self] in
            guard let self else { return }
            let backgroundAssertion = self.beginBackgroundAssertion()
            defer { self.endBackgroundAssertion(backgroundAssertion) }
            // Small backoff so a flapping network is not hammered.
            try? await Task.sleep(nanoseconds: UInt64(attempt) * 800_000_000)
            // Superseded while waiting (listener switched or
            // replayed, tier/source changed): this recovery
            // owns nothing any more and touches nothing. The
            // superseding start already cleared the flags.
            guard token == self.recoveryGeneration else { return }
            guard self.current?.id == song.id,
                  self.startGeneration == generationAtStart else {
                self.recovering = false
                return
            }
            guard self.wantsPlay else {
                // Paused during the backoff: a deliberate pause,
                // not a dead song. Leave it paused, visibly.
                self.recovering = false
                self.isLoading = false
                self.updateNowPlaying()
                return
            }
            let recoveryTier = self.smartAudio
                ? SmartAudioEngine.recoveryQuality(
                    picked: self.quality, attempt: attempt)
                : self.quality
            await self.start(song, resumeAt: resume, autoplay: true, countPlay: false, loadLyrics: false, fresh: true, crossOnly: useCross, qualityOverride: recoveryTier, fallbackStep: max(attempt - 1, 0), recoveryToken: token, offlineWait: true)
            // Only the owning recovery clears state and drains
            // the queue; a superseded one returns silently
            // because the listener's newer start is in charge.
            guard token == self.recoveryGeneration else { return }
            self.recovering = false
            if self.current?.id == song.id {
                self.lastAdvancePosition = self.position
                self.lastAdvanceAt = Date(); self.lastStallTickAt = Date()
            }
            if let queued = self.pendingRecovery {
                self.pendingRecovery = nil
                // Transfer, do not drop: the queued failure may
                // belong to the song the listener switched to
                // while this recovery was running. Revive it
                // when it is still current and still broken;
                // a song already sounding needs no recovery.
                let catalog = Double(self.current?.durationMS ?? 0) / 1000
                let endedEarly = catalog > 0 && catalog - self.position > 15
                    && self.duration > 0 && self.position >= self.duration - 2
                let itemFailed = self.av?.currentItem?.status == .failed
                let silent = self.wantsPlay && (self.av?.rate ?? 0) == 0
                    && self.isLoading && !self.starting
                if self.current?.id == queued.songID, self.wantsPlay,
                   itemFailed || endedEarly || silent {
                    self.recoverPlayback(reason: nil, cross: queued.cross)
                }
            }
        }
    }

    private func upcomingSong() -> Song? {
        guard let current, queue.count > 1 else { return nil }
        if let plannedNextID, plannedNextID != current.id,
           let planned = queue.first(where: { $0.id == plannedNextID }) { return planned }
        let next: Song
        if shuffle {
            let others = queue.filter { $0.id != current.id }
            let recent = Set(shuffleHistory.suffix(max(queue.count - 2, 0)))
            next = others.filter { !recent.contains($0.id) }.randomElement()
                ?? others.randomElement() ?? current
        } else if let idx = queue.firstIndex(
            where: { $0.id == current.id }) {
            next = queue[(idx + 1) % queue.count]
        } else {
            // Current is not in this queue (queue replaced
            // around it): the next song is the first one,
            // not the second.
            next = queue[0]
        }
        plannedNextID = next.id
        return next
    }
    /// Drop the planned / prepared next deck and its staged
    /// file. The deck currently playing is never touched.
    private func clearPreparedNext(
        preservingPlanned: Bool = false
    ) {
        prepareTask?.cancel(); prepareTask = nil
        prepareTaskID = nil
        prefetchTask?.cancel(); prefetchTask = nil
        prefetchTaskID = nil
        prefetchedID = nil
        // A prepared deck must never keep sounding after
        // being dropped (mix hand-back, queue change).
        preparedNextPlayer?.pause()
        preparedNextID = nil; preparedNextItem = nil; preparedNextPlayer = nil
        preparedLoader?.invalidate(); preparedLoader = nil
        if !preservingPlanned { plannedNextID = nil }
        if let preparedFileURL, preparedFileURL != activeStagedFileURL {
            try? FileManager.default.removeItem(at: preparedFileURL)
        }
        preparedFileURL = nil
    }
    /// After a queue edit, keep the planned next (and its
    /// prepared deck) when it is still the next song, and
    /// drop both only when the edit actually changed what
    /// plays next. Clearing unconditionally lost the
    /// shuffle pick / explicit play-next on every edit and
    /// re-rolled or skipped the song that was coming.
    private func refreshPreparedAfterQueueChange() {
        guard let current, queue.count > 1,
              let idx = queue.firstIndex(
                where: { $0.id == current.id })
        else {
            clearPreparedNext()
            return
        }
        let expectedID: String?
        if shuffle {
            expectedID = plannedNextID.flatMap { id in
                id != current.id
                    && queue.contains { $0.id == id } ? id : nil
            }
        } else {
            expectedID = queue[(idx + 1) % queue.count].id
        }
        if let expectedID, preparedNextID == expectedID {
            plannedNextID = expectedID
            return
        }
        let keepPlanned = shuffle ? expectedID : nil
        clearPreparedNext()
        plannedNextID = keepPlanned
    }
    private func stagedDirectory() -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("automix-stage", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    /// Remove staged files that are neither prepared nor playing.
    private func cleanupStagedFiles() {
        let keep = Set([preparedFileURL, activeStagedFileURL].compactMap { $0?.lastPathComponent })
        let dir = stagedDirectory()
        for name in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        where !keep.contains(name) {
            try? FileManager.default.removeItem(at: dir.appendingPathComponent(name))
        }
    }
    /// Download the resolved address to a local staged file.
    /// Returns nil on any failure; the seam then advances the
    /// plain way instead of mixing into a stream that stalls.
    private func stageFile(song: Song, from url: URL) async -> URL? {
        if url.isFileURL { return url }
        var request = URLRequest(url: url, timeoutInterval: 180)
        for (field, value) in StreamCache.headers(for: url) {
            request.setValue(value, forHTTPHeaderField: field)
        }
        guard let (tmp, response) = try? await URLSession.shared.download(for: request) else {
            return nil
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
        // An error page long enough to pass the byte floor
        // is still not a song, and staging it would adopt
        // it into the cache as a complete entry.
        guard StreamCache.isPlayableMIME(response.mimeType) else {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
        let bytes = (try? FileManager.default.attributesOfItem(
            atPath: tmp.path)[.size] as? NSNumber)?.int64Value ?? 0
        let minimum: Int64 = song.durationMS > 0
            ? max(300_000, Int64(song.durationMS / 1000) * 8_000)
            : 300_000
        guard bytes >= minimum else {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
        let allowed = Set(["mp3", "flac", "m4a", "aac", "ogg", "wav", "ape"])
        var ext = url.pathExtension.lowercased()
        if !allowed.contains(ext) {
            switch (response.mimeType ?? "").lowercased() {
            case "audio/flac", "audio/x-flac": ext = "flac"
            case "audio/mp4", "audio/x-m4a": ext = "m4a"
            case "audio/aac": ext = "aac"
            case "audio/ogg": ext = "ogg"
            case "audio/wav", "audio/x-wav": ext = "wav"
            default: ext = "mp3"
            }
        }
        let safeID = song.id.components(
            separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
        let dest = stagedDirectory().appendingPathComponent(
            "\(song.platform.rawValue)-\(safeID.isEmpty ? "song" : safeID)-\(UUID().uuidString.prefix(8)).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        do {
            try FileManager.default.moveItem(at: tmp, to: dest)
            return dest
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            return nil
        }
    }
    /// Prepare the incoming deck early: resolve the next song
    /// and stage it to a local file while this one still has
    /// time left, so the handover never waits on the network.
    /// A paused stream deck does not pre-buffer (readyToPlay is
    /// metadata only), which is exactly where the seam paused.
    private func maybePrepareNext() {
        let lead = Double(max(NativeSourceConfig.current.preresolveLeadSeconds, 120))
        guard !resolveBlockedOffline, !launchPending, !starting,
              current?.isAppleMusic != true,
              wantsPlay, isPlaying, !repeatOne, !sleepAfterCurrent, duration > 20,
              duration - position <= lead,
              duration - position > 9,
              // Staging must not starve the song playing now:
              // start early only once it is safely buffered, or
              // inside the last stretch either way.
              bufferedAhead() >= 15
                || (duration - position <= 45
                    && UIApplication.shared.applicationState == .active),
              let nextSong = upcomingSong(), nextSong.id != current?.id,
              !nextSong.isAppleMusic,
              preparedNextID != nextSong.id, prepareTask == nil,
              // A next song that just failed to resolve is not
              // retried on every time-observer tick.
              !(prepareFailedID == nextSong.id
                && Date().timeIntervalSince(prepareFailedAt) < 30)
        else { return }
        preparedNextID = nextSong.id
        let quality = quality
        let taskID = UUID()
        prepareTaskID = taskID
        prepareTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.prepareTaskID == taskID {
                    self.prepareTask = nil
                    self.prepareTaskID = nil
                }
            }
            guard let stream = try? await resolver.resolveDetailed(song: nextSong, token: quality.rawValue) else {
                // Only the attempt that still owns the slot may
                // clear it or record the failure throttle.
                if prepareTaskID == taskID,
                   preparedNextID == nextSong.id {
                    preparedNextID = nil
                    prepareFailedID = nextSong.id
                    prepareFailedAt = Date()
                }
                return
            }
            guard !Task.isCancelled, prepareTaskID == taskID,
                  preparedNextID == nextSong.id,
                  current?.id != nextSong.id else { return }
            let url = stream.url
            let actual = Quality(rawValue: stream.actualToken) ?? quality
            var playURL = url
            var staged: URL?
            if !url.isFileURL {
                // The next song is downloaded whole ahead of the
                // seam; if that fails the prepared deck still
                // plays through the stream cache, never a bare
                // stream that stalls at the switch.
                staged = await stageFile(song: nextSong, from: url)
                guard !Task.isCancelled, prepareTaskID == taskID,
                      preparedNextID == nextSong.id,
                      current?.id != nextSong.id else {
                    if let staged { try? FileManager.default.removeItem(at: staged) }
                    return
                }
                if let staged {
                    playURL = staged
                    StreamCache.adopt(
                        file: staged, songID: nextSong.id,
                        tier: actual.rawValue,
                        identity: Self.cacheIdentity(
                            for: nextSong, actualTier: actual,
                            kbps: stream.kbps))
                }
            }
            let made = makeItem(
                url: playURL, song: nextSong, tier: actual,
                identity: Self.cacheIdentity(
                    for: nextSong, actualTier: actual,
                    kbps: stream.kbps))
            let item = made.item
            await applyEQBeforeInstall(to: item)
            guard !Task.isCancelled, prepareTaskID == taskID,
                  preparedNextID == nextSong.id,
                  current?.id != nextSong.id else {
                made.loader?.invalidate()
                if let staged { try? FileManager.default.removeItem(at: staged) }
                return
            }
            let deck = AVPlayer(playerItem: item)
            deck.automaticallyWaitsToMinimizeStalling = false
            deck.volume = 0
            // Replacing a deck releases the old one instead of
            // leaking its loader pin and staged file.
            if preparedLoader !== made.loader {
                preparedLoader?.invalidate()
            }
            if let oldStaged = preparedFileURL, oldStaged != staged,
               oldStaged != activeStagedFileURL {
                try? FileManager.default.removeItem(at: oldStaged)
            }
            preparedNextItem = item
            preparedNextPlayer = deck
            preparedQuality = actual
            preparedLoader = made.loader
            preparedFileURL = staged
            cleanupStagedFiles()
        }
    }
    private func maybeBeginMix() {
        guard autoMix, isPlaying, wantsPlay, !launchPending, !starting,
              current?.isAppleMusic != true,
              !resolveBlockedOffline || preparedLoader == nil,
              !repeatOne, !sleepAfterCurrent, !mixing, duration > 20,
              let fromID = current?.id, mixAttemptedFromID != fromID else { return }
        let remaining = duration - position
        guard remaining > 0.5, remaining <= 8, let nextSong = upcomingSong(), let old = av else { return }
        // Only a prepared, playable incoming deck may mix.
        // If it is not ready, do not enter mixing at all:
        // the plain end-of-song advance hands over (and
        // start() reuses the prepared deck if it lands by
        // then), so playback never sits paused waiting.
        guard preparedNextID == nextSong.id, let item = preparedNextItem,
              let incoming = preparedNextPlayer, item.status == .readyToPlay,
              preparedFileURL != nil || item.isPlaybackLikelyToKeepUp else { return }
        mixing = true
        mixOldEnded = false
        mixAttemptedFromID = fromID
        mixGeneration += 1
        let generation = mixGeneration
        let fade = remaining
        preparedNextID = nil; preparedNextItem = nil; preparedNextPlayer = nil
        plannedNextID = nil
        fadePlayer = incoming
        fadeLoader = preparedLoader; preparedLoader = nil
        let stagedFile = preparedFileURL
        preparedFileURL = nil
        mixNextSong = nextSong
        mixNextQuality = preparedQuality
        mixStagedFileURL = stagedFile
        mixTask = Task { @MainActor [weak self] in
            guard let self else { return }
            incoming.volume = 0
            incoming.rate = Float(playbackRate)
            let steps = 40
            for step in 1...steps {
                if Task.isCancelled || generation != mixGeneration { return }
                if mixOldEnded { break }
                let t = Float(step) / Float(steps)
                old.volume = effectiveVolume * sqrt(1 - t)
                incoming.volume = effectiveVolume * sqrt(t)
                try? await Task.sleep(nanoseconds: UInt64(fade / Double(steps) * 1_000_000_000))
            }
            guard !Task.isCancelled, generation == mixGeneration, mixing else { return }
            old.pause()
            av = incoming
            attachSession(to: incoming)
            fadePlayer = nil
            currentLoader?.invalidate()
            currentLoader = fadeLoader; fadeLoader = nil
            activeStagedFileURL = stagedFile
            cleanupStagedFiles()
            mixing = false
            mixOldEnded = false
            mixNextSong = nil; mixNextQuality = nil; mixStagedFileURL = nil
            current = nextSong
            if let preparedQuality {
                activeQuality = preparedQuality
                resolvedQuality = preparedQuality
                actualKbps = nil
            }
            preparedQuality = nil
            wantsPlay = true
            isPlaying = true
            isLoading = wantsPlay
                && item.status != .readyToPlay
            recoveryAttempts = 0; recoveryResumePosition = -1
            shortStreamSeen = nil; shortStreamRecoverySongID = nil
            prefetchedID = nil
            let now = incoming.currentTime().seconds
            position = now.isFinite ? now : 0
            positionStamp = Date(); lastPositionPublish = position
            lastAdvancePosition = position; lastAdvanceAt = Date()
            lyrics = SodaLyrics(); lyricsLoading = true; activeLyricIndex = nil; publishedLyric = nil
            duration = Double(nextSong.durationMS) / 1000
            applyVolume()
            playAtRate()
            onPlay?(nextSong)
            savePlaybackState()
            watch(item)
            updateNowPlaying()
            let loaded = await SearchService.lyrics(for: nextSong)
            if current?.id == nextSong.id {
                lyrics = loaded; lyricsLoading = false; publishedLyric = nil
                refreshActiveLyric(at: position)
                updateNowPlaying(); publishLyricIfChanged()
            }
        }
    }
    private var prefetchedID: String?
    private var prefetchTask: Task<Void, Never>?
    private var prefetchTaskID: UUID?
    private var prefetchFailedID: String?
    private var prefetchFailedAt = Date.distantPast
    /// Racing + cache: resolve the next song early (address lands
    /// in the persistent cache) and warm its first bytes, so the
    /// switch is instant.
    /// Seconds already buffered ahead of the playhead.
    private func bufferedAhead() -> Double {
        guard let item = av?.currentItem else { return 0 }
        let now = item.currentTime().seconds
        guard now.isFinite else { return 0 }
        var ahead = 0.0
        for value in item.loadedTimeRanges {
            let range = value.timeRangeValue
            let start = range.start.seconds, end = start + range.duration.seconds
            if start.isFinite, end.isFinite, now >= start - 1, end > now {
                ahead = max(ahead, end - now)
            }
        }
        return ahead
    }
    private func maybePrefetchNext() {
        // Only warm the next song once this one is safely buffered:
        // prefetch traffic competing with a thin buffer is itself
        // a cause of mid-song drops.
        let remaining = duration - position
        let prefetchOK = smartAudio
            ? SmartAudioEngine.shouldPrefetch(
                remainingSeconds: remaining,
                bufferedAheadSeconds: bufferedAhead(), quality: quality)
            : remaining <= Double(NativeSourceConfig.current.preresolveLeadSeconds)
                && bufferedAhead() >= 15
        // One warm-up per next song, shared with preparation:
        // a song already being staged (or already warmed) is
        // never resolved a second time for prefetch, and a
        // failed warm-up waits before retrying instead of
        // hammering on every observer tick.
        guard !resolveBlockedOffline, !launchPending, !starting,
              current?.isAppleMusic != true,
              isPlaying, duration > 0, prefetchOK,
              let nextSong = upcomingSong(), !nextSong.isAppleMusic,
              prefetchedID != nextSong.id,
              preparedNextID != nextSong.id, prefetchTask == nil,
              !(prefetchFailedID == nextSong.id
                && Date().timeIntervalSince(prefetchFailedAt) < 30)
        else { return }
        prefetchedID = nextSong.id
        let quality = quality
        let taskID = UUID()
        prefetchTaskID = taskID
        prefetchTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                if self.prefetchTaskID == taskID {
                    self.prefetchTask = nil
                    self.prefetchTaskID = nil
                }
            }
            guard let url = try? await resolver.resolve(song: nextSong, token: quality.rawValue),
                  !url.isFileURL else {
                if self.prefetchTaskID == taskID,
                   self.prefetchedID == nextSong.id {
                    self.prefetchedID = nil
                    self.prefetchFailedID = nextSong.id
                    self.prefetchFailedAt = Date()
                }
                return
            }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.setValue("bytes=0-262143", forHTTPHeaderField: "Range")
            // Hard byte cap while streaming: a server that ignores
            // Range would otherwise send the whole lossless file
            // and starve the song that is actually playing.
            guard let (bytes, _) = try? await URLSession.shared.bytes(for: req) else {
                if self.prefetchTaskID == taskID,
                   self.prefetchedID == nextSong.id {
                    self.prefetchedID = nil
                    self.prefetchFailedID = nextSong.id
                    self.prefetchFailedAt = Date()
                }
                return
            }
            var received = 0
            do {
                for try await _ in bytes {
                    if Task.isCancelled { return }
                    received += 1
                    if received >= 262_144 { break }
                }
            } catch {
                if self.prefetchTaskID == taskID,
                   self.prefetchedID == nextSong.id {
                    self.prefetchedID = nil
                    self.prefetchFailedID = nextSong.id
                    self.prefetchFailedAt = Date()
                }
                return
            }
        }
    }
    private func cancelMix(advanceIfEnded: Bool = true) {
        mixGeneration += 1
        let oldEnded = mixOldEnded
        mixOldEnded = false
        guard mixing else { return }
        mixTask?.cancel()
        mixTask = nil
        // Hand the incoming deck back to the prepared slot
        // instead of discarding the staged next song: the
        // plain seam advance then reuses it. It rewinds first,
        // because the fade already played its opening.
        if let incoming = fadePlayer, let nextSong = mixNextSong,
           nextSong.id != current?.id, preparedNextPlayer == nil,
           incoming.currentItem?.status != .failed {
            incoming.pause()
            incoming.volume = 0
            incoming.seek(to: .zero)
            preparedNextID = nextSong.id
            preparedNextItem = incoming.currentItem
            preparedNextPlayer = incoming
            preparedQuality = mixNextQuality
            preparedLoader = fadeLoader
            preparedFileURL = mixStagedFileURL
            plannedNextID = nextSong.id
        } else {
            fadePlayer?.pause()
            fadeLoader?.invalidate()
            if let staged = mixStagedFileURL,
               staged != activeStagedFileURL,
               staged != preparedFileURL {
                try? FileManager.default.removeItem(at: staged)
            }
        }
        fadePlayer = nil
        fadeLoader = nil
        mixNextSong = nil; mixNextQuality = nil; mixStagedFileURL = nil
        mixing = false
        applyVolume()
        // The outgoing song already finished under the fade and
        // its end signal was consumed by the mix: advance now or
        // playback sits silent with no event left to move it.
        // Callers that own the next action themselves (start,
        // pause, seek, interruption) pass false: advancing there
        // raced their own start and skipped a song mid-play.
        if advanceIfEnded, oldEnded, wantsPlay { next(auto: true) }
    }
    func toggle() {
        SodaHaptics.light()
        seekTask?.cancel(); seekTask = nil
        if current?.isAppleMusic == true {
            if wantsPlay {
                let live = appleMusicComputedPosition()
                SodaAppleMusic.pausePlayback()
                isPlaying = false; wantsPlay = false
                if !starting, !launchPending { isLoading = false }
                position = live
                anchorAppleMusic(at: live, playing: false)
            } else if starting || launchPending {
                // Still starting: record intent only, the
                // start honours it when it lands.
                wantsPlay = true
            } else {
                wantsPlay = true; isPlaying = true
                anchorAppleMusic(at: position, playing: true,
                                 trustDelay: 2)
                lastAdvancePosition = position
                lastAdvanceAt = Date(); lastStallTickAt = Date()
                let song = current
                let resumeAt = position
                let cued = appleMusicCuedID == song?.id
                Task { @MainActor [weak self] in
                    do {
                        if cued {
                            try await SodaAppleMusic.resumePlayback()
                        } else if let song {
                            try await SodaAppleMusic.play(
                                handle: song.handle, startAt: resumeAt)
                            self?.appleMusicCuedID = song.id
                            if let self, !self.wantsPlay {
                                SodaAppleMusic.pausePlayback()
                            }
                        }
                    }
                    catch {
                        guard let self, self.current?.isAppleMusic == true
                        else { return }
                        self.isPlaying = false; self.wantsPlay = false
                        self.error = "Apple Music 播放失败："
                            + error.localizedDescription
                        self.updateNowPlaying()
                    }
                }
            }
            positionStamp = Date(); lastPositionPublish = position
            refreshActiveLyric(at: position)
            savePlaybackPosition(force: true)
            updateNowPlaying()
            return
        }
        guard let av else {
            if starting || launchPending {
                // Resolving with no deck yet: toggle is intent
                // for the install, not a second start.
                wantsPlay.toggle()
                isPlaying = false
                updateNowPlaying()
            } else if let current {
                let resume = position
                launchStart(current, resumeAt: resume, autoplay: true, countPlay: false, loadLyrics: lyrics.lines.isEmpty)
            }
            return
        }
        if wantsPlay {
            cancelMix(advanceIfEnded: false); av.pause(); isPlaying = false; wantsPlay = false
            // While a start is resolving, pause is an intent
            // the install must honour, not a state it may
            // overwrite; the spinner stays until it lands.
            if !starting, !launchPending { isLoading = false }
            endStallAssertion()
            if !starting, !launchPending {
                let now = av.currentTime().seconds
                if now.isFinite { position = now }
            }
        } else {
            wantsPlay = true
            // While a switch resolves, the deck is still
            // the old song: resuming it would sound the
            // old song again. Intent alone is recorded;
            // the install honours it.
            isPlaying = !starting && !launchPending
                && interruptionBeganAt == nil
            lastAdvancePosition = position; lastAdvanceAt = Date(); lastStallTickAt = Date()
            recoverAudio()
            if !starting, !launchPending {
                playAtRate(); holdStallAssertion()
                if av.timeControlStatus
                    == .waitingToPlayAtSpecifiedRate
                    || av.currentItem?.status != .readyToPlay {
                    isLoading = true
                }
            }
        }
        positionStamp = Date(); lastPositionPublish = position
        refreshActiveLyric(at: position)
        savePlaybackPosition(force: true)
        updateNowPlaying()
    }
    func seek(_ rawSeconds: Double) {
        guard current != nil, rawSeconds.isFinite else { return }
        cancelMix(advanceIfEnded: false)
        mixAttemptedFromID = nil
        let ceiling = duration > 1 ? duration - 0.5 : rawSeconds
        let seconds = min(max(rawSeconds, 0), max(ceiling, 0))
        if starting || launchPending {
            // The deck on screen is still the previous song;
            // seeking it would move the wrong song and the
            // install would then overwrite this seek. Record
            // it for the installing start instead. A launch
            // that has not run yet will bump the generation
            // by one when it does.
            pendingSeek = (
                launchPending && !starting
                    ? startGeneration + 1 : startGeneration,
                seconds)
        } else if current?.isAppleMusic == true {
            SodaAppleMusic.seekPlayback(to: seconds)
            anchorAppleMusic(at: seconds, playing: wantsPlay,
                             trustDelay: 2)
        } else {
            av?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
            if wantsPlay { playAtRate(); holdStallAssertion() }
        }
        lastAdvancePosition = seconds; lastAdvanceAt = Date()
        position = seconds; positionStamp = Date(); lastPositionPublish = seconds
        refreshActiveLyric(at: seconds)
        savePlaybackPosition(force: true)
        publishProgress()
        publishLyricIfChanged()
    }
    func next(auto: Bool = false) {
        guard let current, !queue.isEmpty else { return }
        // Recorded once here, the single advance point: a song
        // that played to its end completed, a manual next is a
        // skip. Playback itself is untouched.
        SodaEventStore.shared.record(auto ? .trackCompleted : .trackSkipped,
                                     song: current, source: "player")
        if auto && sleepAfterCurrent {
            sleepAfterCurrent = false
            cancelMix(advanceIfEnded: false); av?.pause()
            if current.isAppleMusic { SodaAppleMusic.pausePlayback() }
            isPlaying = false; wantsPlay = false; isLoading = false
            updateNowPlaying(); savePlaybackPosition(force: true)
            return
        }
        if auto && repeatOne { launchStart(current, autoplay: true, offlineWait: true); return }
        // Advance to the planned song: in shuffle the prepared
        // deck was armed for that pick, and re-rolling here
        // threw it away and resolved fresh at the seam.
        let nextSong: Song
        if let upcoming = upcomingSong() {
            nextSong = upcoming
        } else if let idx = queue.firstIndex(
            where: { $0.id == current.id }) {
            nextSong = queue[(idx + 1) % queue.count]
        } else {
            // Current is not in the queue: start from the
            // first song, do not skip it.
            nextSong = queue[0]
        }
        launchStart(nextSong, autoplay: auto || wantsPlay, offlineWait: auto)
    }
    func previous() {
        guard let current, !queue.isEmpty else { return }
        if position > 3 { seek(0); return }
        // Shuffle goes back through what was actually heard.
        if shuffle {
            // Pop stale history (songs no longer queued)
            // instead of colliding with it on every tap.
            while let last = shuffleHistory.last,
                  !queue.contains(where: { $0.id == last }) {
                shuffleHistory.removeLast()
            }
            if let last = shuffleHistory.last,
               let heard = queue.first(where: { $0.id == last }) {
                launchStart(heard, autoplay: wantsPlay)
                return
            }
        }
        let prevSong: Song
        if let idx = queue.firstIndex(
            where: { $0.id == current.id }) {
            prevSong = queue[(idx - 1 + queue.count) % queue.count]
        } else {
            prevSong = queue[queue.count - 1]
        }
        launchStart(prevSong, autoplay: wantsPlay)
    }
    private func recoverAudio() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        if isPlaying { playAtRate() }
    }
    /// Everything one now-playing write publishes, as a value:
    /// a repeat call with the same song, cover and state is a
    /// no-op instead of rebuilding the dictionary and spawning
    /// another async cover fill. Elapsed time is only part of
    /// the signature while paused (the system extrapolates it
    /// from the rate while playing); the session identity is,
    /// so a fresh now-playing session always gets a full write.
    private struct NowPlayingSignature: Equatable {
        var session: ObjectIdentifier?
        var songID: String
        var name: String
        var artist: String
        var album: String
        var cover: String?
        var title: String
        var titleArtist: String
        var isPlaying: Bool
        var playbackRate: Double
        var duration: Double
        var pausedPosition: Double?
        var dynamicCover: Bool
        var liked: Bool
        var hasArtwork: Bool
        var hasAnimated: Bool
        var hasMotion: Bool
        var appActive: Bool
    }
    private var lastNowPlayingSignature: NowPlayingSignature?

    private func updateNowPlaying() {
        guard let current else { return }
        reclaimSessionIfNeeded(whilePlaying: isPlaying)
        let liked = Library.shared.isLiked(current)
        commandCenter.likeCommand.isActive = liked
        let formatted = nowPlayingTitleArtist()
        let totalForSignature = duration > 0 ? duration
            : Double(current.durationMS) / 1000
        let signature = NowPlayingSignature(
            session: nowPlayingSession.map { ObjectIdentifier($0) },
            songID: current.id, name: current.name,
            artist: current.artist, album: current.album,
            cover: current.cover, title: formatted.title,
            titleArtist: formatted.artist, isPlaying: isPlaying,
            playbackRate: playbackRate, duration: totalForSignature,
            pausedPosition: isPlaying ? nil : position,
            dynamicCover: dynamicCover, liked: liked,
            hasArtwork: artworkCache[current.id] != nil
                || CoverCache.shared.peek(current.cover, large: true) != nil
                || CoverCache.shared.peek(current.cover) != nil,
            hasAnimated: animatedCache[current.id] != nil,
            hasMotion: motionCache[current.id] != nil,
            appActive: UIApplication.shared.applicationState == .active)
        if signature == lastNowPlayingSignature,
           infoCenter.nowPlayingInfo?.isEmpty == false {
            return
        }
        lastNowPlayingSignature = signature
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: formatted.title,
            MPMediaItemPropertyArtist: formatted.artist,
            MPMediaItemPropertyAlbumTitle: current.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, duration > 0 ? min(position, duration) : position),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? playbackRate : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: playbackRate,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        publishedLyric = currentLyricLine()
        let total = duration > 0 ? duration : Double(current.durationMS) / 1000
        if total > 0 { info[MPMediaItemPropertyPlaybackDuration] = total }
        publishedDuration = total; publishedPlaying = isPlaying
        // Lock screen cover: artwork must ride in
        // the same info write, never dropped then re-added async.
        if let art = artworkCache[current.id] {
            info[MPMediaItemPropertyArtwork] = art
        } else if let img = CoverCache.shared.peek(current.cover, large: true) ?? CoverCache.shared.peek(current.cover) {
            let art = Self.makeArtwork(img)
            if artworkCache.count > 24 { artworkCache.removeAll() }
            artworkCache[current.id] = art
            info[MPMediaItemPropertyArtwork] = art
        }
        // Dynamic cover rides in this same first write, never
        // dropped and re-added: cached entries, or built now from
        // the already-cached cover image.
        if dynamicCover {
            if let cached = animatedCache[current.id] {
                for (key, value) in cached { info[key] = value }
            } else if let img = CoverCache.shared.peek(current.cover, large: true) ?? CoverCache.shared.peek(current.cover) {
                for (key, value) in animatedEntries(for: current, cover: img) {
                    info[key] = value
                }
            }
            if let motion = motionCache[current.id] {
                for (key, value) in motion { info[key] = value }
            }
        }
        infoCenter.playbackState = isPlaying ? .playing : .paused
        infoCenter.nowPlayingInfo = info
        // Cover + lock-screen dynamic cover, filled in async so
        // playback never waits on artwork.
        let song = current
        Task { @MainActor [weak self] in
            guard let self else { return }
            // Locked, a track change must not download and decode
            // a full-size cover or build animated entries: that
            // heavy work in the background is what gets the
            // process killed. Cached art still rides along; the
            // rest fills in on the next foreground write.
            let image: UIImage?
            if UIApplication.shared.applicationState == .active {
                image = await CoverCache.shared.image(for: song.cover, large: true)
            } else {
                image = CoverCache.shared.peek(song.cover, large: true)
                    ?? CoverCache.shared.peek(song.cover)
            }
            guard let image, self.current?.id == song.id else { return }
            var merged = infoCenter.nowPlayingInfo ?? info
            let art = Self.makeArtwork(image)
            if self.artworkCache.count > 24 { self.artworkCache.removeAll() }
            self.artworkCache[song.id] = art; merged[MPMediaItemPropertyArtwork] = art
            if self.dynamicCover,
               UIApplication.shared.applicationState == .active
                || self.animatedCache[song.id] != nil {
                for (key, value) in self.animatedEntries(for: song, cover: image) {
                    merged[key] = value
                }
                if let motion = self.motionCache[song.id] {
                    for (key, value) in motion { merged[key] = value }
                }
                self.startMotionLookup(for: song, cover: image)
            }
            // Refresh the lyric title at merge time so a line that
            // changed while the cover loaded is not written back.
            let formatted = self.nowPlayingTitleArtist()
            merged[MPMediaItemPropertyTitle] = formatted.title
            merged[MPMediaItemPropertyArtist] = formatted.artist
            merged[MPMediaItemPropertyAlbumTitle] = song.album
            self.publishedLyric = self.currentLyricLine()
            merged[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, self.duration > 0 ? min(self.position, self.duration) : self.position)
            merged[MPNowPlayingInfoPropertyPlaybackRate] = self.isPlaying ? playbackRate : 0.0
            merged[MPNowPlayingInfoPropertyDefaultPlaybackRate] = playbackRate
            if self.duration > 0 { merged[MPMediaItemPropertyPlaybackDuration] = self.duration }
            guard self.current?.id == song.id else { return }
            infoCenter.nowPlayingInfo = merged
        }
    }
    private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        // 512 at scale 1: the default renderer multiplies by the
        // screen scale, so a 1024 cap became a ~3072px bitmap
        // cached per song on the lock-screen path.
        let side = max(min(max(image.size.width, image.size.height), 512), 1)
        let size = CGSize(width: side, height: side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let renderer = UIGraphicsImageRenderer(size: size, format: format)
        let square = renderer.image { _ in
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let w = image.size.width * scale, h = image.size.height * scale
            image.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        }
        return MPMediaItemArtwork(boundsSize: size) { _ in square }
    }
    private var publishedDuration: Double = 0
    private var publishedPlaying: Bool?
    /// Lock-screen progress: merge elapsed + duration +
    /// rate into the existing info (artwork untouched). The system
    /// extrapolates elapsed from the rate between writes, so this
    /// only runs when duration lands, play state flips, or on seek.
    private func publishProgress() {
        guard current != nil else { return }
        if isPlaying { reclaimSessionIfNeeded(whilePlaying: true) }
        guard var info = infoCenter.nowPlayingInfo, !info.isEmpty else {
            updateNowPlaying(); return
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, duration > 0 ? min(position, duration) : position)
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? playbackRate : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = playbackRate
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        infoCenter.playbackState = isPlaying ? .playing : .paused
        infoCenter.nowPlayingInfo = info
        publishedDuration = duration; publishedPlaying = isPlaying
    }
    /// Set the rate, never playImmediately: bypassing the
    /// wait-to-minimize-stalling gate meant an emptied buffer
    /// stalled with no automatic resume (the song just sat
    /// paused), and a silent player loses background-audio
    /// protection. Setting rate puts the player in the waiting
    /// state instead: the system keeps the session alive and
    /// resumes on its own the moment data flows again.
    private func playAtRate() { av?.rate = Float(playbackRate) }

    /// Headset / lock screen / Control Center remote commands.
    /// Wired and Bluetooth headsets map one press to
    /// togglePlayPause, two presses to next, three to previous,
    /// and press-and-hold to seek; every command the system
    /// offers is wired so no press lands nowhere.
    private func setupRemote() {
        let c = commandCenter
        c.playCommand.isEnabled = true
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in if self?.isPlaying == false { self?.toggle() } }; return .success }
        c.pauseCommand.isEnabled = true
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in if self?.isPlaying == true { self?.toggle() } }; return .success }
        c.togglePlayPauseCommand.isEnabled = true
        c.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.toggle() }; return .success }
        c.stopCommand.isEnabled = true
        c.stopCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.wantsPlay else { return }
                self.toggle(); self.seek(0)
            }
            return .success
        }
        c.nextTrackCommand.isEnabled = true
        c.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        c.previousTrackCommand.isEnabled = true
        c.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
        // No skipForward/skipBackward (±15s): enabling them makes
        // iOS show "back 15s / forward 15s" on the lock screen and
        // Control Center instead of previous/next track, so the
        // track buttons vanish. Keep them off so 上一首/下一首 stay.
        c.skipForwardCommand.isEnabled = false
        c.skipBackwardCommand.isEnabled = false
        c.seekForwardCommand.isEnabled = true
        c.seekForwardCommand.addTarget { [weak self] event in
            guard let e = event as? MPSeekCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.holdSeek(forward: true, begin: e.type == .beginSeeking) }
            return .success
        }
        c.seekBackwardCommand.isEnabled = true
        c.seekBackwardCommand.addTarget { [weak self] event in
            guard let e = event as? MPSeekCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.holdSeek(forward: false, begin: e.type == .beginSeeking) }
            return .success
        }
        c.changePlaybackPositionCommand.isEnabled = true
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(e.positionTime) }
            return .success
        }
        c.changePlaybackRateCommand.isEnabled = true
        c.changePlaybackRateCommand.supportedPlaybackRates = [0.5, 0.75, 1, 1.25, 1.5, 2]
        c.changePlaybackRateCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackRateCommandEvent else { return .commandFailed }
            Task { @MainActor in
                guard let self else { return }
                self.setPlaybackRate(Double(e.playbackRate))
            }
            return .success
        }
        c.changeShuffleModeCommand.isEnabled = true
        c.changeShuffleModeCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangeShuffleModeCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.shuffle = e.shuffleType != .off }
            return .success
        }
        c.changeRepeatModeCommand.isEnabled = true
        c.changeRepeatModeCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangeRepeatModeCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.repeatOne = e.repeatType == .one }
            return .success
        }
        c.likeCommand.isEnabled = true
        c.likeCommand.localizedTitle = "我喜欢"
        c.likeCommand.addTarget { [weak self] event in
            Task { @MainActor in
                guard let self, let current = self.current else { return }
                let liked = Library.shared.isLiked(current)
                if (event as? MPFeedbackCommandEvent)?.isNegative == true {
                    if liked { Library.shared.toggleLike(current) }
                } else if !liked {
                    Library.shared.toggleLike(current)
                }
                self.commandCenter.likeCommand.isActive = Library.shared.isLiked(current)
            }
            return .success
        }
    }

    /// Press-and-hold seek from a headset: step every 0.4s
    /// until the system reports the press ended.
    private func holdSeek(forward: Bool, begin: Bool) {
        seekTask?.cancel(); seekTask = nil
        guard begin else { return }
        seekTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let target = forward
                    ? min(self.position + 10, self.duration > 0 ? self.duration : self.position + 10)
                    : max(self.position - 10, 0)
                self.seek(target)
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }


    /// Live download fraction per song id, 0...1, for progress UI.
    @Published var downloadProgress: [String: Double] = [:]
    /// Songs currently downloading, for the downloads page list.
    @Published var downloadSongs: [String: Song] = [:]

    /// Actual tier each finished download arrived at, keyed by
    /// song id, with the measured bitrate when the route
    /// reported one and the exact-entry fingerprint it was
    /// fetched for. The library record has no quality field,
    /// so the player keeps this record (persisted) and the
    /// downloads UI reads it from here: a download that
    /// stepped down a tier is never displayed at the tier
    /// that was merely requested.
    struct DownloadRecord: Codable, Equatable {
        var tier: String
        var kbps: Int?
        var fingerprint: String
        var configVersion: Int
    }
    @Published private(set) var downloadRecords: [String: DownloadRecord] = {
        guard let data = UserDefaults.standard.data(
                forKey: "soda.downloadRecords.v1"),
              let decoded = try? JSONDecoder().decode(
                [String: DownloadRecord].self, from: data)
        else { return [:] }
        return decoded
    }()

    /// Recorded actual tier for a downloaded song, only when
    /// the record still names this exact entry.
    /// Deleting a download also drops its quality record so a
    /// later re-download never shows the old file's tier.
    static func clearDownloadRecord(songID: String) {
        let key = "soda.downloadRecords.v1"
        guard let data = UserDefaults.standard.data(forKey: key),
              var records = try? JSONDecoder().decode(
                  [String: DownloadRecord].self, from: data)
        else { return }
        records.removeValue(forKey: songID)
        if let encoded = try? JSONEncoder().encode(records) {
            UserDefaults.standard.set(encoded, forKey: key)
        }
    }

    func downloadedQuality(for song: Song) -> Quality? {
        guard let record = downloadRecords[song.id],
              record.fingerprint == Self.statsIdentityKey(for: song)
        else { return nil }
        return Quality(rawValue: record.tier)
    }
    /// Measured bitrate recorded at download time; nil means
    /// unknown and no number should be shown.
    func downloadedKbps(for song: Song) -> Int? {
        guard downloadedQuality(for: song) != nil,
              let kbps = downloadRecords[song.id]?.kbps, kbps > 0
        else { return nil }
        return kbps
    }
    private func recordDownload(song: Song, tier: Quality, kbps: Int?) {
        downloadRecords[song.id] = DownloadRecord(
            tier: tier.rawValue,
            kbps: (kbps ?? 0) > 0 ? kbps : nil,
            fingerprint: Self.statsIdentityKey(for: song),
            configVersion: NativeSourceConfig.current.version)
        if let data = try? JSONEncoder().encode(downloadRecords) {
            UserDefaults.standard.set(
                data, forKey: "soda.downloadRecords.v1")
        }
    }

    private var downloadTasks: [String: Task<Song, Error>] = [:]
    func download(_ song: Song) async throws -> Song {
        if song.isAppleMusic {
            throw SodaError.message("Apple Music 歌曲不能下载，只能在线播放")
        }
        if let running = downloadTasks[song.id] { return try await running.value }
        let task = Task { @MainActor in try await self.performDownload(song) }
        downloadTasks[song.id] = task
        defer { downloadTasks[song.id] = nil }
        return try await task.value
    }
    private func performDownload(_ song: Song) async throws -> Song {
        downloadProgress[song.id] = 0
        downloadSongs[song.id] = song
        defer { downloadProgress[song.id] = nil; downloadSongs[song.id] = nil }
        if song.hasLocalFile { return song }
        if resolveBlockedOffline {
            throw SodaError.message(offlineModeOn
                ? "离线模式下不能下载新歌"
                : "当前没有网络，暂时不能下载")
        }
        // Same routes as playback, in order: the chosen download
        // tier fresh (never a cached playback address that may
        // have expired), then each lower tier, then the strict
        // same-song search. A tier that cannot be had steps down
        // instead of failing the whole download.
        let tiers: [Quality] = [.master, .hires, .lossless, .high, .standard]
        let startTier = tiers.firstIndex(of: downloadQuality) ?? 0
        var reasons: [String] = []
        for tier in tiers[startTier...] {
            do {
                let stream = try await resolver.resolveDetailed(
                    song: song, token: tier.rawValue, fresh: true)
                let actual = Quality(rawValue: stream.actualToken) ?? tier
                let saved = try await fetchDownload(song, from: stream.url)
                // Write back the tier that actually arrived,
                // not the tier that was asked for.
                recordDownload(song: saved, tier: actual,
                               kbps: stream.kbps)
                return saved
            } catch {
                reasons.append("\(tier.name)：\(error.localizedDescription)")
            }
        }
        do {
            let stream = try await resolver.resolveCrossDetailed(
                song: song, token: Quality.high.rawValue)
            let actual = Quality(rawValue: stream.actualToken) ?? .high
            let saved = try await fetchDownload(song, from: stream.url)
            recordDownload(song: saved, tier: actual, kbps: stream.kbps)
            return saved
        } catch {
            reasons.append("same-song: \(error.localizedDescription)")
        }
        // Detail (sanitized) to diagnostics only; the listener
        // gets a plain sentence.
        SodaDiagnostics.shared.record(
            category: "下载",
            message: "download failed: \(reasons.last ?? "")")
        throw SodaError.message("这首歌暂时下载不了，换个时间再试")
    }

    private func fetchDownload(_ song: Song, from url: URL) async throws -> Song {
        if url.isFileURL { return song }
        // Destination identity captured before the transfer so
        // the landing step can tell whether a newer finished
        // copy replaced it meanwhile.
        let downloadDir = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        let allowedExt = Set(["mp3", "flac", "m4a", "aac", "ogg", "wav", "ape"])
        let destExt = allowedExt.contains(url.pathExtension.lowercased())
            ? url.pathExtension.lowercased() : "mp3"
        let handlePart = song.handle.components(
            separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-")
        let destURL = downloadDir.appendingPathComponent(
            "\(song.platform.rawValue)-\(handlePart.isEmpty ? UUID().uuidString : handlePart).\(destExt)")
        let destModifiedAtStart = (try? FileManager.default
            .attributesOfItem(atPath: destURL.path))?[.modificationDate] as? Date
        var request = URLRequest(url: url.httpsUpgraded, timeoutInterval: 120)
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
            forHTTPHeaderField: "User-Agent")
        let host = url.host ?? ""
        if host.contains("126.net") || host.contains("music.163") {
            request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        } else if host.contains("gtimg.cn") || host.contains("qq.com") {
            request.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer")
        } else if host.contains("kugou") {
            request.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer")
        } else if host.contains("kuwo") {
            request.setValue("https://www.kuwo.cn/", forHTTPHeaderField: "Referer")
        } else if host.contains("bilivideo") || host.contains("akamaized") {
            request.setValue("https://www.bilibili.com/", forHTTPHeaderField: "Referer")
        }
        let (tmp, response): (URL, URLResponse) =
            try await withCheckedThrowingContinuation { continuation in
            let task = URLSession.shared.downloadTask(with: request) { tmp, response, error in
                if let error { continuation.resume(throwing: error) }
                else if let tmp, let response {
                    let keep = FileManager.default.temporaryDirectory
                        .appendingPathComponent(UUID().uuidString)
                    do {
                        try FileManager.default.moveItem(at: tmp, to: keep)
                        continuation.resume(returning: (keep, response))
                    } catch { continuation.resume(throwing: error) }
                } else {
                    continuation.resume(throwing: SodaError.message("下载没有完成，请重试"))
                }
            }
            let observation = task.progress.observe(\.fractionCompleted) { progress, _ in
                // -1 means the server gave no length; the UI shows
                // an indeterminate spinner instead of a fake percent.
                let value = progress.totalUnitCount > 0
                    ? min(max(progress.fractionCompleted, 0), 1) : -1
                Task { @MainActor [weak self] in
                    guard let self,
                          let shown = self.downloadProgress[song.id]
                    else { return }
                    // Progress KVO fires per received chunk and
                    // every write re-renders observers of Player;
                    // only publish visible movement.
                    if value < 0 || shown < 0
                        || abs(value - shown) >= 0.01 || value >= 1 {
                        self.downloadProgress[song.id] = value
                    }
                }
            }
            task.resume()
            Task {
                while task.state == .running || task.state == .suspended {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                }
                _ = observation
            }
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            try? FileManager.default.removeItem(at: tmp)
            SodaDiagnostics.shared.record(
                category: "下载",
                message: "download http \(http.statusCode)")
            throw SodaError.message("这首歌暂时下载不了，换个时间再试")
        }
        guard StreamCache.isPlayableMIME(response.mimeType) else {
            try? FileManager.default.removeItem(at: tmp)
            SodaDiagnostics.shared.record(
                category: "下载",
                message: "download non-audio body")
            throw SodaError.message("拿到的不是完整歌曲，已取消这次下载")
        }
        let bytes = (try? FileManager.default.attributesOfItem(
            atPath: tmp.path)[.size] as? NSNumber)?.int64Value ?? 0
        // An error page or a preview fragment is not a download:
        // a full song at even 128k runs about 16KB per second.
        let minimum: Int64 = song.durationMS > 0
            ? max(300_000, Int64(song.durationMS / 1000) * 8_000)
            : 300_000
        guard bytes >= minimum else {
            try? FileManager.default.removeItem(at: tmp)
            SodaDiagnostics.shared.record(
                category: "下载",
                message: "download too short: \(bytes) bytes")
            throw SodaError.message("拿到的不是完整歌曲，已取消这次下载")
        }
        try FileManager.default.createDirectory(
            at: downloadDir, withIntermediateDirectories: true)
        let dest = destURL
        // Compare before deleting: a destination rewritten
        // since this download began (a newer finished copy)
        // is not overwritten by the older arrival.
        let modifiedNow = (try? FileManager.default
            .attributesOfItem(atPath: dest.path))?[.modificationDate] as? Date
        if modifiedNow != destModifiedAtStart, modifiedNow != nil {
            try? FileManager.default.removeItem(at: tmp)
            var existing = song
            existing.localFile = dest.lastPathComponent
            return existing
        }
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        var saved = song; saved.localFile = dest.lastPathComponent
        return saved
    }
}
