import SwiftUI
import UIKit
import AVKit
import MediaPlayer
import UniformTypeIdentifiers

let sodaColor = Color(red: 0.925, green: 0.286, blue: 0.286) // HAoMusic accent #EC4949
let sodaDeep = Color(red: 0.788, green: 0.161, blue: 0.161) // #C92929
let sodaLight = Color(red: 0.973, green: 0.357, blue: 0.357) // #F75959
var sodaGradient: LinearGradient {
    LinearGradient(colors: [sodaLight, sodaColor, sodaDeep],
                   startPoint: .topLeading, endPoint: .bottomTrailing)
}
// HAoMusic layout values: content inset 24, track artwork 52, row 68,
// hero cover min(width*0.72, 340) radius 18, section title 22 bold.
enum SodaLayout {
    static let inset: CGFloat = 24
    static let trackArtwork: CGFloat = 52
    static let rowHeight: CGFloat = 68
}

struct PageTitleHeader: View {
    let title: String
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).font(.largeTitle.bold()).tracking(-0.5).lineLimit(1)
            Spacer()
        }
    }
}

struct SodaSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title2.bold()).tracking(-0.4).lineLimit(1)
            if let subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// HAoMusic detail hero: big centred artwork, title2 bold title,
// secondary subtitle, metadata capsule, 60pt play/shuffle capsules.
struct DetailHero<Actions: View>: View {
    let cover: String?
    let title: String
    var subtitle: String? = nil
    var metadata: String? = nil
    var circular = false
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        let side = min(UIScreen.main.bounds.width * 0.72, 340)
        VStack(spacing: 0) {
                CoverImage(cover: cover)
                    .frame(width: side, height: side).clipped()
                    .clipShape(circular ? SodaAnyShape(Circle())
                               : SodaAnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
                    .overlay {
                        if circular {
                            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        } else {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                    }
                    .shadow(color: .black.opacity(0.26), radius: 28, y: 16)
                Text(title).font(.title2.bold()).tracking(-0.5)
                    .multilineTextAlignment(.center).lineLimit(2)
                    .padding(.top, 24).padding(.horizontal, SodaLayout.inset)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(1).padding(.top, 8)
                        .padding(.horizontal, SodaLayout.inset)
                }
                if let metadata, !metadata.isEmpty {
                    Text(metadata).font(.footnote.weight(.semibold)).tracking(0.2)
                        .foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                        .padding(.top, 12)
                }
                actions().padding(.top, 16)
                    .padding(.horizontal, SodaLayout.inset)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20).padding(.bottom, 20)
    }
}

struct SodaAnyShape: Shape {
    private let pathFn: (CGRect) -> Path
    init<S: Shape>(_ shape: S) { pathFn = { shape.path(in: $0) } }
    func path(in rect: CGRect) -> Path { pathFn(rect) }
}

// HAoMusic primary actions: 60pt capsules, accent gradient play,
// glass shuffle, spacing 12.
struct PlayShuffleActions: View {
    @EnvironmentObject var player: Player
    let songs: [Song]
    var body: some View {
        HStack(spacing: 12) {
            Button {
                player.shuffle = false
                if let first = songs.first { player.play(first, in: songs) }
            } label: {
                Label("播放", systemImage: "play.fill")
                    .font(.body.weight(.semibold)).tracking(-0.2)
                    .frame(maxWidth: .infinity).frame(height: 60)
                    .foregroundStyle(.white)
                    .background(sodaGradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
                    .shadow(color: sodaColor.opacity(0.3), radius: 14, y: 6)
            }
            .buttonStyle(.plain).disabled(songs.isEmpty)
            Button {
                player.shuffle = true
                if let song = songs.randomElement() { player.play(song, in: songs) }
            } label: {
                Label("随机播放", systemImage: "shuffle")
                    .font(.body.weight(.semibold)).tracking(-0.2)
                    .frame(maxWidth: .infinity).frame(height: 60)
                    .foregroundStyle(sodaColor)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.16), radius: 12, y: 6)
            }
            .buttonStyle(.plain).disabled(songs.isEmpty)
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var showPlayer = false
    var body: some View {
        TabView {
            SearchView().tabItem { Label("搜索", systemImage: "magnifyingglass") }
            LibraryView().tabItem { Label("资料库", systemImage: "music.note.list") }
            SettingsView().tabItem { Label("设置", systemImage: "gearshape") }
        }
        .tint(sodaColor)
        .modifier(MiniPlayerAccessory(showPlayer: $showPlayer))
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: player.current != nil)
        .fullScreenCover(isPresented: $showPlayer) { PlayerView() }
        .alert("提示", isPresented: Binding(get: { player.error != nil }, set: { if !$0 { player.error = nil } })) {
            Button("好") { player.error = nil }
        } message: { Text(player.error ?? "") }
    }
}


// Cover loader with browser headers + cache: platform CDNs reject bare AsyncImage requests.
final class CoverCache {
    static let shared = CoverCache()
    private let cache = NSCache<NSString, UIImage>()
    func peek(_ raw: String?) -> UIImage? {
        guard let url = Self.normalized(raw) else { return nil }
        if let hit = cache.object(forKey: url.absoluteString as NSString) { return hit }
        let disk = Self.diskURL(for: url.absoluteString)
        if let data = try? Data(contentsOf: disk), let img = UIImage(data: data) {
            cache.setObject(img, forKey: url.absoluteString as NSString); return img
        }
        return nil
    }
    func image(for raw: String?) async -> UIImage? {
        guard let url = Self.normalized(raw) else { return nil }
        let key = url.absoluteString as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let disk = Self.diskURL(for: key as String)
        if let data = try? Data(contentsOf: disk), let img = UIImage(data: data) {
            cache.setObject(img, forKey: key); return img
        }
        var req = URLRequest(url: url, timeoutInterval: 15)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        if let host = url.host {
            if host.contains("126.net") { req.setValue("https://music.163.com/", forHTTPHeaderField: "Referer") }
            else if host.contains("gtimg.cn") { req.setValue("https://y.qq.com/", forHTTPHeaderField: "Referer") }
            else if host.contains("kugou") { req.setValue("https://www.kugou.com/", forHTTPHeaderField: "Referer") }
        }
        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true,
              let img = UIImage(data: data) else { return nil }
        cache.setObject(img, forKey: key)
        try? data.write(to: disk, options: .atomic)
        return img
    }
    static func diskURL(for key: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var hash: UInt64 = 5381
        for byte in key.utf8 { hash = hash &* 33 &+ UInt64(byte) }
        return dir.appendingPathComponent("\(hash).img")
    }
    static func normalized(_ raw: String?) -> URL? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix("//") { text = "https:" + text }
        if text.hasPrefix("http://") { text = "https://" + text.dropFirst(7) }
        if text.contains("126.net"), !text.contains("param=") {
            text += (text.contains("?") ? "&" : "?") + "param=400y400"
        }
        return URL(string: text)
    }
}

