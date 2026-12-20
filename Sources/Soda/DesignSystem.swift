import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


let sodaColor = Color(red: 0.851, green: 0.294, blue: 0.263) // UI 2.0 accent #D94B43
let sodaDeep = Color(red: 0.761, green: 0.180, blue: 0.220) // #C22E38
let sodaLight = Color(red: 0.937, green: 0.388, blue: 0.408) // #EF6368
// Settings controls use a muted version of the accent: the full
// saturated red on every switch and picker value shouted against
// the pale ambient wash.
let sodaMuted = Color(red: 0.84, green: 0.45, blue: 0.47)
var sodaGradient: LinearGradient {
    LinearGradient(colors: [sodaLight, sodaColor, sodaDeep],
                   startPoint: .topLeading, endPoint: .bottomTrailing)
}

// Ambient theme: every page background takes a pale wash from the
// playing song's cover. The cover is averaged in two halves (top
// and bottom) and softened (desaturated) so the whole page is one
// light gradient with no colour blocks; list rows are clear so
// they blend into it. Intensity is user-adjustable, 0 turns it off.
@MainActor
final class AmbientTheme: ObservableObject {
    static let shared = AmbientTheme()
    @Published private(set) var primary: Color = sodaColor
    @Published private(set) var secondary: Color = sodaDeep
    @Published private(set) var revision = 0
    // Intensity lives on the theme itself, not in per-view
    // AppStorage: the settings slider and every page background
    // observe the same published value, so dragging the slider
    // recolours the main interface in the same frame.
    @Published var intensity: Double {
        didSet { UserDefaults.standard.set(intensity, forKey: "soda.ambientIntensity") }
    }
    private var cache: [String: (Color, Color)] = [:]
    private var currentKey: String?
    private var generation = 0

    init() {
        let defaults = UserDefaults.standard
        intensity = defaults.object(forKey: "soda.ambientIntensity") == nil
            ? 0.35 : defaults.double(forKey: "soda.ambientIntensity")
    }

    func update(song: Song?) async {
        generation += 1
        let ticket = generation
        guard let song, let cover = song.cover, !cover.isEmpty else {
            currentKey = nil
            apply(sodaColor, sodaDeep)
            return
        }
        if cover == currentKey, cache[cover] != nil { return }
        if let hit = cache[cover] {
            currentKey = cover
            apply(hit.0, hit.1)
            return
        }
        // A cover already on screen (mini player / rows) recolours
        // instantly from memory; only a cold cover waits on fetch.
        // The key is claimed only after colours land, so a failed
        // or slow fetch never locks the theme on the old song.
        let image: UIImage?
        if let warm = CoverCache.shared.peek(cover) {
            image = warm
        } else {
            image = await CoverCache.shared.image(for: cover)
        }
        guard ticket == generation else { return }
        guard let image, let cg = image.cgImage else {
            if currentKey == cover { currentKey = nil }
            return
        }
        let colors = await Task.detached(priority: .userInitiated) {
            AmbientTheme.averageColors(cg)
        }.value
        guard ticket == generation, let colors else { return }
        let boosted = (Self.soften(colors.0), Self.soften(colors.1))
        if cache.count >= 60 { cache.removeAll() }
        cache[cover] = boosted
        currentKey = cover
        apply(boosted.0, boosted.1)
    }

    private func apply(_ first: Color, _ second: Color) {
        primary = first
        secondary = second
        revision += 1
    }

    // Cover averages can be muddy brown-grey; pull saturation well
    // down and keep brightness in a light band so the wash stays
    // pale and text contrast holds on every page.
    private nonisolated static func soften(_ color: Color) -> Color {
        var hue: CGFloat = 0, saturation: CGFloat = 0
        var brightness: CGFloat = 0, alpha: CGFloat = 0
        guard UIColor(color).getHue(&hue, saturation: &saturation,
                                    brightness: &brightness, alpha: &alpha)
        else { return color }
        return Color(hue: Double(hue),
                     saturation: Double(min(0.42, saturation * 0.7)),
                     brightness: Double(min(0.95, max(0.55, brightness))))
    }

