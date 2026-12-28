import Foundation
import SwiftUI
#if os(iOS)
import AVFoundation
import MediaPlayer
import StoreKit
#endif
#if canImport(MusicKit) && os(iOS)
import MusicKit
private typealias MKSong = MusicKit.Song
private typealias MKPlaylist = MusicKit.Playlist
#endif

extension Song {
    /// Apple Music entries carry no stream address: playback
    /// goes through the system player, so line resolving,
    /// quality tiers, EQ, downloads and share codes must
    /// never touch them.
    var isAppleMusic: Bool { platform == .appleMusic }
}

/// Apple Music through MusicKit: authorization, catalog
/// search, the listener's own library and playlists, and
/// playback on the system ApplicationMusicPlayer. Songs
/// have no direct address, so nothing here resolves one;
/// the player special-cases these entries and polls the
/// system player for progress and track end.
///
/// Playback deliberately goes through MediaPlayer's
/// application queue player with store IDs, not
/// ApplicationMusicPlayer: on device (build220) catalog
/// search worked and the subscription check passed, yet
/// ApplicationMusicPlayer stayed paused — that route
/// needs the MusicKit entitlement/app service bound to
/// the bundle ID, which a self-signed install does not
/// have. The MediaPlayer route predates that entitlement
/// and needs only the media-library permission plus a
/// subscription. ApplicationMusicPlayer remains only as
/// a fallback for library items with no store ID and no
/// matching media item. Search/library still use
/// MusicKit and may fail if the entitlement is stripped.
/// Without a subscription
/// only songs already in the library play. Nothing here
/// bypasses subscription or DRM checks; only what the
/// signed-in account itself may play, plays.
enum SodaAppleMusic {
    struct LibraryPlaylist: Identifiable, Equatable {
        var id: String
        var name: String
        var cover: String?
    }

    static var isAuthorized: Bool {
        #if canImport(MusicKit) && os(iOS)
        return MusicAuthorization.currentStatus == .authorized
        #else
        return false
        #endif
    }

    /// Current authorization state, for the settings row.
    static func authorizationText() -> String {
        #if canImport(MusicKit) && os(iOS)
        switch MusicAuthorization.currentStatus {
        case .authorized: return "已授权"
        case .denied: return "已拒绝（到系统设置里打开媒体与 Apple Music 权限）"
        case .restricted: return "受限制（家长控制/企业策略）"
        case .notDetermined: return "未授权"
        @unknown default: return "未知状态"
        }
        #else
        return "此平台不支持"
        #endif
    }

    /// Ask for authorization and report the subscription
    /// state honestly: catalog playback needs a
    /// subscription, library playback does not.
    static func requestAuthorization() async -> (ok: Bool, message: String) {
        #if canImport(MusicKit) && os(iOS)
        let status = await MusicAuthorization.request()
        guard status == .authorized else {
            return (false, "Apple Music 未授权：\(authorizationText())")
        }
        do {
            let subscription = try await MusicSubscription.current
            if subscription.canPlayCatalogContent {
                return (true, "已授权，可播订阅曲库")
            }
            if subscription.hasCloudLibraryEnabled {
                return (true, "已授权，可播资料库（无订阅，曲库歌曲播不了）")
            }
            return (true, "已授权，但当前账号没有 Apple Music 订阅，"
                + "只能播资料库里已有的歌")
        } catch {
            return (false, "授权成功但读不到订阅状态："
                + "\(error.localizedDescription)。"
                + "自签安装可能缺 MusicKit entitlement")
        }
        #else
        return (false, "此平台不支持")
        #endif
    }

    #if canImport(MusicKit) && os(iOS)
    /// Objects behind the handles handed to the interface,
    /// so playback and playlist detail can take the exact
    /// item back instead of re-querying by name. Keyed by
    /// the full handle ("catalog:<id>" / "library:<id>").
    private actor Cache {
        var songs: [String: MKSong] = [:]
        var playlists: [String: MKPlaylist] = [:]
        func store(song: MKSong, handle: String) { songs[handle] = song }
        func store(playlist: MKPlaylist, handle: String) {
            playlists[handle] = playlist
        }
        func song(_ handle: String) -> MKSong? { songs[handle] }
        func playlist(_ handle: String) -> MKPlaylist? { playlists[handle] }
    }
    private static let cache = Cache()

    private static func splitHandle(_ handle: String)
        -> (origin: String, raw: String) {
        let parts = handle.split(separator: ":", maxSplits: 1).map(String.init)
        return parts.count == 2 ? (parts[0], parts[1]) : ("catalog", handle)
    }

