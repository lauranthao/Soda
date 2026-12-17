import SwiftUI
import Combine
#if os(iOS)
import UIKit
#endif

/// Phase 3 (0.2.0): the player cover + its tap behavior — moved out of
/// `NowPlayingView.swift` (`artworkView` / `artworkSurface` became
/// `NowPlayingArtworkView`; the cover itself is still resolved by the
/// caller). No behavior change: the view owns no artwork state, so the
/// hold-last-cover no-flash design is untouched.
/// `NowPlayingArtworkStore` was checked and NOT reused: it only covers
/// the macOS path; iOS keeps its own `loadedArtwork` / `lastArtworkImage`.
struct NowPlayingArtworkView: View {
    var size: CGFloat
    /// 封面圆角默认 12，搭配 0.5pt 细微内高光描边与分层阴影增强高级感。
    var cornerRadius: CGFloat = Theme.Radius.large
    var image: PlatformImage?
    var displayedTrackID: Int?
    var isPlaying: Bool
    var onTapArtwork: (() -> Void)? = nil
    var onOpenDestination: (Destination) -> Void
    /// 横屏 classic 封面默认暂停缩放 0.9；竖屏默认从 0.74 调整为 0.82，收放更克制顺滑。
    var pausedScale: CGFloat = 0.82
    var playingShadowOpacity: Double = 0.42
    var playingShadowRadius: CGFloat = 30
    var playingShadowY: CGFloat = 18
    var pausedShadowOpacity: Double = 0.22
    var pausedShadowRadius: CGFloat = 16
    var pausedShadowY: CGFloat = 8
    /// Artwork-colour glow behind the cover, round 2 leg 4: the
    /// caller passes the cover's primary colour and the surface
    /// pools it under the card (blurred, offset down), so the
    /// cover floats on its own light instead of a plain black
    /// shadow. Nil (small header copies) keeps shadow only.
    var glowColor: Color? = nil

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        #if os(iOS)
        NowPlayingArtworkSwipe(
            cardWidth: size,
            canGoPrevious: canGoPrevious,
            onOpen: tapAction,
            onPrevious: { player.previous() },
            onNext: { player.next() }
        ) {
            artworkSurface(size: size, cornerRadius: cornerRadius)
        }
        .accessibilityLabel(tapAccessibilityLabel ?? "封面")
        #else
        Group {
            if settings.openAlbumOnArtworkClick,
               let album = player.currentTrack?.album, album.id != 0, !album.name.isEmpty {
                Button {
                    onOpenDestination(.album(album.id, nil))
                } label: {
                    artworkSurface(size: size, cornerRadius: cornerRadius)
                }
                .buttonStyle(.plain)
                .noFocusRing()
                .accessibilityLabel("打开专辑：\(album.name)")
            } else if let onTapArtwork {
                artworkSurface(size: size, cornerRadius: cornerRadius)
                    .onTapGesture(perform: onTapArtwork)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel("显示歌词")
            } else {
                artworkSurface(size: size, cornerRadius: cornerRadius)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 24, coordinateSpace: .local)
                .onEnded { value in
                    guard player.currentTrack != nil else { return }
                    let translation = value.translation
                    guard abs(translation.width) > abs(translation.height) * 1.5 else { return }
                    let delta = translation.width
                    let projected = value.predictedEndTranslation.width
                    let decision = ArtworkSwipeDecision.decide(
                        translation: delta,
                        velocity: (projected - delta) / 0.2,
                        cardWidth: size, canGoPrevious: canGoPrevious)
                    switch decision {
                    case .next: player.next()
                    case .previous: player.previous()
                    case .none: break
                    }
                    #if os(iOS)
                    if decision != .none { Haptics.selection() }
                    #endif
                }
        )
        #endif
    }

    private var tapAction: (() -> Void)? {
        // Tapping the cover opens the lyrics behind it first;
        // the album shortcut only applies where the caller gave
        // no lyrics tap (small header copies).
        if let onTapArtwork { return onTapArtwork }
        if settings.openAlbumOnArtworkClick,
           let album = player.currentTrack?.album, album.id != 0, !album.name.isEmpty {
            return { [onOpenDestination] in onOpenDestination(.album(album.id, nil)) }
        }
        return nil
    }

    private var tapAccessibilityLabel: String? {
        if onTapArtwork != nil { return "显示歌词" }
        if settings.openAlbumOnArtworkClick,
           let album = player.currentTrack?.album, album.id != 0, !album.name.isEmpty {
            return "打开专辑：\(album.name)"
        }
        return nil
    }

    private var canGoPrevious: Bool {
        PlaybackQueuePlan.previousIndex(
            queueCount: player.activeQueue.count,
            currentIndex: player.currentIndex,
            isFM: player.isFMMode,
            repeatMode: player.repeatMode
        ) != nil
    }

    private func artworkSurface(size: CGFloat, cornerRadius: CGFloat = Theme.Radius.detail) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        return ZStack {
            Rectangle()
                .fill(AppDesignTokens.Surface.onDarkHairline)
                .overlay(
                    Image(systemName: "music.note")
                        .font(.system(size: 48, weight: .light))
                        .foregroundStyle(Theme.OnDark.tertiary)
                )
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .id(displayedTrackID)
                    .transition(.opacity)
            }
            #if os(iOS)
            // Hero sizes only: the small header copies keep the still
            // cover. The overlay gates itself (setting, portrait
            // iPhone) and falls back to the still cover above.
            if size >= 120 {
                MotionCoverOverlay(track: player.currentTrack, isPlaying: isPlaying, coverImage: image)
            }
            #endif
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        }
        .background {
            // The glow sits behind the card, scaled in and dropped
            // so it reads as light spilling under the cover, not a
            // halo outline. Hero sizes only — a 52pt header instance
            // glowing would smear the title row.
            if let glowColor, size >= 120 {
                shape
                    .fill(glowColor.opacity(isPlaying ? 0.45 : 0.25))
                    .scaleEffect(0.92)
                    .offset(y: 18)
                    .blur(radius: 36)
                    .animation(reduceMotion ? nil : AppAnimation.fade, value: isPlaying)
            }
        }
        .shadow(
            color: .black.opacity(isPlaying ? playingShadowOpacity : pausedShadowOpacity),
            radius: isPlaying ? playingShadowRadius : pausedShadowRadius,
            x: 0,
            y: isPlaying ? playingShadowY : pausedShadowY
        )
        .animation(AppAnimation.quick, value: image != nil)
        .animation(reduceMotion ? nil : AppAnimation.quick, value: displayedTrackID)
        .scaleEffect(isPlaying ? 1 : pausedScale)
        .animation(reduceMotion ? nil : AppAnimation.spring, value: isPlaying)
        .modifier(PlayingArtworkBounce(isPlaying: isPlaying, enabled: size >= 120))
    }
}

