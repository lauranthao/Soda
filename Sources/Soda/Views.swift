import SwiftUI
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
        .safeAreaInset(edge: .bottom) {
            if player.current != nil {
                MiniPlayer { showPlayer = true }
            }
        }
        .sheet(isPresented: $showPlayer) { PlayerView() }
        .alert("提示", isPresented: Binding(get: { player.error != nil }, set: { if !$0 { player.error = nil } })) {
            Button("好") { player.error = nil }
        } message: { Text(player.error ?? "") }
    }
}

struct CoverView: View {
    let song: Song; var size: CGFloat = 48
    var body: some View {
        AsyncImage(url: song.cover.flatMap(URL.init(string:))) { image in
            image.resizable().scaledToFill()
        } placeholder: {
            ZStack { sodaColor.opacity(0.15); Image(systemName: "music.note").foregroundStyle(sodaColor) }
        }
        .frame(width: size, height: size).clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

struct SongRow: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    let song: Song; let list: [Song]
    @State private var message: String?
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
    }
}

struct SearchView: View {
    @State private var keyword = ""
    @State private var results: [Song] = []
    @State private var searching = false
    @State private var searched = false
    var body: some View {
        NavigationStack {
            Group {
                if searching { ProgressView("搜索中") }
                else if results.isEmpty {
                    EmptyState(title: searched ? "没搜到" : "搜歌", icon: "magnifyingglass", detail: "网易、QQ、酷狗一起搜")
                } else {
                    List(results) { song in SongRow(song: song, list: results) }
                        .listStyle(.plain)
                }
            }
            .navigationTitle("Soda")
            .searchable(text: $keyword, prompt: "歌名或歌手")
            .onSubmit(of: .search) { runSearch() }
        }
    }
    func runSearch() {
        let key = keyword.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return }
        searching = true; searched = true
        Task { results = await SearchService.searchAll(key); searching = false }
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
            HStack(spacing: 12) {
                CoverView(song: song, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.name).lineLimit(1).font(.subheadline.bold())
                    Text(player.isLoading ? "加载中…" : song.artist).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Button { player.toggle() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title2)
                }
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title3) }
            }
            .padding(10)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 12).padding(.bottom, 4)
            .onTapGesture { open() }
        }
    }
}

struct PlayerView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    @State private var showLyrics = false
    @State private var scrubbing: Double?
    var body: some View {
        VStack(spacing: 20) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.down") }
                Spacer()
                if let song = player.current {
                    Button { library.toggleLike(song) } label: {
                        Image(systemName: library.isLiked(song) ? "heart.fill" : "heart")
                            .foregroundStyle(library.isLiked(song) ? .red : .primary)
                    }
                }
            }
            if let song = player.current {
                if showLyrics {
                    LyricsView().frame(maxHeight: .infinity)
                } else {
                    CoverView(song: song, size: 280).padding(.top, 12)
                    Spacer()
                }
                VStack(spacing: 4) {
                    Text(song.name).font(.title3.bold()).lineLimit(1)
                    Text(song.artist).foregroundStyle(.secondary).lineLimit(1)
                }
                VStack(spacing: 4) {
                    Slider(value: Binding(get: { scrubbing ?? player.position },
                                          set: { scrubbing = $0 }),
                           in: 0...max(player.duration, 1)) { editing in
                        if !editing, let value = scrubbing { player.seek(value); scrubbing = nil }
                    }
                    HStack {
                        Text(timeText(scrubbing ?? player.position))
                        Spacer(); Text(timeText(player.duration))
                    }.font(.caption).foregroundStyle(.secondary)
                }
                HStack(spacing: 36) {
                    Button { player.shuffle.toggle() } label: {
                        Image(systemName: "shuffle").foregroundStyle(player.shuffle ? sodaColor : .secondary)
                    }
                    Button { player.previous() } label: { Image(systemName: "backward.fill").font(.title) }
                    Button { player.toggle() } label: {
                        Image(systemName: player.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                            .font(.system(size: 64)).foregroundStyle(sodaColor)
                    }
                    Button { player.next() } label: { Image(systemName: "forward.fill").font(.title) }
                    Button { player.repeatOne.toggle() } label: {
                        Image(systemName: "repeat.1").foregroundStyle(player.repeatOne ? sodaColor : .secondary)
                    }
                }
                Button(showLyrics ? "看封面" : "看歌词") { showLyrics.toggle() }
            } else {
                EmptyState(title: "还没播放", icon: "music.note")
            }
        }
        .padding()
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
                                .foregroundStyle(index == activeIndex ? sodaColor : .secondary)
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
