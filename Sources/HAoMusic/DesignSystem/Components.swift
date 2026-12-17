import SwiftUI

// MARK: - Skeletons

struct SkeletonView: View {
    var cornerRadius: CGFloat = Theme.Radius.cover

    var body: some View {
        // Deliberately static: a page can show dozens of placeholders, and
        // a 30 Hz shimmer loop forces the whole window to composite at
        // 30 Hz while loading (the macOS skeleton stays static for the
        // same reason).
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color.primary.opacity(0.055), Color.primary.opacity(0.10),
                             Color.primary.opacity(0.055)],
                    startPoint: .topLeading, endPoint: .bottomTrailing)
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5)
            )
    }
}

struct SkeletonCardView: View {
    var size: CGFloat = Theme.Layout.cardSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            SkeletonView().frame(width: size, height: size)
            SkeletonView(cornerRadius: Theme.Radius.badge).frame(width: size * 0.8, height: 12)
            SkeletonView(cornerRadius: Theme.Radius.badge).frame(width: size * 0.5, height: 10)
        }
    }
}

struct SkeletonShelf: View {
    /// Fixed card size when the shelf it mirrors uses one (home shelves
    /// use 160pt cards); nil keeps the fitted size.
    var cardSize: CGFloat? = nil
    /// Row height of the shelf it mirrors (home cover shelves: 222/230).
    var rowHeight: CGFloat = Theme.Layout.coverShelfHeight
    /// Title-line height of the shelf it mirrors (home 22pt titles: 28).
    /// Was 20 — wrong: every caller passes 28 explicitly, so the
    /// default only misled future callers. Now 28, no behaviour change.
    var titleHeight: CGFloat = 28

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Layout.sectionHeaderSpacing) {
            SkeletonView(cornerRadius: Theme.Radius.badge).frame(width: 120, height: titleHeight)
            GeometryReader { geometry in
                let cardSize = cardSize ?? Theme.Layout.fittedShelfCardSize(availableWidth: geometry.size.width, leadingInset: 0)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: Theme.Spacing.component) {
                        ForEach(0..<6, id: \.self) { _ in
                            SkeletonCardView(size: cardSize)
                        }
                    }
                    // The real shelf's scroll track carries 10pt of
                    // vertical breathing room above and below the row
                    // (Shelf / SectionShelfScroll); without it the
                    // skeleton stood 20pt shorter per shelf and the
                    // page jumped when the cards landed.
                    .padding(.vertical, Theme.Layout.shelfVerticalBreathing)
                }
            }
            .frame(height: rowHeight + Theme.Layout.shelfVerticalBreathing * 2)
        }
    }
}

// MARK: - Staggered entrance

private enum AnimationCache {
    nonisolated(unsafe) static var animated = Set<String>()

    static func hasAnimated(_ key: String) -> Bool { animated.contains(key) }

    static func markAnimated(_ key: String) {
        if animated.count > 600 { animated.removeAll() }
        animated.insert(key)
    }
}

struct StaggeredAppearanceModifier: ViewModifier {
    let index: Int
    var itemID: String

    @State private var isVisible = false

    func body(content: Content) -> some View {
        content
            .opacity(isVisible ? 1 : 0)
            .scaleEffect(isVisible ? 1 : 0.985)
            .offset(y: isVisible ? 0 : Theme.Spacing.control)
            .onAppear {
                if Platform.isReduceMotionEnabled
                    || AnimationCache.hasAnimated(itemID) {
                    isVisible = true
                    return
                }
                withAnimation(AppAnimation.spring.delay(AppAnimation.stagger(for: index))) {
                    isVisible = true
                }
                AnimationCache.markAnimated(itemID)
            }
    }
}

extension View {
    func staggeredAppearance(index: Int, id: String) -> some View {
        modifier(StaggeredAppearanceModifier(index: index, itemID: id))
    }
}

// MARK: - Section header