/// 播放开始时封面先微胀再弹回（克制幅度：1.035，更符合高级感克制审美）。
struct PlayingArtworkBounce: ViewModifier {
    let isPlaying: Bool
    let enabled: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bounceScale: CGFloat = 1

    func body(content: Content) -> some View {
        content
            .scaleEffect(bounceScale)
            .task(id: isPlaying) {
                await animateBounce(whenPlaying: isPlaying)
            }
    }

    private func animateBounce(whenPlaying: Bool) async {
        bounceScale = 1
        guard enabled, whenPlaying, !reduceMotion else { return }

        await Task.yield()
        withAnimation(.easeOut(duration: 0.16)) {
            bounceScale = 1.035
        }

        do {
            try await Task.sleep(for: .milliseconds(150))
        } catch {
            return
        }

        withAnimation(.spring(duration: 0.40, bounce: 0.20)) {
            bounceScale = 1
        }
    }
}

#if os(iOS)
enum ImmersiveArtworkTransition {
    static let animation = AppAnimation.spring
    static let compactArtworkDimension: CGFloat = 72
    static let compactHeaderSpacing: CGFloat = 12
    static let expandedMetadataOffset = -(
        compactArtworkDimension + compactHeaderSpacing
    )
}

enum ImmersiveArtworkFrame: Hashable {
    case compact
    case expanded
}

