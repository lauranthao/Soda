import SwiftUI

// MARK: - Feature card

struct FeatureCard: View {
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey? = nil
    let icon: String
    var coverURL: URL?
    var showsDate = false

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let coverURL {
                CachedAsyncImage(url: coverURL)
                    .frame(width: 280, height: 160)
                LinearGradient(
                    stops: [.init(color: .black.opacity(0.05), location: 0),
                            .init(color: .black.opacity(0.28), location: 0.45),
                            .init(color: .black.opacity(0.78), location: 1)],
                    startPoint: .top, endPoint: .bottom)
            } else {
                // No cover: the shared red accent gradient, no hue faces,
                // no white halo (the halo was the only light on the card).
                Theme.accentGradient
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                ZStack {
                    Image(systemName: icon)
                        .font(.system(size: 26, weight: .medium))
                        .foregroundStyle(.white)
                    if showsDate {
                        Text("\(Calendar.current.component(.day, from: .now))")
                            .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.white)
                            .offset(y: 3)
                    }
                }
                .frame(width: 44, height: 44)
                .background(Color.white.opacity(0.18), in: Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                Text(title)
                    .font(.title3.weight(.semibold))
                    .tracking(-0.3)
                    .foregroundStyle(.white)
                // Subtitles were marketing copy ("根据你的口味生成" and
                // friends) — cut. Only factual text stays, so the card
                // carries icon + title; white on the red gradient under
                // the 0.70 black scrim is high contrast.
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.OnDark.primary)
                        .lineLimit(1)
                }
            }
            .padding(Theme.Spacing.component)
            .themeShadow(Theme.Shadow.text)
        }
        .frame(width: 280, height: 160)
        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        // Tinted lift under the card: a soft accent glow below the
        // neutral card shadow, so the feature row floats as one
        // plane instead of sitting flat on the page.
        .shadow(color: Theme.accent.opacity(0.22), radius: 20, x: 0, y: 10)
        .themeShadow(Theme.Shadow.card)
        .contentShape(Rectangle())
    }
}



/// Card body without its own Button wrapper (for use inside NavigationLink).
struct CoverCardBody: View {
    let coverURL: URL?
    /// True when tapping this card pushes a playlist / album detail
    /// whose hero shows this cover: the cover flies to the header
    /// (leg 4, item 1). Cards that play in place leave it off.
    var coverFlight = false
    let title: String
    var subtitle: String?
    var playCount: Int = 0
    var size: CGFloat = Theme.Layout.cardSize
    var titleLineLimit = 2
    /// Home shelves pass `Theme.Typography.homeCardTitle` (17pt); every
    /// other caller keeps the 17pt default.
    var titleFont: Font = Theme.Typography.cardTitle
    var onPlay: (() -> Void)?

    @State private var isHovering = false
    @Environment(\.flexibleCardWidth) private var flexibleWidth

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            artwork
                .overlay(alignment: .bottom) {
                    // Depth at the cover's foot: a whisper of shade
                    // so the artwork settles into its shadow and the
                    // play-count badge keeps its contrast.
                    LinearGradient(colors: [.clear, .black.opacity(0.14)],
                                   startPoint: .center, endPoint: .bottom)
                        .frame(height: 56)
                        .allowsHitTesting(false)
                }
                .haoCoverTreatment()
                .overlay(alignment: .topTrailing) {
                    if playCount > 0 {
                        PlayCountBadge(count: playCount)
                            .padding(Theme.Spacing.small)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let onPlay {
                        PlayOverlayButton(visible: isHovering, action: onPlay)
                            .padding(Theme.Spacing.small)
                    }
                }
                .modifier(CoverCardFlight(enabled: coverFlight, coverURL: coverURL))

            Text(title)
                .font(titleFont)
                .tracking(-0.2)
                .lineLimit(titleLineLimit)
                .multilineTextAlignment(.leading)
                .foregroundStyle(.primary)
                .frame(maxWidth: flexibleWidth ? .infinity : size, alignment: .leading)
            if let subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(Theme.Typography.caption)
                    .tracking(-0.1)
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: flexibleWidth ? .infinity : size, alignment: .leading)
            }
        }
        .frame(maxWidth: flexibleWidth ? .infinity : size, alignment: .leading)
        .contentShape(Rectangle())
        #if os(macOS)
        .onHover { isHovering = $0 }
        #endif
    }

    @ViewBuilder
    private var artwork: some View {
        if flexibleWidth {
            CachedAsyncImage(url: coverURL)
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: .infinity)
        } else {
            CachedAsyncImage(url: coverURL)
                .frame(width: size, height: size)
        }
    }
}