/// Home section titles: 22pt bold (Apple Music section headers).
/// Same value as the shared `sectionTitle`: every section title in
/// the app is 22pt bold, home or not — the token stays so the
/// `largeTitle` branch of SectionHeader keeps one place to read it.
/// Home cover-card titles are 17pt semibold, via `homeCardTitle`
/// and `CoverCardBody(titleFont:)`.
extension Theme.Typography {
    static let homeSectionTitle: Font = .title2.bold()
    /// Home cover-card titles: 17pt semibold.
    /// macOS is 15pt semibold, not the `.headline` default (13pt):
    /// the sibling `cardTitle` token is already 15pt semibold on macOS
    /// (Theme.swift), and the 13pt came only from `.headline`'s platform
    /// default, not a deliberate choice. Phase 3 (0.2.0) decision —
    /// 15 call sites (Home / Detail / Explore / Search / Library),
    /// 230pt macOS rows have room for the +2pt. iOS unchanged.
    #if os(macOS)
    static let homeCardTitle: Font = .system(size: 15, weight: .semibold)
    #else
    static let homeCardTitle: Font = .headline.weight(.semibold)
    #endif
}

struct SectionHeader: View {
    let title: LocalizedStringKey
    var subtitle: String?
    var action: (() -> Void)?
    /// All section titles are 22pt bold (Apple Music scale), home or
    /// not. `largeTitle` is kept for call-site intent; the see-all
    /// pill is one size everywhere.
    var largeTitle: Bool = false
    /// Auxiliary blocks (search history / hot words / suggestions)
    /// sit one tier below the result sections: the 17pt card title
    /// instead of the 22pt section title, so the page hierarchy is
    /// not flat. Opt-in only; result sections keep 22pt.
    var auxiliary: Bool = false

    @State private var isHovering = false

    private var titleFont: Font {
        if auxiliary { return Theme.Typography.cardTitle }
        return largeTitle ? Theme.Typography.homeSectionTitle
            : Theme.Typography.sectionTitle
    }

    var body: some View {
        // Round 2: the title stands alone and the see-all action is a
        // quiet glass pill on the trailing edge — the old title +
        // chevron read as plain text, so shelves with a full page
        // behind them looked identical to shelves without one.
        HStack(alignment: .center, spacing: Theme.Spacing.small) {
            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                Text(title)
                    .font(titleFont)
                    .tracking(-0.4)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle {
                    Text(subtitle)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: Theme.Spacing.small)
            if let action {
                Button(action: action) {
                    HStack(spacing: 3) {
                        Text("查看全部")
                            .font(Theme.Typography.caption.weight(.semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 11, weight: .semibold))
                            .offset(x: isHovering ? 2 : 0)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, Theme.Spacing.control)
                    .padding(.vertical, 7)
                    .background(Theme.Surface.wash, in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    // 44pt hit area without growing the header row
                    // past the 22pt title line.
                    .expandedHitArea(current: 32)
                }
                .buttonStyle(.pressable)
                .onHover { hovering in
                    withAnimation(AppAnimation.quick) { isHovering = hovering }
                }
                .accessibilityLabel(Text(title))
            }
        }
    }
}

// MARK: - Badges

struct PlayCountBadge: View {
    let count: Int

    var body: some View {
        HStack(spacing: Theme.Spacing.tight) {
            Image(systemName: "play.fill")
                .font(.system(size: 8, weight: .bold))
            Text(Formatters.playCount(count))
                .font(Theme.Typography.numericBadge)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, Theme.Spacing.small)
        .padding(.vertical, Theme.Spacing.tight)
        // One static fill, not a stacked scrim + live material: shelves show
        // dozens of these, and each backdrop blur is re-sampled every frame
        // while the window scales (one shared .black 0.45 overlay).
        .background(Theme.Surface.scrim, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
    }
}

struct QualityTag: View {
    let text: String

    var body: some View {
        // White text on solid accentDeep is ~5.5:1 in both modes (accent
        // text on a light surface was ~3.7:1).
        Text(text)
            .font(Theme.Typography.badge.weight(.semibold))
            .foregroundStyle(Theme.onAccent)
            .padding(.horizontal, Theme.Spacing.tight)
            .padding(.vertical, Theme.Spacing.micro)
            .background(Theme.accentDeep, in: RoundedRectangle(cornerRadius: Theme.Radius.badge, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.badge, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 0.5)
            )
    }
}

// MARK: - Hover play overlay

struct PlayOverlayButton: View {
    var visible: Bool
    var size: CGFloat = 40
    let action: () -> Void