struct ImmersiveArtworkFramePreferenceKey: PreferenceKey {
    static var defaultValue: [ImmersiveArtworkFrame: Anchor<CGRect>] = [:]

    static func reduce(
        value: inout [ImmersiveArtworkFrame: Anchor<CGRect>],
        nextValue: () -> [ImmersiveArtworkFrame: Anchor<CGRect>]
    ) {
        value.merge(nextValue(), uniquingKeysWith: { _, latest in latest })
    }
}

/// Apple Mode portrait artwork card (Coda player port): square cover
/// card, radius 12, placeholder white 0.06 + music.note 48pt, shadow
/// by play state (playing 0.34/26/15, paused 0.18/14/8), bounce when
/// playback starts (1.055, 0.17s ease-out, spring 0.42/bounce 0.24).
/// The paused 0.74 shrink lives at the composition level (the card's
/// frame in `appleArtworkPage`), not here. The image crossfades on
/// `displayedTrackID`, which only advances once the new cover has
/// arrived, so the old cover holds instead of flashing the placeholder.
struct CodaPortraitArtwork: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @EnvironmentObject private var player: PlayerService

    let image: PlatformImage?
    let displayedTrackID: Int?
    let isPlaying: Bool
    /// False when this artwork is the small 72pt header copy: no bounce,
    /// no shadow (the big page carries both).
    var isArtworkPage: Bool = true
    /// Artwork-colour glow behind the card (round 2 leg 4), the
    /// same pooled light the other modes' covers get. Nil keeps
    /// the plain shadow.
    var glowColor: Color? = nil

    @State private var bounceScale: CGFloat = 1

    var body: some View {
        ZStack {
            Rectangle().fill(.white.opacity(0.06))
                .overlay {
                    if image == nil {
                        Image(systemName: "music.note")
                            .font(.system(size: 48, weight: .light))
                            .foregroundStyle(Theme.OnDark.faint)
                    }
                }
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .id(displayedTrackID)
                    .transition(.opacity)
            }
            if isArtworkPage {
                MotionCoverOverlay(track: player.currentTrack, isPlaying: isPlaying, coverImage: image)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .background {
            if isArtworkPage, let glowColor {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(glowColor.opacity(isPlaying ? 0.45 : 0.25))
                    .scaleEffect(0.92)
                    .offset(y: 18)
                    .blur(radius: 36)
            }
        }
        .scaleEffect(bounceScale)
        .shadow(color: .black.opacity(shadowOpacity), radius: shadowRadius, y: shadowOffset)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: isPlaying)
        .task(id: shouldBounce) { await animateBounce() }
        .onChange(of: reduceMotion) { reduced in
            if reduced { resetBounce() }
        }
    }

    private var shouldBounce: Bool { isArtworkPage && isPlaying && !reduceMotion }
    private var shadowOpacity: Double { isArtworkPage ? (isPlaying ? 0.34 : 0.18) : 0 }
    private var shadowRadius: CGFloat { isArtworkPage ? (isPlaying ? 26 : 14) : 0 }
    private var shadowOffset: CGFloat { isArtworkPage ? (isPlaying ? 15 : 8) : 0 }

    private func resetBounce() {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { bounceScale = 1 }
    }

    private func animateBounce() async {
        resetBounce()
        guard shouldBounce else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.17)) { bounceScale = 1.055 }
        do { try await Task.sleep(for: .milliseconds(170)) }
        catch { return }
        guard !Task.isCancelled else { return }
        if #available(iOS 17, *) {
            withAnimation(.spring(duration: 0.42, bounce: 0.24)) { bounceScale = 1 }
        } else {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.76)) { bounceScale = 1 }
        }
    }
}
#endif