/// Applies the cover-flight source only to cards that opt in, so
/// play-in-place cards carry no frame tracking or tap gesture.
private struct CoverCardFlight: ViewModifier {
    let enabled: Bool
    let coverURL: URL?

    @ViewBuilder
    func body(content: Content) -> some View {
        if enabled {
            content.coverFlightSource(coverURL: coverURL)
        } else {
            content
        }
    }
}

/// Skeleton for a song-row shelf (地区热门 / 喜欢的歌手推荐 / discovery
/// song slots): three rows of artwork + two text lines, the same shape as
/// the TrackListView rows that will replace it. Shared with
/// HomeDiscoverySections so every song shelf loads the same way.
struct SongRowsSkeleton: View {
    var rows = 3

    /// Deterministic bar widths, varied per row so the placeholder
    /// reads as songs, not a barcode. Cycled when rows exceed four.
    private static let titleWidths: [CGFloat] = [168, 132, 188, 148]
    private static let subtitleWidths: [CGFloat] = [104, 124, 92, 116]

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: Theme.Spacing.control) {
                    SkeletonView(cornerRadius: Theme.Radius.cover)
                        .frame(width: Theme.Layout.trackArtworkSize,
                               height: Theme.Layout.trackArtworkSize)
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        SkeletonView(cornerRadius: Theme.Radius.badge)
                            .frame(width: Self.titleWidths[row % Self.titleWidths.count], height: 12)
                        SkeletonView(cornerRadius: Theme.Radius.badge)
                            .frame(width: Self.subtitleWidths[row % Self.subtitleWidths.count], height: 10)
                    }
                    Spacer()
                    // Duration bar, where the real row's trailing
                    // time sits.
                    SkeletonView(cornerRadius: Theme.Radius.badge)
                        .frame(width: 32, height: 10)
                }
                .padding(.horizontal, Theme.Spacing.small)
                #if os(iOS)
                .frame(height: 68)
                #else
                .frame(height: 56)
                #endif
            }
        }
        .padding(.horizontal, Theme.Layout.contentInset - Theme.Spacing.small)
    }
}

// MARK: - Recently played shelf

/// 最近播放 as Apple Music "Recently Played": a horizontal row of
/// square cards — cover on top, song title + artist below — the same
/// 160pt `CoverCardBody` every other home cover shelf uses, not the
/// song-row columns it used to be.
///
/// Tap plays that song out of the recents list (the same call the full
/// 最近播放 page uses: `source: .none`, `context: .recents`). The
/// header's see-all still opens the full list, where the per-row
/// download / menu actions live — the cards carry only the primary
/// action, the same trade-off every cover shelf makes.
struct RecentPlaysShelf: View {
    let tracks: [Track]
    var seeAll: (() -> Void)?
    let onPlay: (Track) -> Void

    var body: some View {
        Shelf(title: "最近播放", seeAll: seeAll, largeTitle: true,
              rowHeight: Theme.Layout.coverShelfHeight) {
            ForEach(Array(tracks.prefix(12).enumerated()), id: \.element.id) { index, track in
                Button { onPlay(track) } label: {
                    CoverCardBody(
                        coverURL: track.album.picUrl?.resizedImageURL(384),
                        title: track.name,
                        subtitle: track.artistNames.isEmpty ? nil : track.artistNames,
                        titleLineLimit: Theme.Layout.shelfTitleLineLimit,
                        titleFont: Theme.Typography.homeCardTitle
                    )
                }
                .buttonStyle(.pressable)
                .staggeredAppearance(index: index, id: "home-recents-\(track.id)")
            }
        }
    }
}