    nonisolated static func averageColors(_ cg: CGImage) -> (Color, Color)? {
        let context = CIContext(options: nil)
        let input = CIImage(cgImage: cg)
        func average(_ rect: CGRect) -> Color? {
            guard let filter = CIFilter(name: "CIAreaAverage") else { return nil }
            filter.setValue(input.cropped(to: rect), forKey: kCIInputImageKey)
            filter.setValue(CIVector(cgRect: rect), forKey: kCIInputExtentKey)
            guard let output = filter.outputImage else { return nil }
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(output, toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
            return Color(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255,
                         blue: Double(pixel[2]) / 255)
        }
        let extent = input.extent
        let top = CGRect(x: extent.minX, y: extent.midY,
                         width: extent.width, height: extent.height / 2)
        let bottom = CGRect(x: extent.minX, y: extent.minY,
                            width: extent.width, height: extent.height / 2)
        guard let primary = average(top), let secondary = average(bottom) else { return nil }
        return (primary, secondary)
    }
}

struct AmbientBackground: View {
    @ObservedObject private var theme = AmbientTheme.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var intensity: Double { theme.intensity }
    var body: some View {
        ZStack {
            SodaTheme.page(scheme)
            if intensity > 0.01 {
                // One smooth pale gradient over the whole page, no
                // blobs and no hard edge. Even at 100% the wash
                // stays light enough for primary/secondary text.
                let strength = min(max(intensity, 0), 1)
                LinearGradient(
                    stops: [
                        .init(color: theme.primary.opacity(
                            (scheme == .dark ? 0.26 : 0.18) * strength), location: 0),
                        .init(color: theme.secondary.opacity(
                            (scheme == .dark ? 0.18 : 0.12) * strength), location: 0.55),
                        .init(color: theme.secondary.opacity(
                            (scheme == .dark ? 0.10 : 0.06) * strength), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea()
        .animation(SodaMotion.animation(reduceMotion: reduceMotion, kind: .ambient), value: theme.revision)
        .accessibilityHidden(true)
    }
}

private struct AmbientBackgroundModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background { AmbientBackground() }
            .scrollContentBackground(.hidden)
    }
}

extension View {
    func ambientBackground() -> some View {
        modifier(AmbientBackgroundModifier())
    }
}

// Form rows default to opaque white, which sat as hard blocks on
// the pale ambient gradient. Settings and storage cards use a
// translucent wash of the same ambient colour instead, so the
// card edge melts into the page and follows the playing cover.
struct AmbientCardBackground: View {
    @ObservedObject private var theme = AmbientTheme.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            scheme == .dark ? Color.white.opacity(0.07)
                            : Color.white.opacity(0.5)
            theme.primary.opacity(
                (scheme == .dark ? 0.12 : 0.08) * min(max(theme.intensity, 0), 1))
        }
        .animation(SodaMotion.animation(reduceMotion: reduceMotion, kind: .ambient), value: theme.revision)
        .accessibilityHidden(true)
    }
}

extension View {
    func ambientCardRow() -> some View {
        listRowBackground(AmbientCardBackground())
            .listRowSeparatorTint(Color.primary.opacity(0.08))
    }
}

// layout values: content inset 24, track artwork 52, row 68,
// hero cover min(width*0.72, 340) radius 18, section title 22 bold.
enum SodaLayout {
    // Every page scales with the screen: insets and artwork grow
    // on wide screens and shrink on narrow ones, content stops
    // stretching past a readable column on large screens.
    // Fixed tokens, not screen-derived: split view and Stage
    // Manager windows are narrower than the screen, so anything
    // width-dependent takes the actual container width instead.
    static let inset: CGFloat = 20
    static let trackArtwork: CGFloat = 52
    static func inset(forContainerWidth width: CGFloat) -> CGFloat {
        min(28, max(16, width * 0.06))
    }
    static func heroSide(forContainerWidth width: CGFloat) -> CGFloat {
        max(120, min(width * 0.78, width - inset(forContainerWidth: width) * 2, 340))
    }
    static func posterWidth(forContainerWidth width: CGFloat) -> CGFloat {
        max(160, min(300, width - 48))
    }
    static var rowHeight: CGFloat { trackArtwork + 16 }
    static let contentMaxWidth: CGFloat = 680
    // Shared shape and touch tokens: cards, covers and rows
    // round the same way on every page, and tappable rows
    // never shrink below the system touch target.
    static let cardRadius: CGFloat = 18
    static let coverRadius: CGFloat = 12
    static let touchTarget: CGFloat = 44
    static let sectionSpacing: CGFloat = 24
}

private struct AdaptiveContentModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: SodaLayout.contentMaxWidth(
                isRegularWidth: sizeClass == .regular))
            .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Centre the page in a column that fits the screen: full
    /// width on phones, capped and centred on large screens so
    /// rows and forms never stretch or overflow.
    func adaptiveContent() -> some View {
        modifier(AdaptiveContentModifier())
    }
}

