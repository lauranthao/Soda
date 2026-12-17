import SwiftUI
#if os(iOS)
import UIKit
#endif

#if os(iOS)
// Split from IOSMainWindow.swift (HAo Music 2.0 Phase 5 W2): these helpers
// are internal, not private, because IOSMainWindow still uses ScreenAwake,
// NowPlayingLoginPresenter and MiniPlayerAccessoryModifier, and the
// transition ID / View extension are shared by both files. Only
// IOSMiniPlayerAccessory is private to this file.
enum NowPlayingTransitionID {
    static let surface = "now-playing-surface"
}

/// Surface anchor of the mini player bar, for the mini → full-screen card
/// morph on iOS 16/17: the card grows from this rect.
struct MiniPlayerSurfaceAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Cover artwork anchor of the mini player bar, for the shared-element
/// flight to the full-screen cover.
struct MiniPlayerCoverAnchorKey: PreferenceKey {
    static var defaultValue: Anchor<CGRect>? { nil }
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

/// Keeps the screen awake while the now-playing page is open, when the
/// switch is on. The idle-timer flag is app-wide, so it is applied on
/// appear, cleared on disappear, and re-applied whenever the switch, the
/// page, or the foreground state changes — returning to the foreground
/// re-asserts it in case anything else moved the flag meanwhile.
struct ScreenAwake: ViewModifier {
    let enabled: Bool
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .onAppear { apply(enabled) }
            .onDisappear { apply(false) }
            .onChange(of: enabled) { apply($0) }
            .onChange(of: scenePhase) { phase in
                if phase == .active { apply(enabled) }
            }
    }

    private func apply(_ awake: Bool) {
        UIApplication.shared.isIdleTimerDisabled = awake
    }
}

/// Login requested from the player must be presented by the player itself:
/// the main window is already presenting its full-screen cover on iOS 18+.
/// Keeping this state here also makes cancellation return to the same player.
struct NowPlayingLoginPresenter: ViewModifier {
    @EnvironmentObject private var account: AccountStore
    @State private var showLogin = false

    func body(content: Content) -> some View {
        content
            .environment(\.openLogin, { showLogin = true })
            .sheet(isPresented: $showLogin) {
                AccountLoginSheet(provider: account.provider)
                    .environmentObject(account)
            }
    }
}

// MARK: - Mini player bar for iOS

@available(iOS 26.0, *)
struct MiniPlayerAccessoryModifier: ViewModifier {
    let isActive: Bool
    let transitionNamespace: Namespace.ID
    let colorScheme: ColorScheme

    @ViewBuilder
    func body(content: Content) -> some View {
        if isActive {
            content.tabViewBottomAccessory {
                IOSMiniPlayerAccessory(transitionNamespace: transitionNamespace)
                    // Pin the scheme so the search-active tab environment
                    // doesn't flip the bar's text to white (#31).
                    .environment(\.colorScheme, colorScheme)
            }
        } else {
            content
        }
    }
}

@available(iOS 26.0, *)
private struct IOSMiniPlayerAccessory: View {
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @State private var lastKnownPlacementIsInline: Bool?
    let transitionNamespace: Namespace.ID

    var body: some View {
        IOSMiniPlayerBar(presentation: presentation)
            // Match the complete system accessory, never only its artwork.
            .nowPlayingTransitionSource(in: transitionNamespace)
            .onChange(of: placementIsInline, initial: true) { _, isInline in
                if let isInline { lastKnownPlacementIsInline = isInline }
            }
    }

    private var placementIsInline: Bool? {
        placement.map { $0 == .inline }
    }

    private var presentation: IOSMiniPlayerBar.Presentation {
        NowPlayingPresentationMetrics.shouldUseInlineMiniPlayerLayout(
            placementIsInline: placementIsInline,
            lastKnownPlacementIsInline: lastKnownPlacementIsInline
        ) ? .inlineAccessory : .bottomAccessory
    }
}

extension View {
    @ViewBuilder
    func nowPlayingTransitionSource(in namespace: Namespace.ID) -> some View {
        if #available(iOS 18.0, *) {
            matchedTransitionSource(
                id: NowPlayingTransitionID.surface,
                in: namespace
            )
        } else {
            // Pre-18 slides the full-screen cover up; there is no zoom to
            // pair with.
            self
        }
    }
}

