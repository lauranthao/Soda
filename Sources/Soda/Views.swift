import SwiftUI
import UIKit
import UniformTypeIdentifiers

let sodaColor = Color(red: 0.04, green: 0.61, blue: 0.78)

struct ContentView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var showPlayer = false
    var body: some View {
        TabView {
            SearchView().tabItem { Label("搜索", systemImage: "magnifyingglass") }
            LibraryView().tabItem { Label("歌单", systemImage: "music.note.list") }
            SettingsView().tabItem { Label("设置", systemImage: "gearshape") }
        }
        .tint(sodaColor)
        .modifier(MiniPlayerAccessory(showPlayer: $showPlayer))
        .sheet(isPresented: $showPlayer) { PlayerView() }
        .alert("提示", isPresented: Binding(get: { player.error != nil }, set: { if !$0 { player.error = nil } })) {
            Button("好") { player.error = nil }
        } message: { Text(player.error ?? "") }
    }
}


// Cover loader with browser headers + cache: platform CDNs reject bare AsyncImage requests.
final class CoverCache {
    static let shared = CoverCache()
    private let cache = NSCache<NSString, UIImage>()
    func image(for raw: String?) async -> UIImage? {
        guard let url = Self.normalized(raw) else { return nil }
        let key = url.absoluteString as NSString
        if let hit = cache.object(forKey: key) { return hit }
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
        return img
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
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.tabViewBottomAccessory {
                if player.current != nil {
                    MiniPlayer { showPlayer = true }
                }
            }
        } else {
            content.safeAreaInset(edge: .bottom) {
                if player.current != nil {
                    MiniPlayer { showPlayer = true }
                        .padding(.bottom, 52)
                }
            }
        }
    }
}

struct CoverView: View {
    let song: Song; var size: CGFloat = 48
    var body: some View {
        CoverImage(cover: song.cover)
            .frame(width: size, height: size).clipped()
            .clipShape(RoundedRectangle(cornerRadius: size > 60 ? 12 : 6))
    }
}