struct PageTitleHeader: View {
    let title: String
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).font(.largeTitle.bold()).tracking(-0.5).lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
        }
    }
}

struct SodaSectionHeader: View {
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title).font(.title2.bold()).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: SodaLayout.touchTarget)
                }
            }
            if let subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// detail hero: big centred artwork, title2 bold title,
// secondary subtitle, metadata capsule, 60pt play/shuffle capsules.
struct DetailHero<Actions: View>: View {
    let cover: String?
    let title: String
    var subtitle: String? = nil
    var metadata: String? = nil
    var circular = false
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        VStack(spacing: 0) {
                // Container-driven: fills the available column up
                // to 340pt, shrinks in split view, never the screen.
                CoverImage(cover: cover, large: true)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 340)
                    .padding(.horizontal, SodaLayout.inset)
                    .clipped()
                    .clipShape(circular ? SodaAnyShape(Circle())
                               : SodaAnyShape(RoundedRectangle(cornerRadius: SodaRadius.cover, style: .continuous)))
                    .overlay {
                        if circular {
                            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        } else {
                            RoundedRectangle(cornerRadius: SodaRadius.cover, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                    }
                    .shadow(color: .black.opacity(0.20), radius: 20, y: 12)
                Text(title).font(.title2.bold()).tracking(-0.5)
                    .multilineTextAlignment(.center).lineLimit(2)
                    .padding(.top, 24).padding(.horizontal, SodaLayout.inset)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                        .lineLimit(1).padding(.top, 8)
                        .padding(.horizontal, SodaLayout.inset)
                }
                if let metadata, !metadata.isEmpty {
                    Text(metadata).font(.footnote.weight(.semibold)).tracking(0.2)
                        .foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                        .padding(.top, 12)
                }
                actions().padding(.top, 16)
                    .padding(.horizontal, SodaLayout.inset)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20).padding(.bottom, 20)
    }
}

struct SodaAnyShape: Shape {
    private let pathFn: (CGRect) -> Path
    init<S: Shape>(_ shape: S) { pathFn = { shape.path(in: $0) } }
    func path(in rect: CGRect) -> Path { pathFn(rect) }
}

// primary actions: 60pt capsules, accent gradient play,
// glass shuffle, spacing 12.
struct PlayShuffleActions: View {
    @EnvironmentObject var player: Player
    let songs: [Song]
    var body: some View {
        HStack(spacing: SodaSpacing.md) {
            SodaButton(title: "播放", icon: "play.fill", style: .primary) {
                player.shuffle = false
                if let first = songs.first { player.play(first, in: songs) }
            }
            .disabled(songs.isEmpty)
            SodaButton(title: "随机播放", icon: "shuffle", style: .secondary) {
                player.shuffle = true
                if let song = songs.randomElement() { player.play(song, in: songs) }
            }
            .disabled(songs.isEmpty)
        }
    }
}


