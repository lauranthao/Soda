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
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// Line heights that grow with Dynamic Type, so shelf
    /// cards reserve exactly the text room their two-line
    /// titles need at any text size instead of truncating
    /// to one line or overlapping the next shelf.
    @ScaledMetric(relativeTo: .subheadline)
    private var shelfTitleLineHeight: CGFloat = 20
    @ScaledMetric(relativeTo: .caption)
    private var shelfSubtitleLineHeight: CGFloat = 16
    @ScaledMetric(relativeTo: .body)
    private var toolIconWidth: CGFloat = 28

    // Card sizes follow the actual container (split view /
    // Stage Manager windows are narrower than the screen):
    // a fixed 260pt featured card swallowed a 320pt phone
    // and floated tiny on iPad. Values at 390pt match the
    // previous fixed sizes.
    private func inset(_ width: CGFloat) -> CGFloat {
        SodaLayout.inset(forContainerWidth: width)
    }
    private func featuredCardWidth(_ width: CGFloat) -> CGFloat {
        min(340, max(200, min(width * 0.67, width - inset(width) * 2)))
    }
    private func shelfCardWidth(_ width: CGFloat) -> CGFloat {
        min(176, max(124, width * 0.36))
    }
    private func artistDiameter(_ width: CGFloat) -> CGFloat {
        min(144, max(100, width * 0.29))
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                let width = geo.size.width
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: SodaSpacing.xxxl) {
                        SodaPageHeader(title: "主页",
                                       subtitle: "从最近播放开始，也可以探索新的声音与灵感。")
                            .padding(.horizontal, inset(width))
                        featuredSection(width: width)
                        songShelf(title: "最近播放", songs: library.recent,
                                  width: width)
                        songShelf(title: "我喜欢的音乐", songs: library.liked,
                                  width: width)
                        playlistShelf(width: width)
                        albumShelf(width: width)
                        artistShelf(width: width)
                        toolsSection(width: width)
                        Color.clear.frame(height: SodaLayout.bottomClearance)
                    }
                    .padding(.top, SodaSpacing.sm)
                }
                .themeBackground()
                .floatingDetailBar(isDark: sodaPalette.isDark)
            }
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

    @ViewBuilder private func featuredSection(width: CGFloat) -> some View {
        if !featured.isEmpty {
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                sectionTitle("专属精选推荐", width: width)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: SodaSpacing.lg) {
                        ForEach(featured) { item in
                            if let album = item.album {
                                NavigationLink {
                                    AlbumView(album: album)
                                } label: { featuredCard(item, width: width) }
                                .buttonStyle(SodaPressButtonStyle())
                            } else {
                                Button {
                                    if let song = item.song {
                                        player.play(song, in: item.list)
                                    }
                                } label: { featuredCard(item, width: width) }
                                .buttonStyle(SodaPressButtonStyle())
                            }
                        }
                    }
                    .padding(.horizontal, inset(width))
                }
            }
        } else {
            VStack(alignment: .leading, spacing: SodaSpacing.sm) {
                sectionTitle("专属精选推荐", width: width)
                Text("播一首歌，这里就会有你的精选推荐。")
                    .font(.subheadline)
                    .foregroundStyle(sodaPalette.secondary)
                    .padding(.horizontal, inset(width))
            }
        }
    }

    private func featuredCard(_ item: Featured,
                              width containerWidth: CGFloat) -> some View {
        // Width follows the container; height keeps the
        // 260:332 ratio and grows at accessibility text
        // sizes so the three text lines never clip against
        // the card edge or crowd each other out.
        let cardWidth = featuredCardWidth(containerWidth)
        let cardHeight = cardWidth * 332 / 260
            + (dynamicTypeSize.isAccessibilitySize ? 56 : 0)
        return ZStack(alignment: .bottomLeading) {
            CoverImage(cover: item.cover, large: true)
                .frame(width: cardWidth, height: cardHeight)
                .clipped()
            // Scrim starts earlier and ends deeper so the
            // three text lines stay readable on bright covers.
            LinearGradient(stops: [
                .init(color: .clear, location: 0.35),
                .init(color: .black.opacity(0.78), location: 1),
            ], startPoint: .top, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.eyebrow).font(.footnote.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                Text(item.title).font(.title3.bold())
                    .foregroundStyle(.white).lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                Text(item.subtitle).font(.subheadline)
                    .foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
            }
            .padding(20)
            .frame(width: cardWidth, alignment: .leading)
        }
        .frame(width: cardWidth, height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(.white.opacity(0.14),
                          lineWidth: SodaElevation.hairline))
        .shadow(color: .black.opacity(0.18), radius: 20, y: 10)
        .contentShape(Rectangle())
    }

    // MARK: Shelves

    private func sectionTitle(_ title: String,
                              width: CGFloat) -> some View {
        SodaSectionHeader(title: title)
            .padding(.horizontal, inset(width))
    }

    @ViewBuilder
    private func songShelf(title: String, songs: [Song],
                           width: CGFloat) -> some View {
        if !songs.isEmpty {
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                sectionTitle(title, width: width)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: SodaSpacing.lg) {
                        ForEach(Array(songs.prefix(20))) { song in
                            Button { player.play(song, in: songs) } label: {
                                coverCard(cover: song.cover,
                                          title: song.name,
                                          subtitle: song.artist,
                                          width: width)
                            }
                            .buttonStyle(SodaPressButtonStyle())
                        }
                    }
                    .padding(.horizontal, inset(width))
                }
            }
        }
    }

    @ViewBuilder private func playlistShelf(width: CGFloat) -> some View {
        let lists = library.playlists.filter { !$0.songs.isEmpty }
        if !lists.isEmpty {
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                sectionTitle("我的歌单", width: width)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: SodaSpacing.lg) {
                        ForEach(lists) { playlist in
                            NavigationLink {
                                SongListView(title: playlist.name,
                                             songs: playlist.songs,
                                             live: .playlist(playlist.id))
                            } label: {
                                coverCard(cover: playlist.songs.first?.cover,
                                          title: playlist.name,
                                          subtitle: "\(playlist.songs.count) 首歌曲",
                                          width: width)
                            }
                            .buttonStyle(SodaPressButtonStyle())
                        }
                    }
                    .padding(.horizontal, inset(width))
                }
            }
        }
    }

    @ViewBuilder private func albumShelf(width: CGFloat) -> some View {
        if !library.favouriteAlbums.isEmpty {
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                sectionTitle("收藏专辑", width: width)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: SodaSpacing.lg) {
                        ForEach(library.favouriteAlbums) { album in
                            NavigationLink { AlbumView(album: album) } label: {
                                coverCard(cover: album.cover,
                                          title: album.name,
                                          subtitle: album.artist,
                                          width: width)
                            }
                            .buttonStyle(SodaPressButtonStyle())
                        }
                    }
                    .padding(.horizontal, inset(width))
                }
            }
        }
    }

    @ViewBuilder private func artistShelf(width: CGFloat) -> some View {
        if !library.favouriteArtists.isEmpty {
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                sectionTitle("收藏歌手", width: width)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: SodaSpacing.lg) {
                        ForEach(library.favouriteArtists) { artist in
                            NavigationLink { ArtistView(artist: artist) } label: {
                                VStack(alignment: .center, spacing: 8) {
                                    CoverImage(cover: artist.cover, large: false)
                                        .frame(width: artistDiameter(width),
                                               height: artistDiameter(width))
                                        .clipShape(Circle())
                                    Text(artist.name).font(.subheadline.weight(.medium))
                                        .foregroundStyle(sodaPalette.text)
                                        .lineLimit(2)
                                        .minimumScaleFactor(0.85)
                                        .fixedSize(horizontal: false, vertical: true)
                                        .multilineTextAlignment(.center)
                                        .frame(width: artistDiameter(width),
                                               height: shelfTitleLineHeight * 2,
                                               alignment: .top)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(SodaPressButtonStyle())
                        }
                    }
                    .padding(.horizontal, inset(width))
                }
            }
        }
    }

    private func coverCard(cover: String?, title: String,
                           subtitle: String,
                           width containerWidth: CGFloat) -> some View {
        let cardWidth = shelfCardWidth(containerWidth)
        return VStack(alignment: .leading, spacing: 8) {
            CoverImage(cover: cover, large: false)
                .frame(width: cardWidth, height: cardWidth)
                .clipShape(RoundedRectangle(cornerRadius: 10,
                                            style: .continuous))
            // Two lines each, height reserved from the
            // scaled line heights: long names wrap instead
            // of truncating, and every card in the shelf
            // keeps the same height at any text size.
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                    .foregroundStyle(sodaPalette.text).lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: shelfTitleLineHeight * 2,
                           alignment: .topLeading)
                Text(subtitle).font(.footnote)
                    .foregroundStyle(sodaPalette.secondary).lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(height: shelfSubtitleLineHeight * 2,
                           alignment: .topLeading)
            }
            .frame(width: cardWidth, alignment: .leading)
        }
        .contentShape(Rectangle())
    }

    // MARK: Secondary tools as plain rows

    private func toolsSection(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            sectionTitle("更多", width: width)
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
            .padding(.horizontal, inset(width))
        }
    }

    private func rowLabel(_ title: String, _ icon: String,
                          divider: Bool = true) -> some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(sodaAccentText)
                .frame(width: toolIconWidth)
            Text(title).foregroundStyle(sodaPalette.text)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            Spacer()
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(sodaPalette.secondary)
        }
        .padding(.vertical, 12)
        .frame(minHeight: SodaLayout.touchTarget)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            // Hairline between tool rows, aligned to the title
            // text (icon width plus the row spacing).
            if divider {
                Rectangle()
                    .fill(sodaPalette.text.opacity(0.07))
                    .frame(height: SodaElevation.hairline)
                    .padding(.leading, toolIconWidth + 8)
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