/// Renders mini-player content inside either a system-owned tab accessory or
/// the material-backed compatibility overlay used before iOS 26.
///
/// Do not add a background for `bottomAccessory` or `inlineAccessory`: the
/// tab view owns their Liquid Glass surface and adding another material creates
/// a visibly nested card.
struct IOSMiniPlayerBar: View {
    enum Presentation {
        case bottomAccessory
        case inlineAccessory
        case legacyOverlay

        var isInline: Bool { self == .inlineAccessory }
        var drawsBackground: Bool { self == .legacyOverlay }
    }

    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.miniPlayerMorphProgress) private var morphProgress
    /// Current cover tint (leg 4, item 5): progress line and the
    /// play disc wash take it. Structure and layout are untouched.
    @Environment(\.dynamicArtworkTint) private var dynamicTint
    let presentation: Presentation

    var body: some View {
        playerBarSurface
            .anchorPreference(key: MiniPlayerSurfaceAnchorKey.self, value: .bounds) { $0 }
            .opacity(morphFadeOpacity)
            .simultaneousGesture(expandGesture)
    }

    /// Fades the bar out as the card morph grows from it: fully visible
    /// until the morph is a third done, gone by the time the card covers
    /// the screen. Under Reduce Motion the fade stretches over the whole
    /// morph instead.
    private var morphFadeOpacity: CGFloat {
        let start: CGFloat = reduceMotion ? 0 : 0.67
        return morphSmoothstep((1 - morphProgress - start) / (1 - start))
    }

    @ViewBuilder
    private var playerBarSurface: some View {
        if presentation.drawsBackground {
            content
                // Glass card: material surface, 18pt radius, deeper
                // dark hairline + floating shadow so the bar reads as
                // a solid frosted capsule, not a thin chip.
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(AppDesignTokens.Surface.darkHairline, lineWidth: 0.5)
                }
                .themeShadow(Theme.Shadow.floating)
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 4) {
            // 整条迷你播放器点哪都进播放页（2026-12-06，chen 实测：
            // 整块拆成封面/标题两个小 Button 后，只有封面能点；恢复外层
            // 整块 Button。2026-12-07 chen：歌手名不再是内层 Button，点
            // 歌手名也不跳转，和其他地方一样进播放页）。
            Button(action: showNowPlaying) {
                trackSummary
            }
            .buttonStyle(.plain)
            .accessibilityLabel(nowPlayingAccessibilityLabel)
            .accessibilityHint("打开正在播放")
            .accessibilityIdentifier("mini-player-now-playing")

            if !presentation.isInline {
                Button(action: player.previous) {
                    Image(systemName: "backward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MiniPlayerControlButtonStyle())
                .disabled(player.isFMMode)
                .opacity(player.isFMMode ? 0.35 : 1)
                .accessibilityLabel("上一首")
            }

            Button(action: player.togglePlayPause) {
                Group {
                    if player.isResolving && player.isPlaying {
                        // B2: the URL is still resolving — a spinner over
                        // silence, not a pause glyph that promises sound.
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.primary)
                            .controlSize(.small)
                    } else if #available(iOS 17.0, *) {
                        // symbolEffect is iOS 17+: below that the icon swaps
                        // with no morph, exactly as before.
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .semibold))
                    }
                }
                .foregroundStyle(.primary)
                .background(Circle().fill(dynamicTint?.color.opacity(0.22)
                                          ?? Theme.Surface.hairline))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(MiniPlayerControlButtonStyle())
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

            if !presentation.isInline {
                Button(action: player.next) {
                    Image(systemName: "forward.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(MiniPlayerControlButtonStyle())
                .accessibilityLabel("下一首")
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45),
                   value: dynamicTint?.hex)
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        // A thin progress line along the bottom edge, so the bar shows
        // where the song is without changing its form (30pt cover, 12pt
        // title). Read-only: tapping it does nothing, the full player
        // is where you scrub.
        .overlay(alignment: .bottom) {
            GeometryReader { geo in
                let fraction = player.duration > 0
                    ? min(max(player.clock.progress / player.duration, 0), 1) : 0
                Rectangle()
                    .fill(dynamicTint?.color ?? Color.primary.opacity(0.55))
                    .frame(width: geo.size.width * fraction, height: 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 2)
        }
    }

    /// Cover + title open the player, and so does the artist name
    /// (2026-12-07 chen: no tap-to-artist jump from the mini player).
    /// The whole summary sits inside one outer Button in `content`
    /// (tap anywhere opens the player). The cover keeps the
    /// shared-element anchor for the morph.
    private var trackSummary: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.small) {
            CachedAsyncImage(url: player.currentTrack?.album.picUrl?.resizedImageURL(128))
                .frame(
                    width: artworkSize,
                    height: artworkSize
                )
                .anchorPreference(key: MiniPlayerCoverAnchorKey.self, value: .bounds) { $0 }
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
                .themeShadow(Theme.Shadow.card)

            VStack(alignment: .leading, spacing: metadataSpacing) {
                Text(player.currentTrack?.name ?? "")
                    .font(titleFont)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)

                artistLinks
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .contentShape(Rectangle())
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// One plain name per credited artist (" / "-separated), same
    /// size and colour as before — no navigation (2026-12-07 chen:
    /// no tap-to-artist jump from the mini player; tapping a name
    /// opens the player like the rest of the bar).
    @ViewBuilder
    private var artistLinks: some View {
        if let track = player.currentTrack {
            let artists = track.artists.filter { $0.id != 0 && !$0.name.isEmpty }
            if artists.isEmpty {
                if !track.artistNames.isEmpty {
                    Text(track.artistNames)
                        .font(artistFont)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(Array(artists.enumerated()), id: \.offset) { index, artist in
                        if index > 0 {
                            Text(" / ")
                        }
                        Text(artist.name)
                    }
                }
                .font(artistFont)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
        }
    }

    /// Artwork size: 30pt (chen 2026-12-02: the 44pt cover was too big —
    /// Apple Music's mini player uses a 30pt cover in a 48pt bar).
    /// Corner radius 7.
    private var artworkSize: CGFloat {
        30
    }

    /// Title / artist sizes, measured off chen's reference screenshot
    /// (2026-12-02: Apple Music mini player, 1260px wide @3x — title ink
    /// 33px = 11pt, artist ink 29px = 9.7pt, so ~12pt / ~11pt fonts):
    /// the 15pt / 12pt pair was too big next to the 30pt cover.
    private var titleFont: Font {
        presentation.isInline
            ? Theme.Typography.badge.weight(.semibold)
            : .system(size: 12, weight: .semibold)
    }

    private var artistFont: Font {
        Theme.Typography.badge
    }

    private var metadataSpacing: CGFloat {
        Theme.Spacing.micro
    }

    private var nowPlayingAccessibilityLabel: String {
        let title = player.currentTrack?.name ?? String(localized: "正在播放")
        guard let artist = player.currentTrack?.artistNames, !artist.isEmpty else {
            return title
        }
        return "\(title)，\(artist)"
    }

    private var expandGesture: some Gesture {
        DragGesture(minimumDistance: 8)
            .onEnded { value in
                // No drag-to-expand under Reduce Motion: the morph is a
                // fade there, and a swipe must not trigger it. Tap still
                // opens the player.
                guard !reduceMotion else { return }
                guard NowPlayingPresentationMetrics.shouldExpandFromMiniPlayer(
                    translation: value.translation.height,
                    predictedTranslation: value.predictedEndTranslation.height
                ) else { return }
                showNowPlaying()
            }
    }

    private func showNowPlaying() {
        player.showNowPlaying = true
    }
}

/// Press feedback for the mini player's play / next buttons: shrink to
/// 0.92 and fade to 0.62 while held. Press spring 0.23s, release 0.22s.
private struct MiniPlayerControlButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.62 : 1.0)
            .animation(
                configuration.isPressed
                    ? .spring(response: 0.23, dampingFraction: 0.7)
                    : .spring(response: 0.22, dampingFraction: 0.7),
                value: configuration.isPressed
            )
    }
}

/// Smoothstep used by the mini bar's morph fade: eases a 0…1 progress
/// into a 0…1 opacity with zero slope at both ends.
private func morphSmoothstep(_ x: CGFloat) -> CGFloat {
    let t = min(max(x, 0), 1)
    return t * t * (3 - 2 * t)
}

#endif
