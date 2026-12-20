import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


struct ArtistView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let artist: ArtistHit
    /// Screenshot fixture: when set, no network load runs.
    var fixtureSongs: [Song]? = nil
    @State private var songs: [Song] = []
    @State private var loading = true
    init(artist: ArtistHit, fixtureSongs: [Song]? = nil) {
        self.artist = artist
        self.fixtureSongs = fixtureSongs
        _songs = State(initialValue: fixtureSongs ?? [])
        _loading = State(initialValue: fixtureSongs == nil)
    }
    var body: some View {
        Group {
            if songs.isEmpty && loading {
                // Header paints immediately; songs stream in behind it.
                ScrollView {
                    VStack(spacing: 16) {
                        DetailHero(cover: artist.cover, title: artist.name,
                                   subtitle: artist.detail, circular: true) {
                            EmptyView()
                        }
                        ProgressView("加载歌曲")
                    }
                    .padding(.bottom, 110)
                }
            }
            else if songs.isEmpty { SodaEmptyState(title: "暂无歌曲", icon: "person", message: "这位歌手暂时没有可播放歌曲。").frame(maxHeight: .infinity) }
            else {
                SongListView(title: artist.name, songs: songs, cover: artist.cover,
                             subtitle: artist.detail, circular: true,
                             loadingMore: loading)
            }
        }
        .themeBackground()
        .navigationTitle(artist.name)
        .task(id: artist.id) {
            guard fixtureSongs == nil else { return }
            loading = true
            for await batch in SearchService.artistSongsStream(artist.id) {
                if Task.isCancelled { return }
                songs = batch.songs
                if batch.done { loading = false }
            }
            loading = false
        }
    }
}

struct AlbumView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let album: AlbumHit
    /// Screenshot fixture: when set, no network load runs.
    var fixtureSongs: [Song]? = nil
    @State private var songs: [Song] = []
    @State private var loading = true
    init(album: AlbumHit, fixtureSongs: [Song]? = nil) {
        self.album = album
        self.fixtureSongs = fixtureSongs
        _songs = State(initialValue: fixtureSongs ?? [])
        _loading = State(initialValue: fixtureSongs == nil)
    }
    var body: some View {
        Group {
            if loading {
                ScrollView { VStack(spacing: SodaSpacing.lg) {
                    DetailHero(cover: album.cover, title: album.name, subtitle: album.artist, metadata: album.detail) { EmptyView() }
                    SodaLoadingState(text: "加载专辑歌曲")
                }.padding(.bottom, 110) }
            }
            else if songs.isEmpty { SodaEmptyState(title: "暂无歌曲", icon: "square.stack", message: "这张专辑暂时没有可播放歌曲。").frame(maxHeight: .infinity) }
            else { SongListView(title: album.name, songs: songs, cover: album.cover, subtitle: album.artist, albumStyle: true) }
        }
        .themeBackground()
        .navigationTitle(album.name)
        .task {
            guard fixtureSongs == nil else { return }
            songs = await SearchService.albumSongs(album.id); loading = false
        }
    }
}

struct PlaylistHitView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var library: Library
    let hit: PlaylistHit
    /// Screenshot fixture: when set, no network load runs.
    var fixtureSongs: [Song]? = nil
    @State private var songs: [Song] = []
    @State private var loading = true
    init(hit: PlaylistHit, fixtureSongs: [Song]? = nil) {
        self.hit = hit
        self.fixtureSongs = fixtureSongs
        _songs = State(initialValue: fixtureSongs ?? [])
        _loading = State(initialValue: fixtureSongs == nil)
    }
    @State private var saved = false
    var body: some View {
        Group {
            if loading {
                ScrollView { VStack(spacing: SodaSpacing.lg) {
                    DetailHero(cover: hit.cover, title: hit.name, subtitle: hit.detail) { EmptyView() }
                    SodaLoadingState(text: "加载歌单歌曲")
                }.padding(.bottom, 110) }
            }
            else if songs.isEmpty { SodaEmptyState(title: "暂无歌曲", icon: "music.note.list", message: "这个歌单暂时没有可播放歌曲。").frame(maxHeight: .infinity) }
            else {
                SongListView(title: hit.name, songs: songs, cover: hit.cover, subtitle: hit.detail)
                    .safeAreaInset(edge: .bottom) {
                        SodaButton(title: saved ? "已收藏到我的歌单" : "收藏到我的歌单",
                                   icon: saved ? "checkmark" : "plus",
                                   kind: saved ? .ghost : .primary) {
                            library.addPlaylist(name: hit.name, songs: songs)
                            saved = true
                        }
                        .disabled(saved)
                        .padding(.horizontal, SodaLayout.inset).padding(.vertical, SodaSpacing.sm)
                        .background(.ultraThinMaterial)
                    }
            }
        }
        .themeBackground()
        .navigationTitle(hit.name)
        .task {
            guard fixtureSongs == nil else { return }
            songs = (try? await SearchService.neteasePlaylist(hit.id))?.songs ?? []
            loading = false
        }
    }
}

