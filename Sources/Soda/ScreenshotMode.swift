import SwiftUI

#if DEBUG
/// Deterministic same-song fixture used only by CI screenshots.
/// Release builds never include this entry point.
struct ScreenshotModeView: View {
    @EnvironmentObject var player: Player
    let style: LyricsPresentationStyle

    var body: some View {
        ZStack {
            background
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                SodaPageHeader(eyebrow: "Soda UI 2.0", title: "Cruel Summer",
                               subtitle: "\(styleName)歌词 · Taylor Swift")
                LyricsView(presentation: style, tint: tint)
                    .padding(.horizontal, SodaLayout.inset)
            }
            .padding(.top, SodaSpacing.xl)
        }
        .onAppear { installFixture() }
    }

    private var styleName: String {
        switch style {
        case .classic: return "经典"
        case .karaoke: return "全屏逐字"
        case .poster: return "海报字幕"
        case .turntable: return "唱机时间线"
        case .glass: return "毛玻璃"
        case .vinyl: return "唱片内页"
        }
    }

    private var tint: Color {
        switch style {
        case .turntable, .vinyl: return Color(red: 0.22, green: 0.16, blue: 0.10)
        default: return .white
        }
    }

    @ViewBuilder private var background: some View {
        switch style {
        case .classic:
            LinearGradient(colors: [Color(red: 0.16, green: 0.10, blue: 0.22), .black],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        case .karaoke:
            LinearGradient(colors: [sodaDeep, .black], startPoint: .topLeading, endPoint: .bottomTrailing)
                .ignoresSafeArea()
        case .poster:
            LinearGradient(colors: [Color(red: 0.08, green: 0.10, blue: 0.18), .black],
                           startPoint: .top, endPoint: .bottom).ignoresSafeArea()
        case .turntable:
            Color(red: 0.96, green: 0.91, blue: 0.82).ignoresSafeArea()
        case .glass:
            LinearGradient(colors: [Color(red: 0.20, green: 0.42, blue: 0.62), Color(red: 0.08, green: 0.12, blue: 0.28)],
                           startPoint: .topLeading, endPoint: .bottomTrailing).ignoresSafeArea()
        case .vinyl:
            Color(red: 0.95, green: 0.92, blue: 0.85).ignoresSafeArea()
        }
    }

    private func installFixture() {
        let texts = [
            "清晨的光落在窗边",
            "风把旧故事吹远",
            "我们沿着海岸慢慢走",
            "把心事唱成一句晚安",
            "星星落在安静的海面",
            "明天还会再相见",
            "让旋律陪我们走远",
        ]
        player.current = Song(name: "Cruel Summer", artist: "Taylor Swift", album: "Lover",
                              durationMS: 178_000, platform: .local, handle: "screenshot")
        player.position = 42.4
        player.duration = 178
        player.lyrics = SodaLyrics(lines: texts.enumerated().map { index, text in
            let start = Double(index) * 14 + 14
            let words = text.enumerated().map { offset, character in
                SodaLyricWord(text: String(character),
                              start: start + Double(offset) * 0.55,
                              duration: 0.55)
            }
            return SodaLyricLine(id: index, time: start, end: start + 6, text: text,
                                 translation: index == 2 ? "Walking slowly along the shore" : nil,
                                 words: words, hasWordTiming: true)
        })
        player.activeLyricIndex = 2
    }
}

enum ScreenshotMode {
    static var lyricsStyle: LyricsPresentationStyle? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-sodaScreenshotLyrics"),
              args.indices.contains(index + 1) else { return nil }
        return LyricsPresentationStyle(rawValue: args[index + 1])
    }
    static var page: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-sodaScreenshotPage"),
              args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }
}

