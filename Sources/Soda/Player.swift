import Foundation
import AVFoundation
import MediaPlayer
import UIKit

@MainActor
final class Player: ObservableObject {
    static let shared = Player()
    @Published var current: Song?
    @Published var queue: [Song] = []
    @Published var isPlaying = false
    @Published var isLoading = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var lyrics = SodaLyrics()
    @Published var lyricsLoading = false
    @Published var activeLyricIndex: Int?
    @Published var error: String?
    @Published var shuffle = false
    @Published var eqPreset: EQPreset = EQPreset(rawValue: UserDefaults.standard.string(forKey: "eqPreset") ?? "") ?? .off {
        didSet {
            UserDefaults.standard.set(eqPreset.rawValue, forKey: "eqPreset")
            eqState.set(eqPreset)
            // Swapping an audio mix on an already-playing item
            // mutes it; rebuild the item at the same position with
            // the tap attached before playback instead.
            if let song = current, av?.currentItem != nil {
                let resume = position, wasPlaying = isPlaying
                Task { await start(song, resumeAt: resume, autoplay: wasPlaying, countPlay: false) }
            }
        }
    }
    private let eqState = EQState()
    @Published var repeatOne = false
    @Published var autoMix = UserDefaults.standard.bool(forKey: "autoMix") {
        didSet { UserDefaults.standard.set(autoMix, forKey: "autoMix"); if !autoMix { cancelMix() } }
    }
    @Published var dynamicCover = UserDefaults.standard.object(forKey: "dynamicCover") as? Bool ?? true {
        didSet { UserDefaults.standard.set(dynamicCover, forKey: "dynamicCover"); updateNowPlaying() }
    }
    /// Lock-screen / Dynamic Island lyrics, the same single toggle
    /// as HAo Music (default on). Off ends the Live Activity and
    /// writes the song title back over the lyric title.
    @Published var islandLyrics = UserDefaults.standard.object(forKey: "islandLyrics") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(islandLyrics, forKey: "islandLyrics")
            publishedLyric = nil
            updateNowPlaying()
            if !islandLyrics, #available(iOS 16.2, *) {
                LyricsLiveActivityController.shared.end()
            }
        }
    }
    @Published var volume: Float = 0.7 { didSet { av?.volume = volume } }
    @Published var quality: Quality = Quality(rawValue: UserDefaults.standard.string(forKey: "quality") ?? "") ?? .master {
        didSet { UserDefaults.standard.set(quality.rawValue, forKey: "quality") }
    }
    /// Coda-style in-player quality switch: re-resolve the current
    /// song at the new tier and resume at the same position.
    func setQuality(_ new: Quality) {
        guard new != quality else { return }
        quality = new
        guard let song = current, song.localFile == nil else { return }
        let now = av?.currentTime().seconds ?? position
        let resume = now.isFinite && now > 0 ? now : position
        let wasPlaying = isPlaying
        av?.pause()
        Task { await start(song, resumeAt: resume, autoplay: wasPlaying, countPlay: false) }
    }
    var onPlay: ((Song) -> Void)?

    private var av: AVPlayer?
    private var fadePlayer: AVPlayer?
    private var mixing = false
    private var mixTask: Task<Void, Never>?
    private var observer: Any?
    private var endObserver: NSObjectProtocol?
    private var failObserver: NSObjectProtocol?
    private let resolver = NativeSourceProvider()
    private var artworkCache: [String: MPMediaItemArtwork] = [:]
    /// Animated-artwork entries per song, kept so every now-playing
    /// write carries the dynamic cover synchronously. Writing a
    /// fresh info dictionary without the animated keys first (then
    /// merging them back async) makes the system drop the dynamic
    /// cover and not pick it up again.
    private var animatedCache: [String: [String: Any]] = [:]
    private func animatedEntries(for song: Song, cover: UIImage) -> [String: Any] {
        if let cached = animatedCache[song.id] { return cached }
        guard dynamicCover, #available(iOS 26.0, *), DynamicCover.isSupported else { return [:] }
        let safeID = song.id.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : "-" }
        let entries = DynamicCover.shared.entries(id: String(safeID), cover: cover)
        if animatedCache.count > 8 { animatedCache.removeAll() }
        animatedCache[song.id] = entries
        // Render both loop videos now, in the background, so the
        // system's video request hits a finished file instead of
        // waiting on (or timing out) a first-time render.
        DynamicCover.shared.prepare(id: String(safeID), cover: cover)
        return entries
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
    private func savePlaybackState() {
        guard let current else { return }
        let saved = SavedPlayback(song: current,
                                  queue: queue.isEmpty ? [current] : queue,
                                  position: position)
        if let data = try? JSONEncoder().encode(saved) {
            UserDefaults.standard.set(data, forKey: Self.savedPlaybackKey)
        }
        savePlaybackPosition(force: true)
    }
    /// Position alone, throttled while playing; forced on pause,
    /// seek, background and termination.
    private func savePlaybackPosition(force: Bool = false) {
        guard let current else { return }
        let now = av?.currentTime().seconds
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
    func currentLyricTime() -> Double {
        guard isPlaying else { return position }
        let advanced = position + min(Date().timeIntervalSince(positionStamp), 0.6)
        return duration > 0 ? min(advanced, duration) : advanced
    }

    private func refreshActiveLyric(at time: Double) {
        let index = lyrics.activeIndex(at: time)
        if index != activeLyricIndex { activeLyricIndex = index }
    }

    /// Current lyric line for Dynamic Island / Control Center /
    /// lock screen, the HAo Music way: the system card's title is
    /// the line being sung and its subtitle carries the song
    /// ("title – artist"); the album slot stays the real album.
    /// No active line (or the toggle off) falls back to the song
    /// title/artist exactly as plain metadata publishes them.
    private func currentLyricLine() -> String? {
        guard islandLyrics,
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
        guard let current, var info = MPNowPlayingInfoCenter.default().nowPlayingInfo, !info.isEmpty else {
            syncLiveActivity()
            return
        }
        // Only title/artist are rewritten; elapsed, rate, artwork
        // and the real album title stay untouched.
        let formatted = nowPlayingTitleArtist()
        info[MPMediaItemPropertyTitle] = formatted.title
        info[MPMediaItemPropertyArtist] = formatted.artist
        info[MPMediaItemPropertyAlbumTitle] = current.album
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, duration > 0 ? min(position, duration) : position)
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        syncLiveActivity()
    }

    private var islandArtwork: (id: String, data: Data, tint: (red: Double, green: Double, blue: Double)?)?
    /// The line after the active one, for the expanded island;
    /// nil before the first line and at the end, as in HAo Music.
    private func nextLyricLine() -> String? {
        guard let index = lyrics.activeIndex(at: currentLyricTime()),
              lyrics.lines.indices.contains(index + 1) else { return nil }
        let trimmed = lyrics.lines[index + 1].text
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
    /// Dynamic Island / lock-screen lyrics + like state, the same
    /// Live Activity route as HAo Music. The toggle off (or no
    /// song) ends the activity instead of pushing to it.
    func syncLiveActivity(force: Bool = false) {
        guard #available(iOS 16.2, *) else { return }
        guard islandLyrics else {
            LyricsLiveActivityController.shared.end()
            return
        }
        var artwork: Data?
        var tint: (red: Double, green: Double, blue: Double)?
        if let current {
            if islandArtwork?.id == current.id {
                artwork = islandArtwork?.data
                tint = islandArtwork?.tint
            } else if let img = CoverCache.shared.peek(current.cover, large: true) ?? CoverCache.shared.peek(current.cover) {
                // 320px cover JPEG; the
                // payload rides with every activity update.
                let target = CGSize(width: 320, height: 320)
                let resized = UIGraphicsImageRenderer(size: target).image { _ in
                    img.draw(in: CGRect(origin: .zero, size: target))
                }
                artwork = resized.jpegData(compressionQuality: 0.85)
                tint = SodaCoverTint.make(from: img)
                if let artwork { islandArtwork = (current.id, artwork, tint) }
            }
        }
        LyricsLiveActivityController.shared.sync(
            song: current, lyricLine: currentLyricLine() ?? "",
            nextLyric: nextLyricLine(), isPlaying: isPlaying,
            isLiked: current.map { Library.shared.isLiked($0) } ?? false,
            progress: position,
            duration: duration > 0 ? duration : Double(current?.durationMS ?? 0) / 1000,
            artworkData: artwork, tint: tint, force: force)
    }

    init() {
        eqState.set(eqPreset)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        setupRemote()
        restorePlaybackState()
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.savePlaybackPosition(force: true) }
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
            guard let self, let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: type) == .ended else { return }
            Task { @MainActor in self.recoverAudio() }
        }
    }

    func play(_ song: Song, in list: [Song]) {
        queue = list.isEmpty ? [song] : list
        Task { await start(song) }
    }

    private func start(_ song: Song, resumeAt: Double = 0, autoplay: Bool = true, countPlay: Bool = true, loadLyrics: Bool? = nil) async {
        cancelMix()
        current = song; isLoading = true; error = nil; position = resumeAt; positionStamp = Date(); lastPositionPublish = resumeAt
        duration = Double(song.durationMS) / 1000
        savePlaybackState()
        if loadLyrics ?? countPlay { lyrics = SodaLyrics(); lyricsLoading = true; activeLyricIndex = nil; publishedLyric = nil }
        do {
            let url = try await resolver.resolve(song: song, token: quality.rawValue)
            guard current?.id == song.id else { return }
            let item = AVPlayerItem(url: url)
            await applyEQ(to: item)
            if let av { av.replaceCurrentItem(with: item) } else { av = AVPlayer(playerItem: item) }
            av?.volume = volume
            if resumeAt > 0 {
                await seekPrecise(item: item, to: resumeAt)
                position = resumeAt
            }
            if autoplay { av?.play() }
            isPlaying = autoplay; isLoading = false
            if countPlay { onPlay?(song) }
            watch(item)
            updateNowPlaying()
            savePlaybackPosition(force: true)
            if loadLyrics ?? countPlay {
                let loaded = await SearchService.lyrics(for: song)
                if current?.id == song.id {
                    lyrics = loaded; lyricsLoading = false
                    refreshActiveLyric(at: currentLyricTime())
                    updateNowPlaying(); publishLyricIfChanged()
                }
            }
        } catch {
            isLoading = false; isPlaying = false; lyricsLoading = false
            self.error = "播放失败：\(error.localizedDescription)"
        }
    }

    private func seekPrecise(item: AVPlayerItem, to seconds: Double) async {
        for _ in 0..<50 {
            if item.status == .readyToPlay { break }
            if item.status == .failed { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        let target = CMTime(seconds: seconds, preferredTimescale: 600)
        for _ in 0..<3 {
            let ok: Bool = await withCheckedContinuation { cont in
                av?.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { finished in
                    cont.resume(returning: finished)
                }
            }
            let now = av?.currentTime().seconds ?? 0
            if ok && now.isFinite && abs(now - seconds) < 1.5 { return }
            try? await Task.sleep(nanoseconds: 200_000_000)
        }
    }
    private func applyEQ(to item: AVPlayerItem) async {
        if eqPreset == .off { item.audioMix = nil; return }
        await AudioEQ.attach(to: item, state: eqState)
    }
    private func watch(_ item: AVPlayerItem) {
        if let observer { av?.removeTimeObserver(observer) }
        observer = av?.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main) { [weak self, weak item] time in
            Task { @MainActor in
                guard let self, !self.isLoading, let item, self.av?.currentItem === item else { return }
                let now = time.seconds.isFinite ? time.seconds : 0
                // The lyric cursor follows at observer rate; the
                // published position (and the page it re-renders)
                // stays on its half-second cadence.
                self.refreshActiveLyric(at: now)
                if abs(now - self.lastPositionPublish) >= 0.45 || now < self.lastPositionPublish {
                    self.position = now
                    self.positionStamp = Date()
                    self.lastPositionPublish = now
                }
                if let d = self.av?.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
                self.isPlaying = (self.av?.rate ?? 0) > 0
                if (self.duration > 0 && abs(self.duration - self.publishedDuration) > 0.5)
                    || self.publishedPlaying != self.isPlaying {
                    self.publishProgress()
                }
                self.publishLyricIfChanged()
                self.savePlaybackPosition()
                // Island self-heal (same as HAo Music): if the
                // system killed or refused the activity, re-request
                // instead of waiting for the next lyric line.
                if self.islandLyrics, self.isPlaying, #available(iOS 16.2, *),
                   !LyricsLiveActivityController.shared.hasUsableActivity {
                    self.syncLiveActivity(force: true)
                }
                self.maybeBeginMix()
                self.maybePrefetchNext()
            }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in if self?.mixing != true { self?.next(auto: true) } }
        }
        if let failObserver { NotificationCenter.default.removeObserver(failObserver) }
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self, weak item] note in
            let reason = (note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error)?.localizedDescription
            Task { @MainActor in
                guard let self, let item, self.av?.currentItem === item, self.mixing != true else { return }
                self.isPlaying = false; self.isLoading = false
                self.error = "播放中断：\(reason ?? "网络或音源异常")"
                self.updateNowPlaying()
            }
        }
    }

    private func upcomingSong() -> Song? {
        guard let current, queue.count > 1 else { return nil }
        if shuffle { return queue.filter { $0.id != current.id }.randomElement() }
        let idx = queue.firstIndex { $0.id == current.id } ?? 0
        return queue[(idx + 1) % queue.count]
    }
    private func maybeBeginMix() {
        guard autoMix, isPlaying, !repeatOne, !mixing, duration > 20 else { return }
        let remaining = duration - position
        guard remaining > 0.5, remaining <= 8, let nextSong = upcomingSong(), let old = av else { return }
        mixing = true
        let fadeSeconds = remaining
        mixTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let url = try await resolver.resolve(song: nextSong, token: quality.rawValue)
                guard !Task.isCancelled, mixing, nextSong.id != current?.id else { return }
                let remainingNow = duration - position
                guard remainingNow > 1 else {
                    mixing = false
                    return
                }
                let fade = min(fadeSeconds, remainingNow)
                let item = AVPlayerItem(url: url)
                await applyEQ(to: item)
                let incoming = AVPlayer(playerItem: item)
                incoming.volume = 0
                fadePlayer = incoming
                incoming.play()
                let steps = 40
                for step in 1...steps {
                    if Task.isCancelled { return }
                    let t = Float(step) / Float(steps)
                    old.volume = volume * sqrt(1 - t)
                    incoming.volume = volume * sqrt(t)
                    try? await Task.sleep(nanoseconds: UInt64(fade / Double(steps) * 1_000_000_000))
                }
                guard !Task.isCancelled else { return }
                old.pause()
                av = incoming
                fadePlayer = nil
                mixing = false
                current = nextSong
                position = 0; positionStamp = Date(); lastPositionPublish = 0
                lyrics = SodaLyrics(); lyricsLoading = true; activeLyricIndex = nil
                duration = Double(nextSong.durationMS) / 1000
                isPlaying = true
                onPlay?(nextSong)
                savePlaybackState()
                watch(item)
                updateNowPlaying()
                let loaded = await SearchService.lyrics(for: nextSong)
                if current?.id == nextSong.id {
                    lyrics = loaded; lyricsLoading = false; publishedLyric = nil
                    refreshActiveLyric(at: currentLyricTime())
                    updateNowPlaying(); publishLyricIfChanged()
                }
            } catch {
                mixing = false
                fadePlayer?.pause()
                fadePlayer = nil
                av?.volume = volume
            }
        }
    }
    private var prefetchedID: String?
    /// Racing + cache: resolve the next song early (address lands
    /// in the persistent cache) and warm its first bytes, so the
    /// switch is instant.
    private func maybePrefetchNext() {
        guard isPlaying, duration > 0, duration - position <= 45,
              let nextSong = upcomingSong(), prefetchedID != nextSong.id else { return }
        prefetchedID = nextSong.id
        let quality = quality
        Task { [resolver] in
            guard let url = try? await resolver.resolve(song: nextSong, token: quality.rawValue),
                  !url.isFileURL else { return }
            var req = URLRequest(url: url, timeoutInterval: 10)
            req.setValue("bytes=0-262143", forHTTPHeaderField: "Range")
            // Stream to disk, never into memory: a server that
            // ignores Range would otherwise hand back the whole
            // lossless file as one Data blob mid-song.
            if let (tmp, _) = try? await URLSession.shared.download(for: req) {
                try? FileManager.default.removeItem(at: tmp)
            }
        }
    }
    private func cancelMix() {
        guard mixing else { return }
        mixTask?.cancel()
        mixTask = nil
        fadePlayer?.pause()
        fadePlayer = nil
        mixing = false
        av?.volume = volume
    }
    func toggle() {
        guard let av else {
            if let current {
                let resume = position
                Task { await start(current, resumeAt: resume, autoplay: true, countPlay: false, loadLyrics: lyrics.lines.isEmpty) }
            }
            return
        }
        if isPlaying {
            cancelMix(); av.pause(); isPlaying = false
            let now = av.currentTime().seconds
            if now.isFinite { position = now }
        } else { recoverAudio(); av.play(); isPlaying = true }
        positionStamp = Date(); lastPositionPublish = position
        refreshActiveLyric(at: position)
        savePlaybackPosition(force: true)
        updateNowPlaying()
    }
    func seek(_ seconds: Double) {
        cancelMix()
        av?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        position = seconds; positionStamp = Date(); lastPositionPublish = seconds
        refreshActiveLyric(at: seconds)
        savePlaybackPosition(force: true)
        publishProgress()
        publishLyricIfChanged()
        syncLiveActivity(force: true)
    }
    func next(auto: Bool = false) {
        guard let current, !queue.isEmpty else { return }
        if auto && repeatOne { Task { await start(current) }; return }
        let idx = queue.firstIndex { $0.id == current.id } ?? 0
        let nextSong = shuffle ? (queue.randomElement() ?? current) : queue[(idx + 1) % queue.count]
        Task { await start(nextSong) }
    }
    func previous() {
        guard let current, !queue.isEmpty else { return }
        if position > 3 { seek(0); return }
        let idx = queue.firstIndex { $0.id == current.id } ?? 0
        Task { await start(queue[(idx - 1 + queue.count) % queue.count]) }
    }
    private func recoverAudio() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        if isPlaying { av?.play() }
    }
    private func updateNowPlaying() {
        guard let current else { return }
        let formatted = nowPlayingTitleArtist()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: formatted.title,
            MPMediaItemPropertyArtist: formatted.artist,
            MPMediaItemPropertyAlbumTitle: current.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: max(0, duration > 0 ? min(position, duration) : position),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        publishedLyric = currentLyricLine()
        let total = duration > 0 ? duration : Double(current.durationMS) / 1000
        if total > 0 { info[MPMediaItemPropertyPlaybackDuration] = total }
        publishedDuration = total; publishedPlaying = isPlaying
        // Dynamic Island / lock screen cover: artwork must ride in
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
        }
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        syncLiveActivity()
        // Cover + lock-screen dynamic cover, filled in async so
        // playback never waits on artwork.
        let song = current
        Task { @MainActor [weak self] in
            guard let self, let image = await CoverCache.shared.image(for: song.cover, large: true),
                  self.current?.id == song.id else { return }
            var merged = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? info
            let art = Self.makeArtwork(image)
            if self.artworkCache.count > 24 { self.artworkCache.removeAll() }
            self.artworkCache[song.id] = art; merged[MPMediaItemPropertyArtwork] = art
            if self.dynamicCover {
                for (key, value) in self.animatedEntries(for: song, cover: image) {
                    merged[key] = value
                }
            }
            // Refresh the lyric title at merge time so a line that
            // changed while the cover loaded is not written back.
            let formatted = self.nowPlayingTitleArtist()
            merged[MPMediaItemPropertyTitle] = formatted.title
            merged[MPMediaItemPropertyArtist] = formatted.artist
            merged[MPMediaItemPropertyAlbumTitle] = song.album
            self.publishedLyric = self.currentLyricLine()
            merged[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, self.duration > 0 ? min(self.position, self.duration) : self.position)
            merged[MPNowPlayingInfoPropertyPlaybackRate] = self.isPlaying ? 1.0 : 0.0
            merged[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
            if self.duration > 0 { merged[MPMediaItemPropertyPlaybackDuration] = self.duration }
            guard self.current?.id == song.id else { return }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = merged
            self.syncLiveActivity(force: true)
        }
    }
    private static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        let side = max(min(max(image.size.width, image.size.height), 1024), 1)
        let size = CGSize(width: side, height: side)
        let renderer = UIGraphicsImageRenderer(size: size)
        let square = renderer.image { _ in
            let scale = max(size.width / image.size.width, size.height / image.size.height)
            let w = image.size.width * scale, h = image.size.height * scale
            image.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        }
        return MPMediaItemArtwork(boundsSize: size) { _ in square }
    }
    private var publishedDuration: Double = 0
    private var publishedPlaying: Bool?
    /// Island / lock-screen progress: merge elapsed + duration +
    /// rate into the existing info (artwork untouched). The system
    /// extrapolates elapsed from the rate between writes, so this
    /// only runs when duration lands, play state flips, or on seek.
    private func publishProgress() {
        guard current != nil else { return }
        guard var info = MPNowPlayingInfoCenter.default().nowPlayingInfo, !info.isEmpty else {
            updateNowPlaying(); return
        }
        info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = max(0, duration > 0 ? min(position, duration) : position)
        info[MPNowPlayingInfoPropertyPlaybackRate] = isPlaying ? 1.0 : 0.0
        info[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        publishedDuration = duration; publishedPlaying = isPlaying
    }
    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in if self?.isPlaying == false { self?.toggle() } }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in if self?.isPlaying == true { self?.toggle() } }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
        c.changePlaybackPositionCommand.isEnabled = true
        c.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let e = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            Task { @MainActor in self?.seek(e.positionTime) }
            return .success
        }
    }

    func download(_ song: Song) async throws -> Song {
        let url = try await resolver.resolve(song: song, token: quality.rawValue)
        if url.isFileURL { return song }
        let (tmp, _) = try await URLSession.shared.download(from: url)
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let ext = url.pathExtension.isEmpty ? "mp3" : url.pathExtension
        let dest = dir.appendingPathComponent("\(song.platform.rawValue)-\(song.handle).\(ext)")
        try? FileManager.default.removeItem(at: dest)
        try FileManager.default.moveItem(at: tmp, to: dest)
        var saved = song; saved.localFile = dest.path
        return saved
    }
}