struct CoverImage: View {
    let cover: String?
    @State private var image: UIImage?
    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFill()
            } else {
                ZStack { sodaColor.opacity(0.15); Image(systemName: "music.note").foregroundStyle(sodaColor) }
            }
        }
        .task(id: cover) { image = await CoverCache.shared.image(for: cover) }
    }
}

struct MiniPlayerAccessory: ViewModifier {
    @EnvironmentObject var player: Player
    @Binding var showPlayer: Bool
    // HAoMusic behaviour: attach the accessory only while a track is
    // loaded. Leaving tabViewBottomAccessory on with empty content still
    // renders an empty translucent platter above the tab bar when idle,
    // so the whole modifier switches off instead. The modifier keeps
    // the TabView identity stable across the toggle.
    @ViewBuilder
    func body(content: Content) -> some View {
        if player.current != nil {
            if #available(iOS 26.0, *) {
                content.tabViewBottomAccessory {
                    InlineAwareMiniPlayer { showPlayer = true }
                }
            } else {
                content.safeAreaInset(edge: .bottom) {
                    MiniPlayer { showPlayer = true }
                        .padding(.bottom, 52)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        } else {
            content
        }
    }
}

@available(iOS 26.0, *)
private struct InlineAwareMiniPlayer: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @State private var lastKnownInline: Bool?
    let open: () -> Void
    var body: some View {
        MiniPlayer(open: open, inline: placement.map { $0 == .inline } ?? lastKnownInline ?? false)
            .onChange(of: placement.map { $0 == .inline }, initial: true) { _, isInline in
                if let isInline { lastKnownInline = isInline }
            }
    }
}

struct CoverView: View {
    let song: Song; var size: CGFloat = 48
    var body: some View {
        CoverImage(cover: song.cover)
            .frame(width: size, height: size).clipped()
            .clipShape(RoundedRectangle(cornerRadius: size > 60 ? 18 : 10, style: .continuous))
    }
}

