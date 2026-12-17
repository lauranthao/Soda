import MusicKit
import SwiftUI

/// Apple Music 登录插件的原生实现。
/// 插件脚本（.js）用头部声明 // @tool apple-music 指向这里，
/// 在插件页点「打开工具」进入。登录走 MusicKit 系统授权：
/// 系统弹授权窗，用户在系统里确认，App 拿不到 Apple ID 密码。
/// 授权后读资料库歌单与已添加歌曲，逐首在网易匹配成可播
/// 曲目，同步成本地歌单（生成歌单区，名字带 Apple Music 前缀）。
///
/// 限制如实说：
/// - 资料库读取需要 MusicKit 权益（App ID 开 MusicKit 能力）；
///   自签包若把权益剥了，授权会失败或资料库为空，页面会把
///   系统返回的状态原样显示，不冒充登录成功。
/// - Apple Music 目录播放与用户令牌需要开发者 token
///   （付费开发者账号签发），本插件不带 token，所以同步过来
///   的歌在 HAo 里走网易匹配播放，不直接播 Apple Music 音源。
/// - 匹配不到的歌会计数报出来，不塞假歌。

/// 同步匹配的纯逻辑，可测。
enum AppleMusicMatch {
    /// 同步歌单的标记：重同步时先删旧的同标记歌单，避免越同步越多。
    static let syncPromptPrefix = "apple-music-sync:"

    /// 从候选里挑最像的一首：歌名归一化相等是硬门槛，
    /// 歌手对上加分，时长接近再加分；没有歌名对上的返回 nil。
    nonisolated static func pick(
        from candidates: [Track],
        title: String,
        artist: String,
        duration: TimeInterval?
    ) -> Track? {
        let wantedTitle = PlaylistDuplicateFinder.normalizedTitle(title)
        guard !wantedTitle.isEmpty else { return nil }
        let wantedArtist = PlaylistDuplicateFinder.normalizedTitle(artist)
        var best: (track: Track, score: Int)?
        for candidate in candidates {
            guard PlaylistDuplicateFinder.normalizedTitle(candidate.name) == wantedTitle
            else { continue }
            var score = 1
            let candidateArtists = candidate.artists
                .map { PlaylistDuplicateFinder.normalizedTitle($0.name) }
            if !wantedArtist.isEmpty,
               candidateArtists.contains(where: {
                   $0 == wantedArtist || wantedArtist.contains($0) || $0.contains(wantedArtist)
               }) {
                score += 2
            }
            if let duration, duration > 0,
               abs(candidate.duration - duration) <= 3 {
                score += 1
            }
            if best == nil || score > (best?.score ?? 0) {
                best = (candidate, score)
            }
        }
        return best?.track
    }
}

struct AppleMusicLoginView: View {
    @ObservedObject private var social = DiscoverSocialStore.shared
    @State private var status: MusicAuthorization.Status = MusicAuthorization.currentStatus
    @State private var subscriptionText: String?
    @State private var busy = false
    @State private var message: String?
    @State private var errorText: String?
    @State private var progressText: String?

