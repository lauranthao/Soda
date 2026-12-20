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
        .animation(.easeInOut(duration: 0.35), value: theme.revision)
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
    var body: some View {
        ZStack {
            scheme == .dark ? Color.white.opacity(0.07)
                            : Color.white.opacity(0.5)
            theme.primary.opacity(
                (scheme == .dark ? 0.12 : 0.08) * min(max(theme.intensity, 0), 1))
        }
        .animation(.easeInOut(duration: 0.35), value: theme.revision)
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
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: SodaLayout.contentMaxWidth)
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
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title).font(.title2.bold()).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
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
        HStack(spacing: 12) {
            Button {
                player.shuffle = false
                if let first = songs.first { player.play(first, in: songs) }
            } label: {
                Label("播放", systemImage: "play.fill")
                    .font(.body.weight(.semibold)).tracking(-0.2)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .foregroundStyle(.white)
                    .background(sodaGradient, in: Capsule())
                    .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.5))
                    .shadow(color: sodaColor.opacity(0.22), radius: 10, y: 4)
            }
            .buttonStyle(.plain).disabled(songs.isEmpty)
            Button {
                player.shuffle = true
                if let song = songs.randomElement() { player.play(song, in: songs) }
            } label: {
                Label("随机播放", systemImage: "shuffle")
                    .font(.body.weight(.semibold)).tracking(-0.2)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .foregroundStyle(sodaColor)
                    .background(.regularMaterial, in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.10), radius: 8, y: 3)
            }
            .buttonStyle(.plain).disabled(songs.isEmpty)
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
    var body: some View { content().background(SodaTheme.card(scheme), in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)).overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous).strokeBorder(SodaTheme.separator(scheme), lineWidth: 0.5)) }
}
struct SodaEmptyState: View {
    let title: String; let icon: String; var message: String? = nil
    var body: some View { VStack(spacing: SodaSpacing.md) { Image(systemName: icon).font(.title2).foregroundStyle(sodaColor); Text(title).font(.headline); if let message { Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) } }.padding(SodaSpacing.xxl).frame(maxWidth: .infinity) }
}
struct SodaLoadingState: View { var text = "正在加载"; var body: some View { VStack(spacing: SodaSpacing.md) { ProgressView(); Text(text).font(.subheadline).foregroundStyle(.secondary) }.frame(maxWidth: .infinity).padding(SodaSpacing.xxl) } }
struct SodaErrorState: View {
    let message: String; var retry: (() -> Void)? = nil
    var body: some View { VStack(spacing: SodaSpacing.md) { Image(systemName: "exclamationmark.triangle").foregroundStyle(sodaColor); Text(message).font(.subheadline).multilineTextAlignment(.center); if let retry { Button("重试", action: retry).buttonStyle(.bordered).frame(minHeight: SodaLayout.touchTarget) } }.padding(SodaSpacing.xxl).frame(maxWidth: .infinity) }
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
            CoverImage(cover: cover)
                .frame(width: 58, height: 58).clipped()
                .clipShape(circular ? SodaAnyShape(Circle()) : SodaAnyShape(RoundedRectangle(cornerRadius: 14, style: .continuous)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let badge {
                Text(badge).font(.caption2.weight(.bold)).foregroundStyle(sodaColor)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(SodaTheme.accentSoft.opacity(scheme == .dark ? 0.25 : 0.8), in: Capsule())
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