// MARK: - Soda UI 2.0 tokens (Modern Hi-Fi Editorial)
enum SodaTheme {
    static let pageLight = Color(red: 0.965, green: 0.961, blue: 0.949) // #F6F5F2
    static let pageDark = Color(red: 0.063, green: 0.067, blue: 0.071) // #101112
    static let cardLight = Color.white
    static let cardDark = Color(red: 0.102, green: 0.110, blue: 0.122) // #1A1C1F
    static let inkLight = Color(red: 0.098, green: 0.102, blue: 0.110)
    static let inkDark = Color(red: 0.961, green: 0.961, blue: 0.949)
    static let secondaryLight = Color(red: 0.467, green: 0.478, blue: 0.502)
    static let secondaryDark = Color(red: 0.647, green: 0.659, blue: 0.682)
    static let separatorLight = Color(red: 0.902, green: 0.894, blue: 0.875)
    static let separatorDark = Color(red: 0.188, green: 0.200, blue: 0.216)
    static let accentDark = Color(red: 0.941, green: 0.416, blue: 0.376) // #F06A60
    static let accentSoft = Color(red: 0.976, green: 0.898, blue: 0.886) // #F9E5E2
    static func page(_ scheme: ColorScheme) -> Color { scheme == .dark ? pageDark : pageLight }
    static func card(_ scheme: ColorScheme) -> Color { scheme == .dark ? cardDark : cardLight }
    static func ink(_ scheme: ColorScheme) -> Color { scheme == .dark ? inkDark : inkLight }
    static func secondary(_ scheme: ColorScheme) -> Color { scheme == .dark ? secondaryDark : secondaryLight }
    static func separator(_ scheme: ColorScheme) -> Color { scheme == .dark ? separatorDark : separatorLight }
    static func accent(_ scheme: ColorScheme) -> Color { scheme == .dark ? accentDark : sodaColor }
}
enum SodaSpacing { static let xs: CGFloat = 4, sm: CGFloat = 8, md: CGFloat = 12, lg: CGFloat = 16, xl: CGFloat = 20, xxl: CGFloat = 24, xxxl: CGFloat = 32 }
enum SodaRadius { static let control: CGFloat = 10, card: CGFloat = 18, cover: CGFloat = 24, sheet: CGFloat = 22 }
enum SodaTypography {
    static let pageTitle = Font.system(.largeTitle, design: .default, weight: .bold)
    static let sectionTitle = Font.system(.title2, design: .default, weight: .bold)
    static let songTitle = Font.system(.headline, design: .default, weight: .semibold)
    static let body = Font.system(.body)
    static let caption = Font.system(.caption)
}
struct SodaCard<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: () -> Content
    var body: some View { content().background(SodaTheme.card(scheme), in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)).overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous).strokeBorder(SodaTheme.separator(scheme), lineWidth: SodaElevation.hairline)).shadow(color: .black.opacity(SodaElevation.cardShadowOpacity), radius: SodaElevation.cardShadowRadius, y: SodaElevation.cardShadowY) }
}
struct SodaEmptyState: View {
    let title: String; let icon: String; var message: String? = nil
    var body: some View { VStack(spacing: SodaSpacing.md) { Image(systemName: icon).font(.title2).foregroundStyle(sodaColor); Text(title).font(.headline); if let message { Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) } }.padding(SodaSpacing.xxl).frame(maxWidth: .infinity) }
}
struct SodaLoadingState: View { var text = "正在加载"; var body: some View { VStack(spacing: SodaSpacing.md) { ProgressView(); Text(text).font(.subheadline).foregroundStyle(.secondary) }.frame(maxWidth: .infinity).padding(SodaSpacing.xxl) } }
struct SodaErrorState: View {
    let message: String; var retry: (() -> Void)? = nil
    var body: some View { VStack(spacing: SodaSpacing.md) { Image(systemName: "exclamationmark.triangle").foregroundStyle(sodaColor); Text(message).font(.subheadline).multilineTextAlignment(.center); if let retry { SodaButton(title: "重试", icon: "arrow.clockwise", kind: .secondary, expands: false, action: retry) } }.padding(SodaSpacing.xxl).frame(maxWidth: .infinity) }
}

