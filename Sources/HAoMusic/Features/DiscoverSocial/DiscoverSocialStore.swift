import AVFoundation
import Foundation

/// 发现与社交的本机存储：协作歌单、生成歌单、语音评论、
/// 歌手足迹补记。全部只存本机——平台没有这些数据的端点，
/// 界面上也这样写明，不冒充已同步。
@MainActor
final class DiscoverSocialStore: ObservableObject {
    static let shared = DiscoverSocialStore()

    @Published private(set) var collabPlaylists: [CollabPlaylist] = []
    @Published private(set) var generatedPlaylists: [GeneratedPlaylist] = []
    @Published private(set) var voiceNotes: [VoiceCommentNote] = []
    /// 歌手 id（或名字）→ 用户补记的地点。
    @Published private(set) var footprintNotes: [String: [String]] = [:]
    @Published var myName: String = "我" {
        didSet { persist() }
    }
    /// 最近一次落盘失败的原因，界面上能看到，不静默丢数据。
    @Published private(set) var saveError: String?

    struct GeneratedPlaylist: Codable, Hashable, Identifiable {
        var id: UUID = UUID()
        var name: String
        var prompt: String
        var tracks: [Track]
        var createdAt: Date = Date()
    }

    struct VoiceCommentNote: Codable, Hashable, Identifiable {
        var id: UUID = UUID()
        /// 歌曲键：平台原始值 + 歌曲 id，避免跨平台同 id 串话。
        var trackKey: String
        var trackName: String
        var fileName: String
        var durationSeconds: Double
        var createdAt: Date = Date()
    }

    private struct Envelope: Codable {
        var version: Int = 1
        var collabPlaylists: [CollabPlaylist] = []
        var generatedPlaylists: [GeneratedPlaylist] = []
        var voiceNotes: [VoiceCommentNote] = []
        var footprintNotes: [String: [String]] = [:]
        var myName: String = "我"
    }

    private let fileURL: URL
    private var isLoading = false

    init(fileURL: URL = HAoPaths.applicationSupport
        .appendingPathComponent("discover-social.json")) {
        self.fileURL = fileURL
        load()
    }

    static func trackKey(for track: Track) -> String {
        "\(track.provider?.rawValue ?? "netease"):\(track.id)"
    }

    var voiceDirectory: URL {
        let directory = HAoPaths.applicationSupport
            .appendingPathComponent("voice-comments", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)
        return directory
    }

    func voiceURL(for note: VoiceCommentNote) -> URL {
        voiceDirectory.appendingPathComponent(note.fileName)
    }

    func voiceNotes(for track: Track) -> [VoiceCommentNote] {
        let key = Self.trackKey(for: track)
        return voiceNotes.filter { $0.trackKey == key }
            .sorted { $0.createdAt > $1.createdAt }
    }

    // MARK: - 协作歌单

    @discardableResult
    func createCollab(name: String) -> CollabPlaylist {
        let playlist = CollabPlaylist(
            name: name.isEmpty ? "我们的歌单" : name,
            ownerName: myName, members: [myName])
        collabPlaylists.insert(playlist, at: 0)
        persist()
        return playlist
    }

    func deleteCollab(id: UUID) {
        collabPlaylists.removeAll { $0.id == id }
        persist()
    }

    /// 加歌：已在歌单里就只更新表情计数之外的什么都不做，
    /// 返回是否真的加进去了。
    @discardableResult
    func addToCollab(id: UUID, tracks: [Track]) -> Int {
        guard let index = collabPlaylists.firstIndex(where: { $0.id == id })
        else { return 0 }
        var added = 0
        for track in tracks
        where !collabPlaylists[index].tracks.contains(where: { $0.id == track.id }) {
            collabPlaylists[index].tracks.append(CollabTrack(
                track: track, addedBy: myName, addedAt: Date()))
            added += 1
        }
        if added > 0 {
            collabPlaylists[index].updatedAt = Date()
            persist()
        }
        return added
    }

    /// 按位置删（歌单去重用）：同一首歌重复添加时只删勾选的那几份，
    /// 不像按 id 删会把每一份都删掉。
    func removeFromCollab(id: UUID, indices: Set<Int>) {
        guard let index = collabPlaylists.firstIndex(where: { $0.id == id })
        else { return }
        collabPlaylists[index].tracks = collabPlaylists[index].tracks
            .enumerated()
            .filter { !indices.contains($0.offset) }
            .map(\.element)
        collabPlaylists[index].updatedAt = Date()
        persist()
    }

