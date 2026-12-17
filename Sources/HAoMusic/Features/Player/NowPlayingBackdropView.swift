import SwiftUI
import Combine
#if os(iOS)
import CoreImage
#endif

/// Phase 3 (0.2.0): the player backdrop — moved verbatim out of
/// `NowPlayingView.swift` (`FluidColorField`, renamed to match the file,
/// + `StaticKaraokeBackdrop`). No behavior change.
/// `DetailArtworkBackground` was checked and NOT reused: it is a
/// detail-page background (average-color tint + scheme flip), not the
/// player's blown-up blurred cover under a black scrim.
/// The player backdrop, round 3: the cover itself, blown up 1.24x and
/// blurred hard (radius 80) at full saturation (1.0), under a
/// black gradient that is light at the top (0.30), lightest mid-page
/// (0.12) and deep at the bottom (0.82), so the white title,
/// transport and time rows keep their contrast on any cover. The page
/// is forced dark (`.preferredColorScheme(.dark)` on the body), so
/// this reads the same in both system appearances. The old field —
/// palette orbs at saturation 1.35 — is gone: the backdrop is the
/// cover now, not its palette. (The landscape karaoke page keeps its
/// own StaticKaraokeBackdrop — the P2-5 deferred item — untouched.)
/// R2: the blur runs on a quarter-size render (radius 20, scaled back
/// up 4x — 80 effective) instead of the full screen: the blur cost
/// follows the layer size, so this is ~16x less work for the same look.
/// The image crossfades on `imageID`, which bumps on the first artwork
/// arrival per track (R2) — not on the track id, because the preview
/// and the full image arrive under the same track and the preview→full
/// swap would otherwise cut hard on a full-screen blurred image
/// (chen 2026-12-02).
///
/// The blur is now tiered by the existing
/// `SettingsManager.backdropQuality` (auto/high/standard/low) and the
/// baked blur is cached (`BackdropBlurCache`, iOS only): one render per
/// (artwork generation, tier), never per frame. Low Power Mode or a
/// serious/critical thermal state drops auto and high one tier;
/// standard/low never move. The live-blur path below stays as the
/// fallback — while a bake is in flight, and on macOS, which keeps the
/// live blur — so the backdrop never waits on a bake.
/// `BackdropFlowLight` drifts the cover's own
/// colours slowly over the blur (the featured card's ellipses, reused),
/// frozen at standard/low and under Low Power Mode.
/// `DownbeatVignetteView` swells the corner
/// vignette briefly after each real downbeat. It only mounts when the
/// caller passes `downbeats`; on iOS the backdrop now reads the
/// player's published downbeats itself (`DownbeatStore`, batch leg B
/// 收尾 A), since the call site passes none — see `liveDownbeats`.
/// With no analysis the store publishes nil and the vignette stays
/// dormant rather than guessed.
struct NowPlayingBackdropView: View {
    let image: PlatformImage?
    let colors: ArtworkColors
    let imageID: Int
    /// Downbeat times (seconds) of the current track, when the player
    /// has them. Nil on iOS today: no data, no pulse, never a fake one.
    var downbeats: [TimeInterval]? = nil
    /// Playback position in seconds. Only read while `downbeats` is
    /// non-nil; the vignette interpolates between samples from the wall
    /// clock while playing, so a 1 Hz position feed still pulses on
    /// the beat.
    var playbackPosition: TimeInterval = 0
    var isPlaying: Bool = false

