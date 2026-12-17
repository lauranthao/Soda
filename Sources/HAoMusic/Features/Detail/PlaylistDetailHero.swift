import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Shared collection header (layout follows the reference design, with
/// chen's approval; code written for HAo Music's types).
/// Phone only: iPad/desktop keep their own wide headers (DetailWideHeader).
/// Cover color bleeds behind the whole page: the detail tint is a
/// page-background layer (.detailArtworkBackground, applied to the page),
/// and the scheme flip applies to the whole page.
struct PlaylistDetailHero<Actions: View>: View {
    let coverURL: String?
    let title: String
    /// Nil/empty hides the subtitle row (and its avatar) instead of
    /// inventing a creator or a generic type word.
    let subtitle: String?
    let avatarURL: String?
    /// Nil/empty hides the metadata line.
    let metadataText: String?
    /// The platform this page belongs to (chen 2026-12-06): its glyph
    /// sits centred above the title. Nil hides it (loading hero, and
    /// pages with no single platform).
    var provider: MusicProvider? = nil
    var circularArtwork = false
    var showsAvatar = true
    /// False hides the artwork entirely (e.g. the logged-out 我的 hero,
    /// which has no avatar at all and must not show a grey circle).
    var showsArtwork = true
    /// When set, the subtitle is a tappable link to this destination.
    var subtitleDestination: Destination? = nil
    /// While loading, the hero keeps its geometry and shows skeletons
    /// (title / subtitle / metadata / actions) instead of popping in late.
    var isLoading = false
    @ViewBuilder var actions: () -> Actions

    @State private var availableWidth: CGFloat = 320
    /// Scroll motion (leg 4, item 2): the hero's resting top edge and
    /// how far it has scrolled up from there. The first layout's real
    /// top edge is the rest position (a detail page arrives at its
    /// top) — no assumed inset: devices and pages whose hero rests
    /// above or below any fixed guess would start the parallax and
    /// the title hand-over already offset.
    @State private var restMinY: CGFloat?
    @State private var scrollDelta: CGFloat = 0
    @Environment(\.detailHeroMotion) private var heroMotion
    @Environment(\.coverFlightStore) private var flightStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var heroSize: CGFloat { min(availableWidth * 0.72, 340) }

    /// The scroll distance the collapse takes: the cover plus the
    /// title block under it, so the navigation title lands as the
    /// hero title reaches the bar.
    private var collapseDistance: CGFloat { heroSize + 96 }

    private var collapseProgress: CGFloat {
        DetailHeroMotionMath.progress(delta: scrollDelta,
                                      collapseDistance: collapseDistance)
    }

    /// While this cover is flying in, the hero artwork hides: the
    /// overlay cover is the artwork until it lands here.
    private var isFlightLanding: Bool {
        guard flightStore?.flight != nil else { return false }
        return flightStore?.isFlying(key: CoverFlightKey.key(for: coverURL)) ?? false
    }

    var body: some View {
        VStack(spacing: 0) {
            if isLoading {
                loadingBody
            } else {
                loadedBody
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.Spacing.section)
        .padding(.bottom, Theme.Spacing.section)
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear {
                        availableWidth = geometry.size.width
                        trackScroll(minY: geometry.frame(in: .global).minY)
                    }
                    .onChange(of: geometry.size.width) { availableWidth = $0 }
                    .onChange(of: geometry.frame(in: .global).minY) { trackScroll(minY: $0) }
            }
        }
        .onChange(of: coverURL) { _ in
            // A different page in the same hero (platform switch):
            // the rest edge is re-derived from the kept scroll
            // delta (see trackScroll), so a switch mid-scroll keeps
            // the collapse — and the navigation title — where it
            // was instead of snapping back to the top state.
            restMinY = nil
        }
    }

    private func trackScroll(minY: CGFloat) {
        if restMinY == nil {
            // First layout: scrollDelta is 0 and this is the true
            // rest edge. After a platform switch the delta is the
            // kept scroll position, so the rest edge is rebuilt
            // above the current edge by exactly that much.
            restMinY = minY + scrollDelta
        }
        guard let restMinY else { return }
        // Quantized to whole points: sub-point scroll frames must
        // not re-render the hero.
        let delta = (restMinY - minY).rounded()
        guard delta != scrollDelta else { return }
        scrollDelta = delta
        heroMotion?.update(progress: DetailHeroMotionMath.progress(
            delta: delta, collapseDistance: collapseDistance))
    }

    private var loadedBody: some View {
        Group {
            if showsArtwork {
                artwork
                    .themeShadow(Theme.Shadow.heroCover)
                    // Parallax collapse: the cover lags the scroll,
                    // shrinks and blurs as the title heads for the
                    // navigation bar; overscroll stretches it.
                    // Reduce Motion keeps it still and clear.
                    .scaleEffect(reduceMotion ? 1 : DetailHeroMotionMath.coverScale(
                        delta: scrollDelta, collapseDistance: collapseDistance))
                    .blur(radius: reduceMotion ? 0 : DetailHeroMotionMath.coverBlur(
                        delta: scrollDelta, collapseDistance: collapseDistance))
                    .opacity(isFlightLanding ? 0 : DetailHeroMotionMath.coverOpacity(
                        delta: scrollDelta, collapseDistance: collapseDistance))
                    .offset(y: reduceMotion ? 0 : DetailHeroMotionMath.parallaxOffset(
                        delta: scrollDelta, collapseDistance: collapseDistance))
                    .background { flightTargetReporter }
                    .accessibilityHidden(true)
            }

            if let provider {
                PlatformMark(provider: provider, size: 22)
                    .foregroundStyle(.secondary)
                    .frame(width: 40, height: 40)
                    .compatGlass(in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.cover)
                    .padding(.top, Theme.Spacing.group)
            }

            Text(title)
                .font(Theme.Typography.detailHeroTitle)
                .tracking(-0.5)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                // Hands over to the navigation-bar title over the
                // same stretch of scroll (see DetailHeroMotionMath).
                .opacity(DetailHeroMotionMath.heroTitleOpacity(progress: collapseProgress))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, provider == nil ? Theme.Spacing.group : Theme.Spacing.small)
                .padding(.horizontal, Theme.Layout.contentInset)

            if let subtitle, !subtitle.isEmpty {
                HStack(spacing: Theme.Spacing.small) {
                    if showsAvatar, let avatarURL {
                        CachedAsyncImage(url: avatarURL.resizedImageURL(80), animated: false)
                            .frame(width: 24, height: 24)
                            .clipShape(Circle())
                            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                            .themeShadow(Theme.Shadow.cover)
                            .accessibilityHidden(true)
                    }
                    if let subtitleDestination {
                        NavigationLink(value: subtitleDestination) {
                            Text(subtitle)
                                .foregroundStyle(.primary)
                        }
                        .buttonStyle(.pressable)
                    } else {
                        Text(subtitle)
                    }
                }
                .font(Theme.Typography.secondary)
                .lineLimit(1)
                .padding(.top, Theme.Spacing.small)
                .padding(.horizontal, Theme.Layout.contentInset)
            }

            if let metadataText, !metadataText.isEmpty {
                Text(metadataText)
                    .font(Theme.Typography.caption.weight(.semibold))
                    .tracking(0.2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .monospacedDigit()
                    .padding(.horizontal, Theme.Spacing.control)
                    .padding(.vertical, 6)
                    .background(Theme.Surface.wash, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .padding(.top, Theme.Spacing.control)
                    .padding(.horizontal, Theme.Layout.contentInset)
            }

            actions()
                .padding(.top, Theme.Spacing.component)
        }
    }

    private var loadingBody: some View {
        Group {
            if showsArtwork {
                SkeletonView(cornerRadius: circularArtwork ? heroSize / 2 : Theme.Radius.detail)
                    .frame(width: heroSize, height: heroSize)
                    .accessibilityHidden(true)
            }

            SkeletonView(cornerRadius: Theme.Radius.badge)
                .frame(width: 180, height: 28)
                .padding(.top, Theme.Spacing.group)
                .padding(.horizontal, Theme.Spacing.component)

            SkeletonView(cornerRadius: Theme.Radius.badge)
                .frame(width: 120, height: 20)
                .padding(.top, Theme.Spacing.small)

            SkeletonView(cornerRadius: Theme.Radius.badge)
                .frame(width: 160, height: 20)
                .padding(.top, Theme.Spacing.small)

            VStack(spacing: Theme.Spacing.control) {
                HStack(spacing: Theme.Spacing.control) {
                    SkeletonView(cornerRadius: 30).frame(maxWidth: .infinity, minHeight: 60, maxHeight: 60)
                    SkeletonView(cornerRadius: 30).frame(maxWidth: .infinity, minHeight: 60, maxHeight: 60)
                }
                HStack(spacing: Theme.Spacing.control) {
                    SkeletonView(cornerRadius: 30).frame(width: 60, height: 60)
                    SkeletonView(cornerRadius: 30).frame(width: 60, height: 60)
                    SkeletonView(cornerRadius: 30).frame(width: 60, height: 60)
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .frame(maxWidth: 328)
            .padding(.horizontal, Theme.Spacing.component)
            .padding(.top, Theme.Spacing.component)
        }
    }

    /// Reports where the hero artwork sits so a flying cover can land
    /// on it. The frame is centred horizontally by construction (the
    /// hero is centred), which also makes the report immune to the
    /// push transition's horizontal offset.
    private var flightTargetReporter: some View {
        GeometryReader { geometry in
            Color.clear
                .onAppear { reportFlightTarget(geometry.frame(in: .global)) }
                .onChange(of: geometry.frame(in: .global)) { reportFlightTarget($0) }
        }
    }

    private func reportFlightTarget(_ frame: CGRect) {
        guard let flightStore,
              let key = CoverFlightKey.key(for: coverURL) else { return }
        #if os(iOS)
        let centred = CGRect(
            x: (UIScreen.main.bounds.width - frame.width) / 2,
            y: frame.minY, width: frame.width, height: frame.height)
        flightStore.beginFromHero(key: key, coverURL: coverURL?.resizedImageURL(1024),
                                  targetFrame: centred)
        #else
        flightStore.beginFromHero(key: key, coverURL: coverURL?.resizedImageURL(1024),
                                  targetFrame: frame)
        #endif
    }

    private var artwork: some View {
        let size = heroSize
        let shape = RoundedRectangle(cornerRadius: circularArtwork ? size / 2 : Theme.Radius.detail,
                                     style: .continuous)
        return RetryableArtworkImage(url: coverURL?.resizedImageURL(1024))
            .frame(width: size, height: size)
            .overlay(alignment: .bottom) {
                // Depth shade at the foot, same as the cover cards:
                // the artwork settles into its hero shadow.
                LinearGradient(colors: [.clear, .black.opacity(0.16)],
                               startPoint: .center, endPoint: .bottom)
                    .frame(height: 72)
                    .allowsHitTesting(false)
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
    }
}

struct RetryableArtworkImage: View {
    let url: URL?
    var compact = false

    @State private var image: PlatformImage?
    @State private var failed = false
    @State private var attempt = 0
    @State private var loadedURL: URL?
    @State private var isPreview = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if let image = image ?? url.flatMap({ ImageCache.shared.cachedImage(for: $0) }) {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .blur(radius: isPreview && !reduceMotion ? 12 : 0)
                    .scaleEffect(isPreview && !reduceMotion ? 1.08 : 1)
                    .animation(reduceMotion ? nil : AppAnimation.quick, value: isPreview)
                    .transition(.opacity)
            } else if failed {
                Button { retry() } label: {
                    ZStack {
                        Rectangle().fill(Theme.Surface.placeholderFill)
                        if compact {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(.secondary)
                        } else {
                            VStack(spacing: Theme.Spacing.tight) {
                                Image(systemName: "arrow.clockwise")
                                    .font(.system(size: 20, weight: .medium))
                                    .foregroundStyle(.secondary)
                                Text("重试")
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("重试加载封面")
            } else {
                ZStack {
                    Rectangle().fill(Theme.Surface.placeholderFill)
                    Image(systemName: "music.note")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(.quaternary)
                }
            }
        }
        .task(id: taskID) {
            if loadedURL != url {
                image = nil
                isPreview = false
                failed = false
                loadedURL = url
            }
            guard let url else { return }
            if let hit = ImageCache.shared.cachedImage(for: url) {
                image = hit
                return
            }
            let loaded = await ImageCache.shared.image(for: url) { preview in
                guard !Task.isCancelled, image == nil else { return }
                image = preview
                isPreview = CachedAsyncImage<AnyView>.isSmallerVariant(preview, than: url)
            }
            guard !Task.isCancelled else { return }
            if let loaded {
                withAnimation(reduceMotion ? nil : AppAnimation.quick) {
                    image = loaded
                    isPreview = false
                }
            } else {
                failed = true
            }
        }
    }

    private var taskID: String { "\(url?.absoluteString ?? "")-\(attempt)" }

    private func retry() {
        failed = false
        image = nil
        isPreview = false
        attempt += 1
    }
}

struct DetailPlayButton: View {
    var title: LocalizedStringKey = "播放"
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: "play.fill")
                .font(Theme.Typography.body.weight(.semibold))
                .tracking(-0.2)
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, Theme.Spacing.section)
                .padding(.vertical, Theme.Spacing.control)
                .background(Theme.accentGradient, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
                .themeShadow(Theme.Shadow.accent)
        }
        .buttonStyle(.pressable)
        .disabled(disabled)
    }
}

struct DetailSecondaryButton: View {
    let title: String
    let systemImage: String
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(Theme.Typography.secondary.weight(.semibold))
                .tracking(-0.1)
                .padding(.horizontal, Theme.Spacing.section)
                .padding(.vertical, Theme.Spacing.control)
                .compatGlass(interactive: true, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.cover)
        }
        .buttonStyle(.pressable)
        .disabled(disabled)
    }
}

struct DetailShareButton: View {
    let shareText: String

    var body: some View {
        ShareLink(item: shareText) {
            Label("分享", systemImage: "square.and.arrow.up")
                .font(Theme.Typography.secondary.weight(.semibold))
                .tracking(-0.1)
                .padding(.horizontal, Theme.Spacing.section)
                .padding(.vertical, Theme.Spacing.control)
                .compatGlass(interactive: true, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.cover)
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("分享")
    }
}

struct DetailWideHeader<Actions: View>: View {
    let coverURL: String?
    var circularArtwork = false
    var isLoading = false
    var eyebrow: String?
    var provider: MusicProvider? = nil
    let title: String
    var artistName: String? = nil
    var artistDestination: Destination? = nil
    var alias: String? = nil
    var creatorName: String? = nil
    var creatorAvatarURL: String? = nil
    var metadataText: String? = nil
    var description: String? = nil
    @ViewBuilder var actions: () -> Actions

    @State private var availableWidth: CGFloat = 800
    @State private var showDescription = false

    private var coverSize: CGFloat { min(280, max(233, availableWidth * 0.3)) }

    var body: some View {
        Group {
            if isLoading { loadingBody } else { loadedBody }
        }
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear { availableWidth = geometry.size.width }
                    .onChange(of: geometry.size.width) { availableWidth = $0 }
            }
        }
    }

    private var loadedBody: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.group) {
            cover

            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                if let eyebrow, !eyebrow.isEmpty {
                    HStack(spacing: Theme.Spacing.small) {
                        if let provider {
                            PlatformMark(provider: provider, size: 24)
                                .foregroundStyle(.secondary)
                        }
                        Text(eyebrow)
                            .font(Theme.Typography.eyebrow)
                            .tracking(1.2)
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)
                    }
                }
                Text(title)
                    .font(Theme.Typography.detailHeroTitle)
                    .tracking(-0.5)
                    .lineLimit(2)

                if let artistName, !artistName.isEmpty {
                    if let artistDestination {
                        NavigationLink(value: artistDestination) {
                            Text(artistName)
                                .font(Theme.Typography.secondary.weight(.medium))
                                .foregroundStyle(.primary)
                        }
                        .buttonStyle(.pressable)
                    } else {
                        Text(artistName)
                            .font(Theme.Typography.secondary.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                if let alias, !alias.isEmpty {
                    Text(alias)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                }

                if let creatorName, !creatorName.isEmpty {
                    HStack(spacing: Theme.Spacing.small) {
                        if let creatorAvatarURL {
                            CachedAsyncImage(url: creatorAvatarURL.resizedImageURL(48), animated: false)
                                .frame(width: 18, height: 18)
                                .clipShape(Circle())
                                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        }
                        Text(creatorName)
                            .font(Theme.Typography.secondary.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                }

                if let metadataText, !metadataText.isEmpty {
                    Text(metadataText)
                        .font(Theme.Typography.caption.weight(.semibold))
                        .tracking(0.2)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .padding(.horizontal, Theme.Spacing.control)
                        .padding(.vertical, 6)
                        .background(Theme.Surface.wash, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                }

                if let description, !description.isEmpty {
                    Button { showDescription = true } label: {
                        Text(description.replacingOccurrences(of: "\n", with: " "))
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .buttonStyle(.pressable)
                    .popover(isPresented: $showDescription, arrowEdge: .bottom) {
                        ScrollView {
                            Text(description)
                                .font(Theme.Typography.secondary)
                                .padding(Theme.Spacing.component)
                                .frame(width: 380, alignment: .leading)
                        }
                        .frame(maxHeight: 400)
                    }
                }

                Spacer(minLength: Theme.Spacing.tight)

                actions()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var cover: some View {
        let size = coverSize
        let shape = RoundedRectangle(cornerRadius: circularArtwork ? size / 2 : Theme.Radius.detail,
                                     style: .continuous)
        return Group {
            if circularArtwork {
                RetryableArtworkImage(url: coverURL?.resizedImageURL(768))
                    .frame(width: size, height: size)
                    .overlay(alignment: .bottom) { coverShade }
                    .clipShape(Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            } else {
                RetryableArtworkImage(url: coverURL?.resizedImageURL(768))
                    .frame(width: size, height: size)
                    .overlay(alignment: .bottom) { coverShade }
                    .clipShape(shape)
                    .overlay(shape.strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            }
        }
        .themeShadow(Theme.Shadow.heroCover)
    }

    /// Depth shade at the cover's foot (see the phone hero).
    private var coverShade: some View {
        LinearGradient(colors: [.clear, .black.opacity(0.16)],
                       startPoint: .center, endPoint: .bottom)
            .frame(height: 64)
            .allowsHitTesting(false)
    }

    private var loadingBody: some View {
        HStack(alignment: .bottom, spacing: Theme.Spacing.group) {
            Group {
                if circularArtwork {
                    SkeletonView(cornerRadius: coverSize / 2)
                        .frame(width: coverSize, height: coverSize)
                        .clipShape(Circle())
                } else {
                    SkeletonView(cornerRadius: Theme.Radius.detail)
                        .frame(width: coverSize, height: coverSize)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                }
            }

            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                SkeletonView(cornerRadius: Theme.Radius.badge).frame(width: 80, height: 14)
                SkeletonView(cornerRadius: Theme.Radius.badge)
                    .frame(maxWidth: 220, minHeight: 28, maxHeight: 28)
                SkeletonView(cornerRadius: Theme.Radius.badge).frame(width: 140, height: 14)
                Spacer(minLength: Theme.Spacing.tight)
                HStack(spacing: Theme.Spacing.control) {
                    SkeletonView(cornerRadius: 19).frame(width: 120, height: 38)
                    SkeletonView(cornerRadius: 19).frame(width: 96, height: 38)
                    SkeletonView(cornerRadius: 19).frame(width: 34, height: 38)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct PlaylistSearchBar: View {
    @Binding var text: String
    var placeholder: String = String(localized: "在歌单中搜索")
    var hint: String = String(localized: "按歌名、歌手或专辑搜索")
    var identifier: String = "playlistSearchBar"
    var isFocused: Binding<Bool>? = nil
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "magnifyingglass")
                .font(.title3)
                .foregroundStyle(.primary)
            TextField(placeholder, text: $text)
                .focused($focused)
                .font(Theme.Typography.secondary)
                .accessibilityHint(hint)
                .accessibilityIdentifier(identifier)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.pressable)
            }
        }
        .padding(.horizontal, Theme.Spacing.component)
        .frame(height: 44)
        .compatGlass(interactive: true, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .themeShadow(Theme.Shadow.cover)
        .accessibilityIdentifier("playlistSearchBar")
        .onChange(of: focused) { newValue in isFocused?.wrappedValue = newValue }
        .onChange(of: isFocused?.wrappedValue ?? false) { newValue in
            if newValue != focused { focused = newValue }
        }
        .onAppear { if isFocused?.wrappedValue == true { focused = true } }
    }
}

struct PlaylistHeader<Hero: View>: View {
    @Binding var filter: String
    var placeholder: String = String(localized: "在歌单中搜索")
    @ViewBuilder var hero: () -> Hero

    var body: some View {
        VStack(spacing: 0) {
            PlaylistSearchBar(text: $filter, placeholder: placeholder)
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.top, Theme.Spacing.small)
            hero()
        }
    }
}

struct PlaylistPrimaryActions<More: View>: View {
    let isSaved: Bool
    let canSave: Bool
    let canPlay: Bool
    let isSaving: Bool
    let onToggleSaved: () -> Void
    let onPlayAll: () -> Void
    let onShuffle: () -> Void
    let canShuffle: Bool
    let shareText: String
    var leadingIcon: String? = nil
    var primaryTitle: LocalizedStringKey = "播放"
    var primaryIcon: String? = "play.fill"
    var showsSaveButton = true
    var showsShareButton = true
    var saveAccessibilityLabel: String? = nil
    @ViewBuilder var more: () -> More

    var body: some View {
        VStack(spacing: Theme.Spacing.control) {
            HStack(spacing: Theme.Spacing.control) {
                Button(action: onPlayAll) {
                    Group {
                        if let primaryIcon {
                            Label(primaryTitle, systemImage: primaryIcon)
                        } else {
                            Text(primaryTitle)
                        }
                    }
                    .font(Theme.Typography.body.weight(.semibold))
                    .tracking(-0.2)
                    .frame(maxWidth: .infinity)
                    .frame(height: 60)
                    .foregroundStyle(Theme.onAccent)
                    .background(Theme.accentGradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.accent)
                }
                .buttonStyle(.pressable)
                .disabled(!canPlay)

                Button(action: onShuffle) {
                    Label("随机播放", systemImage: "shuffle")
                        .font(Theme.Typography.body.weight(.semibold))
                        .tracking(-0.2)
                        .frame(maxWidth: .infinity)
                        .frame(height: 60)
                        .foregroundStyle(Theme.accentText)
                        .compatGlass(interactive: true, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.cover)
                }
                .buttonStyle(.pressable)
                .disabled(!canShuffle)
                .accessibilityLabel("随机播放")
            }

            HStack(spacing: Theme.Spacing.control) {
                if showsSaveButton {
                    Button(action: onToggleSaved) {
                        Group {
                            if let leadingIcon {
                                Image(systemName: leadingIcon)
                            } else if isSaved {
                                Image(systemName: "checkmark")
                            } else {
                                Image(systemName: "star")
                            }
                        }
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(isSaved ? Theme.accentText : Color.primary)
                        .frame(width: 60, height: 60)
                        .compatGlass(interactive: true, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.cover)
                        .contentShape(Circle())
                    }
                    .buttonStyle(.pressable)
                    .disabled(!canSave || isSaving)
                    .accessibilityLabel(saveAccessibilityLabel
                        ?? (isSaved ? String(localized: "取消收藏") : String(localized: "收藏")))
                }

                if showsShareButton {
                ShareLink(item: shareText) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 24, weight: .semibold))
                        .frame(width: 60, height: 60)
                        .compatGlass(interactive: true, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.cover)
                        .contentShape(Circle())
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("分享")
                }

                more()
            }
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: 328)
        .padding(.horizontal, Theme.Spacing.component)
    }
}

struct PlaylistMoreLabel: View {
    var body: some View {
        Image(systemName: "ellipsis")
            .font(.system(size: 24, weight: .semibold))
            .frame(width: 60, height: 60)
            .compatGlass(interactive: true, in: Circle())
            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .themeShadow(Theme.Shadow.cover)
            .contentShape(Circle())
    }
}