// MARK: - UI 2.0 page components
struct SodaPageHeader: View {
    let eyebrow: String
    let title: String
    var subtitle: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.xs) {
            Text(eyebrow).font(.caption.weight(.bold)).tracking(1.6)
                .foregroundStyle(sodaColor).textCase(.uppercase)
            Text(title).font(SodaTypography.pageTitle).tracking(-0.8)
                .lineLimit(1).minimumScaleFactor(0.72)
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct SodaQuickAction: View {
    let title: String
    let detail: String
    let icon: String
    var count: Int? = nil
    var emphasized = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            HStack {
                Image(systemName: icon).font(.headline.weight(.semibold))
                    .foregroundStyle(emphasized ? .white : sodaColor)
                    .frame(width: 38, height: 38)
                    .background(emphasized ? AnyShapeStyle(sodaGradient) : AnyShapeStyle(SodaTheme.accentSoft.opacity(scheme == .dark ? 0.22 : 0.75)),
                                in: RoundedRectangle(cornerRadius: SodaRadius.control, style: .continuous))
                Spacer()
                if let count {
                    Text("\(count)").font(.caption.weight(.bold)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.primary).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(SodaSpacing.lg)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .background(SodaTheme.card(scheme).opacity(0.88),
                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)
            .strokeBorder(SodaTheme.separator(scheme), lineWidth: 0.5))
        .contentShape(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
    }
}

struct SodaChip: View {
    let title: String
    var icon: String? = nil
    var selected = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.caption.weight(.semibold)) }
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(selected ? .white : .primary)
        .padding(.horizontal, 14).frame(minHeight: SodaLayout.touchTarget)
        .background(selected ? AnyShapeStyle(sodaGradient) : AnyShapeStyle(SodaTheme.card(scheme).opacity(0.9)), in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? Color.clear : SodaTheme.separator(scheme), lineWidth: 0.5))
    }
}

struct SodaResultCard: View {
    let title: String
    let subtitle: String
    let cover: String?
    var circular = false
    var badge: String? = nil
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: SodaSpacing.md) {
            SodaArtwork(cover: cover, size: 58, circular: circular)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let badge {
                SodaBadge(title: badge)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(SodaSpacing.md)
        .background(SodaTheme.card(scheme).opacity(0.88),
                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)
            .strokeBorder(SodaTheme.separator(scheme), lineWidth: 0.5))
        .contentShape(Rectangle())
    }
}

// MARK: - Soda UI 3.0 tokens and components
//
// UI 3.0 keeps the UI 2.1 identity (warm paper, one red accent,
// ambient cover wash) and deepens it: layered surfaces with a
// hairline edge and soft elevation, one motion language that
// honours Reduce Motion everywhere, and shared controls so every
// page presses, loads and progresses the same way. Nothing here
// touches playback, persistence or line configuration.

enum SodaMotion {
    enum Kind {
        case ambient, standard, emphasis, press
        var duration: Double {
            switch self {
            case .ambient: return 0.35
            case .standard: return 0.24
            case .emphasis: return 0.38
            case .press: return 0.16
            }
        }
    }
    /// The single gate every UI 3.0 animation passes through:
    /// Reduce Motion always wins and yields no animation at all.
    static func animation(reduceMotion: Bool, kind: Kind) -> Animation? {
        guard !reduceMotion else { return nil }
        switch kind {
        case .ambient, .standard:
            return .easeInOut(duration: kind.duration)
        case .emphasis:
            return .spring(response: kind.duration, dampingFraction: 0.86)
        case .press:
            return .easeOut(duration: kind.duration)
        }
    }
    static func pressedScale(reduceMotion: Bool, isPressed: Bool) -> CGFloat {
        isPressed && !reduceMotion ? 0.97 : 1
    }
}

extension SodaLayout {
    /// Regular width (iPad, wide split view) reads in a wider
    /// column; compact keeps the UI 2.1 column exactly.
    static func contentMaxWidth(isRegularWidth: Bool) -> CGFloat {
        isRegularWidth ? 920 : contentMaxWidth
    }
    static func isWide(containerWidth: CGFloat) -> Bool {
        containerWidth >= 700
    }
    /// Card grids: two across on phones, more as the container
    /// widens, never so many that a card turns into a sliver.
    static func gridColumnCount(containerWidth: CGFloat,
                                minimumCardWidth: CGFloat = 160) -> Int {
        guard containerWidth > 0, minimumCardWidth > 0 else { return 2 }
        let fitted = Int((containerWidth + SodaSpacing.md)
                         / (minimumCardWidth + SodaSpacing.md))
        return min(6, max(2, fitted))
    }
    static func artworkRadius(forSize size: CGFloat) -> CGFloat {
        if size > 160 { return SodaRadius.cover }
        if size > 60 { return 18 }
        return 10
    }
    static let sheetDetentHeights: [CGFloat] = [320, 520]
}

