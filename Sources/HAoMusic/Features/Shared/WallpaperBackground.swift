import SwiftUI

#if os(iOS)
import ImageIO
import UIKit

/// Loads and caches the current wallpaper image.
///
/// The image is read from disk once — on appear and whenever the switch or
/// the picked file changes — never during body evaluation. Views read the
/// cached image; a missing file (deleted in Files, say) simply yields no
/// wallpaper instead of a broken state.
@MainActor
final class WallpaperImageLoader: ObservableObject {
    static let shared = WallpaperImageLoader()

    @Published private(set) var image: UIImage?

    private var loadTask: Task<Void, Never>?
    private var generation = 0

    /// The decoded wallpaper crossing back to the main actor. The
    /// image is immutable once decoded, so the hand-off is safe.
    private struct Decoded: @unchecked Sendable {
        let image: UIImage?
    }

    /// Longest side kept when decoding. A wallpaper sits behind a
    /// veil (and usually a blur), so phone-screen resolution is
    /// plenty; decoding a full camera photo at launch cost a long
    /// main-thread stall and hundreds of MB of bitmap.
    private nonisolated static let maxPixelSize = 2732

    func refresh() {
        generation += 1
        let current = generation
        loadTask?.cancel()
        let settings = SettingsManager.shared
        guard settings.wallpaperEnabled,
              let url = WallpaperStore.fileURL(for: settings.wallpaperCurrent) else {
            image = nil
            return
        }
        // Decode off the main actor: refresh() runs in the launch
        // task and on every wallpaper change, and the synchronous
        // full-size decode used to block the first frames.
        loadTask = Task { [weak self] in
            let decoded = await Task.detached(priority: .userInitiated) {
                Decoded(image: Self.decode(url: url))
            }.value
            guard let self, !Task.isCancelled, current == generation else { return }
            image = decoded.image
        }
    }

    private nonisolated static func decode(url: URL) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return UIImage(contentsOfFile: url.path)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return UIImage(contentsOfFile: url.path)
        }
        return UIImage(cgImage: cgImage)
    }
}

/// Wallpaper background observing the loader itself, so an image
/// landing re-renders only this layer — never the root that hosts it.
struct WallpaperLoaderBackground: View {
    @ObservedObject private var loader = WallpaperImageLoader.shared

    var body: some View {
        WallpaperBackgroundView(image: loader.image)
    }
}

/// The wallpaper photo plus a readability veil, drawn as a background layer
/// behind the app's content.
///
/// A background layer only: it is never part of the layout flow, so enabling
/// or disabling it cannot move the mini player, the tab bar, or any safe-area
/// inset. With no image it renders nothing and the system background shows
/// through, exactly as before.
struct WallpaperBackgroundView: View {
    let image: UIImage?

    /// The wallpaper's blur radius lives in settings; observing the object
    /// here re-renders the layer the moment the slider moves.
    @ObservedObject private var settings = SettingsManager.shared
    @Environment(\.colorScheme) private var colorScheme

    private var blurRadius: CGFloat {
        let clamped = min(
            max(settings.wallpaperBlur, SettingsManager.wallpaperBlurRange.lowerBound),
            SettingsManager.wallpaperBlurRange.upperBound
        )
        // Quantized: dragging the slider re-blurs the full screen
        // only when the step changes, not on every value.
        return CGFloat((clamped / 4).rounded() * 4)
    }

    /// The veil washes the photo out just enough for text to stay readable
    /// in both schemes; the photo is still visible through it.
    /// A vertical gradient, not a flat wash: full strength at the top
    /// (where titles sit) and still strong at the bottom (where the tab
    /// bar and its labels sit over the photo). The old fade fell to
    /// 0.35× at the bottom and text over bright photos went unreadable
    /// there; the stops are now 1.0 / 0.85 / 0.75 of the veil opacity.
    /// Review 2026-12-05: card titles mid-page were still hard to read, so
    /// the floor at the bottom is 0.85× and the blur above does the rest.
    private var veil: some View {
        LinearGradient(
            stops: [
                .init(color: veilColor.opacity(veilOpacity), location: 0),
                .init(color: veilColor.opacity(veilOpacity * 0.9), location: 0.4),
                .init(color: veilColor.opacity(veilOpacity * 0.85), location: 1),
            ],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
    }

    private var veilColor: Color {
        colorScheme == .dark ? .black : .white
    }

    private var veilOpacity: Double {
        colorScheme == .dark ? 0.5 : 0.55
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    // The blur bleeds the edges toward transparent, so the
                    // layer is scaled up a little before it is clipped by
                    // the screen — otherwise a hairline of background shows
                    // around the photo at large radii.
                    .blur(radius: blurRadius)
                    .scaleEffect(blurRadius > 0 ? 1.12 : 1)
                    .ignoresSafeArea()
                veil
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
#endif

/// Wallpaper behind a sheet (2026-12-06 sheet-wallpaper leg): the same
/// layer tab roots (IOSMainWindow) and pushed pages (Navigation.swift)
/// use, behind sheet content. No-op on macOS (no wallpaper there).
///
/// The image is read from the shared loader without observing it: the
/// wallpaper can only change from Settings → 壁纸, and no sheet can be
/// open over that page, so a sheet never needs a live update. The one
/// exception is the Settings sheet itself — it observes the loader
/// directly (SettingsSheet), so its background follows a wallpaper
/// change while it is open.
extension View {
    @ViewBuilder
    func sheetWallpaperBackground() -> some View {
        #if os(iOS)
        self
            .modifier(AppColorSchemeReset())
            .background { WallpaperBackgroundView(image: WallpaperImageLoader.shared.image) }
        #else
        self.modifier(AppColorSchemeReset())
        #endif
    }
}

/// Sheets follow the app's appearance, never the presenting
/// page's forced scheme. The now-playing page forces dark
/// (`.preferredColorScheme(.dark)`), and a sheet presented from
/// it inherited that: the comments sheet rendered white-on-light
/// text over the light wallpaper. Resetting to the settings
/// appearance (nil = system) at the sheet root is the root fix
/// for every sheet, not just comments. Content that is
/// deliberately dark (share cards) sets its own environment
/// inside and still wins.
private struct AppColorSchemeReset: ViewModifier {
    @ObservedObject private var settings = SettingsManager.shared

    func body(content: Content) -> some View {
        content.preferredColorScheme(settings.appearance.colorScheme)
    }
}