struct SongRow: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    let song: Song; let list: [Song]
    @State private var message: String?
    @State private var showComments = false
    var body: some View {
        HStack(spacing: 12) {
            CoverView(song: song)
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name).lineLimit(1)
                    .foregroundStyle(player.current?.id == song.id ? sodaColor : .primary)
                Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(song.durationText).font(.caption).foregroundStyle(.secondary)
            Button { library.toggleLike(song) } label: {
                Image(systemName: library.isLiked(song) ? "heart.fill" : "heart")
                    .foregroundStyle(library.isLiked(song) ? .red : .secondary)
            }.buttonStyle(.plain)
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
    var body: some View {
        NavigationStack {
            Group {
                if searching && results.isEmpty && artists.isEmpty { ProgressView("搜索中") }
                else if results.isEmpty && artists.isEmpty && albums.isEmpty && playlists.isEmpty {
                    EmptyState(title: searched ? "没搜到" : "搜歌", icon: "magnifyingglass", detail: "歌曲、歌手、专辑、歌单一起搜")
                } else {
                    List {
                        if !artists.isEmpty {
                            Section("歌手") {
                                ForEach(artists) { artist in
                                    NavigationLink { ArtistView(artist: artist) } label: {
                                        HStack(spacing: 12) {
                                            CoverImage(cover: artist.cover)
                                                .frame(width: 48, height: 48).clipped().clipShape(Circle())
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(artist.name).lineLimit(1)
                                                Text(artist.detail).font(.caption).foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        if !albums.isEmpty {
                            Section("专辑") {
                                ForEach(albums) { album in
                                    NavigationLink { AlbumView(album: album) } label: {
                                        HStack(spacing: 12) {
                                            CoverImage(cover: album.cover)
                                                .frame(width: 48, height: 48).clipped()
                                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(album.name).lineLimit(1)
                                                Text(album.artist + " · " + album.detail)
                                                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        if !playlists.isEmpty {
                            Section("歌单") {
                                ForEach(playlists) { hit in
                                    NavigationLink { PlaylistHitView(hit: hit) } label: {
                                        HStack(spacing: 12) {
                                            CoverImage(cover: hit.cover)
                                                .frame(width: 48, height: 48).clipped()
                                                .clipShape(RoundedRectangle(cornerRadius: 6))
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(hit.name).lineLimit(1)
                                                Text(hit.detail).font(.caption).foregroundStyle(.secondary)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        if !results.isEmpty {
                            Section("单曲") {
                                ForEach(results) { song in SongRow(song: song, list: results) }
                            }
                        }
                    }.listStyle(.plain)
                }
            }
            .navigationTitle("Soda")
            .searchable(text: $keyword, prompt: "歌名或歌手")
            .onSubmit(of: .search) { runSearch() }
            .onChange(of: keyword) { _ in
                // Live search with a short debounce; stale runs are dropped.
                generation += 1
                let gen = generation
                Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    if gen == generation { runSearch() }
                }
            }
        }
    }
    func runSearch() {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { results = []; artists = []; albums = []; playlists = []; searched = false; return }
        generation += 1
        let gen = generation
        searched = true
        if let hit = SearchService.cached(key) { results = hit; searching = false }
        searching = results.isEmpty
        Task {
            async let foundArtists = SearchService.searchArtists(key)
            async let foundAlbums = SearchService.searchAlbums(key)
            async let foundPlaylists = SearchService.searchPlaylists(key)
            let (a, al, pl) = await (foundArtists, foundAlbums, foundPlaylists)
            if gen == generation { artists = a; albums = al; playlists = pl }
        }
        Task {
            let found = await SearchService.searchAll(key) { partial in
                Task { @MainActor in
                    if gen == generation { results = partial; searching = false }
                }
            }
            if gen == generation { results = found; searching = false }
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
                        Label("我喜欢的音乐", systemImage: "heart.fill").foregroundStyle(.red)
                    }
                    NavigationLink { SongListView(title: "最近播放", songs: library.recent) } label: {
                        Label("最近播放", systemImage: "clock")
                    }
                    NavigationLink { DownloadsView() } label: {
                        Label("已下载 / 本地", systemImage: "arrow.down.circle")
                    }
                    NavigationLink { ReportView() } label: {
                        Label("听歌报告", systemImage: "chart.bar")
                    }
                }
                Section("我的歌单") {
                    ForEach(library.playlists) { playlist in
                        NavigationLink { SongListView(title: playlist.name, songs: playlist.songs) } label: {
                            HStack { Text(playlist.name); Spacer(); Text("\(playlist.songs.count) 首").foregroundStyle(.secondary) }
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
            .navigationTitle("歌单")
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
    var body: some View {
        Group {
            if songs.isEmpty {
                EmptyState(title: "还没有歌曲", icon: "music.note")
            } else {
                List {
                    Button {
                        if let first = songs.first { player.play(first, in: songs) }
                    } label: { Label("播放全部", systemImage: "play.fill") }
                    ForEach(songs) { song in SongRow(song: song, list: songs) }
                }.listStyle(.plain)
            }
        }.navigationTitle(title)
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

struct MiniPlayer: View {
    @EnvironmentObject var player: Player
    let open: () -> Void
    var body: some View {
        if let song = player.current {
            HStack(spacing: 10) {
                CoverView(song: song, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(song.name).lineLimit(1).font(.subheadline.weight(.semibold))
                    Text(player.isLoading ? "加载中…" : song.artist)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button { player.toggle() } label: {
                    if player.isLoading {
                        ProgressView().frame(width: 30, height: 30)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3).frame(width: 30, height: 30)
                    }
                }
                Button { player.next() } label: {
                    Image(systemName: "forward.fill").font(.body).frame(width: 30, height: 30)
                }
            }
            .foregroundStyle(.primary)
            .buttonStyle(.plain)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(.regularMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.16), radius: 14, y: 5)
            .padding(.horizontal, 14)
            .contentShape(Capsule())
            .onTapGesture { open() }
        }
    }
}

struct PlayerView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    @State private var showLyrics = false
    @State private var showQueue = false
    @State private var showComments = false
    @State private var scrubbing: Double?
    var body: some View {
        GeometryReader { geo in
            ZStack {
                background
                if let song = player.current {
                    VStack(spacing: 0) {
                        Capsule().fill(.white.opacity(0.45)).frame(width: 36, height: 5)
                            .padding(.top, 10)
                            .onTapGesture { dismiss() }
                        Spacer(minLength: 12)
                        if showLyrics {
                            LyricsView()
                                .frame(width: geo.size.width - 56,
                                       height: min(geo.size.width - 56, geo.size.height * 0.42))
                        } else {
                            cover(song, side: min(geo.size.width - 56, geo.size.height * 0.42))
                        }
                        titleRow(song).padding(.top, 24)
                        scrubber.padding(.top, 20)
                        controls.padding(.top, 16)
                        volumeRow.padding(.top, 20)
                        bottomRow.padding(.top, 18)
                        Spacer(minLength: 8)
                    }
                    .padding(.horizontal, 28)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .foregroundStyle(.white)
                } else {
                    EmptyState(title: "还没播放", icon: "music.note").foregroundStyle(.white)
                        .frame(width: geo.size.width, height: geo.size.height)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .sheet(isPresented: $showQueue) { queueSheet }
        .sheet(isPresented: $showComments) {
            if let song = player.current { CommentsView(song: song) }
        }
    }
    @ViewBuilder var background: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if let cover = player.current?.cover {
                    CoverImage(cover: cover)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .blur(radius: 60).opacity(0.7)
                }
                Color.black.opacity(0.3)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
    }
    func cover(_ song: Song, side: CGFloat) -> some View {
        CoverImage(cover: song.cover)
            .frame(width: side, height: side)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .shadow(color: .black.opacity(0.45), radius: 24, y: 12)
            .scaleEffect(player.isPlaying ? 1 : 0.92)
            .animation(.spring(response: 0.45, dampingFraction: 0.85), value: player.isPlaying)
            .onTapGesture { withAnimation { showLyrics = true } }
    }
    func titleRow(_ song: Song) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(song.name).font(.title3.bold()).lineLimit(1)
                Text(song.artist).font(.title3).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
            }
            Spacer()
            Button { library.toggleLike(song) } label: {
                Image(systemName: library.isLiked(song) ? "star.fill" : "star")
                    .font(.body.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.18), in: Circle())
            }
            Menu {
                Button { library.toggleLike(song) } label: { Label("我喜欢", systemImage: "heart") }
                ForEach(library.playlists) { playlist in
                    Button { library.addToPlaylist(playlist.id, song: song) } label: {
                        Label("加入「\(playlist.name)」", systemImage: "plus")
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.body.weight(.semibold))
                    .frame(width: 34, height: 34)
                    .background(.white.opacity(0.18), in: Circle())
            }
        }
    }
    var scrubber: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                let total = max(player.duration, 1)
                let value = scrubbing ?? player.position
                let ratio = min(max(value / total, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.28)).frame(height: 5)
                    Capsule().fill(.white.opacity(0.85)).frame(width: geo.size.width * ratio, height: 5)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { g in scrubbing = min(max(g.location.x / geo.size.width, 0), 1) * total }
                    .onEnded { _ in if let v = scrubbing { player.seek(v); scrubbing = nil } })
            }.frame(height: 22)
            HStack {
                Text(timeText(scrubbing ?? player.position))
                Spacer()
                Text("-" + timeText(max(player.duration - (scrubbing ?? player.position), 0)))
            }.font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
        }
    }
    var controls: some View {
        HStack {
            Button { player.previous() } label: {
                Image(systemName: "backward.fill").font(.system(size: 34))
            }.frame(maxWidth: .infinity)
            Button { player.toggle() } label: {
                if player.isLoading { ProgressView().tint(.white).scaleEffect(1.6) }
                else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.system(size: 52)) }
            }.frame(maxWidth: .infinity)
            Button { player.next() } label: {
                Image(systemName: "forward.fill").font(.system(size: 34))
            }.frame(maxWidth: .infinity)
        }
    }
    var volumeRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "speaker.fill").font(.caption).foregroundStyle(.white.opacity(0.6))
            Slider(value: Binding(get: { Double(player.volume) },
                                  set: { player.volume = Float($0) }), in: 0...1)
                .tint(.white.opacity(0.85))
            Image(systemName: "speaker.wave.3.fill").font(.caption).foregroundStyle(.white.opacity(0.6))
        }
    }
    var bottomRow: some View {
        HStack {
            Button { withAnimation { showLyrics.toggle() } } label: {
                Image(systemName: "quote.bubble")
                    .foregroundStyle(showLyrics ? .white : .white.opacity(0.65))
                    .padding(8).background(showLyrics ? .white.opacity(0.22) : .clear, in: Circle())
            }.frame(maxWidth: .infinity)
            Button { player.shuffle.toggle() } label: {
                Image(systemName: "shuffle")
                    .foregroundStyle(player.shuffle ? .white : .white.opacity(0.65))
                    .padding(8).background(player.shuffle ? .white.opacity(0.22) : .clear, in: Circle())
            }.frame(maxWidth: .infinity)
            Button { player.repeatOne.toggle() } label: {
                Image(systemName: "repeat.1")
                    .foregroundStyle(player.repeatOne ? .white : .white.opacity(0.65))
                    .padding(8).background(player.repeatOne ? .white.opacity(0.22) : .clear, in: Circle())
            }.frame(maxWidth: .infinity)
            Menu {
                ForEach(EQPreset.allCases) { preset in
                    Button { player.eqPreset = preset } label: {
                        if player.eqPreset == preset {
                            Label(preset.name, systemImage: "checkmark")
                        } else { Text(preset.name) }
                    }
                }
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .foregroundStyle(player.eqPreset == .off ? .white.opacity(0.65) : .white)
                    .padding(8)
                    .background(player.eqPreset == .off ? .clear : .white.opacity(0.22), in: Circle())
            }.frame(maxWidth: .infinity)
            Button { showComments = true } label: {
                Image(systemName: "text.bubble").foregroundStyle(.white.opacity(0.65)).padding(8)
            }.frame(maxWidth: .infinity)
            Button { showQueue = true } label: {
                Image(systemName: "list.bullet").foregroundStyle(.white.opacity(0.65)).padding(8)
            }.frame(maxWidth: .infinity)
        }.font(.title3)
    }
    var queueSheet: some View {
        NavigationStack {
            List(player.queue) { song in
                HStack {
                    CoverView(song: song, size: 40)
                    VStack(alignment: .leading) {
                        Text(song.name).lineLimit(1)
                            .foregroundStyle(player.current?.id == song.id ? sodaColor : .primary)
                        Text(song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }.onTapGesture { player.play(song, in: player.queue) }
            }.listStyle(.plain).navigationTitle("接下来播放")
        }.presentationDetents([.medium, .large])
    }
    func timeText(_ s: Double) -> String {
        let v = max(Int(s), 0); return String(format: "%d:%02d", v / 60, v % 60)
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
    @State private var checking = false
    @State private var results: [NativeLineProbeResult] = []
    @State private var message: String?
    var body: some View {
        NavigationStack {
            Form {
                Section("音质") {
                    Picker("播放音质", selection: $quality) {
                        ForEach(Quality.allCases) { q in Text(q.name).tag(q) }
                    }
                    .onChange(of: quality) { new in player.quality = new }
                }
                Section("音效") {
                    Picker("均衡器", selection: $player.eqPreset) {
                        ForEach(EQPreset.allCases) { preset in Text(preset.name).tag(preset) }
                    }
                }
                Section("音源") {
                    Button(checking ? "检测中…" : "更新音源") {
                        checking = true; results = []
                        Task {
                            do { _ = try await NativeSourceProvider.refreshConfiguration() }
                            catch { message = error.localizedDescription }
                            for line in NativeLine.allCases {
                                results.append(await NativeSourceProvider.probe(line: line))
                            }
                            checking = false
                        }
                    }.disabled(checking)
                    ForEach(results, id: \.line) { r in
                        HStack {
                            Text(r.line.displayName)
                            Spacer()
                            Text(r.isReachable ? "通 \(r.milliseconds)ms" : "不通")
                                .foregroundStyle(r.isReachable ? .green : .red)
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
            .onAppear { quality = player.quality }
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: { Text(message ?? "") }
        }
    }
}

struct EmptyState: View {
    let title: String; let icon: String; var detail: String? = nil
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.largeTitle).foregroundStyle(.secondary)
            Text(title).font(.headline)
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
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
            else { SongListView(title: artist.name, songs: songs) }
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
            else { SongListView(title: album.name, songs: songs) }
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
                    SongListView(title: hit.name, songs: songs)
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
            .task { comments = await SearchService.comments(for: song); loading = false }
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