    // Observation is split by layer, deliberately: this shell
    // observes nothing, the cover layer subscribes to the one
    // setting it reads, and the vignette gate observes the
    // downbeat store / clock / play state. The shell used to
    // observe all four stores itself, so every playback-clock
    // tick and every player publish re-evaluated the whole
    // backdrop — blurred cover, flowing light, gradient — even
    // though none of those layers read the clock.
    var body: some View {
        GeometryReader { geo in
            ZStack {
                BackdropCoverLayer(image: image, colors: colors,
                                   imageID: imageID, size: geo.size)

                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.30), location: 0),
                        .init(color: .black.opacity(0.12), location: 0.5),
                        .init(color: .black.opacity(0.82), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom
                )

                // Beaut 6: only mounted with real downbeat data.
                BackdropVignetteGate(downbeats: downbeats,
                                     position: playbackPosition,
                                     isPlaying: isPlaying)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .accessibilityHidden(true)
        #if os(iOS)
        .task(id: imageID) {
            // 收尾 A: a track change (new artwork generation) asks for
            // this track's downbeats — stored analysis first, else an
            // analysis of the track's complete cached file. The trigger
            // lives here because no existing `PlayerServiceIOS*.swift`
            // file may be edited by this leg; the work itself is in
            // `DownbeatStore`, and the result arrives through the
            // vignette gate below. A track with no complete file yet
            // stays dormant until a later ask finds one.
            PlayerService.shared.refreshDownbeatsForCurrentTrack()
        }
        #endif
    }
}

/// The blurred cover + flowing light. Subscribes to the backdrop
/// quality setting alone — not the whole settings object — so a
/// slider elsewhere in settings never re-renders the cover.
private struct BackdropCoverLayer: View {
    let image: PlatformImage?
    let colors: ArtworkColors
    let imageID: Int
    let size: CGSize

    @State private var qualitySetting = SettingsManager.shared.backdropQuality
    /// Pre-baked blurred cover (iOS only). Nil until the bake lands —
    /// the live-blur path is the fallback either way.
    @State private var bakedImage: PlatformImage? = nil

    /// The tier actually rendered: the setting, dropped one tier under
    /// load where the rules allow it.
    private var resolvedQuality: BackdropQuality {
        BackdropRenderQuality.resolved(
            setting: qualitySetting,
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            thermalState: ProcessInfo.processInfo.thermalState)
    }

    /// The bake key: artwork identity + generation + tier. The
    /// generation alone restarts from 0 on every player mount, so a
    /// reopened player could hit the previous song's baked backdrop
    /// in the shared cache; the image identity keeps mounts apart.
    /// A track change or a tier change re-bakes; a rotation does not
    /// (the bake is a fixed size, upscaled like the live path).
    private var bakeKey: String {
        let identity = image.map { String(describing: ObjectIdentifier($0)) } ?? "none"
        return "\(identity)-\(imageID)-\(resolvedQuality.rawValue)"
    }

    var body: some View {
        ZStack {
            coverLayer

            // Beaut 5: flowing light over the blur, under the scrim
            // so the cover and lyrics keep their contrast.
            BackdropFlowLight(colors: colors, allowsMotion: resolvedQuality == .high)
        }
        .onReceive(SettingsManager.shared.$backdropQuality) { quality in
            if quality != qualitySetting { qualitySetting = quality }
        }
        #if os(iOS)
        .task(id: bakeKey) {
            // The live path shows the current cover immediately; the
            // bake swaps in underneath the same crossfade when it lands.
            bakedImage = nil
            guard let image else { return }
            let params = BackdropRenderQuality.renderParameters(for: resolvedQuality)
            let key = bakeKey
            let baked = await Task.detached(priority: .userInitiated) {
                BackdropBlurCache.shared.bake(image: image, blurRadius: params.blurRadius, key: key)
            }.value
            guard key == bakeKey else { return }
            bakedImage = baked
        }
        #endif
    }