    func removeFromCollab(id: UUID, trackID: Int) {
        guard let index = collabPlaylists.firstIndex(where: { $0.id == id })
        else { return }
        collabPlaylists[index].tracks.removeAll { $0.id == trackID }
        collabPlaylists[index].updatedAt = Date()
        persist()
    }

    /// 表情开关：点过再点取消，计数跟着走，不会变负数。
    func toggleReaction(id: UUID, trackID: Int, emoji: String) {
        guard let playlistIndex = collabPlaylists.firstIndex(where: { $0.id == id }),
              let trackIndex = collabPlaylists[playlistIndex].tracks
                .firstIndex(where: { $0.id == trackID })
        else { return }
        var entry = collabPlaylists[playlistIndex].tracks[trackIndex]
        if entry.myReactions.contains(emoji) {
            entry.myReactions.removeAll { $0 == emoji }
            entry.reactions[emoji] = max(0, (entry.reactions[emoji] ?? 1) - 1)
            if entry.reactions[emoji] == 0 { entry.reactions[emoji] = nil }
        } else {
            entry.myReactions.append(emoji)
            entry.reactions[emoji, default: 0] += 1
        }
        collabPlaylists[playlistIndex].tracks[trackIndex] = entry
        collabPlaylists[playlistIndex].updatedAt = Date()
        persist()
    }

    /// 导入协作码：同 id 合并，新歌单收下。码不对返回 nil。
    func importCollab(code: String) -> (playlist: CollabPlaylist, added: Int)? {
        guard let incoming = CollabCode.decode(code) else { return nil }
        let existing = collabPlaylists.first { $0.id == incoming.id }
        let merged = CollabCode.merge(incoming: incoming, into: existing)
        if let index = collabPlaylists.firstIndex(where: { $0.id == incoming.id }) {
            collabPlaylists[index] = merged.playlist
        } else {
            collabPlaylists.insert(merged.playlist, at: 0)
        }
        persist()
        return merged
    }

    // MARK: - 生成歌单

    @discardableResult
    func saveGenerated(name: String, prompt: String, tracks: [Track]) -> GeneratedPlaylist {
        let playlist = GeneratedPlaylist(name: name, prompt: prompt, tracks: tracks)
        generatedPlaylists.insert(playlist, at: 0)
        if generatedPlaylists.count > 30 {
            generatedPlaylists = Array(generatedPlaylists.prefix(30))
        }
        persist()
        return playlist
    }

    @discardableResult
    func addToGenerated(id: UUID, track: Track) -> Bool {
        guard let index = generatedPlaylists.firstIndex(where: { $0.id == id }) else { return false }
        if generatedPlaylists[index].tracks.contains(where: { $0.id == track.id && $0.provider == track.provider }) {
            return false
        }
        generatedPlaylists[index].tracks.append(track)
        persist()
        return true
    }

    /// 按位置删生成歌单里的歌（歌单去重用）。
    func removeFromGenerated(id: UUID, indices: Set<Int>) {
        guard let index = generatedPlaylists.firstIndex(where: { $0.id == id })
        else { return }
        generatedPlaylists[index].tracks = generatedPlaylists[index].tracks
            .enumerated()
            .filter { !indices.contains($0.offset) }
            .map(\.element)
        persist()
    }

    func deleteGenerated(id: UUID) {
        generatedPlaylists.removeAll { $0.id == id }
        persist()
    }

    // MARK: - 语音评论（本机）

    func addVoiceNote(track: Track, fileName: String, duration: Double) {
        voiceNotes.append(VoiceCommentNote(
            trackKey: Self.trackKey(for: track), trackName: track.name,
            fileName: fileName, durationSeconds: duration))
        persist()
    }

    func deleteVoiceNote(id: UUID) {
        guard let note = voiceNotes.first(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: voiceURL(for: note))
        voiceNotes.removeAll { $0.id == id }
        persist()
    }

    // MARK: - 足迹补记

    func addFootprintNote(artistKey: String, place: String) {
        let trimmed = place.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var places = footprintNotes[artistKey] ?? []
        guard !places.contains(trimmed) else { return }
        places.append(trimmed)
        footprintNotes[artistKey] = places
        persist()
    }

    func removeFootprintNote(artistKey: String, place: String) {
        footprintNotes[artistKey]?.removeAll { $0 == place }
        persist()
    }

    // MARK: - 落盘