    private static func mapSong(_ song: MKSong, origin: String) async -> Song {
        let handle = "\(origin):\(song.id.rawValue)"
        await cache.store(song: song, handle: handle)
        return Song(
            name: song.title,
            artist: song.artistName,
            album: song.albumTitle ?? "",
            cover: song.artwork?.url(width: 600, height: 600)?.absoluteString,
            durationMS: song.duration.map { Int($0 * 1000) } ?? 0,
            platform: .appleMusic,
            handle: handle)
    }

    private static func mapSongs(_ songs: [MKSong],
                                 origin: String) async -> [Song] {
        var out: [Song] = []
        out.reserveCapacity(songs.count)
        for song in songs {
            out.append(await mapSong(song, origin: origin))
        }
        return out
    }
    #endif

    /// Catalog search. Needs authorization; without a
    /// subscription the results still list, but only
    /// library songs will actually play.
    static func searchCatalog(_ term: String) async throws -> [Song] {
        #if canImport(MusicKit) && os(iOS)
        let key = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, isAuthorized else { return [] }
        var request = MusicCatalogSearchRequest(term: key, types: [MKSong.self])
        request.limit = 25
        let response = try await request.response()
        return await mapSongs(Array(response.songs), origin: "catalog")
        #else
        return []
        #endif
    }

    /// Songs already in the listener's library.
    static func librarySongs(limit: Int = 100) async throws -> [Song] {
        #if canImport(MusicKit) && os(iOS)
        guard isAuthorized else { return [] }
        var request = MusicLibraryRequest<MKSong>()
        request.limit = min(100, max(1, limit))
        let response = try await request.response()
        return await mapSongs(Array(response.items), origin: "library")
        #else
        return []
        #endif
    }

    /// Playlists in the listener's library.
    static func libraryPlaylists() async throws -> [LibraryPlaylist] {
        #if canImport(MusicKit) && os(iOS)
        guard isAuthorized else { return [] }
        var request = MusicLibraryRequest<MKPlaylist>()
        request.limit = 100
        let response = try await request.response()
        var out: [LibraryPlaylist] = []
        for playlist in response.items {
            let handle = "library:\(playlist.id.rawValue)"
            await cache.store(playlist: playlist, handle: handle)
            out.append(LibraryPlaylist(
                id: handle, name: playlist.name,
                cover: playlist.artwork?.url(width: 600, height: 600)?
                    .absoluteString))
        }
        return out
        #else
        return []
        #endif
    }

    /// Tracks of one library playlist, by its handle.
    static func playlistSongs(_ handle: String) async throws -> [Song] {
        #if canImport(MusicKit) && os(iOS)
        guard isAuthorized else { return [] }
        let playlist: MKPlaylist
        if let cached = await cache.playlist(handle) {
            playlist = cached
        } else {
            let (_, raw) = splitHandle(handle)
            var request = MusicLibraryRequest<MKPlaylist>()
            request.filter(matching: \.id, equalTo: MusicItemID(raw))
            guard let found = try await request.response().items.first
            else { return [] }
            playlist = found
        }
        let detailed = try await playlist.with([.tracks])
        var songs: [MKSong] = []
        for item in detailed.tracks ?? [] {
            if case .song(let song) = item { songs.append(song) }
        }
        return await mapSongs(songs, origin: "library")
        #else
        return []
        #endif
    }

    #if canImport(MusicKit) && os(iOS)
    /// Which engine currently owns Apple Music playback,
    /// so pause/seek/snapshot talk to the right one.
    @MainActor private static var usingMediaPlayer = false
    @MainActor private static var mediaStoreID: String?