    @ViewBuilder
    private var coverLayer: some View {
        if let bakedImage {
            // Pre-baked: the blur is already in the pixels, so this is a
            // plain upscale — no blur filter in the render pass at all.
            Image(platformImage: bakedImage)
                .resizable()
                .scaledToFill()
                .frame(width: size.width, height: size.height)
                .scaleEffect(1.24)
                .saturation(1.0)
                // A new image is a new identity: the old cover
                // dissolves out and the new one in instead of
                // cutting (driven by the animation on `imageID`
                // at the call site).
                .id(imageID)
                .transition(.opacity)
        } else if let image {
            let params = BackdropRenderQuality.renderParameters(for: resolvedQuality)
            Image(platformImage: image)
                .resizable()
                .scaledToFill()
                // R2: blur a quarter-size render, then scale it
                // back up — radius 20 at quarter size reads as
                // 80 at full size, for ~1/16th the blur cost.
                // The tier moves the numbers (see
                // BackdropRenderQuality): high keeps the old look.
                .frame(width: size.width / params.downsample, height: size.height / params.downsample)
                .blur(radius: params.blurRadius)
                .saturation(1.0)
                .scaleEffect(params.downsample * 1.24)
                .frame(width: size.width, height: size.height)
                .id(imageID)
                .transition(.opacity)
        } else {
            // No cover yet: the palette gradient holds the
            // tint until the artwork loads.
            LinearGradient(
                colors: [colors.primary, colors.secondary],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .transition(.opacity)
        }
    }
}

/// Mounts the downbeat vignette only while real downbeat data
/// exists. The gate observes the downbeat store alone; the clock
/// and play state are subscribed inside the mounted host, so with
/// no analysis (the common case) playback ticks reach nothing
/// here at all.
private struct BackdropVignetteGate: View {
    let downbeats: [TimeInterval]?
    let position: TimeInterval
    let isPlaying: Bool

    #if os(iOS)
    @ObservedObject private var downbeatStore = DownbeatStore.shared
    #endif

    var body: some View {
        #if os(iOS)
        // The caller's parameter wins when one is passed; otherwise
        // the player's own published downbeats.
        if let liveDownbeats = downbeats ?? downbeatStore.downbeats {
            BackdropVignetteHost(downbeats: liveDownbeats,
                                 position: position,
                                 isPlaying: isPlaying)
        }
        #else
        if let downbeats {
            DownbeatVignetteView(downbeats: downbeats,
                                 position: position,
                                 isPlaying: isPlaying)
        }
        #endif
    }
}

#if os(iOS)
/// The vignette with live playback inputs: the caller's position /
/// play state win when passed (`position > 0` distinguishes a
/// passed position from the default 0 the only call site leaves
/// behind); otherwise the playback clock and the player's play
/// state, subscribed narrowly so ticks re-render only this
/// gradient.
private struct BackdropVignetteHost: View {
    let downbeats: [TimeInterval]
    let position: TimeInterval
    let isPlaying: Bool

    @ObservedObject private var playerClock = PlayerService.shared.clock
    @State private var playerIsPlaying = PlayerService.shared.isPlaying

    var body: some View {
        DownbeatVignetteView(
            downbeats: downbeats,
            position: position > 0 ? position : playerClock.progress,
            isPlaying: isPlaying || playerIsPlaying)
            .onReceive(PlayerService.shared.$isPlaying) { playing in
                if playing != playerIsPlaying { playerIsPlaying = playing }
            }
    }
}
#endif

/// The render tier for a quality setting.
///
/// Resolution rule (from the task book): auto follows high unless the
/// device is under load; high drops one tier under load too;
/// standard/low never move — the user asked for cheap, cheap is what
/// they get. "Under load" is Low Power Mode or a serious/critical
/// thermal state, read fresh on every render so a cooling phone
/// recovers its tier without a relaunch.
///
/// Render parameters are (downsample, blur radius at the baked size).
/// High is the old look (quarter size, radius 20 → 80 effective);
/// standard is visibly softer at the same cost; low is a cheap wash
/// (eighth size, radius 10 → 80 effective on 1/64th the pixels).
enum BackdropRenderQuality {
    static func resolved(setting: BackdropQuality, lowPowerMode: Bool,
                         thermalState: ProcessInfo.ThermalState) -> BackdropQuality {
        let underLoad = lowPowerMode || thermalState == .serious || thermalState == .critical
        guard underLoad else { return setting == .auto ? .high : setting }
        switch setting {
        case .auto, .high: return .standard
        case .standard, .low: return setting
        }
    }