    private func load() {
        isLoading = true
        defer { isLoading = false }
        guard let data = try? Data(contentsOf: fileURL),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.version <= 1 else { return }
        collabPlaylists = envelope.collabPlaylists
        generatedPlaylists = envelope.generatedPlaylists
        voiceNotes = envelope.voiceNotes
        footprintNotes = envelope.footprintNotes
        myName = envelope.myName.isEmpty ? "我" : envelope.myName
    }

    private func persist() {
        guard !isLoading else { return }
        let envelope = Envelope(
            collabPlaylists: collabPlaylists,
            generatedPlaylists: generatedPlaylists,
            voiceNotes: voiceNotes,
            footprintNotes: footprintNotes,
            myName: myName)
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(envelope)
            try data.write(to: fileURL, options: .atomic)
            saveError = nil
        } catch {
            saveError = error.localizedDescription
        }
    }
}

/// 本机语音评论的录制与播放。平台评论接口只有文字
/// （MusicAPI.addComment），语音只存本机，界面明示。
@MainActor
final class VoiceCommentRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var playingID: UUID?
    @Published var errorMessage: String?

    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var timer: Timer?
    private var pendingFileName: String?
    private var pendingTrack: Track?
    private var startedAt: Date?

    /// 最长 60 秒，到点自动停。
    static let maxSeconds: Double = 60

    func start(store: DiscoverSocialStore, track: Track) async {
        guard !isRecording else { return }
        errorMessage = nil
        let granted = await Self.requestPermission()
        guard granted else {
            errorMessage = String(localized: "需要麦克风权限才能录语音评论，请在设置里开启。")
            return
        }
        #if os(iOS)
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default,
                                    options: [.defaultToSpeaker])
            try session.setActive(true)
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        #endif
        let fileName = "voice-\(UUID().uuidString).m4a"
        let url = store.voiceDirectory.appendingPathComponent(fileName)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue,
        ]
        do {
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = false
            guard recorder.record() else {
                errorMessage = String(localized: "录音没有开始，请再试一次。")
                return
            }
            self.recorder = recorder
            pendingFileName = fileName
            pendingTrack = track
            startedAt = Date()
            elapsed = 0
            isRecording = true
            timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let startedAt = self.startedAt else { return }
                    self.elapsed = Date().timeIntervalSince(startedAt)
                    if self.elapsed >= Self.maxSeconds {
                        self.stop(store: store)
                    }
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// 停录并存成录制时那首歌的语音评论；太短（<1 秒）丢弃并说明。
    func stop(store: DiscoverSocialStore) {
        guard isRecording else { return }
        timer?.invalidate()
        timer = nil
        let duration = elapsed
        recorder?.stop()
        recorder = nil
        isRecording = false
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(
            false, options: .notifyOthersOnDeactivation)
        #endif
        guard let fileName = pendingFileName else { return }
        pendingFileName = nil
        let url = store.voiceDirectory.appendingPathComponent(fileName)
        let track = pendingTrack
        pendingTrack = nil
        guard let track, duration >= 1 else {
            try? FileManager.default.removeItem(at: url)
            if track != nil {
                errorMessage = String(localized: "太短了，至少录 1 秒。")
            }
            return
        }
        store.addVoiceNote(track: track, fileName: fileName, duration: duration)
    }

    func togglePlay(note: DiscoverSocialStore.VoiceCommentNote, store: DiscoverSocialStore) {
        if playingID == note.id {
            player?.stop()
            player = nil
            playingID = nil
            return
        }
        do {
            #if os(iOS)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            #endif
            let player = try AVAudioPlayer(contentsOf: store.voiceURL(for: note))
            player.play()
            self.player = player
            playingID = note.id
            let duration = player.duration
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64((duration + 0.3) * 1_000_000_000))
                if self.playingID == note.id {
                    self.playingID = nil
                    self.player = nil
                }
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func requestPermission() async -> Bool {
        #if os(iOS)
        if #available(iOS 17.0, *) {
            switch AVAudioApplication.shared.recordPermission {
            case .granted:
                return true
            case .denied:
                return false
            case .undetermined:
                return await withCheckedContinuation { continuation in
                    AVAudioApplication.requestRecordPermission { granted in
                        continuation.resume(returning: granted)
                    }
                }
            @unknown default:
                return false
            }
        }
        return await withCheckedContinuation { continuation in
            AVAudioSession.sharedInstance().requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
        #else
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return true
        case .notDetermined:
            return await AVCaptureDevice.requestAccess(for: .audio)
        default:
            return false
        }
        #endif
    }
}