enum SodaElevation {
    static let cardShadowOpacity: Double = 0.08
    static let cardShadowRadius: CGFloat = 14
    static let cardShadowY: CGFloat = 6
    static let floatingShadowOpacity: Double = 0.16
    static let floatingShadowRadius: CGFloat = 20
    static let floatingShadowY: CGFloat = 10
    static let hairline: CGFloat = 0.5
}

/// One pressed feel for every tappable surface: a small settle
/// and dim, both removed under Reduce Motion.
struct SodaPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(SodaMotion.pressedScale(
                reduceMotion: reduceMotion,
                isPressed: configuration.isPressed))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(SodaMotion.animation(reduceMotion: reduceMotion,
                                            kind: .press),
                       value: configuration.isPressed)
    }
}

enum SodaButtonKind {
    case primary, secondary, ghost, destructive
    var isFilled: Bool { self == .primary || self == .destructive }
}

struct SodaButton: View {
    let title: String
    var icon: String? = nil
    var kind: SodaButtonKind = .primary
    var isLoading = false
    var expands = true
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    init(title: String, icon: String? = nil, kind: SodaButtonKind = .primary,
         isLoading: Bool = false, expands: Bool = true,
         action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.kind = kind
        self.isLoading = isLoading
        self.expands = expands
        self.action = action
    }
    // Call sites read better with the visual name spelled out.
    init(title: String, icon: String? = nil, style: SodaButtonKind,
         isLoading: Bool = false, expands: Bool = true,
         action: @escaping () -> Void) {
        self.init(title: title, icon: icon, kind: style,
                  isLoading: isLoading, expands: expands, action: action)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: SodaSpacing.sm) {
                if isLoading {
                    ProgressView().controlSize(.small)
                        .tint(kind.isFilled ? .white : sodaColor)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                }
                Text(title).font(.body.weight(.semibold)).tracking(-0.2)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, SodaSpacing.xl)
            .frame(maxWidth: expands ? .infinity : nil)
            .frame(minHeight: 52)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(border,
                                            lineWidth: SodaElevation.hairline))
            .shadow(color: kind == .primary && isEnabled
                        ? sodaColor.opacity(0.22) : .clear,
                    radius: 10, y: 4)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
        }
        .buttonStyle(SodaPressButtonStyle())
        .disabled(isLoading)
        .accessibilityLabel(title)
        .accessibilityValue(isLoading ? "处理中" : "")
    }
    private var foreground: Color {
        switch kind {
        case .primary, .destructive: return .white
        case .secondary: return sodaColor
        case .ghost: return .primary
        }
    }
    private var background: AnyShapeStyle {
        switch kind {
        case .primary: return AnyShapeStyle(sodaGradient)
        case .destructive: return AnyShapeStyle(Color.red.opacity(0.88))
        case .secondary:
            return AnyShapeStyle(SodaTheme.card(scheme).opacity(0.92))
        case .ghost: return AnyShapeStyle(Color.primary.opacity(0.05))
        }
    }
    private var border: Color {
        switch kind {
        case .primary, .destructive: return .white.opacity(0.28)
        case .secondary, .ghost: return SodaTheme.separator(scheme)
        }
    }
}

