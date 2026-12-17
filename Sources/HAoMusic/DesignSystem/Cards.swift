import SwiftUI

// MARK: - Artist card (circular)

struct ArtistCard: View {
    let artist: ArtistSummary
    var size: CGFloat = 128
    /// Optional line under the name (the aggregate library names
    /// the platforms a collected artist came from).
    var subtitle: String? = nil
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            // 10pt is the optical gap between the circular artwork and
            // the name — deliberately off the 8/12 spacing scale, not a
            // token to "fix": forcing it to small (8) or control (12)
            // moves every artist card for no decided reason.
            VStack(spacing: 10) {
                CachedAsyncImage(url: artist.picUrl?.resizedImageURL(256))
                    .frame(width: size, height: size)
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.cover)
                Text(artist.name)
                    .font(Theme.Typography.artistName)
                    .tracking(-0.2)
                    .lineLimit(1)
                    .foregroundStyle(.primary)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: size + 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.interactiveCard)
    }
}

// MARK: - Horizontal shelf

/// A horizontal scroll section whose track reaches the column edges;
/// the resting inset lives inside the HStack (kaset's slide-under trick).
struct Shelf<Content: View>: View {
    let title: LocalizedStringKey
    var seeAll: (() -> Void)?
    var spacing: CGFloat = Theme.Spacing.component
    /// Home shelves use the 22pt section title; everywhere else keeps
    /// the 22pt default. Opt-in only.
    var largeTitle: Bool = false
    /// Height of one row of cards.
    ///
    /// Supplying it lets the shelf build its cards lazily, which matters more
    /// than it sounds: a plain `HStack` instantiates every card in the shelf and
    /// keeps it in the responder tree, so hit testing walks all of them on every
    /// frame of a *vertical* scroll — including the ones scrolled off the side
    /// and never seen. Measured at roughly half the cost of scrolling the home
    /// page. It has to be stated rather than measured because a `LazyHStack`
    /// reports no height until something has been scrolled into view, which
    /// leaves the enclosing horizontal ScrollView with nothing to lay out
    /// against and collapses the whole page.
    var rowHeight: CGFloat?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
            SectionHeader(title: title, action: seeAll, largeTitle: largeTitle)
                .padding(.horizontal, Theme.Layout.contentInset)
            ScrollView(.horizontal, showsIndicators: false) {
                cards
                    .padding(.vertical, Theme.Layout.shelfVerticalBreathing)
            }
            .compatScrollClipDisabled()
            .shelfEdgeClip()
        }
    }

    private var edgeInset: some View {
        Color.clear.frame(width: max(0, Theme.Layout.contentInset - spacing), height: 1)
    }

    @ViewBuilder
    private var cards: some View {
        if let rowHeight {
            LazyHStack(alignment: .top, spacing: spacing) {
                edgeInset
                content()
                edgeInset
            }
            .frame(height: rowHeight)
        } else {
            HStack(alignment: .top, spacing: spacing) {
                edgeInset
                content()
                edgeInset
            }
        }
    }
}

// MARK: - Shared section scroll container

/// The one horizontal-scroll container every home section uses.
///
/// Encodes the section standard `Shelf` already follows: the track reaches
/// the column edges, the resting inset lives inside the stack, 10pt of
/// vertical breathing room so hover shadows and press scale never clip, and
/// scroll clipping stays off for the same reason.
///
/// `edgeInset` is the resting leading edge of the first item — `contentInset`
/// for cover cards, `trackListInset` for rows, whose own horizontal padding
/// puts their artwork on the same 24pt line as the section titles and the
/// cover cards. `rowHeight` pins the stack when the section sizes itself
/// from a fitted height (新碟上架); pass nil when the content sizes itself.
struct SectionShelfScroll<Content: View>: View {
    var edgeInset: CGFloat = Theme.Layout.contentInset
    var spacing: CGFloat = Theme.Spacing.component
    var rowHeight: CGFloat?
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: spacing) {
                content()
            }
            .frame(height: rowHeight)
            .padding(.horizontal, edgeInset)
            .padding(.vertical, Theme.Layout.shelfVerticalBreathing)
        }
        .compatScrollClipDisabled()
        .shelfEdgeClip()
    }
}

// MARK: - Adaptive card grid

/// Set by `CardGrid` on compact iOS so cards fill their (even) column instead
/// of staying a fixed 160pt — which on narrow iPhones only fit one per row.
private struct FlexibleCardWidthKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var flexibleCardWidth: Bool {
        get { self[FlexibleCardWidthKey.self] }
        set { self[FlexibleCardWidthKey.self] = newValue }
    }
}

struct CardGrid<Content: View>: View {
    var minWidth: CGFloat = Theme.Layout.cardSize
    @ViewBuilder var content: () -> Content

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private var isCompact: Bool { horizontalSizeClass == .compact }
    #else
    private var isCompact: Bool { false }
    #endif