    @MainActor
    private static func activateSessionForSystemPlayer() {
        try? AVAudioSession.sharedInstance().setCategory(
            .playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    /// Subscription truth for the MediaPlayer route:
    /// StoreKit cloud-service capability, independent of
    /// the MusicKit entitlement. Falls back to the
    /// MusicKit subscription when StoreKit cannot answer.
    private static func canPlayCatalog() async -> Bool {
        if SKCloudServiceController.authorizationStatus()
            == .notDetermined {
            _ = await withCheckedContinuation { cont in
                SKCloudServiceController.requestAuthorization {
                    cont.resume(returning: $0)
                }
            }
        }
        let capability: SKCloudServiceCapability? =
            await withCheckedContinuation { cont in
                SKCloudServiceController().requestCapabilities {
                    caps, error in
                    cont.resume(returning: error == nil ? caps : nil)
                }
            }
        if let capability {
            return capability.contains(.musicCatalogPlayback)
                || capability.contains(.addToCloudMusicLibrary)
        }
        return (try? await MusicSubscription.current)?
            .canPlayCatalogContent ?? false
    }

    /// MediaPlayer route: store-ID queue on the
    /// application queue player. No MusicKit entitlement
    /// or developer token involved.
    @MainActor
    private static func playViaMediaPlayer(
        storeID: String, title: String,
        startAt: Double) async throws {
        if MPMediaLibrary.authorizationStatus() == .notDetermined {
            _ = await withCheckedContinuation { cont in
                MPMediaLibrary.requestAuthorization {
                    cont.resume(returning: $0)
                }
            }
        }
        activateSessionForSystemPlayer()
        let player = MPMusicPlayerController.applicationQueuePlayer
        player.repeatMode = .none
        player.shuffleMode = .off
        player.setQueue(with: MPMusicPlayerStoreQueueDescriptor(
            storeIDs: [storeID]))
        player.prepareToPlay()
        if startAt > 0 { player.currentPlaybackTime = startAt }
        player.play()
        for attempt in 0..<2 {
            for _ in 0..<20 {
                if player.playbackState == .playing {
                    // Guard the known store-queue quirk of
                    // sounding some other library song.
                    if let item = player.nowPlayingItem,
                       item.playbackStoreID != storeID,
                       !title.isEmpty, item.title != title {
                        player.stop()
                        throw SodaError.message(
                            "系统播放器放错了歌，已停止")
                    }
                    usingMediaPlayer = true
                    mediaStoreID = storeID
                    return
                }
                try await Task.sleep(nanoseconds: 250_000_000)
            }
            if attempt == 0 {
                activateSessionForSystemPlayer()
                player.prepareToPlay()
                player.play()
            }
        }
        throw SodaError.message(
            "Apple Music 没有开始播放（状态："
            + "\(player.playbackState.rawValue)）")
    }

    /// Library item with no store ID: queue the matching
    /// media item itself.
    @MainActor
    private static func playViaMediaItem(
        _ item: MPMediaItem, startAt: Double) async throws {
        activateSessionForSystemPlayer()
        let player = MPMusicPlayerController.applicationQueuePlayer
        player.repeatMode = .none
        player.shuffleMode = .off
        player.setQueue(with: MPMediaItemCollection(items: [item]))
        player.prepareToPlay()
        if startAt > 0 { player.currentPlaybackTime = startAt }
        player.play()
        for _ in 0..<20 {
            if player.playbackState == .playing {
                usingMediaPlayer = true
                mediaStoreID = item.playbackStoreID
                return
            }
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        throw SodaError.message("Apple Music 没有开始播放")
    }

    private static func mediaItem(title: String,
                                  artist: String) -> MPMediaItem? {
        let query = MPMediaQuery.songs()
        query.addFilterPredicate(MPMediaPropertyPredicate(
            value: title, forProperty: MPMediaItemPropertyTitle))
        let items = query.items ?? []
        return items.first { $0.artist == artist } ?? items.first
    }

    @MainActor
    private static func playAndVerify(
        _ player: ApplicationMusicPlayer) async throws {
        activateSessionForSystemPlayer()
        try await player.play()
        for attempt in 0..<2 {
            for _ in 0..<16 {
                if player.state.playbackStatus == .playing { return }
                try await Task.sleep(nanoseconds: 250_000_000)
            }
            if attempt == 0 {
                activateSessionForSystemPlayer()
                try await player.play()
            }
        }
        throw SodaError.message("Apple Music 没有开始播放")
    }
    #endif

    /// Play one entry. Catalog songs and library songs
    /// with a store ID go through MediaPlayer; the rest
    /// fall back to ApplicationMusicPlayer. The queue
    /// holds exactly this song: Soda's own queue owns
    /// what plays next.
    @MainActor
    static func play(handle: String, startAt: Double) async throws {
        #if canImport(MusicKit) && os(iOS)
        let (origin, raw) = splitHandle(handle)
        if origin != "library" {
            guard await canPlayCatalog() else {
                throw SodaError.message(
                    "当前账号没有 Apple Music 订阅，"
                    + "曲库歌曲播不了，只能播资料库里已有的歌")
            }
            let title = await cache.song(handle)?.title ?? ""
            try await playViaMediaPlayer(
                storeID: raw, title: title, startAt: startAt)
            return
        }
        let song: MKSong
        if let cached = await cache.song(handle) {
            song = cached
        } else {
            var request = MusicLibraryRequest<MKSong>()
            request.filter(matching: \.id, equalTo: MusicItemID(raw))
            guard let found = try await request.response().items.first
            else {
                throw SodaError.message("资料库里找不到这首歌了")
            }
            song = found
        }
        if let item = mediaItem(title: song.title,
                                artist: song.artistName) {
            let storeID = item.playbackStoreID
            if !storeID.isEmpty, storeID != "0" {
                try await playViaMediaPlayer(
                    storeID: storeID, title: song.title,
                    startAt: startAt)
            } else {
                try await playViaMediaItem(item, startAt: startAt)
            }
            return
        }
        usingMediaPlayer = false
        let player = ApplicationMusicPlayer.shared
        player.queue = ApplicationMusicPlayer.Queue(for: [song])
        try await player.prepareToPlay()
        if startAt > 0 { player.playbackTime = startAt }
        try await playAndVerify(player)
        #else
        throw SodaError.message("此平台不支持 Apple Music")
        #endif
    }

    @MainActor
    static func pausePlayback() {
        #if canImport(MusicKit) && os(iOS)
        if usingMediaPlayer {
            MPMusicPlayerController.applicationQueuePlayer.pause()
        } else {
            ApplicationMusicPlayer.shared.pause()
        }
        #endif
    }

    @MainActor
    static func resumePlayback() async throws {
        #if canImport(MusicKit) && os(iOS)
        activateSessionForSystemPlayer()
        if usingMediaPlayer {
            let player =
                MPMusicPlayerController.applicationQueuePlayer
            player.prepareToPlay()
            player.play()
            for _ in 0..<20 {
                if player.playbackState == .playing { return }
                try await Task.sleep(nanoseconds: 250_000_000)
            }
            throw SodaError.message("Apple Music 没有开始播放")
        }
        let player = ApplicationMusicPlayer.shared
        try await player.prepareToPlay()
        try await playAndVerify(player)
        #endif
    }

    @MainActor
    static func stopPlayback() {
        #if canImport(MusicKit) && os(iOS)
        MPMusicPlayerController.applicationQueuePlayer.stop()
        ApplicationMusicPlayer.shared.stop()
        usingMediaPlayer = false
        mediaStoreID = nil
        #endif
    }

    @MainActor
    static func seekPlayback(to seconds: Double) {
        #if canImport(MusicKit) && os(iOS)
        if usingMediaPlayer {
            MPMusicPlayerController.applicationQueuePlayer
                .currentPlaybackTime = seconds
        } else {
            ApplicationMusicPlayer.shared.playbackTime = seconds
        }
        #endif
    }

    /// Progress/state of whichever engine is sounding;
    /// the player polls this for scrubber, lyrics and
    /// queue advance.
    @MainActor
    static func playbackSnapshot() -> (time: Double, isPlaying: Bool) {
        #if canImport(MusicKit) && os(iOS)
        if usingMediaPlayer {
            let player =
                MPMusicPlayerController.applicationQueuePlayer
            return (player.currentPlaybackTime,
                    player.playbackState == .playing)
        }
        let player = ApplicationMusicPlayer.shared
        return (player.playbackTime,
                player.state.playbackStatus == .playing)
        #else
        return (0, false)
        #endif
    }
}

/// Apple Music library page: the listener's own songs and
/// playlists, in the same rows and queue as everything
/// else. Unauthorized state says what to do instead of
/// showing an empty page that looks broken.
struct AppleMusicLibraryView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @State private var songs: [Song] = []
    @State private var playlists: [SodaAppleMusic.LibraryPlaylist] = []
    @State private var loading = true
    @State private var message: String?
    @State private var authorized = SodaAppleMusic.isAuthorized
    @State private var authorizing = false

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: SodaSpacing.sm) {
                    SodaPageHeader(
                        title: "Apple Music",
                        subtitle: "资料库歌曲和歌单，和其他歌进同一套队列。")
                    if !authorized {
                        Text("先授权才能读资料库、搜订阅曲库。没有订阅也能播资料库里已有的歌；自签安装可能缺 MusicKit entitlement，授权或播放失败时这里会如实报错。")
                            .font(.caption)
                            .foregroundStyle(sodaPalette.secondary)
                        Button {
                            authorize()
                        } label: {
                            HStack(spacing: 8) {
                                if authorizing { ProgressView() }
                                Text(authorizing ? "授权中…" : "授权 Apple Music")
                            }
                            .frame(minHeight: SodaLayout.touchTarget)
                        }
                        .disabled(authorizing)
                    }
                    if let message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(sodaPalette.secondary)
                    }
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(
                    top: SodaSpacing.sm, leading: SodaLayout.inset,
                    bottom: SodaSpacing.md, trailing: SodaLayout.inset))
            }
            .listRowBackground(Color.clear)
            if authorized {
                if !playlists.isEmpty {
                    Section {
                        ForEach(playlists) { playlist in
                            NavigationLink {
                                AppleMusicPlaylistView(playlist: playlist)
                            } label: {
                                HStack(spacing: 12) {
                                    SodaArtwork(
                                        cover: playlist.cover,
                                        size: SodaLayout.trackArtwork)
                                    Text(playlist.name)
                                        .foregroundStyle(sodaPalette.text)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .frame(minHeight: SodaLayout.rowHeight)
                                .contentShape(Rectangle())
                            }
                            .listRowSeparator(.hidden)
                        }
                    } header: {
                        SodaSectionHeader(title: "我的歌单",
                                          subtitle: "资料库里的歌单")
                            .textCase(nil)
                    }
                    .listRowBackground(Color.clear)
                }
                Section {
                    if loading && songs.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("加载资料库")
                                .foregroundStyle(sodaPalette.secondary)
                        }
                        .listRowSeparator(.hidden)
                    } else if songs.isEmpty {
                        SodaEmptyState(
                            title: "资料库里还没有歌",
                            icon: "music.note",
                            message: "在 Apple Music 里加入资料库的歌会出现在这里；也可以直接在搜索页搜订阅曲库。")
                            .listRowSeparator(.hidden)
                    }
                    ForEach(songs) { song in
                        SongRow(song: song, list: songs)
                            .listRowSeparator(.hidden)
                    }
                    Color.clear
                        .frame(height: SodaLayout.bottomClearance)
                        .listRowSeparator(.hidden)
                } header: {
                    SodaSectionHeader(title: "资料库歌曲",
                                      subtitle: "点按播放，进同一套队列")
                        .textCase(nil)
                }
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listRowSeparatorTint(sodaPalette.text.opacity(0.07))
        .themeBackground()
        .floatingDetailBar(isDark: sodaPalette.isDark)
        .task { await load() }
        .refreshable { await load() }
    }

    private func authorize() {
        authorizing = true
        Task {
            let result = await SodaAppleMusic.requestAuthorization()
            authorizing = false
            authorized = SodaAppleMusic.isAuthorized
            message = result.message
            if result.ok { await load() }
        }
    }

    private func load() async {
        authorized = SodaAppleMusic.isAuthorized
        guard authorized else { loading = false; return }
        loading = true
        do {
            async let foundSongs = SodaAppleMusic.librarySongs()
            async let foundPlaylists = SodaAppleMusic.libraryPlaylists()
            songs = try await foundSongs
            playlists = try await foundPlaylists
            message = nil
        } catch {
            message = "读资料库失败：\(error.localizedDescription)。"
                + "自签安装可能缺 MusicKit entitlement"
        }
        loading = false
    }
}

