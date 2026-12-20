import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


let sodaColor = Color(red: 0.898, green: 0.278, blue: 0.302) // accent #E5474D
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
            Color(.systemBackground)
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
    static var screenWidth: CGFloat { UIScreen.main.bounds.width }
    static var inset: CGFloat { min(28, max(16, screenWidth * 0.06)) }
    static var trackArtwork: CGFloat { min(56, max(44, screenWidth * 0.13)) }
    static var rowHeight: CGFloat { trackArtwork + 16 }
    static let contentMaxWidth: CGFloat = 680
    // Shared shape and touch tokens: cards, covers and rows
    // round the same way on every page, and tappable rows
    // never shrink below the system touch target.
    static let cardRadius: CGFloat = 16
    static let coverRadius: CGFloat = 10
    static let touchTarget: CGFloat = 44
    static let sectionSpacing: CGFloat = 20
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
        let side = min(SodaLayout.screenWidth * 0.78, SodaLayout.screenWidth - SodaLayout.inset * 2, 340)
        VStack(spacing: 0) {
                CoverImage(cover: cover, large: true)
                    .frame(width: side, height: side).clipped()
                    .clipShape(circular ? SodaAnyShape(Circle())
                               : SodaAnyShape(RoundedRectangle(cornerRadius: 18, style: .continuous)))
                    .overlay {
                        if circular {
                            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        } else {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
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