    private var syncedPlaylists: [DiscoverSocialStore.GeneratedPlaylist] {
        social.generatedPlaylists.filter {
            $0.prompt.hasPrefix(AppleMusicMatch.syncPromptPrefix)
        }
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("登录状态", value: statusText)
                if let subscriptionText {
                    LabeledContent("订阅", value: subscriptionText)
                }
                if status != .authorized {
                    Button {
                        Task { await login() }
                    } label: {
                        Label("使用 Apple Music 登录", systemImage: "music.note")
                    }
                    .disabled(busy)
                } else {
                    Button {
                        Task { await syncLibrary() }
                    } label: {
                        Label("同步资料库歌单与收藏", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(busy)
                }
                if busy {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(progressText ?? String(localized: "处理中…"))
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if let message {
                    Text(message)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                if let errorText {
                    Text(errorText)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.destructiveText)
                }
            } header: {
                Text("Apple Music")
            } footer: {
                Text("登录走系统授权窗，App 拿不到你的 Apple ID 密码。同步会把资料库歌单和已添加歌曲逐首在网易匹配，存成本地歌单播放；匹配不到的会报数。资料库读取需要 MusicKit 权益，自签包剥掉权益时授权会失败，这里会如实显示。Apple Music 目录直播需要开发者 token，本插件不带，同步的歌走网易音源。")
            }
            .settingsGlassRow()

            if !syncedPlaylists.isEmpty {
                Section {
                    ForEach(syncedPlaylists) { playlist in
                        LabeledContent(playlist.name, value: "\(playlist.tracks.count) 首")
                    }
                } header: {
                    Text("已同步歌单")
                } footer: {
                    Text("在音乐库的生成歌单里打开播放。再次同步会先删旧的同步歌单再写入新的。")
                }
                .settingsGlassRow()
            }
        }
        .navigationTitle("Apple Music 登录")
        .task { await refreshSubscription() }
    }

    private var statusText: String {
        switch status {
        case .authorized:
            return String(localized: "已登录（系统已授权）")
        case .denied:
            return String(localized: "未授权（系统里拒绝过，去设置里打开）")
        case .restricted:
            return String(localized: "受限（系统不允许，可能是权益被剥或家长控制）")
        case .notDetermined:
            return String(localized: "未登录")
        @unknown default:
            return String(localized: "未知状态")
        }
    }

    private func login() async {
        busy = true
        errorText = nil
        message = nil
        progressText = String(localized: "等系统授权窗…")
        status = await MusicAuthorization.request()
        busy = false
        progressText = nil
        if status == .authorized {
            message = String(localized: "登录成功，点「同步资料库歌单与收藏」开始同步。")
            await refreshSubscription()
        } else {
            errorText = String(localized: "授权没通过，当前状态：\(statusText)。自签包若剥了 MusicKit 权益会这样，签名时保留权益再试。")
        }
    }

    private func refreshSubscription() async {
        guard status == .authorized else { return }
        do {
            let subscription = try await MusicSubscription.current
            if subscription.canPlayCatalogContent {
                subscriptionText = String(localized: "可播目录内容")
            } else if subscription.hasCloudLibraryEnabled {
                subscriptionText = String(localized: "云资料库已开")
            } else {
                subscriptionText = String(localized: "未检测到有效订阅")
            }
        } catch {
            subscriptionText = String(localized: "订阅状态读取失败：\(error.localizedDescription)")
        }
    }

    /// 读资料库歌单 + 已添加歌曲，逐首网易匹配，写入本地歌单。
    private func syncLibrary() async {
        busy = true
        errorText = nil
        message = nil
        defer {
            busy = false
            progressText = nil
        }
        do {
            progressText = String(localized: "读取资料库歌单…")
            var playlistRequest = MusicLibraryRequest<Playlist>()
            playlistRequest.limit = 100
            let playlists = try await playlistRequest.response().items

            var groups: [(name: String, songs: [(title: String, artist: String, duration: TimeInterval?)])] = []
            for playlist in playlists {
                let detailed = try await playlist.with(.tracks)
                let songs: [(title: String, artist: String, duration: TimeInterval?)] =
                    (detailed.tracks ?? []).compactMap { track in
                        guard case .song(let song) = track else { return nil }
                        return (song.title, song.artistName, song.duration)
                    }
                if !songs.isEmpty {
                    groups.append((playlist.name, songs))
                }
            }

            progressText = String(localized: "读取已添加歌曲…")
            var songRequest = MusicLibraryRequest<Song>()
            songRequest.limit = 500
            let librarySongs = try await songRequest.response().items
            if !librarySongs.isEmpty {
                groups.append((
                    String(localized: "资料库收藏"),
                    librarySongs.map { ($0.title, $0.artistName, $0.duration) }))
            }

            if groups.isEmpty {
                errorText = String(localized: "资料库是空的：没读到歌单和歌曲。自签包剥了 MusicKit 权益、或资料库没开云同步时都会这样。")
                return
            }

            // 先删旧的同步歌单，再写新的，避免越同步越多。
            for old in syncedPlaylists {
                social.deleteGenerated(id: old.id)
            }

            var matchedTotal = 0
            var missedTotal = 0
            for group in groups {
                var tracks: [Track] = []
                var seen = Set<Int>()
                for (index, song) in group.songs.enumerated() {
                    progressText = String(localized: "匹配「\(group.name)」\(index + 1)/\(group.songs.count)…")
                    if let track = await match(song), !seen.contains(track.id) {
                        seen.insert(track.id)
                        tracks.append(track)
                    } else {
                        missedTotal += 1
                    }
                }
                if !tracks.isEmpty {
                    matchedTotal += tracks.count
                    social.saveGenerated(
                        name: "Apple Music · \(group.name)",
                        prompt: AppleMusicMatch.syncPromptPrefix + group.name,
                        tracks: tracks)
                }
            }
            message = String(localized: "同步完成：\(groups.count) 个歌单，匹配到 \(matchedTotal) 首，匹配不到 \(missedTotal) 首。在音乐库生成歌单里播放。")
        } catch {
            errorText = String(localized: "同步失败：\(error.localizedDescription)。自签包剥了 MusicKit 权益时资料库读不了，签名时保留权益再试。")
        }
    }

    private func match(
        _ song: (title: String, artist: String, duration: TimeInterval?)
    ) async -> Track? {
        let keyword = song.artist.isEmpty ? song.title : "\(song.title) \(song.artist)"
        guard let result = try? await MusicAPI.searchNetease(
            keyword, type: .songs, limit: 10, offset: 0),
              let candidates = result.songs else { return nil }
        return AppleMusicMatch.pick(
            from: candidates, title: song.title,
            artist: song.artist, duration: song.duration)
    }
}