    static func renderParameters(for quality: BackdropQuality) -> (downsample: CGFloat, blurRadius: CGFloat) {
        switch quality {
        case .auto, .high: return (4, 20)
        case .standard: return (4, 12)
        case .low: return (8, 10)
        }
    }
}

#if os(iOS)
/// Pre-baked blurred covers, keyed by artwork
/// generation + quality tier (the view's bake key). One Core Image
/// render per key, then the pixels are reused until the 8-image / 16 MiB
/// cache turns over. The bake is a fixed 256pt-wide render in the
/// image's own aspect — the caller upscales it, exactly like the live
/// quarter-size path, so the baked pixels and the live blur are the
/// same picture and the swap between them is invisible.
final class BackdropBlurCache {
    static let shared = BackdropBlurCache()

    private let cache = NSCache<NSString, UIImage>()
    private let context = CIContext(options: nil)

    private init() {
        cache.countLimit = 8
        cache.totalCostLimit = 16 * 1024 * 1024
    }

    func bake(image: UIImage, blurRadius: CGFloat, key: String) -> UIImage? {
        if let hit = cache.object(forKey: key as NSString) { return hit }
        guard let input = CIImage(image: image) else { return nil }
        // Clamp first: without it the blur fades to transparent at the
        // edges and the upscaled corners go grey.
        let filter = CIFilter(name: "CIGaussianBlur")
        filter?.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter?.setValue(blurRadius, forKey: kCIInputRadiusKey)
        guard let blurred = filter?.outputImage else { return nil }
        let targetWidth: CGFloat = 256
        let scale = targetWidth / max(1, input.extent.width)
        let transform = CGAffineTransform(scaleX: scale, y: scale)
        let targetRect = input.extent.applying(transform)
        let output = blurred.transformed(by: transform).cropped(to: targetRect)
        guard let rendered = context.createCGImage(output, from: targetRect) else { return nil }
        let baked = UIImage(cgImage: rendered)
        cache.setObject(baked, forKey: key as NSString,
                        cost: Int(rendered.width * rendered.height * 4))
        return baked
    }
}
#endif

/// Flowing light over the blurred cover — the
/// featured card's drifting ellipses (`HAoFlowingArtwork`), in the
/// player's own cover colours. Three soft ellipses, ±24pt over ~18s,
/// under the scrim at low opacity: light on the backdrop, never a
/// second cover. `allowsMotion` is false at standard/low (the tier
/// rule: the colours stay, the motion goes); Reduce Motion, Low Power
/// Mode and a backgrounded app freeze the drift too, exactly like the
/// card. No timer: one boolean flip + a repeating ease.
private struct BackdropFlowLight: View {
    let colors: ArtworkColors
    let allowsMotion: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var drift = false

    private var shouldDrift: Bool {
        allowsMotion && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && scenePhase == .active
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Ellipse()
                    .fill(RadialGradient(colors: [colors.primary, colors.primary.opacity(0)],
                                         center: .center, startRadius: 0,
                                         endRadius: geo.size.width * 0.45))
                    .frame(width: geo.size.width * 0.9, height: geo.size.height * 0.6)
                    .offset(x: -geo.size.width * 0.18 + (drift ? 24 : -24),
                            y: -geo.size.height * 0.22 + (drift ? -16 : 16))
                Ellipse()
                    .fill(RadialGradient(colors: [colors.secondary, colors.secondary.opacity(0)],
                                         center: .center, startRadius: 0,
                                         endRadius: geo.size.width * 0.42))
                    .frame(width: geo.size.width * 0.85, height: geo.size.height * 0.55)
                    .offset(x: geo.size.width * 0.22 + (drift ? -24 : 24),
                            y: geo.size.height * 0.2 + (drift ? 16 : -16))
                Ellipse()
                    .fill(RadialGradient(colors: [.white, .white.opacity(0)],
                                         center: .center, startRadius: 0,
                                         endRadius: geo.size.width * 0.28))
                    .frame(width: geo.size.width * 0.55, height: geo.size.height * 0.38)
                    .offset(x: geo.size.width * 0.05 + (drift ? 18 : -18),
                            y: -geo.size.height * 0.05 + (drift ? -12 : 12))
            }
            .opacity(0.36)
        }
        .clipped()
        .onAppear { drift = shouldDrift }
        .onChange(of: scenePhase) { _ in drift = shouldDrift }
        .onChange(of: reduceMotion) { _ in drift = shouldDrift }
        .animation(drift ? .easeInOut(duration: 18).repeatForever(autoreverses: true) : .default,
                   value: drift)
    }
}