/// Every main interface, rendered with the same neutral fixture
/// songs so CI can capture the whole app without any account or
/// network data. Debug only.
struct ScreenshotPageView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    let page: String
    static let songs: [Song] = [
        Song(name: "Cruel Summer", artist: "Taylor Swift", album: "Lover", durationMS: 178_000, platform: .local, handle: "shot1"),
        Song(name: "Cruel Summer", artist: "Taylor Swift", album: "Lover", durationMS: 178_000, platform: .local, handle: "shot2"),
        Song(name: "Cruel Summer", artist: "Taylor Swift", album: "Lover", durationMS: 178_000, platform: .local, handle: "shot3"),
        Song(name: "Cruel Summer", artist: "Taylor Swift", album: "Lover", durationMS: 178_000, platform: .local, handle: "shot4"),
    ]
    static let comments: [SongComment] = [
        SongComment(id: "c1", nickname: "海边听歌的人", avatar: nil,
                    content: "副歌一进来就想循环。", liked: 128, timeMS: 1_735_689_600_000),
        SongComment(id: "c2", nickname: "晚安电台", avatar: nil,
                    content: "夏天的感觉拉满了。", liked: 86, timeMS: 1_735_776_000_000),
        SongComment(id: "c3", nickname: "小满", avatar: nil,
                    content: "已经加入我喜欢的音乐。", liked: 42, timeMS: 1_735_862_400_000),
    ]
    var body: some View {
        Group {
            switch page {
            case "onboarding": OnboardingView()
            case "search": SearchView(fixtureKeyword: "Cruel Summer", fixtureResults: Self.songs,
                                      fixtureArtists: [ArtistHit(id: "shot", name: "Taylor Swift", cover: nil, detail: "歌手")],
                                      fixtureAlbums: [AlbumHit(id: "shot", name: "Lover", artist: "Taylor Swift", cover: nil, detail: "专辑")],
                                      fixturePlaylists: [PlaylistHit(id: "shot", name: "Cruel Summer", cover: nil, detail: "歌单")])
            case "roam": NavigationStack { RoamView() }
            case "library": NavigationStack { LibraryView() }
            case "settings": NavigationStack { SettingsView() }
            case "liked": NavigationStack { SongListView(title: "我喜欢的音乐", songs: Self.songs, live: .liked) }
            case "recent": NavigationStack { SongListView(title: "最近播放", songs: Self.songs, live: .recent) }
            case "downloads": NavigationStack { DownloadsView() }
            case "import": ImportView()
            case "artist": NavigationStack { ArtistView(artist: ArtistHit(id: "shot", name: "Taylor Swift", cover: nil, detail: "歌手"), fixtureSongs: Self.songs) }
            case "album": NavigationStack { AlbumView(album: AlbumHit(id: "shot", name: "Lover", artist: "Taylor Swift", cover: nil, detail: "专辑"), fixtureSongs: Self.songs) }
            case "playlist": NavigationStack { PlaylistHitView(hit: PlaylistHit(id: "shot", name: "Cruel Summer", cover: nil, detail: "歌单"), fixtureSongs: Self.songs) }
            case "hotsearch": SearchView(fixtureKeyword: "", fixtureHotWords: Array(repeating: "Cruel Summer", count: 8))
            case "comments": CommentsView(song: Self.songs[0], fixtureComments: Self.comments)
            case "report": NavigationStack { ReportView() }
            case "diagnostics": NavigationStack { DiagnosticsView() }
            case "storage": NavigationStack { StorageSpaceView() }
            case "car": CarModeView()
            case "offline": OfflineView()
            case "ringtone": RingtoneView()
            case "poster": LyricPosterView()
            case "player": PlayerView()
            default: ContentView()
            }
        }
        .onAppear { installFixture() }
    }
    private func installFixture() {
        if library.liked.isEmpty { library.liked = Self.songs }
        if library.recent.isEmpty { library.recent = Self.songs }
        if library.downloads.isEmpty {
            // Real local files so downloads/offline pages list them.
            let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Downloads")
            try? FileManager.default.createDirectory(at: docs, withIntermediateDirectories: true)
            library.downloads = Self.songs.prefix(2).enumerated().map { index, song in
                var song = song
                let name = "cruel-summer-\(index + 1).m4a"
                try? Data().write(to: docs.appendingPathComponent(name))
                song.localFile = name
                return song
            }
        }
        if library.playlists.isEmpty {
            library.playlists = [Playlist(id: "shot-list", name: "Cruel Summer", songs: Self.songs)]
        }
        if library.stats.isEmpty {
            library.stats = Self.songs.enumerated().map { index, song in
                PlayStat(song: song, count: 36 - index * 7,
                         lastMS: 1_735_862_400_000 - index * 86_400_000)
            }
        }
        if SodaDiagnostics.shared.entries.isEmpty {
            SodaDiagnostics.shared.record(category: "播放", message: "线路暂时不可用，已自动换一条线路")
            SodaDiagnostics.shared.record(category: "搜索", message: "一次搜索超时，结果已用缓存补齐")
        }
        if player.current == nil {
            player.current = Self.songs[0]
            player.position = 42.4
            player.duration = 178
            player.queue = Self.songs
        }
    }
}
#endif