struct CommentsView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @Environment(\.dismiss) var dismiss
    let song: Song
    /// Screenshot fixture: when set, no network load runs.
    var fixtureComments: [SongComment]? = nil
    @State private var comments: [SongComment] = []
    @State private var loading = true
    init(song: Song, fixtureComments: [SongComment]? = nil) {
        self.song = song
        self.fixtureComments = fixtureComments
        _comments = State(initialValue: fixtureComments ?? [])
        _loading = State(initialValue: fixtureComments == nil)
    }
    var body: some View {
        NavigationStack {
            Group {
                if loading { SodaLoadingState(text: "加载评论").frame(maxHeight: .infinity) }
                else if comments.isEmpty { SodaEmptyState(title: "暂无评论", icon: "text.bubble", message: "这首歌还没有评论。").frame(maxHeight: .infinity) }
                else {
                    List {
                        Section {
                            SodaPageHeader(eyebrow: "Soda · Comments", title: song.name, subtitle: song.artist)
                                .listRowSeparator(.hidden)
                        }.listRowBackground(Color.clear)
                        ForEach(comments) { comment in
                        HStack(alignment: .top, spacing: 10) {
                            SodaArtwork(cover: comment.avatar, size: 36,
                                        circular: true)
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
                        }
                        .padding(SodaSpacing.md)
                        .background(Color.primary.opacity(0.035),
                                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                        }
                        Color.clear.frame(height: 90).listRowSeparator(.hidden).listRowBackground(Color.clear)
                    }.listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
            }
            .themeBackground()
            .navigationTitle("评论")
            .toolbar { Button("关闭") { dismiss() } }
            .task(id: song.id) {
                guard fixtureComments == nil else { return }
                loading = true; comments = []
                let loaded = await SearchService.comments(for: song)
                if !Task.isCancelled { comments = loaded; loading = false }
            }
        }
    }
}

struct ReportView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var shareURL: URL?
    @State private var posterCover: UIImage?

    private var maxArtistCount: Int { library.topArtists.first?.1 ?? 1 }
    private var maxSongCount: Int { library.topSongs.first?.count ?? 1 }
    private var distinctSongs: Int { library.stats.count }
    private var distinctArtists: Int { Set(library.stats.map { $0.song.artist }).count }
    private var topCover: String? { library.topSongs.first?.song.cover }
    private var todayText: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN")
        f.dateFormat = "M月d日 EEEE"; return f.string(from: Date())
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                PageTitleHeader(title: "听歌报告")
                heroCard
                shareButton
                statGrid
                if !library.topArtists.isEmpty { artistsSection }
                if !library.topSongs.isEmpty { songsSection }
                if library.totalPlays == 0 { emptyCard }
                Text("数据只保存在这台手机上")
                    .font(.caption).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, 8)
            .padding(.bottom, 110)
        }
        .themeBackground()
        .navigationTitle("听歌报告")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if let shareURL {
                    ShareLink(item: shareURL) {
                        Image(systemName: "square.and.arrow.up")
                    }
                }
            }
        }
        .task(id: shareKey) { await renderShareImage() }
    }

    private var shareKey: String {
        "\(library.totalPlays)-\(library.todayCount)-\(library.liked.count)-\(library.topSongs.first?.song.id ?? "none")-\(library.topArtists.first?.0 ?? "none")"
    }

    @ViewBuilder
    private var shareButton: some View {
        if let shareURL {
            ShareLink(item: shareURL,
                      preview: SharePreview("Soda 听歌报告")) {
                Label("分享报告图片", systemImage: "square.and.arrow.up")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .foregroundStyle(sodaOnAccent)
                    .background(sodaGradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
                    .shadow(color: sodaColor.opacity(0.3), radius: 14, y: 6)
            }
            .buttonStyle(.plain)
        } else {
            HStack(spacing: 8) {
                ProgressView()
                Text("正在生成分享图片").font(.subheadline.weight(.semibold))
            }
            .frame(maxWidth: .infinity).frame(height: 54)
            .foregroundStyle(.secondary)
            .background(Color.primary.opacity(0.05), in: Capsule())
        }
    }

    @MainActor
    private func renderShareImage() async {
        posterCover = await CoverCache.shared.image(for: topCover)
        let totalMinutes = library.stats.reduce(0) {
            $0 + $1.count * max($1.song.durationMS / 60000, 1)
        }
        let poster = ReportPosterView(
            dateText: todayText,
            totalMinutes: totalMinutes,
            totalPlays: library.totalPlays,
            distinctSongs: distinctSongs,
            distinctArtists: distinctArtists,
            likedCount: library.liked.count,
            topSongs: library.topSongs.prefix(3).map {
                ReportPosterView.TopEntry(title: $0.song.name, subtitle: $0.song.artist, plays: $0.count)
            },
            topArtists: library.topArtists.prefix(3).map {
                ReportPosterView.TopEntry(title: $0.0, subtitle: "", plays: $0.1)
            },
            cover: posterCover)
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3
        guard let image = renderer.uiImage, let data = image.pngData() else { return }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Soda听歌报告.png")
        do {
            try data.write(to: url, options: .atomic)
            shareURL = url
        } catch {
            shareURL = nil
        }
    }

    // Hero: theme backdrop under accent gradient, big total.
    private var heroCard: some View {
        ZStack(alignment: .bottomLeading) {
            ThemeBackdrop()
                .frame(height: 210)
                .overlay(sodaGradient.opacity(0.72))
                .overlay(LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.45)],
                                        startPoint: .top, endPoint: .bottom))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "chart.bar.fill").font(.caption.weight(.bold))
                    Text(todayText).font(.footnote.weight(.semibold))
                }
                .foregroundStyle(.white.opacity(0.85))
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(library.totalPlays)")
                        .font(.system(size: 64, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    Text("首累计播放").font(.headline)
                }
                .foregroundStyle(.white)
                Text(library.totalPlays == 0
                     ? "播几首歌，这里就会有你的听歌报告"
                     : "听过 \(distinctSongs) 首歌 · \(distinctArtists) 位歌手 · 今日 \(library.todayCount) 首")
                    .font(.subheadline).foregroundStyle(.white.opacity(0.88))
                    .lineLimit(2)
            }
            .padding(20)
        }
        .frame(height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
        .shadow(color: sodaColor.opacity(0.35), radius: 22, y: 10)
    }

    private var statGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12),
                            GridItem(.flexible(), spacing: 12)], spacing: 12) {
            statCard(icon: "play.circle.fill", color: sodaColor,
                     value: library.todayCount, unit: "首", label: "今日播放")
            statCard(icon: "heart.fill", color: .pink,
                     value: library.liked.count, unit: "首", label: "我喜欢的音乐")
            statCard(icon: "arrow.down.circle.fill", color: .blue,
                     value: library.downloads.count, unit: "首", label: "已下载 / 本地")
            statCard(icon: "music.note.list", color: .orange,
                     value: library.playlists.count, unit: "个", label: "我的歌单")
        }
    }

    private func statCard(icon: String, color: Color, value: Int, unit: String, label: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.title3.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(color, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .shadow(color: color.opacity(0.35), radius: 8, y: 4)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(value)").font(.title.bold()).monospacedDigit()
                Text(unit).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
            }
            Text(label).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }

    private var artistsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SodaSectionHeader(title: "最常听歌手", subtitle: "按播放次数")
            VStack(spacing: 18) {
                ForEach(Array(library.topArtists.enumerated()), id: \.offset) { index, item in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            rankBadge(index)
                            Text(item.0).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                            Spacer()
                            Text("\(item.1) 次").font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.07))
                                Capsule().fill(sodaGradient)
                                    .frame(width: max(10, geo.size.width * CGFloat(item.1) / CGFloat(max(maxArtistCount, 1))))
                            }
                        }
                        .frame(height: 8)
                        .padding(.leading, 40)
                    }
                }
            }
            .padding(18)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        }
    }

    private var songsSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            SodaSectionHeader(title: "最常听歌曲", subtitle: "点一首直接播放")
            VStack(spacing: 0) {
                ForEach(Array(library.topSongs.enumerated()), id: \.element.song.id) { index, stat in
                    Button {
                        player.play(stat.song, in: library.topSongs.map { $0.song })
                    } label: {
                        HStack(spacing: 12) {
                            rankBadge(index)
                            CoverView(song: stat.song, size: SodaLayout.trackArtwork)
                                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(stat.song.name).font(.body.weight(.semibold)).tracking(-0.2)
                                    .foregroundStyle(player.current?.id == stat.song.id ? sodaColor : .primary)
                                    .lineLimit(1)
                                Text(stat.song.artist).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                                GeometryReader { geo in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.primary.opacity(0.07))
                                        Capsule().fill(sodaGradient)
                                            .frame(width: max(8, geo.size.width * CGFloat(stat.count) / CGFloat(max(maxSongCount, 1))))
                                    }
                                }
                                .frame(height: 5)
                            }
                            Spacer(minLength: 4)
                            VStack(alignment: .trailing, spacing: 3) {
                                if player.current?.id == stat.song.id {
                                    Image(systemName: "waveform")
                                        .font(.caption.weight(.bold)).foregroundStyle(sodaColor)
                                }
                                Text("\(stat.count) 次")
                                    .font(.footnote.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < library.topSongs.count - 1 {
                        Divider().padding(.leading, 92)
                    }
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(Color.primary.opacity(0.045),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
        }
    }

    private func rankBadge(_ index: Int) -> some View {
        Text("\(index + 1)")
            .font(.footnote.weight(.bold).monospacedDigit())
            .foregroundStyle(index < 3 ? .white : .secondary)
            .frame(width: 28, height: 28)
            .background {
                if index == 0 { Circle().fill(Color.orange) }
                else if index == 1 { Circle().fill(Color.gray) }
                else if index == 2 { Circle().fill(Color.brown) }
                else { Circle().fill(Color.primary.opacity(0.07)) }
            }
    }

    private var emptyCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "music.note")
                .font(.title.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 64, height: 64)
                .background(sodaGradient, in: Circle())
                .shadow(color: sodaColor.opacity(0.35), radius: 14, y: 6)
            Text("还没有听歌记录").font(.headline)
            Text("去搜索一首喜欢的歌，报告会自动生成")
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30).padding(.horizontal, 20)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5))
    }
}