struct SongRow: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    let song: Song; let list: [Song]
    var index: Int? = nil // album style: track number instead of artwork
    @State private var message: String?
    @State private var showComments = false
    var body: some View {
        HStack(spacing: 12) {
            if let index {
                Group {
                    if player.current?.id == song.id {
                        Image(systemName: "waveform").foregroundStyle(sodaColor)
                    } else {
                        Text("\(index)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .font(.body).frame(width: 28)
            } else {
                CoverView(song: song, size: SodaLayout.trackArtwork)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                    .foregroundStyle(player.current?.id == song.id ? sodaColor : .primary)
                Text(song.artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            if player.current?.id == song.id, index == nil {
                Image(systemName: "waveform").font(.caption.weight(.semibold)).foregroundStyle(sodaColor)
            } else {
                Text(song.durationText).font(.caption2.weight(.medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            Button { library.toggleLike(song) } label: {
                Image(systemName: library.isLiked(song) ? "heart.fill" : "heart")
                    .foregroundStyle(library.isLiked(song) ? sodaColor : .secondary)
                    .frame(width: 36, height: 44).contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
        .frame(minHeight: SodaLayout.rowHeight)
        .padding(.horizontal, 10)
        .background {
            if player.current?.id == song.id {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [sodaColor.opacity(0.12), sodaColor.opacity(0.05)],
                                         startPoint: .leading, endPoint: .trailing))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { player.play(song, in: list) }
        .contextMenu {
            Button { library.toggleLike(song) } label: { Label(library.isLiked(song) ? "取消喜欢" : "我喜欢", systemImage: "heart") }
            ForEach(library.playlists) { playlist in
                Button { library.addToPlaylist(playlist.id, song: song) } label: {
                    Label("加入「\(playlist.name)」", systemImage: "plus")
                }
            }
            Button { showComments = true } label: { Label("评论", systemImage: "text.bubble") }
            if song.localFile == nil {
                Button {
                    Task {
                        do { library.addDownload(try await player.download(song)); message = "已下载" }
                        catch { message = "下载失败：\(error.localizedDescription)" }
                    }
                } label: { Label("下载", systemImage: "arrow.down.circle") }
            }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
        .sheet(isPresented: $showComments) { CommentsView(song: song) }
    }
}

struct SearchView: View {
    @State private var keyword = ""
    @State private var results: [Song] = []
    @State private var artists: [ArtistHit] = []
    @State private var albums: [AlbumHit] = []
    @State private var playlists: [PlaylistHit] = []
    @State private var searching = false
    @State private var searched = false
    @State private var generation = 0
    @State private var tab = 0
    @State private var platformPages: [String: Int] = [:]
    @State private var hasMore = false
    @State private var loadingMore = false
    @State private var loadMoreStalled = false
    @State private var failedPlatforms: [String] = []
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                PageTitleHeader(title: "搜索")
                    .padding(.horizontal, SodaLayout.inset)
                    .padding(.top, 4).padding(.bottom, 8)
                if searched {
                    Picker("", selection: $tab) {
                        Text("单曲").tag(0)
                        Text("歌手").tag(1)
                        Text("专辑").tag(2)
                        Text("歌单").tag(3)
                    }
                    .pickerStyle(.segmented).controlSize(.large).labelsHidden()
                    .padding(4)
                    .background(Color.primary.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                    .padding(.horizontal, SodaLayout.inset)
                    .padding(.vertical, 8)
                }
                if !failedPlatforms.isEmpty {
                    Text("\(failedPlatforms.joined(separator: "、")) 搜索失败，结果不完整，点重试")
                        .font(.caption).foregroundStyle(.orange)
                        .onTapGesture { runSearch() }
                        .padding(.bottom, 6)
                }
                content
            }
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: "搜索歌曲、歌手、专辑、歌单")
            .onSubmit(of: .search) { runSearch() }
            .onChange(of: keyword) { _ in
                generation += 1
                let gen = generation
                Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    if gen == generation { runSearch() }
                }
            }
        }
    }
    @ViewBuilder private var content: some View {
        if searching && results.isEmpty && artists.isEmpty {
            ProgressView("搜索中").frame(maxHeight: .infinity)
        } else if !searched {
            EmptyState(title: "搜歌", icon: "magnifyingglass", detail: "歌曲、歌手、专辑、歌单一起搜")
        } else {
            List {
                switch tab {
                case 1:
                    if artists.isEmpty { Text("没搜到歌手").foregroundStyle(.secondary) }
                    ForEach(artists) { artist in
                        NavigationLink { ArtistView(artist: artist) } label: {
                            HStack(spacing: 12) {
                                CoverImage(cover: artist.cover)
                                    .frame(width: 52, height: 52).clipped().clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(artist.name).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                                    Text(artist.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                case 2:
                    if albums.isEmpty { Text("没搜到专辑").foregroundStyle(.secondary) }
                    ForEach(albums) { album in
                        NavigationLink { AlbumView(album: album) } label: {
                            HStack(spacing: 12) {
                                CoverImage(cover: album.cover)
                                    .frame(width: 52, height: 52).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(album.name).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                                    Text(album.artist + " · " + album.detail)
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }
                    }
                case 3:
                    if playlists.isEmpty { Text("没搜到歌单").foregroundStyle(.secondary) }
                    ForEach(playlists) { hit in
                        NavigationLink { PlaylistHitView(hit: hit) } label: {
                            HStack(spacing: 12) {
                                CoverImage(cover: hit.cover)
                                    .frame(width: 52, height: 52).clipped()
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(hit.name).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                                    Text(hit.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                default:
                    if results.isEmpty && !searching { Text("没搜到歌曲").foregroundStyle(.secondary) }
                    if !results.isEmpty {
                        Text("已显示 \(results.count) 首\(hasMore ? "，下滑继续加载" : "")")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ForEach(results) { song in
                        SongRow(song: song, list: results)
                            .onAppear {
                                // Infinite scroll: start the next page when
                                // one of the last rows appears, no manual
                                // button hunt under the mini player.
                                if hasMore, !loadingMore, !loadMoreStalled,
                                   let idx = results.firstIndex(where: { $0.id == song.id }),
                                   idx >= results.count - 8 {
                                    loadMore()
                                }
                            }
                    }
                    if hasMore {
                        HStack {
                            Spacer()
                            if loadingMore { ProgressView() }
                            Button(loadingMore ? "加载中…" : "加载更多") { loadMoreStalled = false; loadMore() }
                                .disabled(loadingMore)
                            Spacer()
                        }
                        .onAppear { if !loadingMore, !loadMoreStalled { loadMore() } }
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                }
            }.listStyle(.plain)
        }
    }
    func runSearch() {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else {
            results = []; artists = []; albums = []; playlists = []
            searched = false; failedPlatforms = []; hasMore = false; platformPages = [:]
            return
        }
        generation += 1
        let gen = generation
        searched = true
        platformPages = [:]; hasMore = false; failedPlatforms = []; loadMoreStalled = false
        if let hit = SearchService.cached(key) { results = hit; searching = false; hasMore = true }
        searching = results.isEmpty
        Task {
            async let foundArtists = SearchService.searchArtists(key)
            async let foundAlbums = SearchService.searchAlbums(key)
            async let foundPlaylists = SearchService.searchPlaylists(key)
            let (a, al, pl) = await (foundArtists, foundAlbums, foundPlaylists)
            if gen == generation { artists = a; albums = al; playlists = pl }
        }
        Task {
            let found = await SearchService.searchPage(key, page: 0) { partial in
                Task { @MainActor in
                    if gen == generation { results = partial; searching = false }
                }
            }
            if gen == generation {
                results = found.songs; searching = false
                failedPlatforms = found.failedPlatforms; hasMore = found.hasMore
                platformPages = found.nextPages
            }
        }
    }
    func loadMore() {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty, hasMore, !loadingMore else { return }
        loadingMore = true
        let gen = generation
        let pages = platformPages.isEmpty
            ? ["网易云": 1, "QQ音乐": 1, "酷狗": 1] : platformPages
        Task {
            let found = await SearchService.searchPage(key, pages: pages)
            if gen == generation {
                var seen = Set(results.map(\.id))
                let added = found.songs.filter { seen.insert($0.id).inserted }
                results += added
                // A round that added nothing because a platform failed
                // must not auto-retry in a loop; manual tap retries it.
                loadMoreStalled = added.isEmpty && !found.failedPlatforms.isEmpty
                platformPages = found.nextPages
                // Keep paging while any platform still has pages, even if
                // this round added nothing new (failed platform retries
                // its own page; exhausted ones are skipped).
                hasMore = found.hasMore
                failedPlatforms = found.failedPlatforms
            }
            loadingMore = false
        }
    }
}

struct LibraryView: View {
    @EnvironmentObject var library: Library
    @State private var showImport = false
    @State private var showCreate = false
    @State private var newName = ""
    @State private var showFileImporter = false
    @State private var message: String?
    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink { SongListView(title: "我喜欢的音乐", songs: library.liked) } label: {
                        libraryRow("我喜欢的音乐", icon: "heart.fill", color: sodaColor, count: library.liked.count)
                    }
                    NavigationLink { SongListView(title: "最近播放", songs: library.recent) } label: {
                        libraryRow("最近播放", icon: "clock.fill", color: .gray, count: library.recent.count)
                    }
                    NavigationLink { DownloadsView() } label: {
                        libraryRow("已下载 / 本地", icon: "arrow.down.circle.fill", color: .blue, count: library.downloads.count)
                    }
                    NavigationLink { ReportView() } label: {
                        libraryRow("听歌报告", icon: "chart.bar.fill", color: .orange, count: nil)
                    }
                }
                Section("我的歌单") {
                    ForEach(library.playlists) { playlist in
                        NavigationLink { SongListView(title: playlist.name, songs: playlist.songs) } label: {
                            HStack(spacing: 12) {
                                if let first = playlist.songs.first {
                                    CoverView(song: first, size: 52)
                                } else {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.secondary.opacity(0.15))
                                        Image(systemName: "music.note.list").foregroundStyle(.secondary)
                                    }.frame(width: 52, height: 52)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(playlist.name).lineLimit(1)
                                    Text("\(playlist.songs.count) 首").font(.subheadline).foregroundStyle(.secondary)
                                }
                            }.padding(.vertical, 2)
                        }
                    }
                    .onDelete { offsets in
                        for i in offsets { library.deletePlaylist(library.playlists[i].id) }
                    }
                }
                Section {
                    Button { showImport = true } label: { Label("导入歌单", systemImage: "link") }
                    Button { showCreate = true } label: { Label("新建歌单", systemImage: "plus") }
                    Button { showFileImporter = true } label: { Label("导入本地音频", systemImage: "folder") }
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("资料库")
            .navigationBarTitleDisplayMode(.large)
            .sheet(isPresented: $showImport) { ImportView() }
            .alert("新建歌单", isPresented: $showCreate) {
                TextField("歌单名", text: $newName)
                Button("取消", role: .cancel) { newName = "" }
                Button("创建") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    if !name.isEmpty { library.addPlaylist(name: name, songs: []) }
                    newName = ""
                }
            }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.audio], allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    for url in urls { importLocal(url) }
                    message = "已导入 \(urls.count) 个文件"
                case .failure(let error):
                    message = "导入失败：\(error.localizedDescription)"
                }
            }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: { Text(message ?? "") }
        }
    }
    private func libraryRow(_ title: String, icon: String, color: Color, count: Int?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            Text(title)
            Spacer()
            if let count { Text("\(count)").foregroundStyle(.secondary) }
        }.padding(.vertical, 2)
    }
    func importLocal(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = dir.appendingPathComponent(url.lastPathComponent)
        try? FileManager.default.removeItem(at: dest)
        guard (try? FileManager.default.copyItem(at: url, to: dest)) != nil else { return }
        let name = url.deletingPathExtension().lastPathComponent
        library.addDownload(Song(name: name, artist: "本地", platform: .local,
                                 handle: dest.lastPathComponent, localFile: dest.path))
    }
}

struct SongListView: View {
    @EnvironmentObject var player: Player
    let title: String; let songs: [Song]
    var cover: String? = nil
    var subtitle: String? = nil
    var circular = false
    var albumStyle = false
    var body: some View {
        Group {
            if songs.isEmpty {
                EmptyState(title: "还没有歌曲", icon: "music.note")
            } else {
                List {
                    Section {
                        DetailHero(cover: cover ?? songs.first?.cover, title: title,
                                   subtitle: subtitle,
                                   metadata: "\(songs.count) 首歌曲",
                                   circular: circular) {
                            PlayShuffleActions(songs: songs)
                        }
                        .listRowSeparator(.hidden)
                        .listRowInsets(EdgeInsets())
                    }
                    Section {
                        if albumStyle {
                            ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                                SongRow(song: song, list: songs, index: i + 1)
                            }
                        } else {
                            ForEach(songs) { song in SongRow(song: song, list: songs) }
                        }
                    }
                    Color.clear.frame(height: 90).listRowSeparator(.hidden)
                }.listStyle(.plain)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DownloadsView: View {
    @EnvironmentObject var library: Library
    var body: some View {
        Group {
            if library.downloads.isEmpty {
                EmptyState(title: "还没有本地歌曲", icon: "arrow.down.circle", detail: "下载的歌和导入的音频都在这里")
            } else {
                List {
                    ForEach(library.downloads) { song in SongRow(song: song, list: library.downloads) }
                        .onDelete { offsets in
                            for i in offsets { library.deleteDownload(library.downloads[i]) }
                        }
                }.listStyle(.plain)
            }
        }.navigationTitle("已下载 / 本地")
    }
}

struct ImportView: View {
    @Environment(\.dismiss) var dismiss
    @EnvironmentObject var library: Library
    @State private var text = ""
    @State private var busy = false
    @State private var message: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("粘贴歌单链接或歌曲文本") {
                    TextEditor(text: $text).frame(minHeight: 140)
                    Text("支持网易、QQ 歌单链接；文本每行一首「歌名 - 歌手」。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(busy ? "导入中…" : "一键导入") {
                    busy = true
                    Task {
                        do {
                            let playlist = try await SearchService.importPlaylist(text)
                            library.addPlaylist(name: playlist.name, songs: playlist.songs)
                            dismiss()
                        } catch { message = error.localizedDescription }
                        busy = false
                    }
                }.disabled(busy || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .navigationTitle("导入歌单")
            .toolbar { Button("取消") { dismiss() } }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: { Text(message ?? "") }
        }
    }
}

// Mini player and player page follow HAoMusic's Apple-mode layout values:
// mini 30pt cover / 12pt title / 44pt controls / 2pt progress line;
// player inset 24, controls width min(available-16, 420), metric scale
// clamped 0.95...1.15, scrubber 52, transport 82, volume 32, utility 50,
// gaps 24 / 36 / 4 (all scaled).

private struct MiniControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.62 : 1.0)
            .animation(configuration.isPressed
                ? .spring(response: 0.23, dampingFraction: 0.7)
                : .spring(response: 0.22, dampingFraction: 0.7),
                value: configuration.isPressed)
    }
}

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    let open: () -> Void
    var inline = false
    var body: some View {
        if let song = player.current {
            content(song)
        }
    }
    @ViewBuilder private func content(_ song: Song) -> some View {
        if #available(iOS 26.0, *) {
            // System accessory owns the glass surface; no own background.
            bar(song, inline: inline)
        } else {
            bar(song, inline: false)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
                .padding(.horizontal, 12)
        }
    }
    private func bar(_ song: Song, inline: Bool) -> some View {
        HStack(spacing: 4) {
            Button(action: open) {
                HStack(alignment: .top, spacing: 8) {
                    CoverImage(cover: song.cover)
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(song.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary).lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(player.isLoading ? "加载中…" : song.artist)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .contentShape(Rectangle())
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(song.name)，\(song.artist)")
            .accessibilityHint("打开正在播放")
            if !inline {
                Button { player.previous() } label: {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(MiniControlButtonStyle())
                .accessibilityLabel("上一首")
            }
            Button { player.toggle() } label: {
                Group {
                    if player.isLoading {
                        ProgressView().progressViewStyle(.circular)
                            .tint(.primary).controlSize(.small)
                    } else if #available(iOS 17.0, *) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                    }
                }
                .foregroundStyle(.primary)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(MiniControlButtonStyle())
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            if !inline {
                Button { player.next() } label: {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(MiniControlButtonStyle())
                .accessibilityLabel("下一首")
            }
        }
        .padding(.leading, 12).padding(.trailing, 6).padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                let fraction = player.duration > 0
                    ? min(max(player.position / player.duration, 0), 1) : 0
                Rectangle().fill(sodaGradient)
                    .frame(width: geo.size.width * fraction, height: 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 2)
        }
        .simultaneousGesture(DragGesture(minimumDistance: 8).onEnded { value in
            if value.translation.height < -24 { open() }
        })
    }
}

private struct AppleMetrics {
    let scale: CGFloat
    init(width: CGFloat) { scale = min(1.15, max(0.95, width / 356)) }
    var progressHeight: CGFloat { 52 * scale }
    var progressGap: CGFloat { 24 * scale }
    var transportHeight: CGFloat { 82 * scale }
    var transportGap: CGFloat { 36 * scale }
    var volumeHeight: CGFloat { 32 * scale }
    var utilityGap: CGFloat { 4 * scale }
    var utilityHeight: CGFloat { 50 * scale }
    var trackHeight: CGFloat { 7 * scale }
    var controlsHeight: CGFloat {
        progressHeight + progressGap + transportHeight + transportGap
            + volumeHeight + utilityGap + utilityHeight
    }
}

private struct SystemVolumeSlider: UIViewRepresentable {
    final class AlignedVolumeView: MPVolumeView {
        override func volumeSliderRect(forBounds bounds: CGRect) -> CGRect { bounds }
    }
    func makeUIView(context: Context) -> MPVolumeView {
        let view = AlignedVolumeView(frame: CGRect(x: 0, y: 0, width: 200, height: 32))
        view.showsRouteButton = false
        view.tintColor = .white
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        uiView.tintColor = .white
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: MPVolumeView,
                      context: Context) -> CGSize {
        CGSize(width: proposal.width ?? 200, height: 32)
    }
}

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor(sodaColor)
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = .white
        uiView.activeTintColor = UIColor(sodaColor)
    }
}

struct PlayerView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var showComments = false
    @State private var scrubbing: Double?
    @State private var bounceScale: CGFloat = 1
    @State private var artistHit: ArtistHit?
    @State private var resolvingArtist = false
    @State private var artistMessage: String?

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .top) {
                background(size: geo.size)
                if let song = player.current {
                    page(song, size: geo.size, topInset: geo.safeAreaInsets.top,
                         bottomInset: geo.safeAreaInsets.bottom)
                } else {
                    EmptyState(title: "还没播放", icon: "music.note")
                        .foregroundStyle(.white)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
                // Apple Music full-screen grabber + dismiss
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityLabel("关闭播放页")
                    Spacer()
                    Capsule().fill(.white.opacity(0.45)).frame(width: 36, height: 5)
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(.horizontal, 12)
                .padding(.top, geo.safeAreaInsets.top + 2)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .sheet(isPresented: $showQueue) { queueSheet }
        .sheet(isPresented: $showComments) {
            if let song = player.current { CommentsView(song: song) }
        }
        .sheet(item: $artistHit) { artist in
            NavigationStack {
                ArtistView(artist: artist)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { artistHit = nil }
                        }
                    }
            }
            .environmentObject(player)
            .environmentObject(library)
            .tint(sodaColor)
        }
        .alert("提示", isPresented: Binding(get: { artistMessage != nil },
                                           set: { if !$0 { artistMessage = nil } })) {
            Button("好") { artistMessage = nil }
        } message: { Text(artistMessage ?? "") }
    }

    private func background(size: CGSize) -> some View {
        ZStack {
            Color.black
            if let cover = player.current?.cover {
                CoverImage(cover: cover)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .blur(radius: 80).opacity(0.85)
            }
            Color.black.opacity(0.35)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .ignoresSafeArea()
    }

    private func page(_ song: Song, size: CGSize, topInset: CGFloat, bottomInset: CGFloat) -> some View {
        let inset: CGFloat = 24
        let width = max(0, min(size.width - inset * 2, 960))
        let controlsWidth = max(0, min(width - 16, 420))
        let metrics = AppleMetrics(width: controlsWidth)
        let coverSize = max(0, min(width,
            size.height - topInset - bottomInset - 52 - metrics.controlsHeight - 56 - 32))
        return VStack(spacing: 0) {
            if showLyrics {
                HStack(spacing: 12) {
                    artwork(song, side: 72, expanded: false)
                    titleRow(song).frame(maxWidth: .infinity)
                }
                .frame(width: controlsWidth)
                .frame(minHeight: 72)
                LyricsView()
                    .frame(width: controlsWidth)
                    .frame(maxHeight: .infinity)
            } else {
                artwork(song, side: coverSize, expanded: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                titleRow(song)
                    .frame(width: controlsWidth, alignment: .leading)
                    .frame(minHeight: 56)
                    .padding(.top, 20).padding(.bottom, 12)
            }
            controls(width: controlsWidth, metrics: metrics)
        }
        .frame(width: width)
        .padding(.top, topInset + 44).padding(.bottom, bottomInset + 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .gesture(DragGesture(minimumDistance: 24).onEnded { value in
            if value.translation.height > 90 { dismiss() }
        })
    }

    private func artwork(_ song: Song, side: CGFloat, expanded: Bool) -> some View {
        let displayed = expanded && !player.isPlaying ? side * 0.74 : side
        return CoverImage(cover: song.cover)
            .frame(width: displayed, height: displayed)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
            .shadow(color: .black.opacity(expanded ? (player.isPlaying ? 0.34 : 0.18) : 0),
                    radius: expanded ? (player.isPlaying ? 26 : 14) : 0,
                    y: expanded ? (player.isPlaying ? 15 : 8) : 0)
            .scaleEffect(expanded ? bounceScale * (player.dynamicCover && player.isPlaying ? 1.04 : 1) : 1)
            .animation(player.dynamicCover && player.isPlaying && !reduceMotion
                ? .easeInOut(duration: 6).repeatForever(autoreverses: true) : .default,
                value: player.isPlaying)
            .frame(width: side, height: side)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onTapGesture {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                    showLyrics.toggle()
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.48), value: player.isPlaying)
            .task(id: expanded && player.isPlaying && !reduceMotion) { await bounce() }
            .accessibilityLabel(expanded ? "显示歌词" : "显示大封面")
    }

    private func bounce() async {
        bounceScale = 1
        guard player.isPlaying, !reduceMotion else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.17)) { bounceScale = 1.055 }
        do { try await Task.sleep(for: .milliseconds(170)) } catch { return }
        guard !Task.isCancelled else { return }
        if #available(iOS 17, *) {
            withAnimation(.spring(duration: 0.42, bounce: 0.24)) { bounceScale = 1 }
        } else {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.76)) { bounceScale = 1 }
        }
    }

    private func artistNames(_ artist: String) -> [String] {
        var parts = [artist]
        for separator in [" / ", "/", "、", " & ", " feat. ", " feat ", " ft. ", "，", ","] {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        var seen = Set<String>()
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    @ViewBuilder
    private func artistButton(_ song: Song) -> some View {
        let names = artistNames(song.artist)
        let label = HStack(spacing: 5) {
            Text(song.artist)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            if resolvingArtist {
                ProgressView().tint(.white).scaleEffect(0.65)
            }
        }
        Group {
            if names.count > 1 {
                Menu {
                    ForEach(names, id: \.self) { name in
                        Button(name) { openArtist(name, from: song) }
                    }
                } label: { label }
            } else {
                Button {
                    if let name = names.first { openArtist(name, from: song) }
                } label: { label }
                .buttonStyle(.plain)
            }
        }
        .disabled(resolvingArtist || song.platform == .local || names.isEmpty)
        .accessibilityLabel("查看歌手 \(song.artist)")
        .accessibilityHint("打开歌手页")
    }

    private func openArtist(_ name: String, from song: Song) {
        guard !resolvingArtist else { return }
        resolvingArtist = true
        Task { @MainActor in
            let hit = await SearchService.resolveArtist(name)
            resolvingArtist = false
            // Song changed while resolving: do not present a stale artist.
            guard player.current?.artist == song.artist else { return }
            if let hit { artistHit = hit }
            else { artistMessage = "没找到歌手「\(name)」" }
        }
    }

    private func titleRow(_ song: Song) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name)
                    .font(.title3.weight(.semibold)).tracking(-0.3)
                    .foregroundStyle(.white).lineLimit(1)
                artistButton(song)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Menu {
                ForEach(library.playlists) { playlist in
                    Button { library.addToPlaylist(playlist.id, song: song) } label: {
                        Label("加入「\(playlist.name)」", systemImage: "plus")
                    }
                }
                if library.playlists.isEmpty {
                    Text("还没有歌单")
                }
            } label: {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("添加到歌单")
            Button { library.toggleLike(song) } label: {
                Image(systemName: library.isLiked(song) ? "star.fill" : "star")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("我喜欢")
            Menu {
                Button { library.toggleLike(song) } label: {
                    Label(library.isLiked(song) ? "取消喜欢" : "我喜欢", systemImage: "heart")
                }
                Menu {
                    ForEach(Quality.allCases) { q in
                        Button { player.setQuality(q) } label: {
                            if player.quality == q {
                                Label("\(q.name) · \(q.detail)", systemImage: "checkmark")
                            } else { Text("\(q.name) · \(q.detail)") }
                        }
                    }
                } label: { Label("音质", systemImage: "waveform") }
                Menu {
                    ForEach(EQPreset.allCases) { preset in
                        Button { player.eqPreset = preset } label: {
                            if player.eqPreset == preset {
                                Label(preset.name, systemImage: "checkmark")
                            } else { Text(preset.name) }
                        }
                    }
                } label: { Label("音效", systemImage: "slider.horizontal.3") }
                Button { showComments = true } label: {
                    Label("歌曲评论", systemImage: "text.bubble")
                }
                if song.localFile == nil {
                    Button {
                        Task {
                            if let saved = try? await player.download(song) {
                                library.addDownload(saved)
                            }
                        }
                    } label: { Label("下载", systemImage: "arrow.down.circle") }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .medium))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
        }
    }

    private func controls(width: CGFloat, metrics: AppleMetrics) -> some View {
        VStack(spacing: 0) {
            scrubber(metrics: metrics)
            Color.clear.frame(height: metrics.progressGap)
            transport(width: width, height: metrics.transportHeight)
            Color.clear.frame(height: metrics.transportGap)
            volumeRow.frame(height: metrics.volumeHeight)
            Color.clear.frame(height: metrics.utilityGap)
            utilityBar.frame(height: metrics.utilityHeight)
        }
        .frame(width: width)
    }

    private func scrubber(metrics: AppleMetrics) -> some View {
        let total = max(player.duration, 1)
        let value = scrubbing ?? player.position
        let fraction = min(max(value / total, 0), 1)
        return VStack(spacing: 5) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25))
                        .frame(width: geo.size.width, height: metrics.trackHeight)
                    Capsule().fill(LinearGradient(
                        colors: [.white, .white.opacity(0.82)],
                        startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * fraction, height: metrics.trackHeight)
                        .opacity(fraction > 0 ? 1 : 0)
                    Circle().fill(.white)
                        .frame(width: 13, height: 13)
                        .overlay(Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                        .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
                        .offset(x: geo.size.width * fraction - 6.5)
                        .opacity(scrubbing != nil ? 1 : 0)
                }
                .frame(width: geo.size.width, height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in
                        scrubbing = min(max(g.location.x / max(geo.size.width, 1), 0), 1) * total
                    }
                    .onEnded { _ in
                        if let v = scrubbing { player.seek(v); scrubbing = nil }
                    })
            }
            .frame(height: 24)
            HStack {
                Text(timeText(value))
                Spacer()
                qualityBadge
                Spacer()
                Text("−" + timeText(max(player.duration - value, 0)))
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.white.opacity(0.55))
        }
        .frame(height: metrics.progressHeight)
    }

    private var qualityBadge: some View {
        Menu {
            ForEach(Quality.allCases) { q in
                Button { player.setQuality(q) } label: {
                    if player.quality == q {
                        Label("\(q.name) · \(q.detail)", systemImage: "checkmark")
                    } else {
                        Text("\(q.name) · \(q.detail)")
                    }
                }
            }
        } label: {
            Label(player.quality.name, systemImage: "waveform")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(.black.opacity(0.35),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
        }
        .accessibilityLabel("选择音质，当前\(player.quality.name)")
    }

    private func transport(width: CGFloat, height: CGFloat) -> some View {
        let glyphScale = min(1, width / 280)
        let slot = width / 5
        return HStack(spacing: 0) {
            transportButton(icon: "shuffle", label: "随机播放",
                            size: 17 * glyphScale, width: slot, height: height,
                            active: player.shuffle) { player.shuffle.toggle() }
            transportButton(icon: "backward.fill", label: "上一首",
                            size: 28 * glyphScale, width: slot, height: height) {
                player.previous()
            }
            Button { player.toggle() } label: {
                Group {
                    if player.isLoading {
                        ProgressView().tint(.white).scaleEffect(1.4)
                    } else if #available(iOS 17.0, *) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 40 * glyphScale, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 40 * glyphScale, weight: .semibold))
                    }
                }
                .frame(width: slot, height: height).contentShape(Rectangle())
                .foregroundStyle(.white)
            }
            .buttonStyle(TransportButtonStyle(diameter: min(slot, height, 40 * glyphScale + 16)))
            .accessibilityLabel(player.isLoading ? "正在加载" : (player.isPlaying ? "暂停" : "播放"))
            transportButton(icon: "forward.fill", label: "下一首",
                            size: 28 * glyphScale, width: slot, height: height) {
                player.next()
            }
            transportButton(icon: player.repeatOne ? "repeat.1" : "repeat",
                            label: "循环模式", size: 17 * glyphScale,
                            width: slot, height: height,
                            active: player.repeatOne) { player.repeatOne.toggle() }
        }
    }

    private func transportButton(icon: String, label: String, size: CGFloat,
                                 width: CGFloat, height: CGFloat,
                                 active: Bool = false,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: width, height: height)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? AnyShapeStyle(LinearGradient(
                            colors: [.white.opacity(0.16), .white.opacity(0.07)],
                            startPoint: .top, endPoint: .bottom))
                            : AnyShapeStyle(Color.clear))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(active ? AnyShapeStyle(.white.opacity(0.18))
                                                 : AnyShapeStyle(Color.clear), lineWidth: 0.5))
                        .frame(width: min(width, size + 16), height: min(height, size + 12))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(TransportButtonStyle(diameter: min(width, height, size + 16)))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: active)
        .accessibilityLabel(label)
        .accessibilityValue(active ? "已开启" : "")
    }

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 13)).accessibilityHidden(true)
            SystemVolumeSlider()
                .frame(maxWidth: .infinity).frame(height: 32)
                .layoutPriority(1)
                .accessibilityLabel("音量")
        }
        .foregroundStyle(.white.opacity(0.6))
    }

    private var utilityBar: some View {
        HStack(spacing: 0) {
            RoutePicker().frame(width: 44, height: 44)
                .accessibilityLabel("隔空播放")
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                utilityButton("歌曲评论", icon: "text.bubble", selected: showComments) {
                    showComments = true
                }
                utilityButton("待播清单", icon: "list.bullet", selected: showQueue) {
                    showQueue = true
                }
                utilityButton("歌词", icon: "quote.bubble", selected: showLyrics) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        showLyrics.toggle()
                    }
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func utilityButton(_ label: String, icon: String, selected: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(selected ? .white : .white.opacity(0.6))
                .frame(width: 44, height: 44)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(LinearGradient(
                                colors: [.white.opacity(0.16), .white.opacity(0.07)],
                                startPoint: .top, endPoint: .bottom))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                            .padding(4)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selected)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var queueSheet: some View {
        NavigationStack {
            List(player.queue) { song in
                HStack {
                    CoverView(song: song, size: 48)
                    VStack(alignment: .leading) {
                        Text(song.name).lineLimit(1)
                            .foregroundStyle(player.current?.id == song.id ? sodaColor : .primary)
                        Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.onTapGesture { player.play(song, in: player.queue) }
            }.listStyle(.plain).navigationTitle("接下来播放")
        }.presentationDetents([.medium, .large])
    }

    private func timeText(_ s: Double) -> String {
        let v = max(Int(s), 0); return String(format: "%d:%02d", v / 60, v % 60)
    }
}

private struct TransportButtonStyle: ButtonStyle {
    var diameter: CGFloat = 44
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .background {
                Circle()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.1 : 0))
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            }
            .animation(reduceMotion ? nil
                : .easeOut(duration: configuration.isPressed ? 0.1 : 0.24),
                value: configuration.isPressed)
    }
}