    var body: some View {
        #if os(macOS)
        Button(action: action) {
            Image(systemName: "play.fill")
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: size, height: size)
                .background(Theme.accent.opacity(0.92), in: Circle())
                .themeShadow(Theme.Shadow.elevated)
        }
        .buttonStyle(.pressable)
        .opacity(visible ? 1 : 0)
        .scaleEffect(visible ? 1 : 0.7)
        .animation(AppAnimation.spring, value: visible)
        // Opacity alone leaves it clickable while invisible.
        .allowsHitTesting(visible)
        #else
        EmptyView()
        #endif
    }
}

// MARK: - Marquee

/// Scrolls text horizontally when it overflows, with faded edges.
///
/// Driven by Core Animation rather than SwiftUI. This view sits permanently in
/// the player bar, and a `repeatForever` SwiftUI animation keeps the entire view
/// graph re-rendering for as long as it runs — measured at ~15% of a core, for
/// as long as the current title happened to be long enough to scroll. A
/// `CABasicAnimation` is handed to the render server once and then costs this
/// process nothing.
struct MarqueeText: View {
    let text: String
    var fontSize: CGFloat = 13
    var fontWeight: PlatformFont.Weight = .medium
    /// Takes only the width the text needs, up to what it is offered, so a
    /// view placed after it follows the text instead of the far edge.
    var hugsText = false

    var body: some View {
        MarqueeTextView.Representable(
            text: text, fontSize: fontSize, weight: fontWeight, hugsText: hugsText
        )
    }
}

final class MarqueeTextView: PlatformView {
    /// Gap between the two copies of the text.
    private static let gap: CGFloat = 32
    /// Points per second.
    private static let speed: CGFloat = 24
    /// Pause before a new title starts travelling, so it can be read first.
    private static let leadIn: CFTimeInterval = 1.6
    private static let fadeFraction = 0.06

    private let scroller = CALayer()
    private let first = CATextLayer()
    private let second = CATextLayer()
    private let fade = CAGradientLayer()

    private var text: String
    private var fontSize: CGFloat
    private var weight: PlatformFont.Weight
    private var textWidth: CGFloat = 0
    /// Guards against re-running layout on every display cycle: the host view
    /// calls layout() each frame while an animation is in flight, and tearing
    /// the animation down and rebuilding it there costs more than the SwiftUI
    /// version ever did.
    private var laidOutFor: CGSize = .zero
    private var needsMarquee: Bool { textWidth > bounds.width + 1 }

    /// `NSView.layer` is optional (needs `wantsLayer`); `UIView.layer` is not.
    /// A single optional accessor lets the shared setup code work on both.
    private var hostLayer: CALayer? { layer }

    init(text: String, fontSize: CGFloat, weight: PlatformFont.Weight) {
        self.text = text
        self.fontSize = fontSize
        self.weight = weight
        super.init(frame: .zero)
        #if os(macOS)
        wantsLayer = true
        #endif
        hostLayer?.addSublayer(scroller)
        scroller.addSublayer(first)
        scroller.addSublayer(second)
        hostLayer?.mask = fade
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        for textLayer in [first, second] {
            textLayer.contentsScale = 2
            textLayer.truncationMode = .none
            textLayer.isWrapped = false
        }
        applyText()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(text: String, fontSize: CGFloat, weight: PlatformFont.Weight) {
        guard text != self.text || fontSize != self.fontSize || weight != self.weight else { return }
        self.text = text
        self.fontSize = fontSize
        self.weight = weight
        applyText()
        relayout()
    }

    private var font: PlatformFont { .systemFont(ofSize: fontSize, weight: weight) }

    private var labelColor: CGColor {
        #if os(macOS)
        return NSColor.labelColor.cgColor
        #else
        return UIColor.label.cgColor
        #endif
    }

    static func textWidth(_ text: String, fontSize: CGFloat, weight: PlatformFont.Weight) -> CGFloat {
        let font = PlatformFont.systemFont(ofSize: fontSize, weight: weight)
        return (text as NSString).size(withAttributes: [.font: font]).width.rounded(.up)
    }

    private func applyText() {
        let font = self.font
        textWidth = Self.textWidth(text, fontSize: fontSize, weight: weight)
        for textLayer in [first, second] {
            textLayer.string = text
            textLayer.font = font
            textLayer.fontSize = fontSize
            textLayer.foregroundColor = labelColor
        }
    }

    #if os(macOS)
    override func layout() {
        super.layout()
        guard bounds.size != laidOutFor else { return }
        relayout()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        // A CGColor is a snapshot; unlike a dynamic NSColor it won't follow the
        // appearance on its own.
        first.foregroundColor = labelColor
        second.foregroundColor = labelColor
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let scale = window?.backingScaleFactor ?? 2
        first.contentsScale = scale
        second.contentsScale = scale
        relayout()
    }
    #else
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != laidOutFor else { return }
        relayout()
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        first.foregroundColor = labelColor
        second.foregroundColor = labelColor
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        let scale = window?.screen.scale ?? 2
        first.contentsScale = scale
        second.contentsScale = scale
        relayout()
    }
    #endif

