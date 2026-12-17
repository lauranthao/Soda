import SwiftUI
import CoreGraphics

#if os(macOS)
import AppKit
#endif

/// Artwork-driven page background: a detail page takes its background
/// from its hero artwork — artist avatar, album or playlist cover, or the
/// first track's cover. The tint is translucent and floats over whatever
/// is behind the page — the wallpaper layer, or the system background —
/// under a scheme-matched scrim. The page itself always follows the
/// system / app appearance (chen 2026-12-13: recents ignored the system
/// scheme and hid the wallpaper); the artwork never flips the scheme
/// and never paints an opaque base over the wallpaper.
///
/// Cheap by design: one 160px download per artwork URL, one 1x1 average,
/// results cached (80 entries / 12 MB), all loading off the main thread;
/// the view only swaps in the finished colors.
final class DetailArtworkAssets: @unchecked Sendable {
    let red: Double
    let green: Double
    let blue: Double
    let isDark: Bool
    /// Downscaled to 160px: only the blurred layer needs the pixels.
    let blurredImage: PlatformImage?

    init(red: Double, green: Double, blue: Double, isDark: Bool, blurredImage: PlatformImage?) {
        self.red = red
        self.green = green
        self.blue = blue
        self.isDark = isDark
        self.blurredImage = blurredImage
    }

    static func fallback(dark: Bool) -> DetailArtworkAssets {
        let value = DetailArtworkMath.fallbackValue(dark: dark)
        return DetailArtworkAssets(red: value, green: value, blue: value,
                                   isDark: dark, blurredImage: nil)
    }

    var background: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }
}

actor DetailArtworkProvider {
    static let shared = DetailArtworkProvider()

    private final class Box: NSObject {
        let assets: DetailArtworkAssets
        init(_ assets: DetailArtworkAssets) { self.assets = assets }
    }

    private let cache: NSCache<NSURL, Box> = {
        let cache = NSCache<NSURL, Box>()
        cache.countLimit = 80
        cache.totalCostLimit = 12 * 1_024 * 1_024
        return cache
    }()

    func cachedAssets(for url: URL) -> DetailArtworkAssets? {
        cache.object(forKey: url as NSURL)?.assets
    }

    func assets(for url: URL) async -> DetailArtworkAssets? {
        if let cached = cache.object(forKey: url as NSURL) { return cached.assets }
        do {
            let (data, _) = try await URLSession.shared.data(from: smallArtworkURL(url))
            try Task.checkCancellation()
            // Bounded decode: non-NetEase hosts serve the original,
            // and only the average plus a 160px blur are needed.
            guard let image = ImageCache.decodeCapped(data, maxPixelSize: 512),
                  let cgImage = image.cgImageRef,
                  let average = Self.averageColor(of: cgImage) else { return nil }
            let mixed = DetailArtworkMath.mixed(red: average.red, green: average.green, blue: average.blue)
            let dark = DetailArtworkMath.isDark(red: average.red, green: average.green, blue: average.blue)
            let small = Self.downscaled(cgImage, maxDimension: 160) ?? cgImage
            let assets = DetailArtworkAssets(
                red: mixed.red, green: mixed.green, blue: mixed.blue,
                isDark: dark, blurredImage: Self.platformImage(from: small))
            cache.setObject(Box(assets), forKey: url as NSURL,
                            cost: small.width * small.height * 4)
            return assets
        } catch {
            return nil
        }
    }

    /// NetEase's image CDN serves any size via `param`; 160px is all the
    /// average and the blurred layer need. Other hosts get the URL as-is.
    private func smallArtworkURL(_ url: URL) -> URL {
        guard url.host?.hasSuffix(".music.126.net") == true,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url
        }
        var items = components.queryItems ?? []
        items.removeAll { $0.name.caseInsensitiveCompare("param") == .orderedSame }
        items.append(URLQueryItem(name: "param", value: "160y160"))
        components.queryItems = items
        return components.url ?? url
    }

    /// The image's average color: draw it into a 1x1 bitmap and read the pixel.
    private static func averageColor(of cgImage: CGImage) -> (red: Double, green: Double, blue: Double)? {
        var pixel = [UInt8](repeating: 0, count: 4)
        guard let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255, blue: Double(pixel[2]) / 255)
    }

    private static func downscaled(_ cgImage: CGImage, maxDimension: CGFloat) -> CGImage? {
        let width = CGFloat(cgImage.width), height = CGFloat(cgImage.height)
        let scale = min(1, maxDimension / max(width, height))
        let targetWidth = max(1, Int(width * scale)), targetHeight = max(1, Int(height * scale))
        guard let context = CGContext(
            data: nil, width: targetWidth, height: targetHeight, bitsPerComponent: 8,
            bytesPerRow: targetWidth * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        context.interpolationQuality = .high
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        return context.makeImage()
    }

    private static func platformImage(from cgImage: CGImage) -> PlatformImage? {
        #if os(macOS)
        return PlatformImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #else
        return PlatformImage(cgImage: cgImage)
        #endif
    }
}

