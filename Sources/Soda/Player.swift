import Foundation
import AVFoundation
import MediaPlayer

@MainActor
final class Player: ObservableObject {
    @Published var current: Song?
    @Published var queue: [Song] = []
    @Published var isPlaying = false
    @Published var isLoading = false
    @Published var position: Double = 0
    @Published var duration: Double = 0
    @Published var lyrics: [(TimeInterval, String)] = []
    @Published var error: String?
    @Published var shuffle = false
    @Published var eqPreset: EQPreset = EQPreset(rawValue: UserDefaults.standard.string(forKey: "eqPreset") ?? "") ?? .off {
        didSet {
            UserDefaults.standard.set(eqPreset.rawValue, forKey: "eqPreset")
            eqState.set(eqPreset)
            if let item = av?.currentItem { applyEQ(to: item) }
        }
    }
    private let eqState = EQState()
    @Published var repeatOne = false
    @Published var volume: Float = 0.7 { didSet { av?.volume = volume } }
    var quality: Quality {
        get { Quality(rawValue: UserDefaults.standard.string(forKey: "quality") ?? "") ?? .hires }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "quality") }
    }
    var onPlay: ((Song) -> Void)?

    private var av: AVPlayer?
    private var observer: Any?
    private var endObserver: NSObjectProtocol?
    private let resolver = NativeSourceProvider()

    init() {
        eqState.set(eqPreset)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
        try? AVAudioSession.sharedInstance().setActive(true)
        setupRemote()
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

    private func start(_ song: Song) async {
        current = song; isLoading = true; error = nil; position = 0; lyrics = []
        onPlay?(song)
        do {
            let url = try await resolver.resolve(song: song, token: quality.rawValue)
            guard current?.id == song.id else { return }
            let item = AVPlayerItem(url: url)
            if let av { av.replaceCurrentItem(with: item) } else { av = AVPlayer(playerItem: item) }
            applyEQ(to: item)
            av?.volume = volume; av?.play(); isPlaying = true; isLoading = false
            watch(item)
            updateNowPlaying()
            lyrics = await SearchService.lyrics(for: song)
        } catch {
            isLoading = false; isPlaying = false
            self.error = "播放失败：\(error.localizedDescription)"
        }
    }

    private func applyEQ(to item: AVPlayerItem) {
        if eqPreset == .off { item.audioMix = nil; return }
        let state = eqState
        Task { await AudioEQ.attach(to: item, state: state) }
    }
    private func watch(_ item: AVPlayerItem) {
        if let observer { av?.removeTimeObserver(observer) }
        observer = av?.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                self.position = time.seconds.isFinite ? time.seconds : 0
                if let d = self.av?.currentItem?.duration.seconds, d.isFinite, d > 0 { self.duration = d }
                self.isPlaying = (self.av?.rate ?? 0) > 0
            }
        }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.next(auto: true) }
        }
    }

    func toggle() {
        guard let av else { if let current { Task { await start(current) } }; return }
        if isPlaying { av.pause(); isPlaying = false } else { recoverAudio(); av.play(); isPlaying = true }
        updateNowPlaying()
    }
    func seek(_ seconds: Double) {
        av?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
        position = seconds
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
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: current.name,
            MPMediaItemPropertyArtist: current.artist,
            MPMediaItemPropertyAlbumTitle: current.album,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
    private func setupRemote() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in Task { @MainActor in if self?.isPlaying == false { self?.toggle() } }; return .success }
        c.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in if self?.isPlaying == true { self?.toggle() } }; return .success }
        c.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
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