struct LyricsView: View {
    @EnvironmentObject var player: Player
    var body: some View {
        if player.lyrics.isEmpty {
            EmptyState(title: "暂无歌词", icon: "text.quote")
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(player.lyrics.enumerated()), id: \.offset) { index, line in
                            Text(line.1)
                                .font(index == activeIndex ? .title3.bold() : .body)
                                .foregroundStyle(index == activeIndex ? .white : .white.opacity(0.45))
                                .id(index)
                                .onTapGesture { player.seek(line.0) }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding()
                }
                .onChange(of: activeIndex) { new in
                    withAnimation { proxy.scrollTo(new, anchor: .center) }
                }
            }
        }
    }
    var activeIndex: Int {
        var idx = 0
        for (i, line) in player.lyrics.enumerated() where line.0 <= player.position { idx = i }
        return idx
    }
}

struct SettingsView: View {
    @EnvironmentObject var player: Player
    @State private var quality: Quality = .hires
    @State private var message: String?
    @State private var updatingSource = false
    @State private var checkingLines = false
    @State private var lineResults: [NativeLine: NativeLineProbeResult] = [:]
    @State private var lastSourceUpdate: Date? = NativeSourceProvider.lastConfigurationUpdate
    var body: some View {
        NavigationStack {
            Form {
                Section("音质") {
                    Picker("播放音质", selection: $quality) {
                        ForEach(Quality.allCases) { q in Text(q.name).tag(q) }
                    }
                    .onChange(of: quality) { new in player.setQuality(new) }
                }
                Section("播放") {
                    Toggle("AutoMix 交叉淡化", isOn: $player.autoMix)
                    Toggle("动态封面（播放页 + 锁屏）", isOn: $player.dynamicCover)
                }
                Section("音效") {
                    Picker("均衡器", selection: $player.eqPreset) {
                        ForEach(EQPreset.allCases) { preset in Text(preset.name).tag(preset) }
                    }
                }
                Section("音源") {
                    Button {
                        updateSource()
                    } label: {
                        HStack {
                            Text(updatingSource ? "更新中…" : "更新音源")
                            Spacer()
                            if updatingSource { ProgressView() }
                        }
                    }.disabled(updatingSource)
                    if let lastSourceUpdate {
                        HStack {
                            Text("上次更新").foregroundStyle(.secondary)
                            Spacer()
                            Text(lastSourceUpdate.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Button {
                        checkLines()
                    } label: {
                        HStack {
                            Text(checkingLines ? "检测中…" : "检测线路")
                            Spacer()
                            if checkingLines { ProgressView() }
                        }
                    }.disabled(checkingLines)
                    ForEach(NativeLine.allCases) { line in
                        HStack {
                            Text(line.displayName)
                            Spacer()
                            if let result = lineResults[line] {
                                Text(result.isReachable ? "通 \(result.milliseconds)ms" : "不通")
                                    .foregroundStyle(result.isReachable ? .green : .red)
                            } else {
                                Text(checkingLines ? "检测中" : "未检测")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("关于") {
                    HStack { Text("Soda"); Spacer(); Text("0.1.0").foregroundStyle(.secondary) }
                    Text("无登录，歌单和喜欢都存在本机。")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .onAppear { quality = player.quality }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: { Text(message ?? "") }
        }
    }
    private func updateSource() {
        updatingSource = true
        Task {
            do {
                let update = try await NativeSourceProvider.refreshConfiguration()
                lastSourceUpdate = update.updatedAt
                message = "音源已更新，共 \(update.lines.count) 条线路"
            } catch {
                message = "更新失败：\(error.localizedDescription)"
            }
            updatingSource = false
        }
    }
    private func checkLines() {
        checkingLines = true
        lineResults = [:]
        Task {
            await withTaskGroup(of: NativeLineProbeResult.self) { group in
                for line in NativeLine.allCases {
                    group.addTask { await NativeSourceProvider.probe(line: line) }
                }
                for await result in group {
                    lineResults[result.line] = result
                }
            }
            checkingLines = false
        }
    }
}

struct EmptyState: View {
    let title: String; let icon: String; var detail: String? = nil
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(sodaColor)
                .frame(width: 84, height: 84)
                .background(Color.secondary.opacity(0.12), in: Circle())
            Text(title).font(.title3.weight(.bold))
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct ArtistView: View {
    let artist: ArtistHit
    @State private var songs: [Song] = []
    @State private var loading = true
    var body: some View {
        Group {
            if loading { ProgressView("加载中") }
            else if songs.isEmpty { EmptyState(title: "暂无歌曲", icon: "person") }
            else { SongListView(title: artist.name, songs: songs, cover: artist.cover, subtitle: artist.detail, circular: true) }
        }
        .navigationTitle(artist.name)
        .task { songs = await SearchService.artistSongs(artist.id); loading = false }
    }
}

struct AlbumView: View {
    let album: AlbumHit
    @State private var songs: [Song] = []
    @State private var loading = true
    var body: some View {
        Group {
            if loading { ProgressView("加载中") }
            else if songs.isEmpty { EmptyState(title: "暂无歌曲", icon: "square.stack") }
            else { SongListView(title: album.name, songs: songs, cover: album.cover, subtitle: album.artist, albumStyle: true) }
        }
        .navigationTitle(album.name)
        .task { songs = await SearchService.albumSongs(album.id); loading = false }
    }
}

struct PlaylistHitView: View {
    @EnvironmentObject var library: Library
    let hit: PlaylistHit
    @State private var songs: [Song] = []
    @State private var loading = true
    @State private var saved = false
    var body: some View {
        Group {
            if loading { ProgressView("加载中") }
            else if songs.isEmpty { EmptyState(title: "暂无歌曲", icon: "music.note.list") }
            else {
                VStack {
                    SongListView(title: hit.name, songs: songs, cover: hit.cover, subtitle: hit.detail)
                    Button(saved ? "已收藏到我的歌单" : "收藏到我的歌单") {
                        library.addPlaylist(name: hit.name, songs: songs); saved = true
                    }.disabled(saved).padding()
                }
            }
        }
        .navigationTitle(hit.name)
        .task {
            songs = (try? await SearchService.neteasePlaylist(hit.id))?.songs ?? []
            loading = false
        }
    }
}

struct CommentsView: View {
    @Environment(\.dismiss) var dismiss
    let song: Song
    @State private var comments: [SongComment] = []
    @State private var loading = true
    var body: some View {
        NavigationStack {
            Group {
                if loading { ProgressView("加载评论") }
                else if comments.isEmpty { EmptyState(title: "暂无评论", icon: "text.bubble") }
                else {
                    List(comments) { comment in
                        HStack(alignment: .top, spacing: 10) {
                            CoverImage(cover: comment.avatar)
                                .frame(width: 36, height: 36).clipped().clipShape(Circle())
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(comment.nickname).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Spacer()
                                    Label("\(comment.liked)", systemImage: "hand.thumbsup")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Text(comment.content).font(.body)
                                Text(comment.timeText).font(.caption).foregroundStyle(.secondary)
                            }
                        }.padding(.vertical, 2)
                    }.listStyle(.plain)
                }
            }
            .navigationTitle("评论")
            .toolbar { Button("关闭") { dismiss() } }
            .task(id: song.id) {
                loading = true; comments = []
                let loaded = await SearchService.comments(for: song)
                if !Task.isCancelled { comments = loaded; loading = false }
            }
        }
    }
}

struct ReportView: View {
    @EnvironmentObject var library: Library
    var body: some View {
        List {
            Section("概览") {
                HStack { Text("今日播放"); Spacer(); Text("\(library.todayCount) 首").foregroundStyle(.secondary) }
                HStack { Text("累计播放"); Spacer(); Text("\(library.totalPlays) 首").foregroundStyle(.secondary) }
                HStack { Text("我喜欢"); Spacer(); Text("\(library.liked.count) 首").foregroundStyle(.secondary) }
                HStack { Text("已下载 / 本地"); Spacer(); Text("\(library.downloads.count) 首").foregroundStyle(.secondary) }
                HStack { Text("我的歌单"); Spacer(); Text("\(library.playlists.count) 个").foregroundStyle(.secondary) }
            }
            if !library.topArtists.isEmpty {
                Section("最常听歌手") {
                    ForEach(Array(library.topArtists.enumerated()), id: \.offset) { _, item in
                        HStack { Text(item.0); Spacer(); Text("\(item.1) 次").foregroundStyle(.secondary) }
                    }
                }
            }
            if !library.topSongs.isEmpty {
                Section("最常听歌曲") {
                    ForEach(library.topSongs, id: \.song.id) { stat in
                        HStack(spacing: 12) {
                            CoverView(song: stat.song, size: 40)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(stat.song.name).lineLimit(1)
                                Text(stat.song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text("\(stat.count) 次").foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if library.totalPlays == 0 {
                Section { Text("播几首歌，这里就会有你的听歌报告。").foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("听歌报告")
    }
}