    private func relayout() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        laidOutFor = bounds.size
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        let lineHeight = ceil(font.ascender - font.descender)
        let y = ((bounds.height - lineHeight) / 2).rounded()
        first.frame = CGRect(x: 0, y: y, width: textWidth, height: lineHeight)
        second.frame = CGRect(x: textWidth + Self.gap, y: y, width: textWidth, height: lineHeight)
        second.isHidden = !needsMarquee
        scroller.anchorPoint = .zero
        scroller.bounds = CGRect(x: 0, y: 0,
                                 width: textWidth * 2 + Self.gap, height: bounds.height)
        scroller.position = .zero
        fade.frame = bounds
        fade.colors = fadeColors()
        fade.locations = fadeLocations()

        CATransaction.commit()
        restartAnimation()
    }

    private func fadeColors() -> [CGColor] {
        let opaque = PlatformColor.black.cgColor
        let clear = PlatformColor.black.withAlphaComponent(0).cgColor
        guard needsMarquee else { return [opaque, opaque, opaque, opaque] }
        return [clear, opaque, opaque, clear]
    }

    private func fadeLocations() -> [NSNumber] {
        guard needsMarquee else { return [0, 0, 1, 1] }
        return [0, NSNumber(value: Self.fadeFraction),
                NSNumber(value: 1 - Self.fadeFraction), 1]
    }

    private func restartAnimation() {
        scroller.removeAnimation(forKey: "marquee")
        guard needsMarquee, !Platform.isReduceMotionEnabled else { return }

        let distance = textWidth + Self.gap
        let animation = CABasicAnimation(keyPath: "position.x")
        animation.byValue = -distance
        animation.duration = CFTimeInterval(distance / Self.speed)
        animation.repeatCount = .infinity
        animation.isRemovedOnCompletion = false
        animation.beginTime = CACurrentMediaTime() + Self.leadIn
        scroller.add(animation, forKey: "marquee")
    }

    // MARK: Bridge

    struct Representable: PlatformViewRepresentable {
        let text: String
        let fontSize: CGFloat
        let weight: PlatformFont.Weight
        let hugsText: Bool

        #if os(macOS)
        func sizeThatFits(_ proposal: ProposedViewSize, nsView: MarqueeTextView, context: Context) -> CGSize? {
            hugging(proposal)
        }
        #else
        func sizeThatFits(_ proposal: ProposedViewSize, uiView: MarqueeTextView, context: Context) -> CGSize? {
            hugging(proposal)
        }
        #endif

        private func hugging(_ proposal: ProposedViewSize) -> CGSize? {
            guard hugsText else { return nil }
            let needed = MarqueeTextView.textWidth(text, fontSize: fontSize, weight: weight)
            let width = proposal.width.map { min($0, needed) } ?? needed
            return CGSize(width: width, height: proposal.height ?? fontSize * 1.3)
        }

        #if os(macOS)
        func makeNSView(context: Context) -> MarqueeTextView {
            MarqueeTextView(text: text, fontSize: fontSize, weight: weight)
        }
        func updateNSView(_ view: MarqueeTextView, context: Context) {
            view.update(text: text, fontSize: fontSize, weight: weight)
        }
        #else
        func makeUIView(context: Context) -> MarqueeTextView {
            MarqueeTextView(text: text, fontSize: fontSize, weight: weight)
        }
        func updateUIView(_ view: MarqueeTextView, context: Context) {
            view.update(text: text, fontSize: fontSize, weight: weight)
        }
        #endif
    }
}