// Shareable listening-report card, same layout as HAo Music:
// 360x640, cover header, big minutes, four stats, ranked lists.
struct ReportPosterView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    struct TopEntry {
        let title: String
        let subtitle: String
        let plays: Int
    }
    let dateText: String
    let totalMinutes: Int
    let totalPlays: Int
    let distinctSongs: Int
    let distinctArtists: Int
    let likedCount: Int
    let topSongs: [TopEntry]
    let topArtists: [TopEntry]
    let cover: UIImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 14) {
                Group {
                    if let cover {
                        Image(uiImage: cover).resizable().scaledToFill()
                    } else {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.white.opacity(0.12))
                            .overlay {
                                Image(systemName: "music.note")
                                    .font(.title2)
                                    .foregroundStyle(.white.opacity(0.6))
                            }
                    }
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.35), radius: 16, y: 8)

                VStack(alignment: .leading, spacing: 4) {
                    Text("听歌报告")
                        .font(.caption.weight(.semibold)).tracking(1.2)
                        .foregroundStyle(.white.opacity(0.55))
                    Text("全部时间")
                        .font(.title3.weight(.bold)).tracking(-0.4)
                        .foregroundStyle(.white)
                    Text(dateText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.75))
                }
            }

            Text("\(totalMinutes) 分钟")
                .font(.system(size: 48, weight: .bold, design: .rounded))
                .tracking(-1).monospacedDigit()
                .foregroundStyle(.white)

            HStack(spacing: 0) {
                posterStat(value: totalPlays, label: "次播放")
                posterStat(value: distinctSongs, label: "首歌")
                posterStat(value: distinctArtists, label: "位歌手")
                posterStat(value: likedCount, label: "我喜欢")
            }
            .padding(.vertical, 12)
            .background(Color.white.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.28), lineWidth: 0.5))

            if !topSongs.isEmpty { topSection(title: "最常听的歌曲", entries: topSongs) }
            if !topArtists.isEmpty { topSection(title: "最常听的歌手", entries: topArtists) }
            if totalPlays == 0 {
                Text("播几首歌，这里就会有你的听歌报告")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Capsule().fill(sodaGradient).frame(width: 28, height: 4)
                Text("Soda")
                    .font(.caption.weight(.semibold)).tracking(0.6)
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(24)
        .frame(width: 360, height: 640, alignment: .topLeading)
        .background {
            ZStack {
                LinearGradient(colors: [sodaDeep, Color.black.opacity(0.85)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if let cover {
                    Image(uiImage: cover).resizable().scaledToFill()
                        .blur(radius: 24).opacity(0.4)
                }
                Color.black.opacity(0.25)
            }
            .frame(width: 360, height: 640)
            .clipped()
        }
    }

    private func posterStat(value: Int, label: String) -> some View {
        VStack(spacing: 2) {
            Text("\(value)")
                .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                .tracking(-0.3).foregroundStyle(.white)
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
    }

    private func topSection(title: String, entries: [TopEntry]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.subheadline.weight(.semibold)).tracking(-0.2)
                .foregroundStyle(.white.opacity(0.75))
            ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                HStack(spacing: 10) {
                    Text("\(index + 1)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 22, height: 22)
                        .background(sodaGradient, in: Circle())
                        .overlay(Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(entry.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white).lineLimit(1)
                        if !entry.subtitle.isEmpty {
                            Text(entry.subtitle)
                                .font(.caption)
                                .foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    Text("\(entry.plays) 次")
                        .font(.caption).foregroundStyle(.white.opacity(0.55))
                        .monospacedDigit()
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.06),
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
    }
}

// MARK: - 存储空间

/// Same shape as the HAoMusic storage page: device capacity bar,
/// app total, then one row per category with its size and a
/// trailing clear button. Downloads clear separately and never
/// ride along with the one-tap cache clear; liked songs and
/// playlists (soda-library.json) are never touched.
struct StorageSpaceView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @State private var sizes: [String: Int64] = [:]
    @State private var deviceUsed: Int64 = 0
    @State private var deviceTotal: Int64 = 0
    @State private var pendingClear: String?
    @State private var clearing = false

    private var cachesDir: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    }
    private var documentsDir: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    private var categories: [(key: String, title: String, icon: String, dir: URL?)] {
        [
            ("covers", "封面缓存", "photo.on.rectangle", cachesDir.appendingPathComponent("covers", isDirectory: true)),
            ("dynamic", "动态封面缓存", "play.rectangle", cachesDir.appendingPathComponent("dynamic-cover", isDirectory: true)),
            ("other", "其他缓存", "tray", nil),
            ("downloads", "已下载", "arrow.down.circle", documentsDir.appendingPathComponent("Downloads", isDirectory: true)),
            ("appdata", "应用数据", "internaldrive", nil),
        ]
    }
    private var appBytes: Int64 { sizes.values.reduce(0, +) }

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
                            .font(.headline)
                        Spacer()
                        Text("已用 \(format(deviceUsed))，共 \(format(deviceTotal))")
                            .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.secondary.opacity(0.2))
                            if deviceTotal > 0 {
                                Capsule().fill(Color.accentColor)
                                    .frame(width: geo.size.width * CGFloat(min(1, Double(deviceUsed) / Double(deviceTotal))))
                            }
                        }
                    }
                    .frame(height: 8)
                }
                .padding(.vertical, 4)
                HStack {
                    Text("Soda 占用")
                    Spacer()
                    Text(format(appBytes)).fontWeight(.semibold).monospacedDigit()
                }
                ForEach(categories, id: \.key) { category in
                    HStack(spacing: 12) {
                        Label(category.title, systemImage: category.icon)
                        Spacer()
                        Text(format(sizes[category.key] ?? 0))
                            .font(.subheadline).monospacedDigit().foregroundStyle(.secondary)
                        if category.key != "appdata" {
                            Button("清除") { pendingClear = category.key }
                                .buttonStyle(.plain)
                                .font(.subheadline)
                                .foregroundStyle(.red)
                                .disabled(clearing || (sizes[category.key] ?? 0) == 0)
                        }
                    }
                }
                Button(role: .destructive) { pendingClear = "allcache" } label: {
                    Text("清理全部缓存")
                }
                .disabled(clearing || cacheBytes == 0)
            } header: {
                Text("存储空间")
            } footer: {
                Text("清理全部缓存只删封面、动态封面和其他缓存，已下载的歌曲、我喜欢的音乐和歌单不受影响。已下载单独清除。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .themeCardRow()
        }
        .themeBackground()
        .navigationTitle("存储空间")
        .navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
        .alert("清除？", isPresented: Binding(get: { pendingClear != nil }, set: { if !$0 { pendingClear = nil } })) {
            Button("清除", role: .destructive) {
                if let key = pendingClear { clear(key) }
                pendingClear = nil
            }
            Button("取消", role: .cancel) { pendingClear = nil }
        } message: {
            Text(pendingClear == "downloads"
                 ? "清除已下载的歌曲文件，我喜欢的音乐和歌单记录保留。"
                 : "清除缓存，已下载的歌曲不受影响。")
        }
    }

    private var cacheBytes: Int64 {
        (sizes["covers"] ?? 0) + (sizes["dynamic"] ?? 0) + (sizes["other"] ?? 0)
    }
    private func format(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
    private func reload() async {
        let caches = cachesDir, documents = documentsDir
        let result = await Task.detached(priority: .utility) { () -> ([String: Int64], Int64, Int64) in
            func size(of url: URL) -> Int64 {
                var total: Int64 = 0
                let keys: [URLResourceKey] = [.fileSizeKey, .isDirectoryKey]
                if let enumerator = FileManager.default.enumerator(
                    at: url, includingPropertiesForKeys: keys) {
                    for case let file as URL in enumerator {
                        let values = try? file.resourceValues(forKeys: Set(keys))
                        if values?.isDirectory != true { total += Int64(values?.fileSize ?? 0) }
                    }
                }
                return total
            }
            let covers = size(of: caches.appendingPathComponent("covers", isDirectory: true))
            let dynamic = size(of: caches.appendingPathComponent("dynamic-cover", isDirectory: true))
            let other = max(0, size(of: caches) - covers - dynamic)
            let downloads = size(of: documents.appendingPathComponent("Downloads", isDirectory: true))
            let library = size(of: documents.appendingPathComponent("soda-library.json"))
            let values = try? documents.resourceValues(forKeys: [
                .volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey])
            let total = Int64(values?.volumeTotalCapacity ?? 0)
            let available = values?.volumeAvailableCapacityForImportantUsage ?? 0
            return (["covers": covers, "dynamic": dynamic, "other": other,
                     "downloads": downloads, "appdata": library],
                    max(0, total - available), total)
        }.value
        sizes = result.0
        deviceUsed = result.1
        deviceTotal = result.2
    }
    private func clear(_ key: String) {
        clearing = true
        let targets: [URL]
        switch key {
        case "allcache":
            targets = categories.filter { ["covers", "dynamic"].contains($0.key) }.compactMap(\.dir)
        case "other":
            targets = []
        default:
            targets = categories.first { $0.key == key }?.dir.map { [$0] } ?? []
        }
        let caches = cachesDir
        Task.detached(priority: .utility) {
            let fm = FileManager.default
            if key == "other" || key == "allcache" {
                let keep = ["covers", "dynamic-cover"]
                for item in (try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: nil)) ?? []
                where !keep.contains(item.lastPathComponent) {
                    try? fm.removeItem(at: item)
                }
                URLCache.shared.removeAllCachedResponses()
            }
            for dir in targets {
                for item in (try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
                    try? fm.removeItem(at: item)
                }
            }
            await MainActor.run {
                if key == "downloads" { Library.shared.clearDownloadRecords() }
                clearing = false
                Task { await reload() }
            }
        }
    }
}