/// The downbeat vignette — the corners press in
/// briefly after each real downbeat and breathe back out, on top of a
/// faint resting vignette.
///
/// The pulse is a pure function of (sorted downbeat times, position):
/// a quadratic ease-out over `decay` seconds after the most recent
/// downbeat, then rest. A position before the first downbeat, after the
/// last one, or with no downbeats at all reads as rest — never as a
/// guessed beat. The view only exists when the caller passes downbeats,
/// and it only ticks (TimelineView) while mounted, so with no data
/// there is no timer, no animation, and no cost at all.
enum DownbeatVignette {
    static func opacity(downbeats: [TimeInterval], position: TimeInterval,
                        rest: Double = 0.10, peak: Double = 0.28,
                        decay: TimeInterval = 0.4) -> Double {
        guard let last = downbeats.last(where: { $0 <= position }) else { return rest }
        let age = position - last
        guard age < decay else { return rest }
        let t = 1 - age / decay
        return rest + (peak - rest) * t * t
    }
}

private struct DownbeatVignetteView: View {
    let downbeats: [TimeInterval]
    let position: TimeInterval
    let isPlaying: Bool

    /// Where the last position sample was taken (position + wall time),
    /// so the pulse can run between 1 Hz position samples while playing.
    @State private var anchor: (position: TimeInterval, date: Date)? = nil

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying)) { timeline in
            GeometryReader { geo in
                let now = timeline.date
                let anchorPosition = anchor?.position ?? position
                let anchorDate = anchor?.date ?? now
                let t = isPlaying
                    ? anchorPosition + now.timeIntervalSince(anchorDate)
                    : position
                RadialGradient(
                    stops: [
                        .init(color: .black.opacity(0), location: 0.55),
                        .init(color: .black, location: 1),
                    ],
                    center: .center, startRadius: 0,
                    endRadius: max(geo.size.width, geo.size.height) * 0.75
                )
                .opacity(DownbeatVignette.opacity(downbeats: downbeats, position: t))
            }
        }
        .onAppear { anchor = (position, Date()) }
        .onChange(of: position) { newValue in anchor = (newValue, Date()) }
    }
}

#if os(iOS)
/// A still backdrop for the karaoke page: the blurred cover over the
/// palette gradient, with a luminance-scaled scrim. The looping
/// 24 fps TimelineView drift (full-screen blur redraw + plusLighter
/// glows) is gone — a static backdrop.
struct StaticKaraokeBackdrop: View {
    let image: PlatformImage?
    let colors: ArtworkColors

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(
                    colors: [colors.primary, colors.secondary],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )

                if let image {
                    Image(platformImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(
                            width: geo.size.width * 1.5,
                            height: geo.size.height * 1.5
                        )
                        .blur(radius: 70)
                        .opacity(0.78)
                }

                LinearGradient(
                    colors: [
                        .black.opacity(0.1 + colors.brightness * 0.2),
                        .black.opacity(0.2 + colors.brightness * 0.5),
                    ],
                    startPoint: .top, endPoint: .bottom
                )
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
#endif