// MARK: - Shelf states

/// Inline load-failure row for a shelf section: quiet "加载失败" label +
/// the failure detail + a small bordered retry button.
///
/// The same shape the home slots used inline (HomeDiscoverySections,
/// QishuiHomeView, ExploreView): the label and the detail share
/// `Typography.secondary`, the button is `.bordered` + `.controlSize(.small)`
/// with a 44pt minimum hit area. Round 2 wraps the row in a quiet
/// wash pill inset to `Layout.contentInset`, so a failure reads as
/// a surface, not stray text. Callers do not add their own
/// horizontal padding.
struct ShelfErrorRow: View {
    let message: String
    /// Nil when the failure has no retry of its own (a partial
    /// platform failure footnoted under content that did load):
    /// the row then shows the message only, never a dead button.
    var retry: (() -> Void)? = nil
    /// The action's label — "重试" everywhere, except an expired login
    /// offers "重新登录" (a retry on a dead session would just fail again).
    var actionLabel: String = "重试"

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.tertiary)
            Text("加载失败")
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
            Text(message)
                .font(Theme.Typography.secondary)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer()
            if let retry {
                Button(actionLabel, action: retry)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .frame(minHeight: Theme.Layout.minTouchTarget)
            }
        }
        .padding(.horizontal, Theme.Spacing.component)
        .padding(.vertical, Theme.Spacing.tight)
        .background(Theme.Surface.wash,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5)
        )
        .padding(.horizontal, Theme.Layout.contentInset)
    }
}

/// Compact empty state for a shelf section: one centred secondary line.
/// Completes the loading / error / empty trio for cover shelves and song
/// columns (loading is SkeletonShelf / SongRowsSkeleton, error is
/// ShelfErrorRow). Playlist shelves that want the full centred state use
/// EmptyStateView instead.
struct ShelfEmptyRow: View {
    let title: LocalizedStringKey
    var icon: String = "music.note"

    var body: some View {
        VStack(spacing: Theme.Spacing.small) {
            Image(systemName: icon)
                .font(.system(size: 22, weight: .light))
                .foregroundStyle(.tertiary)
                .frame(width: 52, height: 52)
                .background(Theme.Surface.wash, in: Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.cover)
            Text(title)
                .font(Theme.Typography.secondary.weight(.medium))
                .tracking(-0.2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.Layout.contentInset)
        .padding(.vertical, Theme.Spacing.section)
    }
}

// MARK: - Page title block

/// The big page title with its accent bar underneath: title line,
/// 6pt gap, a 28x4 accent capsule. The block stands 51pt on iOS —
/// inside the 56pt avatar row — so pages with an avatar keep their
/// exact height and only the hierarchy sharpens. One block for the
/// greeting and every PageTitleHeader, so the two never drift.
struct PageTitleBlock: View {
    let title: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(Theme.Typography.pageTitle)
                .tracking(-0.8)
                .lineLimit(1)
            Capsule()
                .fill(Theme.accentGradient)
                .frame(width: 28, height: 4)
                .themeShadow(Theme.Shadow.accent)
        }
    }
}

// MARK: - Home greeting

/// Time-of-day greeting + profile entry for the home page header.
///
/// Left: the greeting in `Typography.pageTitle` (34pt bold on iOS,
/// already the Apple Music size — the font is not changed by the W1
/// visual leg) with the signed-in name / platform line under it in
/// `Typography.body`; signed out there is no second line and no login
/// slogan. Right: a 56pt circular avatar — the account photo when there
/// is a URL, otherwise the `person.crop.circle.fill` glyph in tertiary —
/// the whole circle is the tap target. Horizontal insets come from the
/// caller, like SectionHeader.
struct HomeGreetingHeader: View {
    let greeting: String
    let avatarURL: URL?
    let onPersonalTap: () -> Void

    var body: some View {
        // Top-aligned like PageTitleHeader: the greeting's top edge is
        // the row's top edge, so home sits at the same height as every
        // other page (chen 2026-12-01: the nickname under the greeting is
        // gone, and the title must line up with the other pages).
        HStack(alignment: .top, spacing: Theme.Spacing.component) {
            PageTitleBlock(title: greeting)
            Spacer()
            Button(action: onPersonalTap) {
                AccountAvatarImage(avatarURL: avatarURL)
            }
            .buttonStyle(.pressable)
            .frame(width: Theme.Layout.avatarSize, height: Theme.Layout.avatarSize)
            .contentShape(Circle())
            .accessibilityLabel("个人")
            .contextMenu { AvatarPlatformMenu() }
        }
    }
}