struct SodaIconButton: View {
    let icon: String
    let label: String
    var isActive = false
    var filled = false
    var diameter: CGFloat = SodaLayout.touchTarget
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(isActive ? sodaColor
                                 : filled ? .white : .secondary)
                .frame(width: diameter, height: diameter)
                .background {
                    if filled {
                        Circle().fill(sodaGradient)
                            .shadow(color: sodaColor.opacity(0.26),
                                    radius: 10, y: 4)
                    } else if isActive {
                        Circle().fill(SodaTheme.accentSoft
                            .opacity(scheme == .dark ? 0.28 : 0.85))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(SodaPressButtonStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}

/// The one artwork treatment: continuous corners scaled to the
/// size, a hairline edge, elevation only once the art is large
/// enough to carry it, and a playing mark when asked.
struct SodaArtwork: View {
    let cover: String?
    var size: CGFloat = SodaLayout.trackArtwork
    var circular = false
    var large = false
    var isPlaying = false
    var body: some View {
        CoverImage(cover: cover, large: large)
            .frame(width: size, height: size)
            .clipped()
            .clipShape(circular
                ? SodaAnyShape(Circle())
                : SodaAnyShape(RoundedRectangle(
                    cornerRadius: SodaLayout.artworkRadius(forSize: size),
                    style: .continuous)))
            .overlay {
                if circular {
                    Circle().strokeBorder(Color.primary.opacity(0.08),
                                          lineWidth: SodaElevation.hairline)
                } else {
                    RoundedRectangle(
                        cornerRadius: SodaLayout.artworkRadius(forSize: size),
                        style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08),
                                      lineWidth: SodaElevation.hairline)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isPlaying {
                    Image(systemName: "waveform")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(sodaColor, in: Circle())
                        .overlay(Circle().strokeBorder(
                            .white.opacity(0.35),
                            lineWidth: SodaElevation.hairline))
                        .padding(4)
                        .accessibilityHidden(true)
                }
            }
            .shadow(color: .black.opacity(size > 60 ? 0.16 : 0.08),
                    radius: size > 60 ? 14 : 5,
                    y: size > 60 ? 8 : 2)
            .accessibilityHidden(true)
    }
}

struct SodaBadge: View {
    let title: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(title)
            .font(.caption2.weight(.bold)).tracking(0.2).lineLimit(1)
            .foregroundStyle(sodaColor)
            .padding(.horizontal, SodaSpacing.sm)
            .padding(.vertical, SodaSpacing.xs)
            .background(SodaTheme.accentSoft
                            .opacity(scheme == .dark ? 0.28 : 0.85),
                        in: Capsule())
            .accessibilityHidden(true)
    }
}

/// Determinate progress in the app accent. The fraction is
/// clamped here once so no call site can draw past the track.
struct SodaProgressBar: View {
    var fraction: Double
    var height: CGFloat = 4
    var tint: Color = sodaColor
    var trackOpacity: Double = 0.14
    static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
    var body: some View {
        GeometryReader { geo in
            let value = Self.clamped(fraction)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(trackOpacity))
                Capsule().fill(tint)
                    .frame(width: max(geo.size.width * value,
                                      value > 0 ? height : 0))
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityValue("\(Int(Self.clamped(fraction) * 100))%")
    }
}

/// In-page search field: magnifier, clear button, cancel while
/// editing, and the query capped before it ever reaches search.
struct SodaSearchField: View {
    @Binding var text: String
    var prompt = "搜索歌曲、歌手、专辑、歌单"
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let maxQueryLength = 100
    static func capped(_ value: String) -> String {
        String(value.prefix(maxQueryLength))
    }
    static func isSearchable(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(spacing: SodaSpacing.sm) {
            HStack(spacing: SodaSpacing.sm) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(focused ? sodaColor : .secondary)
                TextField(prompt, text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .submitLabel(.search)
                    .focused($focused)
                    .onSubmit {
                        focused = false
                        onSubmit()
                    }
                    .accessibilityLabel("搜索")
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                            .frame(width: 32, height: SodaLayout.touchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索文字")
                }
            }
            .padding(.leading, SodaSpacing.lg)
            .frame(minHeight: 48)
            .background(SodaTheme.card(scheme).opacity(0.92),
                        in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                             style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: SodaRadius.card,
                                      style: .continuous)
                .strokeBorder(focused ? sodaColor.opacity(0.45)
                              : SodaTheme.separator(scheme),
                              lineWidth: focused ? 1 : SodaElevation.hairline))
            .shadow(color: .black.opacity(SodaElevation.cardShadowOpacity),
                    radius: SodaElevation.cardShadowRadius,
                    y: SodaElevation.cardShadowY)
            if focused {
                Button("取消") {
                    text = ""
                    focused = false
                }
                .font(.body.weight(.medium))
                .frame(minHeight: SodaLayout.touchTarget)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(SodaMotion.animation(reduceMotion: reduceMotion,
                                        kind: .standard),
                   value: focused)
        .onChange(of: text) { value in
            let capped = Self.capped(value)
            if capped != value { text = capped }
        }
    }
}

/// Sliding segmented control for the search categories. The
/// indicator travels with matched geometry and stands still
/// under Reduce Motion.
struct SodaSegmentedControl: View {
    let titles: [String]
    @Binding var selection: Int
    @Namespace private var indicator
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func clampedSelection(_ value: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(value, 0), count - 1)
    }

    var body: some View {
        HStack(spacing: SodaSpacing.xs) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                let selected = Self.clampedSelection(selection,
                                                     count: titles.count) == index
                Button {
                    withAnimation(SodaMotion.animation(
                        reduceMotion: reduceMotion, kind: .standard)) {
                        selection = index
                    }
                } label: {
                    Text(title)
                        .font(.subheadline.weight(selected ? .bold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(selected ? .white : .primary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: SodaLayout.touchTarget)
                        .background {
                            if selected {
                                Capsule().fill(sodaGradient)
                                    .matchedGeometryEffect(id: "segment",
                                                           in: indicator)
                                    .shadow(color: sodaColor.opacity(0.22),
                                            radius: 8, y: 3)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(SodaSpacing.xs)
        .background(SodaTheme.card(scheme).opacity(0.85), in: Capsule())
        .overlay(Capsule().strokeBorder(SodaTheme.separator(scheme),
                                        lineWidth: SodaElevation.hairline))
    }
}

/// Label / value row used across settings and detail metadata.
struct SodaSettingsRow: View {
    let title: String
    var value: String? = nil
    var icon: String? = nil
    var valueColor: Color = .secondary
    var body: some View {
        HStack(spacing: SodaSpacing.md) {
            if let icon {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(sodaColor)
                    .frame(width: 28)
                    .accessibilityHidden(true)
            }
            Text(title).foregroundStyle(.primary).lineLimit(1)
            Spacer(minLength: SodaSpacing.sm)
            if let value {
                Text(value).foregroundStyle(valueColor)
                    .monospacedDigit().lineLimit(1)
                    .multilineTextAlignment(.trailing)
            }
        }
        .frame(minHeight: SodaLayout.touchTarget)
        .accessibilityElement(children: .combine)
    }
}

enum SodaSheetSize {
    case compact, medium, large
    var detents: Set<PresentationDetent> {
        switch self {
        case .compact: return [.height(SodaLayout.sheetDetentHeights[0]), .large]
        case .medium: return [.medium, .large]
        case .large: return [.large]
        }
    }
}

private struct SodaBottomSheetModifier: ViewModifier {
    var size: SodaSheetSize
    func body(content: Content) -> some View {
        content
            .presentationDetents(size.detents)
            .presentationDragIndicator(.visible)
    }
}

extension View {
    /// Every sheet in the app presents the same way: a grab
    /// handle, a resting height that fits its content, and
    /// room to pull up to full height.
    func sodaBottomSheet(_ size: SodaSheetSize = .medium) -> some View {
        modifier(SodaBottomSheetModifier(size: size))
    }
}

/// Blurred cover backdrop with one blur pass at quarter size.
/// Reduce Transparency swaps the blur for a solid wash, which
/// is both the accessible and the cheaper rendering.
struct SodaBackdrop: View {
    let cover: String?
    var blurRadius: CGFloat = 20
    var saturation: Double = 1.0
    var opacity: Double = 1
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    var body: some View {
        Group {
            if reduceTransparency || cover == nil {
                LinearGradient(colors: [sodaDeep, Color.black.opacity(0.9)],
                               startPoint: .topLeading,
                               endPoint: .bottomTrailing)
            } else {
                GeometryReader { geo in
                    CoverImage(cover: cover)
                        .frame(width: max(geo.size.width / 4, 1),
                               height: max(geo.size.height / 4, 1))
                        .clipped()
                        .blur(radius: blurRadius)
                        .saturation(saturation)
                        // Overscan hides the blur fringe at the edges.
                        .scaleEffect(4 * 1.24)
                        .frame(width: geo.size.width,
                               height: geo.size.height)
                }
            }
        }
        .opacity(opacity)
        .clipped()
        .accessibilityHidden(true)
    }
}