struct DetailArtworkBackground: ViewModifier {
    let artworkURL: String?
    var enabled = true
    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var assets: DetailArtworkAssets?
    @State private var backgroundID = 0

    private var palette: DetailArtworkAssets {
        assets ?? .fallback(dark: systemScheme == .dark)
    }

    /// No artwork, no background: the page keeps its existing surface.
    private var isActive: Bool { enabled && artworkURL != nil }

    func body(content: Content) -> some View {
        content
            .background {
                if isActive {
                    GeometryReader { geometry in
                        ZStack {
                            // No opaque base: the wallpaper (or system
                            // background) behind the page stays visible
                            // through the translucent tint.
                            artworkLayer(palette, size: geometry.size)
                                .id(backgroundID)
                                .transition(reduceMotion ? .identity : .asymmetric(
                                    insertion: .opacity,
                                    removal: .opacity.animation(.linear(duration: 0.001).delay(0.55))))
                                .zIndex(Double(backgroundID))
                        }
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                    }
                    // On the GeometryReader, not the inner layer: the reader
                    // itself must expand past the safe area, or geometry.size
                    // is the safe-area-bounded size and the tint only covers
                    // the header (build 8 put it on the layer and the list
                    // stayed white with white text on top).
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
                }
            }
            // The page follows the system / app appearance, always:
            // lists, navigation bar and tab bar keep the system scheme.
            .environment(\.colorScheme, systemScheme)
            #if os(iOS)
            .toolbarColorScheme(systemScheme, for: .navigationBar, .tabBar)
            #endif
            .task(id: artworkURL ?? "") {
                guard isActive,
                      let url = artworkURL.flatMap(URL.init(string:)) else {
                    assets = nil
                    return
                }
                let provider = DetailArtworkProvider.shared
                let cached = await provider.cachedAssets(for: url)
                let loaded: DetailArtworkAssets?
                let fromCache: Bool
                if let cached {
                    loaded = cached
                    fromCache = true
                } else {
                    loaded = await provider.assets(for: url)
                    fromCache = false
                }
                guard !Task.isCancelled else { return }
                guard let loaded else {
                    // The new cover's colour failed: clear the old
                    // page's assets so the fallback shows instead of
                    // the previous cover's tint lingering.
                    withAnimation(reduceMotion ? nil : AppAnimation.spring) {
                        assets = nil
                        backgroundID += 1
                    }
                    return
                }
                // A cache hit on first presentation needs no delayed reveal.
                // One curve only (AppAnimation.spring) for the reveal: no bespoke
                // timing curve. The outgoing layer lingers 0.55s so the new
                // artwork dissolves over it instead of flashing the fallback.
                let animation: Animation? = reduceMotion || (assets == nil && fromCache)
                    ? nil : AppAnimation.spring
                withAnimation(animation) {
                    assets = loaded
                    backgroundID += 1
                }
            }
    }

    private func artworkLayer(_ palette: DetailArtworkAssets, size: CGSize) -> some View {
        ZStack {
            if let image = palette.blurredImage {
                Image(platformImage: image)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 42)
                    .frame(width: size.width, height: size.height)
                    .opacity(0.22)
            }
            // The artwork colour itself, strongest at the top and
            // gone by mid-page: the header zone reads as dyed by
            // the cover, the list below stays calm.
            LinearGradient(
                stops: [.init(color: palette.background.opacity(0.38), location: 0),
                        .init(color: palette.background.opacity(0.14), location: 0.34),
                        .init(color: palette.background.opacity(0), location: 0.58)],
                startPoint: .top, endPoint: .bottom)
            // Tint lives at the top and melts into the page: the
            // scrim reaches full strength by 62% height instead of
            // grading evenly, so lists sit on a calm surface while
            // the header keeps the artwork colour.
            // Scrim follows the system scheme, not the artwork: it
            // veils the tint toward the page's own background so text
            // in the system scheme stays readable on any cover, and
            // the wallpaper still shows through below the header.
            LinearGradient(
                stops: systemScheme == .dark
                    ? [.init(color: .black.opacity(0.18), location: 0),
                       .init(color: .black.opacity(0.34), location: 0.38),
                       .init(color: .black.opacity(0.48), location: 0.62),
                       .init(color: .black.opacity(0.48), location: 1)]
                    : [.init(color: .white.opacity(0.22), location: 0),
                       .init(color: .white.opacity(0.40), location: 0.38),
                       .init(color: .white.opacity(0.55), location: 0.62),
                       .init(color: .white.opacity(0.55), location: 1)],
                startPoint: .top, endPoint: .bottom)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

extension View {
    /// Tints a detail page from its hero artwork. Attach to the page.
    /// Pass nil and the page is untouched.
    func detailArtworkBackground(_ artworkURL: String?) -> some View {
        modifier(DetailArtworkBackground(artworkURL: artworkURL))
    }
}