    private var columns: [GridItem] {
        isCompact
            ? [GridItem(.flexible(), spacing: Theme.Spacing.component, alignment: .top),
               GridItem(.flexible(), spacing: Theme.Spacing.component, alignment: .top)]
            : [GridItem(.adaptive(minimum: minWidth, maximum: minWidth + 40),
                        spacing: Theme.Spacing.section, alignment: .top)]
    }

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: isCompact ? Theme.Spacing.section : Theme.Spacing.group) {
            content()
        }
        .environment(\.flexibleCardWidth, isCompact)
    }
}

// MARK: - Error / empty states

/// The glass disc behind a centred empty/error glyph: three
/// layers — frosted material, an accent tint falling off to the
/// trailing edge, the top-light glass fill — under a rim of
/// light and a soft shadow. One shape for both states so a page
/// never shows two different "nothing here" treatments. The
/// tint rides the accent token, so every theme and both schemes
/// follow without a hardcoded colour.
struct EmptyStateDisc: View {
    let icon: String

    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 30, weight: .light))
            .foregroundStyle(Theme.accentText)
            .frame(width: 76, height: 76)
            .background {
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    Circle().fill(LinearGradient(
                        colors: [Theme.accent.opacity(0.18), Theme.accent.opacity(0.05)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle().fill(Theme.Surface.settingsGlassFill)
                }
            }
            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .themeShadow(Theme.Shadow.card)
    }
}

/// The summary panel at the head of a collection page （我喜欢 /
/// 最近播放）: the first cover as a tile with a glass badge, an
/// eyebrow, the count as a hero figure and one quiet subtitle
/// line. The panel face is the same three glass layers as the
/// empty-state disc — material, accent tint, top-light fill —
/// at panel radius, so the page head reads as one dyed glass
/// surface over the artwork-tinted page instead of loose
/// capsules on the wallpaper. Without a cover the tile is the
/// accent gradient with the page glyph; nothing is invented.
struct CollectionHeroPanel: View {
    let icon: String
    /// Already-localized strings: the eyebrow follows page state
    /// （最近播放 / 本周排行 / 总排行）, so it cannot be a static key.
    let eyebrow: String
    let count: Int
    let unit: String
    var subtitle: String? = nil
    var coverURL: String? = nil

    var body: some View {
        HStack(spacing: Theme.Spacing.component) {
            artworkTile
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Text(eyebrow)
                    .font(Theme.Typography.eyebrow)
                    .tracking(1.2)
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .lineLimit(1)
                HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.tight) {
                    Text("\(count)")
                        .font(Theme.Typography.heroNumber)
                        .tracking(-0.5)
                        .foregroundStyle(.primary)
                    Text(unit)
                        .font(Theme.Typography.secondary.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
                .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.component)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            let shape = RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(LinearGradient(
                    colors: [Theme.accent.opacity(0.16), Theme.accent.opacity(0.04)],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                shape.fill(Theme.Surface.settingsGlassFill)
            }
        }
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.card)
    }

    /// The 76pt cover tile (the empty-state disc's size, so the
    /// page head and its empty state share one measure) with the
    /// page glyph in a glass badge at its foot.
    private var artworkTile: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
        return ZStack(alignment: .bottomTrailing) {
            if let coverURL {
                RetryableArtworkImage(url: coverURL.resizedImageURL(256), compact: true)
                    .frame(width: 76, height: 76)
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.onAccent)
                    .frame(width: 28, height: 28)
                    .background(Theme.accentGradient, in: Circle())
                    .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.cover)
                    .padding(Theme.Spacing.tight)
                    .accessibilityHidden(true)
            } else {
                shape.fill(Theme.accentGradient)
                    .frame(width: 76, height: 76)
                    .overlay(shape.strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .overlay {
                        Image(systemName: icon)
                            .font(.system(size: 30, weight: .light))
                            .foregroundStyle(Theme.onAccent)
                            .accessibilityHidden(true)
                    }
            }
        }
        .themeShadow(Theme.Shadow.cover)
    }
}

struct ErrorStateView: View {
    let message: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: Theme.Spacing.component) {
            EmptyStateDisc(icon: "wifi.exclamationmark")
            Text("加载失败")
                .font(Theme.Typography.emptyTitle)
                .tracking(-0.3)
            Text(message)
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
            Button("重试", action: retry)
                .buttonStyle(.primaryCapsule)
                .padding(.top, Theme.Spacing.tight)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Theme.Layout.emptyStateInset)
    }
}

/// The one centred empty state. Padding is built in — horizontal
/// `emptyStateInset`, vertical `emptyStateVerticalPadding` — so
/// callers never add their own (they used to mix 40 and 56, and
/// some added none). Callers may still pin a `minHeight` frame
/// around it; the padding sits inside that frame.
struct EmptyStateView: View {
    let icon: String
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey?

    var body: some View {
        VStack(spacing: Theme.Spacing.component) {
            EmptyStateDisc(icon: icon)
            Text(title)
                .font(Theme.Typography.emptyTitle)
                .tracking(-0.3)
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
            }
        }
        .padding(.horizontal, Theme.Layout.emptyStateInset)
        .padding(.vertical, Theme.Layout.emptyStateVerticalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