/// The 56pt circular account avatar the home greeting and every page
/// title use: the account photo when there is a URL, otherwise the
/// `person.crop.circle.fill` glyph in tertiary. One shared view so the
/// two never drift apart (same size, same fallback, same ring).
struct AccountAvatarImage: View {
    let avatarURL: URL?

    var body: some View {
        if let avatarURL {
            CachedAsyncImage(url: avatarURL) {
                fallbackAvatar
            }
            .frame(width: Theme.Layout.avatarSize, height: Theme.Layout.avatarSize)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .themeShadow(Theme.Shadow.cover)
        } else {
            fallbackAvatar
        }
    }

    private var fallbackAvatar: some View {
        Image(systemName: "person.crop.circle.fill")
            .font(.system(size: Theme.Layout.avatarSize))
            .foregroundStyle(.tertiary)
            .frame(width: Theme.Layout.avatarSize, height: Theme.Layout.avatarSize)
            .clipShape(Circle())
    }
}

/// Long-press menu on the account avatar: switch platform (chen 2026-12-01).
/// The avatar sits on every page, so it is the fastest way to switch — no
/// trip into Settings. `selectProvider` restores the platform's saved
/// account when there is one, otherwise the platform opens as guest; the
/// current platform carries the checkmark and tapping it is a no-op.
/// A failed switch (e.g. a saved session that no longer restores) shows
/// the error as a toast, the same way the manager reports a double-switch.
private struct AvatarPlatformMenu: View {
    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var manager = MusicAccountManager.shared

    var body: some View {
        ForEach(MusicProvider.allCases) { provider in
            Button {
                Task {
                    do { try await manager.selectProvider(provider) }
                    catch { ToastCenter.shared.show(error.localizedDescription) }
                }
            } label: {
                Label {
                    Text(provider.name)
                } icon: {
                    if provider == account.provider {
                        Image(systemName: "checkmark")
                    }
                }
            }
        }
    }
}

/// Big in-content page title + account avatar — the uniform title row
/// for every browsing page (the home greeting variant is
/// HomeGreetingHeader). The title sits on the content's leading edge
/// (`Theme.Layout.contentInset`, 24pt) because it lives inside the scroll
/// content: the system large title's frame starts at the navigation bar's
/// 16pt layout margin, which put its ink ~4pt left of the content
/// (measured 21.3pt vs 24pt, 2026-12-01), and no supported API moves that
/// frame — so the big title is this row, not the system one. The page
/// keeps no `.navigationTitle` on iOS (chen 2026-12-02: the small title
/// next to the big one reads the name twice at rest); macOS still reads
/// the band title from it. The avatar is the same 56pt account avatar as home, and taps to
/// the same place: the Settings sheet when signed in, the login sheet
/// when signed out. The row is top-aligned: the title's top edge sits on
/// the row's top edge, exactly where home's greeting starts — a centred
/// row put the single-line title ~9pt below the greeting (measured on
/// chen's phone, 2026-12-01: 我的 top 413px vs 下午好 top 386px). Set
/// `showAvatar` false on 我的: its profile card below already carries
/// the 72pt avatar, and the title keeps its height either way — the
/// row top is the title top, avatar or not.
struct PageTitleHeader: View {
    let title: String
    var showAvatar: Bool = true

    @EnvironmentObject private var account: AccountStore
    @Environment(\.presentSettingsSheet) private var presentSettingsSheet
    @Environment(\.openLogin) private var openLogin

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.component) {
            PageTitleBlock(title: title)
            Spacer()
            if showAvatar {
                Button(action: onPersonalTap) {
                    AccountAvatarImage(avatarURL: account.profile?.avatarUrl.flatMap { URL(string: $0) })
                }
                .buttonStyle(.pressable)
                .frame(width: Theme.Layout.avatarSize, height: Theme.Layout.avatarSize)
                .contentShape(Circle())
                .accessibilityLabel("个人")
                .contextMenu { AvatarPlatformMenu() }
            }
        }
    }

    private func onPersonalTap() {
        if account.isLoggedIn {
            presentSettingsSheet()
        } else {
            openLogin()
        }
    }
}

