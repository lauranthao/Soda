import SwiftUI

// Soda home: showcase layout. Content itself is on the page —
// featured large cards, then shelves of covers (recent, liked,
// playlists, favourite albums/artists). No quick-action button
// cards; secondary tools are plain rows at the bottom.

struct SodaHomeView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @Environment(\.sodaPalette) private var sodaPalette
    private enum HomeCover: Identifiable {
        case visualizer
        var id: String { "visualizer" }
    }
    @State private var cover: HomeCover?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: SodaSpacing.xl) {
                    SodaPageHeader(title: "主页",
                                   subtitle: "从最近播放开始，也可以探索新的声音与灵感。")
                        .padding(.horizontal, SodaLayout.inset)
                    featuredSection
                    songShelf(title: "最近播放", songs: library.recent)
                    songShelf(title: "我喜欢的音乐", songs: library.liked)
                    playlistShelf
                    albumShelf
                    artistShelf
                    toolsSection
                    Color.clear.frame(height: SodaLayout.bottomClearance)
                }
                .padding(.top, SodaSpacing.sm)
            }
            .themeBackground()
            .floatingDetailBar(isDark: sodaPalette.isDark)
        }
        .fullScreenCover(item: $cover) { _ in
            SodaVisualizerView()
                .environmentObject(player)
                .environmentObject(library)
                .sodaDragDismiss()
        }
    }

    // MARK: Featured large cards

    private struct Featured: Identifiable {
        var id: String
        var eyebrow: String
        var title: String
        var subtitle: String
        var cover: String?
        var song: Song?
        var list: [Song] = []
        var album: AlbumHit?
    }

    private var featured: [Featured] {
        var out: [Featured] = []
        if let s = library.recent.first {
            out.append(.init(id: "recent", eyebrow: "接着听",
                             title: s.name, subtitle: s.artist,
                             cover: s.cover, song: s,
                             list: library.recent))
        }
        if let p = library.playlists.first(where: { !$0.songs.isEmpty }) {
            out.append(.init(id: "playlist-\(p.id)", eyebrow: "我的歌单",
                             title: p.name,
                             subtitle: "\(p.songs.count) 首歌曲",
                             cover: p.songs.first?.cover,
                             song: p.songs.first, list: p.songs))
        }
        if let s = library.liked.first {
            out.append(.init(id: "liked", eyebrow: "我喜欢的音乐",
                             title: s.name, subtitle: s.artist,
                             cover: s.cover, song: s,
                             list: library.liked))
        }
        if let a = library.favouriteAlbums.first {
            out.append(.init(id: "album-\(a.id)", eyebrow: "收藏专辑",
                             title: a.name, subtitle: a.artist,
                             cover: a.cover, album: a))
        }
        return out
    }

    @ViewBuilder private var featuredSection: some View {
        if !featured.isEmpty {
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                sectionTitle("专属精选推荐")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: SodaSpacing.md) {
                        ForEach(featured) { item in
                            if let album = item.album {
                                NavigationLink {
                                    AlbumView(album: album)
                                } label: { featuredCard(item) }
                                .buttonStyle(SodaPressButtonStyle())
                            } else {
                                Button {
                                    if let song = item.song {
                                        player.play(song, in: item.list)
                                    }
                                } label: { featuredCard(item) }
                                .buttonStyle(SodaPressButtonStyle())
                            }
                        }
                    }
                    .padding(.horizontal, SodaLayout.inset)
                }
            }
        } else {
            VStack(alignment: .leading, spacing: SodaSpacing.sm) {
                sectionTitle("专属精选推荐")
                Text("播一首歌，这里就会有你的精选推荐。")
                    .font(.subheadline)
                    .foregroundStyle(sodaPalette.secondary)
                    .padding(.horizontal, SodaLayout.inset)
            }
        }
    }

    private func featuredCard(_ item: Featured) -> some View {
        ZStack(alignment: .bottomLeading) {
            CoverImage(cover: item.cover, large: true)
                .frame(width: 260, height: 332)
                .clipped()
            // Scrim starts earlier and ends deeper so the
            // three text lines stay readable on bright covers.
            LinearGradient(stops: [
                .init(color: .clear, location: 0.35),
                .init(color: .black.opacity(0.78), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.eyebrow).font(.subheadline)
                    .foregroundStyle(.white.opacity(0.75))
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                Text(item.title).font(.title3.bold())
                    .foregroundStyle(.white).lineLimit(2)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                Text(item.subtitle).font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
            }
            .padding(18)
        }
        .frame(width: 260, height: 332)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .contentShape(Rectangle())
    }

    // MARK: Shelves

    private func sectionTitle(_ title: String) -> some View {
        SodaSectionHeader(title: title)
            .padding(.horizontal, SodaLayout.inset)
    }

    @ViewBuilder
    private func songShelf(title: String, songs: [Song]) -> some View {
        if !songs.isEmpty {
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                sectionTitle(title)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: SodaSpacing.md) {
                        ForEach(Array(songs.prefix(20))) { song in
                            Button { player.play(song, in: songs) } label: {
                                coverCard(cover: song.cover,
                                          title: song.name,
                                          subtitle: song.artist)
                            }
                            .buttonStyle(SodaPressButtonStyle())
                        }
                    }
                    .padding(.horizontal, SodaLayout.inset)
                }
            }
        }
    }

    @ViewBuilder private var playlistShelf: some View {
        let lists = library.playlists.filter { !$0.songs.isEmpty }
        if !lists.isEmpty {
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                sectionTitle("我的歌单")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: SodaSpacing.md) {
                        ForEach(lists) { playlist in
                            NavigationLink {
                                SongListView(title: playlist.name,
                                             songs: playlist.songs,
                                             live: .playlist(playlist.id))
                            } label: {
                                coverCard(cover: playlist.songs.first?.cover,
                                          title: playlist.name,
                                          subtitle: "\(playlist.songs.count) 首歌曲")
                            }
                            .buttonStyle(SodaPressButtonStyle())
                        }
                    }
                    .padding(.horizontal, SodaLayout.inset)
                }
            }
        }
    }

    @ViewBuilder private var albumShelf: some View {
        if !library.favouriteAlbums.isEmpty {
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                sectionTitle("收藏专辑")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: SodaSpacing.md) {
                        ForEach(library.favouriteAlbums) { album in
                            NavigationLink { AlbumView(album: album) } label: {
                                coverCard(cover: album.cover,
                                          title: album.name,
                                          subtitle: album.artist)
                            }
                            .buttonStyle(SodaPressButtonStyle())
                        }
                    }
                    .padding(.horizontal, SodaLayout.inset)
                }
            }
        }
    }

    @ViewBuilder private var artistShelf: some View {
        if !library.favouriteArtists.isEmpty {
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                sectionTitle("收藏歌手")
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: SodaSpacing.md) {
                        ForEach(library.favouriteArtists) { artist in
                            NavigationLink { ArtistView(artist: artist) } label: {
                                VStack(alignment: .leading, spacing: 8) {
                                    CoverImage(cover: artist.cover, large: false)
                                        .frame(width: 112, height: 112)
                                        .clipShape(Circle())
                                    Text(artist.name).font(.subheadline.weight(.medium))
                                        .foregroundStyle(sodaPalette.text)
                                        .lineLimit(1)
                                        .frame(width: 112, alignment: .leading)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(SodaPressButtonStyle())
                        }
                    }
                    .padding(.horizontal, SodaLayout.inset)
                }
            }
        }
    }

    private func coverCard(cover: String?, title: String,
                           subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            CoverImage(cover: cover, large: false)
                .frame(width: 140, height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 12,
                                            style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                    .foregroundStyle(sodaPalette.text).lineLimit(1)
                Text(subtitle).font(.caption)
                    .foregroundStyle(sodaPalette.secondary).lineLimit(1)
            }
            .frame(width: 140, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    // MARK: Secondary tools as plain rows

    private var toolsSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            sectionTitle("更多")
            VStack(spacing: 0) {
                toolRow("Soda Now", "waveform.circle.fill") { SodaNowView() }
                toolRow("智能发现", "sparkles") { SodaDiscoveryView() }
                toolRow("Soda 电台", "dot.radiowaves.left.and.right") { SodaRadioView() }
                toolRow("心情", "face.smiling") { SodaMoodView() }
                Button { cover = .visualizer } label: {
                    rowLabel("律动工坊", "waveform")
                }.buttonStyle(SodaPressButtonStyle(variant: .dim))
                toolRow("音乐基因", "waveform.path.ecg") { SodaDNAView() }
                toolRow("听歌洞察", "chart.bar.fill") { SodaIntelligenceView() }
                toolRow("听歌报告", "chart.bar.doc.horizontal.fill") { ReportView() }
                toolRow("音乐回忆", "clock.arrow.circlepath") { SodaMemoriesView() }
                toolRow("智能资料库", "music.note.list", divider: false) { SodaSmartLibraryView() }
                // Equaliser, backup and the AutoMix switch live
                // in Settings only; listing them here too made
                // two places to change the same thing.
            }
            .padding(.horizontal, SodaSpacing.lg)
            .background(sodaPalette.card,
                        in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                             style: .continuous))
            .padding(.horizontal, SodaLayout.inset)
        }
    }

    private func rowLabel(_ title: String, _ icon: String,
                          divider: Bool = true) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(sodaAccentText).frame(width: 28)
            Text(title).foregroundStyle(sodaPalette.text)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(sodaPalette.secondary)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            // Hairline between tool rows, aligned to the title
            // text (icon width plus the row spacing).
            if divider {
                Rectangle()
                    .fill(sodaPalette.text.opacity(0.07))
                    .frame(height: SodaElevation.hairline)
                    .padding(.leading, 36)
            }
        }
    }

    private func toolRow<Destination: View>(
        _ title: String, _ icon: String, divider: Bool = true,
        @ViewBuilder destination: () -> Destination) -> some View {
        NavigationLink { destination() } label: {
            rowLabel(title, icon, divider: divider)
        }
        .buttonStyle(SodaPressButtonStyle(variant: .dim))
    }
}