/// One library playlist's tracks, same rows and queue.
private struct AppleMusicPlaylistView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let playlist: SodaAppleMusic.LibraryPlaylist
    @State private var songs: [Song] = []
    @State private var loading = true
    @State private var message: String?

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: SodaSpacing.sm) {
                    SodaPageHeader(title: playlist.name,
                                   subtitle: "Apple Music 资料库歌单")
                    if let message {
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(sodaPalette.secondary)
                    }
                }
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(
                    top: SodaSpacing.sm, leading: SodaLayout.inset,
                    bottom: SodaSpacing.md, trailing: SodaLayout.inset))
            }
            .listRowBackground(Color.clear)
            Section {
                if loading && songs.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("加载歌单")
                            .foregroundStyle(sodaPalette.secondary)
                    }
                    .listRowSeparator(.hidden)
                } else if songs.isEmpty {
                    SodaEmptyState(title: "这个歌单里还没有歌",
                                   icon: "music.note.list",
                                   message: "歌单里有歌后会出现在这里。")
                        .listRowSeparator(.hidden)
                }
                ForEach(songs) { song in
                    SongRow(song: song, list: songs)
                        .listRowSeparator(.hidden)
                }
                Color.clear
                    .frame(height: SodaLayout.bottomClearance)
                    .listRowSeparator(.hidden)
            }
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .listRowSeparatorTint(sodaPalette.text.opacity(0.07))
        .themeBackground()
        .floatingDetailBar(isDark: sodaPalette.isDark)
        .task {
            do {
                songs = try await SodaAppleMusic.playlistSongs(playlist.id)
            } catch {
                message = "读歌单失败：\(error.localizedDescription)"
            }
            loading = false
        }
    }
}