/// Time-of-day greeting text only — never carries a name.
enum HomeGreeting {
    static func text(for date: Date = Date()) -> String {
        switch Calendar.current.component(.hour, from: date) {
        case 5..<12:
            return "早上好"
        case 12..<18:
            return "下午好"
        default:
            return "晚上好"
        }
    }
}

// MARK: - Player round button

/// The one filled round button on a dark (artwork) surface:
/// `Layout.Player.roundButtonSize` disc in the resting selection
/// fill, hairline stroke, glyph at `roundGlyphSize`. Favourite,
/// more, collapse, expand and the page selector all draw through
/// this label so their discs and glyphs cannot drift apart again
/// (they used to be 36/38/40/42pt discs with 14-18pt glyphs).
/// Callers own the Button/Menu and its action; this is the label.
/// `isSelected` swaps in the white selected capsule tokens.
struct PlayerRoundButtonLabel: View {
    let systemImage: String
    var isSelected = false
    var foreground: Color? = nil

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: Theme.Layout.Player.roundGlyphSize, weight: .semibold))
            .foregroundStyle(foreground ?? (isSelected
                ? Theme.OnDarkSelection.foreground
                : Theme.OnDark.primary))
            .frame(width: Theme.Layout.Player.roundButtonSize,
                   height: Theme.Layout.Player.roundButtonSize)
            // Round 2 leg 4: the resting disc is glass — top-light
            // gradient fill, rim stroke, cover shadow — so the
            // favourite / more / collapse discs lift off the
            // artwork instead of reading as flat white-alpha.
            .background {
                if isSelected {
                    Circle().fill(Theme.OnDarkSelection.fill)
                } else {
                    Circle().fill(Theme.Surface.onDarkGlassFill)
                }
            }
            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .themeShadow(Theme.Shadow.cover)
            .contentShape(Circle())
    }
}

/// A plain player action label (no disc): the apple / minimal
/// modes' favourite, more and add buttons, in the shared
/// `Layout.Player.actionSize` slot at `actionGlyphSize`.
struct PlayerPlainActionLabel: View {
    let systemImage: String
    var isSelected = false
    var foreground: Color? = nil

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: Theme.Layout.Player.actionGlyphSize, weight: .medium))
            .foregroundStyle(foreground ?? (isSelected ? .white : Theme.OnDark.primary))
            .frame(width: Theme.Layout.Player.actionSize,
                   height: Theme.Layout.Player.actionSize)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                        .fill(Theme.Surface.onDarkGlassFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                        )
                        .padding(Theme.Spacing.tight)
                }
            }
            .contentShape(Rectangle())
    }
}

// MARK: - Sheet chrome

/// The sheet close button: a quiet disc with an xmark, 44pt hit
/// area. Sheets with a custom header (comments, add-to-playlist,
/// recognition) use this instead of spelling their own disc;
/// NavigationStack sheets keep their toolbar 完成/取消.
struct SheetCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(Theme.Surface.controlFill, in: Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .minTouchTarget()
        }
        .buttonStyle(.pressable)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("关闭")
    }
}

extension View {
    /// The sheet standard's presentation half: stated detents, a
    /// visible grabber, and — round 2 leg 4 — one glass spec for
    /// every sheet: `Radius.sheet` corners over an ultra-thin
    /// material (the other half is a title and a close button in
    /// the sheet itself). Sheets that paint their own background
    /// (wallpaper, artwork tint) simply cover the material; the
    /// corner and grabber still match. Corner radius and
    /// presentation background need iOS 16.4; older systems keep
    /// detents + grabber. No-op on macOS, where sheets are
    /// windows. Apply on the sheet's root view.
    @ViewBuilder
    func sheetChrome(detents: Set<PresentationDetent> = [.medium, .large]) -> some View {
        #if os(iOS)
        if #available(iOS 16.4, *) {
            self
                .presentationDetents(detents)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(.ultraThinMaterial)
        } else {
            self
                .presentationDetents(detents)
                .presentationDragIndicator(.visible)
        }
        #else
        self
        #endif
    }
}
