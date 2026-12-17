import AVKit
import SwiftUI
import Combine
#if os(iOS)
import MediaPlayer
#endif

/// Phase 3 (0.2.0): transport + secondary controls — moved out of
/// `NowPlayingView.swift` (`controls()` became `NowPlayingControlsView`;
/// `circleButton` became `NowPlayingCircleButton`, shared with the
/// landscape utility row). No behavior change: the controls read the
/// single `PlayerService` / `MusicAccountManager` from the environment;
/// no playback state was duplicated.
/// `ScrubberLane` (in `PlayerBar`) was checked and NOT reused: it is the
/// macOS bar's scrubber; the player keeps its own white-on-dark
/// `NowPlayingScrubber`.
struct NowPlayingControlsView: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: MusicAccountManager

    var body: some View {
        VStack(spacing: Theme.Spacing.component) {
            transportRow
            #if os(iOS)
            // Phase 2: volume is back on the now-playing page (chen
            // 2026-12-03, per the task book) — under the transport,
            // where Apple Music puts it.
            NowPlayingVolumeRow()
            #endif
        }
    }

    /// The transport row (shuffle / prev / play / next / AirPlay /
    /// repeat), kept as its own view so the volume row below it stays a
    /// separate concern.
    private var transportRow: some View {
        // Equal-width slots so the row always fits the screen: fixed-size
        // buttons in a plain HStack summed wider than a phone (≈430pt with
        // the like button on macOS), overflowing the layout and shoving the
        // overlays and metadata off the right edge. `maxWidth: .infinity`
        // per control makes the row scale to any width instead.
        HStack(spacing: 0) {
            #if os(macOS)
            // The like slot stays even when the track is briefly unavailable:
            // adding or removing it re-divides the equal-width row, which made
            // every other control jump sideways during a track change.
            // macOS-only: on iOS the like lives in the title row
            // (trackMetaView), so the transport keeps shuffle / prev / play /
            // next / AirPlay / repeat.
            Group {
                if let track = player.currentTrack {
                    let liked = account.isLiked(track.id)
                    NowPlayingCircleButton(
                        icon: liked ? "heart.fill" : "heart",
                        size: 22, tint: liked ? Theme.accentText : nil, press: .standard
                    ) {
                        Task { await account.toggleLike(trackID: track.id) }
                    }
                    .accessibilityLabel(liked ? "取消喜欢" : "喜欢")
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
            }
            .frame(maxWidth: .infinity)
            #endif

            if player.isFMMode {
                NowPlayingCircleButton(icon: "trash", size: 18, diameter: 48, press: .standard) {
                    player.fmTrash()
                }
                .accessibilityLabel("不喜欢")
                .frame(maxWidth: .infinity)
            } else {
                // All three queue orders on the one button; the cycle skips
                // AutoMix wherever it could do nothing (AutoMix off, order
                // off), so this row keeps its present width and its two-state
                // behaviour there — as it does on iOS, which has no AutoMix at
                // all. Only the three values below differ per platform.
                NowPlayingCircleButton(
                    icon: queueOrderIcon, size: 18, diameter: 48,
                    tint: queueOrderIsActive ? Theme.accentText : nil, press: .standard,
                    action: cycleQueueOrder
                )
                #if os(macOS)
                .accessibilityLabel(player.queueOrder.controlHelp)
                #else
                .accessibilityLabel("随机播放")
                .accessibilityAddTraits(player.shuffleEnabled ? .isSelected : [])
                #endif
                .frame(maxWidth: .infinity)
                NowPlayingCircleButton(icon: "backward.fill", size: 30, diameter: 72, press: .skip) {
                    player.previous()
                }
                .accessibilityLabel("上一首")
                .frame(maxWidth: .infinity)
            }

            playPauseButton()
                .frame(maxWidth: .infinity)

            NowPlayingCircleButton(icon: "forward.fill", size: 30, diameter: 72, press: .skip) {
                player.next()
            }
            .accessibilityLabel("下一首")
            .frame(maxWidth: .infinity)

            RoutePickerButton(diameter: 48, glyphSize: 20)
                .frame(maxWidth: .infinity)

            if player.isFMMode {
                Image(systemName: "wave.3.right.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.OnDark.secondary)
                    .frame(width: 44, height: 44)
                    .frame(maxWidth: .infinity)
            } else {
                NowPlayingCircleButton(
                    icon: player.repeatMode == .one ? "repeat.1" : "repeat",
                    size: 18, diameter: 48,
                    tint: player.repeatMode != .off ? Theme.accentText : nil, press: .standard
                ) {
                    player.cycleRepeatMode()
                }
                .accessibilityLabel("循环播放")
                .accessibilityValue(repeatModeAccessibilityValue)
                .frame(maxWidth: .infinity)
            }
        }
        .accessibilityIdentifier("nowPlayingTransport")
    }

    /// The one transport's play/pause: a bare white triangle, no circle,
    /// matching `CompactTransportControls` (44pt glyph, 80pt target).
    /// Round 3: the glyph morphs play↔pause on iOS 17+ (opacity
    /// crossfade below), and the press is the transport style.
    private func playPauseButton(diameter: CGFloat = 80, glyphSize: CGFloat = 44) -> some View {
        Button {
            player.togglePlayPause()
        } label: {
            if isShowingResolveSpinner(player) {
                ResolveSpinner(diameter: diameter)
            } else {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: glyphSize, weight: .bold))
                    .foregroundStyle(.white)
                    .modifier(PlayPauseSymbolEffect())
                    .frame(width: diameter, height: diameter)
            }
        }
        .buttonStyle(TransportPressButtonStyle())
        .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
    }

    private var queueOrderIcon: String {
        #if os(macOS)
        player.queueOrder.symbolName
        #else
        "shuffle"
        #endif
    }

    /// Spoken state of the repeat button, which cycles three modes.
    private var repeatModeAccessibilityValue: Text {
        switch player.repeatMode {
        case .off: return Text("不循环")
        case .all: return Text("列表循环")
        case .one: return Text("单曲循环")
        }
    }

    private var queueOrderIsActive: Bool {
        #if os(macOS)
        player.queueOrder != .listed
        #else
        player.shuffleEnabled
        #endif
    }

    private func cycleQueueOrder() {
        #if os(macOS)
        player.cycleQueueOrder()
        #else
        player.toggleShuffle()
        #endif
    }
}

#if os(iOS)
/// Phase 2 (0.3.0): the player volume row — speaker icons around the
/// SYSTEM volume slider. It used to bind a SwiftUI Slider to
/// `player.volume` (AVPlayer, player-local), which only scaled the
/// app's own output: the hardware buttons and Control Center moved a
/// different volume, so the row never felt like the phone's volume
/// (2026-12-06, chen: 播放页音量为什么不是真实的手机音量 — 是弄不了
/// 吗: 能弄). `MPVolumeView` is the only public API that moves the
/// device volume; its slider tracks the system level live (hardware
/// buttons included) and dragging it changes the real volume without
/// the system HUD. The route button is hidden — AirPlay lives in the
/// transport row's own button. iOS only: the macOS player keeps its
/// own volume handling. The page is forced dark, so the row is
/// white-on-dark like the rest of the transport.
struct NowPlayingVolumeRow: View {
    /// The volume control carries the AirPlay route picker at the
    /// row's end: the paged player puts it here so the old
    /// secondary row (lyrics / AirPlay / queue) can become the page
    /// selector. Classic keeps it off — its transport row already has
    /// the route button.
    var showsAirPlay: Bool = false
    /// Apple Mode (Coda rhythm): 12pt spacing, a single 13pt speaker
    /// icon, white 0.6 — no right icon. Other modes keep 10pt spacing,
    /// caption icons on both ends and white 0.68.
    var appleStyle: Bool = false

    var body: some View {
        // Volume control:
        // 10pt spacing, caption-sized speaker icons, the slider stretched
        // to fill at a fixed 32pt height with layout priority, the bare
        // route picker at the end, the whole row white at 0.62.
        HStack(spacing: appleStyle ? 12 : 10) {
            Image(systemName: "speaker.fill")
                .font(appleStyle ? .system(size: 13) : .caption2)
                .accessibilityHidden(true)
            SystemVolumeSlider()
                .frame(maxWidth: .infinity)
                .frame(height: 32)
                .layoutPriority(1)
                .accessibilityLabel("音量")
            if !appleStyle {
                Image(systemName: "speaker.wave.3.fill")
                    .font(.caption)
                    .accessibilityHidden(true)
            }
            if showsAirPlay {
                BareRoutePicker()
                    .frame(width: 44, height: 44)
            }
        }
        .foregroundStyle(Theme.OnDark.tertiary)
    }
}

/// The bare system route picker (`AudioRoutePicker`) — no circle
/// background (that belongs to the transport row's `RoutePickerButton`),
/// white glyph, accent while routed elsewhere. Shared by the volume row
/// (its end) and 苹果模式 (its bottom row).
struct BareRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor(Theme.accent)
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = .white
        uiView.activeTintColor = UIColor(Theme.accent)
    }
}

/// MPVolumeView leaves side insets
/// around its slider; the subclass makes the slider span the full bounds.
private final class AlignedSystemVolumeView: MPVolumeView {
    override func volumeSliderRect(forBounds bounds: CGRect) -> CGRect {
        bounds
    }
}

/// `MPVolumeView` in SwiftUI: no route button, white slider to match
/// the forced-dark player page. The slider is MPVolumeView's own
/// UISlider subview — tint it directly (minimum/maximum track +
/// thumb); the view keeps the slider's value in sync with the system
/// volume itself, including hardware-button changes.
///
/// Sizing is fixed (`SystemVolumeSlider`): MPVolumeView has no useful
/// intrinsic size, so without an
/// explicit frame + `sizeThatFits` SwiftUI lays the row out at whatever
/// height the speaker icons happen to give it and the thumb clips (the
/// classic row has no 44pt AirPlay button to stretch it). The 200x32
/// starting frame and the proposal-driven `sizeThatFits` pin the slider
/// to a 32pt-tall row; the view-level `tintColor = .white` is the
/// styling, and `styleSlider` keeps HAo's explicit maximum-track
/// (white 0.3, matching the scrubber's 0.25 track) so the unfilled
/// part stays dim on the dark page instead of the system default grey.
private struct SystemVolumeSlider: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let view = AlignedSystemVolumeView(
            frame: CGRect(x: 0, y: 0, width: 200, height: 32)
        )
        view.backgroundColor = .clear
        view.showsVolumeSlider = true
        view.showsRouteButton = false
        view.tintColor = .white
        styleSlider(in: view)
        return view
    }

    func updateUIView(_ view: MPVolumeView, context: Context) {
        view.showsVolumeSlider = true
        view.showsRouteButton = false
        view.tintColor = .white
        styleSlider(in: view)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        uiView: MPVolumeView,
        context: Context
    ) -> CGSize? {
        CGSize(
            width: proposal.width ?? 200,
            height: proposal.height ?? 32
        )
    }

    private func styleSlider(in view: MPVolumeView) {
        guard let slider = view.subviews.first(where: { $0 is UISlider }) as? UISlider else { return }
        slider.minimumTrackTintColor = .white
        slider.maximumTrackTintColor = UIColor.white.withAlphaComponent(0.35)
        slider.thumbTintColor = .white
    }
}
#endif

/// B2: whether the play/pause slot should show a resolving spinner —
/// the URL is still resolving while the player already claims to be
/// playing, so a pause glyph would promise sound over silence. iOS
/// only: the macOS service has no resolve flag.
/// @MainActor: PlayerService is MainActor-isolated; a file-private free
/// function is a nonisolated context and cannot read its properties
/// (Bitrise #83: main actor-isolated property cannot be referenced
/// from a nonisolated context).
@MainActor
func isShowingResolveSpinner(_ player: PlayerService) -> Bool {
    #if os(iOS)
    player.isResolving && player.isPlaying
    #else
    false
    #endif
}

/// B2: the resolving spinner — a white circular indicator in the
/// play/pause slot.
struct ResolveSpinner: View {
    var diameter: CGFloat = 80

    var body: some View {
        ProgressView()
            .progressViewStyle(.circular)
            .tint(.white)
            .controlSize(.large)
            .frame(width: diameter, height: diameter)
    }
}

/// The round transport button (classic / compact / minimal rows and the
/// landscape utility row): a 44pt+ hit target with the round-3 press
/// feedback (`TransportPressButtonStyle`).
struct NowPlayingCircleButton: View {
    var icon: String
    var size: CGFloat
    var diameter: CGFloat = 44
    var tint: Color? = nil
    var press: TransportPress = .legacy
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(tint ?? Theme.OnDark.primary)
                .frame(width: diameter, height: diameter)
                // Round 2 leg 4: the small transport buttons
                // (shuffle / repeat / trash, 48pt) sit on a glass
                // disc; prev/next (72pt) and play stay bare
                // triangles, as designed.
                .background {
                    if diameter <= 48 {
                        Circle().fill(Theme.Surface.onDarkGlassFill)
                            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                            .themeShadow(Theme.Shadow.cover)
                            .padding(Theme.Spacing.tight)
                    }
                }
        }
        .buttonStyle(TransportPressButtonStyle(variant: press))
    }
}

#if os(iOS)
/// Which press treatment a transport-row button gets. `.legacy`
/// reproduces the old `.pressable` exactly (scale 0.90 / opacity 0.70,
/// quick) for the buttons this leg does not own; `.standard` /
/// `.skip` are the round-3 transport values.
enum TransportPress {
    case legacy
    case standard
    case skip
}

/// Round-3 press feedback for the three transport rows (classic,
/// compact, minimal): press shrinks to 0.92 and fades to 0.62; the
/// press-in spring answers in 0.23s, the release spring in 0.22s with
/// a bouncy damping so the button springs back on tap. Prev/next
/// (`.skip`) shrink further to 0.84 and bloom a white ring around the
/// glyph while pressed.
struct TransportPressButtonStyle: ButtonStyle {
    var variant: TransportPress = .standard

    func makeBody(configuration: Configuration) -> some View {
        let isPressed = configuration.isPressed
        let scale: CGFloat = {
            switch variant {
            case .legacy: return isPressed ? 0.90 : 1
            case .standard: return isPressed ? 0.92 : 1
            case .skip: return isPressed ? 0.84 : 1
            }
        }()
        let opacity: Double = {
            switch variant {
            case .legacy: return isPressed ? 0.7 : 1
            case .standard, .skip: return isPressed ? 0.62 : 1
            }
        }()
        configuration.label
            .scaleEffect(scale)
            .opacity(opacity)
            .overlay {
                if variant == .skip {
                    Circle()
                        .stroke(.white.opacity(isPressed ? 0.55 : 0), lineWidth: 1.5)
                        .frame(width: 56, height: 56)
                        .scaleEffect(isPressed ? 1.18 : 0.9)
                }
            }
            .animation(pressAnimation(isPressed: isPressed), value: isPressed)
    }

    private func pressAnimation(isPressed: Bool) -> Animation {
        if variant == .legacy { return AppAnimation.quick }
        if isPressed {
            return .spring(response: 0.23, dampingFraction: 1)
        }
        return .spring(response: 0.22, dampingFraction: 0.55)
    }
}

/// Play/pause morph: on iOS 17+ the glyph deforms from play to pause
/// (and back) instead of crossfading; below iOS 17 / macOS 14 the
/// existing opacity crossfade stays. `symbolEffect` has no earlier
/// deployment, so the gate is load-bearing — do not drop it.
struct PlayPauseSymbolEffect: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 17, macOS 14, *) {
            content.contentTransition(.symbolEffect(.replace))
        } else {
            content.contentTransition(.opacity)
        }
    }
}

/// End-of-track haptic for the scrubber: one light impact when a drag
/// reaches either end. `sensoryFeedback` is iOS 17+ / macOS 14+; older
/// systems keep the overshoot spring-back with no haptic.
struct ScrubEndFeedback: ViewModifier {
    let trigger: Int

    func body(content: Content) -> some View {
        if #available(iOS 17, macOS 14, *) {
            content.sensoryFeedback(.impact(weight: .light), trigger: trigger)
        } else {
            content
        }
    }
}

struct CompactTransportControls: View {
    @EnvironmentObject private var player: PlayerService

    var body: some View {
        // Round 3: each button carries its own press style (prev/next
        // bloom a white ring, play/pause morphs on iOS 17+) instead of
        // the shared `.pressable` — this row is also the vinyl and
        // minimal transport, so the treatment rides along there.
        HStack(spacing: 0) {
            Button(action: player.isFMMode ? player.fmTrash : player.previous) {
                Image(systemName: player.isFMMode ? "trash" : "backward.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 72)
            }
            .buttonStyle(TransportPressButtonStyle(variant: .skip))
            .accessibilityLabel(player.isFMMode ? "不喜欢" : "上一首")

            Button(action: player.togglePlayPause) {
                if isShowingResolveSpinner(player) {
                    ResolveSpinner(diameter: 80)
                } else {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 44, weight: .bold))
                        .modifier(PlayPauseSymbolEffect())
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
            }
            .buttonStyle(TransportPressButtonStyle())
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")

            Button(action: player.next) {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 72)
            }
            .buttonStyle(TransportPressButtonStyle(variant: .skip))
            .accessibilityLabel("下一首")
        }
        .foregroundStyle(.white)
    }
}

struct MinimalTransportControls: View {
    @EnvironmentObject private var player: PlayerService
    let backdrop: ArtworkColors
    @Binding var showQueue: Bool
    let onOpenDestination: (Destination) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button {
                showQueue = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 19, weight: .semibold))
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
            }
            .accessibilityLabel("播放列表")
            .accessibilityIdentifier("immersivePlaylistButton")

            // The one transport: bare triangles, no circles.
            CompactTransportControls()

            playbackModeButton
                .frame(width: 44)
        }
        .foregroundStyle(.white)
        .buttonStyle(.pressable)
        .sheet(isPresented: $showQueue) {
            queueSheet
                .modifier(OfflinePlaybackAlert(player: player, onDownloads: {
                    showQueue = false
                    onOpenDestination(.downloaded)
                }, enabled: showQueue && player.showNowPlaying))
                .modifier(MeteredDownloadAlert(enabled: showQueue && player.showNowPlaying))
        }
    }

    @ViewBuilder
    private var queueSheet: some View {
        if #available(iOS 16.4, *) {
            IOSPlaybackQueueView(backdrop: backdrop)
                .sheetChrome(detents: [.medium])
                .presentationBackgroundInteraction(.enabled)
        } else {
            IOSPlaybackQueueView(backdrop: backdrop)
                .sheetChrome(detents: [.medium])
        }
    }

    @ViewBuilder
    private var playbackModeButton: some View {
        if player.isFMMode {
            Color.clear
                .frame(width: 44, height: 44)
        } else {
            Button(action: player.cyclePlaybackMode) {
                Image(systemName: playbackModeIcon)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(playbackModeTint)
                    .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            }
            // Round 3: the mode toggle keeps its tint-as-selected-state
            // and gains the transport press feedback (was `.plain`, i.e.
            // no feedback at all).
            .buttonStyle(TransportPressButtonStyle())
            .accessibilityLabel(playbackModeLabel)
        }
    }

    private var playbackModeIcon: String {
        if player.shuffleEnabled { return "shuffle" }
        switch player.repeatMode {
        case .off: return "repeat"
        case .all: return "repeat"
        case .one: return "repeat.1"
        }
    }

    private var playbackModeTint: Color {
        (player.shuffleEnabled || player.repeatMode != .off)
            ? Theme.accent
            : .white.opacity(0.88)
    }

    private var playbackModeLabel: LocalizedStringKey {
        if player.shuffleEnabled { return "随机播放" }
        switch player.repeatMode {
        case .off: return "顺序播放"
        case .all: return "列表循环"
        case .one: return "单曲循环"
        }
    }
}

#endif

/// The chorus marker on a scrubber, round 2 leg 4: one shared
/// drawing for both scrubbers (the regular modes'
/// `NowPlayingScrubber` and Apple Mode's `CodaScrubber`), so the
/// climax dot can never drift between modes — accent core, white
/// ring, soft accent halo so it reads on bright artwork too.
/// Tap/drag to it to jump straight to the climax.
struct ChorusMarker: View {
    var body: some View {
        ZStack {
            Circle()
                .fill(Theme.accentText.opacity(0.28))
                .frame(width: 17, height: 17)
            Circle()
                .fill(Theme.accentText)
                .frame(width: 9, height: 9)
                .overlay(Circle().stroke(.white, lineWidth: 1.5))
                .themeShadow(Theme.Shadow.text)
        }
        .frame(width: 17, height: 17)
        .accessibilityLabel("高潮")
    }
}

struct NowPlayingScrubber: View {
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var clock = PlayerService.shared.clock

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var dragProgress: Double = 0
    /// Visual overshoot past either end while dragging, capped at 18pt;
    /// springs back to the end on release. The seek value itself stays
    /// clamped to the track.
    @State private var overshoot: CGFloat = 0
    /// Whether the drag is currently sitting on an end, so the end
    /// haptic fires once per arrival instead of every frame.
    @State private var atEnd = false
    /// Increments each time a drag arrives at an end; drives the
    /// (iOS 17+ only) haptic.
    @State private var endFeedbackTrigger = 0
    @State private var lastScrubTick = -1

    /// Apple Mode: the reference bar is a ~3pt hairline with the knob
    /// always visible; every other mode keeps the 7pt bar and the
    /// hover/drag-only knob.
    var restBarHeight: CGFloat = 7
    var showsThumbAtRest: Bool = false
    /// Apple Mode: the quality badge sits centered on the time row
    /// (elapsed left, badge center, remaining right), like the
    /// reference. Other modes keep the plain elapsed / remaining row.
    var centerAccessory: (() -> AnyView)? = nil

    private var fraction: Double {
        guard player.duration > 0 else { return 0 }
        let value = isDragging ? dragProgress : clock.progress
        return min(max(value / player.duration, 0), 1)
    }

    /// Bar thickness: a 7pt hairline at rest, 13pt while scrubbing.
    /// Apple Mode passes a 3pt rest bar — the reference's hairline.
    private var barHeight: CGFloat { isDragging ? 13 : restBarHeight }

    var body: some View {
        VStack(spacing: Theme.Spacing.tight) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(.white.opacity(0.28))
                        .frame(height: barHeight)
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [.white.opacity(isDragging ? 1.0 : 0.85),
                                         .white.opacity(isDragging ? 0.92 : 0.62)],
                                startPoint: .leading, endPoint: .trailing)
                        )
                        .frame(width: max(barHeight, width * fraction + max(overshoot, 0)), height: barHeight)
                        .shadow(color: .white.opacity(isDragging ? 0.35 : 0),
                                radius: isDragging ? 8 : 0)
                    if let chorus = player.chorusTime, player.duration > 0 {
                        ChorusMarker()
                            .offset(x: width * min(max(chorus / player.duration, 0), 1) - 8.5)
                    }
                    Circle()
                        .fill(.white)
                        .frame(width: thumbDiameter, height: thumbDiameter)
                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.text)
                        .offset(x: width * fraction - thumbDiameter / 2 + overshoot)
                        .opacity(showsThumbAtRest || isHovering || isDragging ? 1 : 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard player.duration > 0 else { return }
                            isDragging = true
                            player.isScrubbing = true
                            let rawX = value.location.x
                            let clamped = min(max(rawX / width, 0), 1)
                            dragProgress = clamped * player.duration
                            // Selection click on each 10-second mark
                            // crossed while scrubbing.
                            let tick = Int(dragProgress / 10)
                            if tick != lastScrubTick {
                                if lastScrubTick >= 0 { Haptics.selection() }
                                lastScrubTick = tick
                            }
                            // Past either end the bar stretches with the
                            // finger, damped, up to 18pt — never further.
                            if rawX < 0 {
                                overshoot = max(rawX * 0.25, -18)
                            } else if rawX > width {
                                overshoot = min((rawX - width) * 0.25, 18)
                            } else {
                                overshoot = 0
                            }
                            let reachedEnd = clamped == 0 || clamped == 1
                            if reachedEnd, !atEnd {
                                endFeedbackTrigger += 1
                            }
                            atEnd = reachedEnd
                        }
                        .onEnded { _ in
                            isDragging = false
                            // R4: clear the scrub flag BEFORE seeking —
                            // seek(to:) skips persistState while scrubbing,
                            // so the drag-end seek must run after the flag
                            // clears or the final position is never saved.
                            player.isScrubbing = false
                            player.seek(to: dragProgress)
                            atEnd = false
                            // Spring the overshoot back to the end.
                            withAnimation(AppAnimation.spring) {
                                overshoot = 0
                            }
                        }
                )
                .animation(AppAnimation.spring, value: isDragging)
            }
            .frame(height: 14)
            .onHover { hovering in
                withAnimation(AppAnimation.quick) { isHovering = hovering }
            }

            HStack {
                Text(Formatters.duration(isDragging ? dragProgress : clock.progress))
                Spacer()
                if let centerAccessory {
                    centerAccessory()
                    Spacer()
                }
                // Apple Music shows the time left on the right, not the
                // total: the remaining time, with a minus sign, tracking
                // the drag position while scrubbing.
                Text(remainingLabel)
            }
            .font(Theme.Typography.badge.monospacedDigit())
            // While dragging the times brighten and drop 4pt.
            .foregroundStyle(isDragging ? .white : Theme.OnDark.secondary)
            .offset(y: isDragging ? 4 : 0)
            .animation(AppAnimation.spring, value: isDragging)
        }
        // The whole bar widens 1.025x while dragging.
        .scaleEffect(x: isDragging ? 1.025 : 1, y: 1)
        .animation(AppAnimation.spring, value: isDragging)
        .modifier(ScrubEndFeedback(trigger: endFeedbackTrigger))
        // A track change mid-drag cancels the drag: the old song's
        // scale must never seek into the new song, and a gesture
        // interrupted by a call or a sheet must not leave the scrub
        // flag stuck (which would freeze the clock, the lyric cursor
        // and progress persistence). Single-parameter onChange: the
        // two-parameter form is iOS 17+ only.
        .onChange(of: player.currentTrack) { _ in resetDrag() }
        .onDisappear { resetDrag() }
    }

    private func resetDrag() {
        isDragging = false
        dragProgress = 0
        overshoot = 0
        atEnd = false
        lastScrubTick = -1
        player.isScrubbing = false
    }

    /// The time left ("-1:23"): the total minus the shown position (the
    /// drag position while scrubbing), never below zero; no minus sign
    /// when there is no track.
    private var remainingLabel: String {
        let shown = isDragging ? dragProgress : clock.progress
        guard player.duration > 0 else { return Formatters.duration(0) }
        return "-" + Formatters.duration(max(0, player.duration - shown))
    }

    private var thumbDiameter: CGFloat {
        isDragging ? 14 : (isHovering ? 12 : 11)
    }
}

// MARK: - Apple Mode controls (Coda player port)
//
// Apple Mode uses Coda's player controls (metrics, scrubber,
// 5-button transport, volume rhythm) instead of the shared HAoMusic
// controls — the other modes keep their own controls untouched.

/// Slider dimensions shared by the Apple Mode controls.
struct AppleControlMetrics {
    let scale: CGFloat
    init(width: CGFloat) { scale = min(1.15, max(0.95, width / 356)) }
    init(scale: CGFloat) { self.scale = scale }
    var progressHeight: CGFloat { 52 * scale }
    var progressGap: CGFloat { 24 * scale }
    var transportHeight: CGFloat { 82 * scale }
    var transportGap: CGFloat { 36 * scale }
    var volumeHeight: CGFloat { 32 * scale }
    var utilityGap: CGFloat { 4 * scale }
    var utilityHeight: CGFloat { 50 * scale }
    var trackHeight: CGFloat { 7 * scale }
    var totalHeight: CGFloat { 280 * scale }
}

enum CodaSliderStyle {
    static let trackHeight: CGFloat = 5
    static let trackOpacity: Double = 0.25
    static let draggingThumbDiameter: CGFloat = 13
    static let hoveringThumbDiameter: CGFloat = 11
    static let thumbShadowOpacity: Double = 0.3
    static let thumbShadowRadius: CGFloat = 2
    static let thumbShadowOffset: CGFloat = 1
}

/// Shared drawing for the Apple Mode slider: capsule track + fill +
/// thumb (drag/hover only).
struct CodaSliderRail: View {
    var fraction: Double
    var fillColor: Color = .white
    var trackColor: Color = .white.opacity(CodaSliderStyle.trackOpacity)
    var trackHeight: CGFloat = CodaSliderStyle.trackHeight
    var thumbDiameter: CGFloat = CodaSliderStyle.draggingThumbDiameter
    var showsThumb = false

    var body: some View {
        GeometryReader { geometry in
            let length = max(0, geometry.size.width)
            let value = fraction.isFinite ? min(max(fraction, 0), 1) : 0
            let filledLength = length * value
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)
                    .frame(width: length, height: trackHeight)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [fillColor, fillColor.opacity(0.82)],
                            startPoint: .leading, endPoint: .trailing)
                    )
                    .frame(width: filledLength, height: trackHeight)
                    .opacity(value > 0 ? 1 : 0)
                Circle()
                    .fill(.white)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .animation(.spring(response: 0.24, dampingFraction: 0.72), value: thumbDiameter)
                    .shadow(color: .black.opacity(CodaSliderStyle.thumbShadowOpacity),
                            radius: CodaSliderStyle.thumbShadowRadius,
                            y: CodaSliderStyle.thumbShadowOffset)
                    .offset(x: filledLength - thumbDiameter / 2)
                    .opacity(showsThumb ? 1 : 0)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityHidden(true)
    }
}

/// Shared rail, hit testing and drag mapping for the Apple Mode
/// slider. The thumb shows only while dragging or hovering.
struct CodaSlider: View {
    var fraction: Double
    var fillColor: Color = .white
    var trackColor: Color = .white.opacity(CodaSliderStyle.trackOpacity)
    var trackHeight: CGFloat = CodaSliderStyle.trackHeight
    var onChanged: (Double) -> Void
    var onEnded: (Double) -> Void = { _ in }
    var onCancelled: () -> Void = { }

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var acceptedGesture = false
    @GestureState private var gestureIsActive = false

    var body: some View {
        GeometryReader { geometry in
            CodaSliderRail(
                fraction: fraction, fillColor: fillColor, trackColor: trackColor,
                trackHeight: trackHeight,
                thumbDiameter: isDragging ? CodaSliderStyle.draggingThumbDiameter
                    : CodaSliderStyle.hoveringThumbDiameter,
                showsThumb: isDragging || isHovering
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($gestureIsActive) { _, active, _ in active = true }
                    .onChanged { value in
                        guard acceptedGesture || CGRect(origin: .zero, size: geometry.size)
                            .contains(value.startLocation),
                              let fraction = fraction(at: value.location, size: geometry.size) else { return }
                        acceptedGesture = true
                        isDragging = true
                        onChanged(fraction)
                    }
                    .onEnded { value in
                        if acceptedGesture, let fraction = fraction(at: value.location, size: geometry.size) {
                            onEnded(fraction)
                        }
                        isDragging = false
                        acceptedGesture = false
                    }
            )
        }
        .onHover { isHovering = $0 }
        .onChange(of: gestureIsActive) { active in
            guard !active else { return }
            DispatchQueue.main.async {
                guard !gestureIsActive else { return }
                if acceptedGesture { onCancelled() }
                acceptedGesture = false
                isDragging = false
            }
        }
        .onDisappear {
            if acceptedGesture { onCancelled() }
            acceptedGesture = false
            isDragging = false
        }
    }

    private func fraction(at point: CGPoint, size: CGSize) -> Double? {
        let length = size.width
        let position = point.x
        guard length.isFinite, length > 0, position.isFinite else { return nil }
        return Double(min(max(position / length, 0), 1))
    }
}

/// Apple Mode scrubber: reads the engine clock on the display
/// schedule (TimelineView) without publishing per-frame updates;
/// the quality badge sits centered on the time row via
/// centerAccessory (elapsed left, badge center, remaining right).
struct CodaScrubber: View {
    var showsRemainingTime = true
    var rowHeight: CGFloat = 52
    var trackHeight: CGFloat = CodaSliderStyle.trackHeight
    var tint: Color = .white
    var centerAccessory: (() -> AnyView)? = nil
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var clock = PlayerService.shared.clock
    @ObservedObject private var windowVisibility = MainWindowVisibility.shared
    @Environment(\.scenePhase) private var scenePhase

    @State private var isDragging = false
    @State private var dragProgress: Double = 0
    @State private var dragDuration: TimeInterval = 0
    @State private var dragTrackID: Int?
    @State private var cancelledDuringGesture = false

    private var updatesContinuously: Bool {
        player.isPlaying && !player.isBuffering && !isDragging
            && windowVisibility.isVisible && scenePhase != .background
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !updatesContinuously)) { _ in
            let duration = isDragging ? dragDuration : player.duration
            let position = isDragging ? dragProgress : player.livePlaybackTime
            let elapsed = position.isFinite ? max(position, 0) : clock.progress
            let fraction = duration.isFinite && duration > 0 ? min(elapsed / duration, 1) : 0
            scrubber(fraction: fraction, elapsed: elapsed)
        }
        .frame(height: rowHeight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("nowPlayingProgress")
        .onChange(of: player.currentTrack?.id) { _ in
            if isDragging {
                cancelledDuringGesture = true
                cancelScrubbing()
            }
        }
        .onDisappear { cancelScrubbing() }
    }

    private func scrubber(fraction: Double, elapsed: TimeInterval) -> some View {
        GeometryReader { geo in
            VStack(spacing: 5) {
                CodaSlider(fraction: fraction, fillColor: tint,
                           trackColor: tint.opacity(CodaSliderStyle.trackOpacity),
                           trackHeight: trackHeight, onChanged: { value in
                    guard !cancelledDuringGesture else { return }
                    if !isDragging {
                        guard player.duration.isFinite, player.duration > 0 else { return }
                        dragDuration = player.duration
                        dragTrackID = player.currentTrack?.id
                        isDragging = true
                        player.isScrubbing = true
                    }
                    guard dragTrackID == player.currentTrack?.id else {
                        cancelledDuringGesture = true
                        cancelScrubbing()
                        return
                    }
                    dragProgress = value * dragDuration
                }, onEnded: { value in
                    if isDragging, dragTrackID == player.currentTrack?.id {
                        player.seek(to: value * dragDuration)
                    }
                    cancelScrubbing()
                    cancelledDuringGesture = false
                }, onCancelled: {
                    cancelScrubbing()
                    cancelledDuringGesture = false
                })
                .frame(height: 24)
                .overlay(alignment: .leading) {
                    // Chorus marker: the shared drawing, identical
                    // to the other scrubber's.
                    if let chorus = player.chorusTime, player.duration > 0 {
                        ChorusMarker()
                            .offset(x: geo.size.width * min(max(chorus / player.duration, 0), 1) - 8.5)
                    }
                }

                timeLabels(elapsed: elapsed)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private func timeLabels(elapsed: TimeInterval) -> some View {
        HStack {
            Text(Formatters.duration(elapsed))
                .accessibilityIdentifier("nowPlayingElapsedTime")
            Spacer()
            if let centerAccessory {
                centerAccessory()
                Spacer()
            }
            if showsRemainingTime {
                Text("−" + Formatters.duration(max(0, player.duration - elapsed)))
                    .accessibilityIdentifier("nowPlayingRemainingTime")
            } else {
                Text(Formatters.duration(player.duration))
            }
        }
        .font(Theme.Typography.caption.monospacedDigit())
        .foregroundStyle(tint.opacity(0.55))
    }

    private func cancelScrubbing() {
        guard isDragging else { return }
        isDragging = false
        dragTrackID = nil
        dragDuration = 0
        player.isScrubbing = false
    }
}

/// Apple Mode transport: five equal slots — shuffle/trash, previous,
/// play, next, repeat.
struct AppleTransportControls: View {
    @EnvironmentObject private var player: PlayerService
    let width: CGFloat
    var height: CGFloat = 82

    private var glyphScale: CGFloat { min(1, width / 280) }

    var body: some View {
        HStack(spacing: 0) {
            AppleTransportButton(
                icon: player.isFMMode ? "trash" : "shuffle",
                label: player.isFMMode ? "不喜欢" : "随机播放",
                size: 17 * glyphScale, width: width / 5, height: height,
                active: !player.isFMMode && player.shuffleEnabled
            ) {
                if player.isFMMode { player.fmTrash() } else { player.toggleShuffle() }
            }
            AppleTransportButton(icon: "backward.fill", label: "上一首", size: 28 * glyphScale,
                                 width: width / 5, height: height, disabled: player.isFMMode,
                                 action: player.previous)
            ApplePlayPauseButton(isPlaying: player.isPlaying,
                                 isLoading: isShowingResolveSpinner(player),
                                 size: 40 * glyphScale, width: width / 5, height: height,
                                 action: player.togglePlayPause)
                .accessibilityIdentifier("iPadPlayPauseButton")
            AppleTransportButton(icon: "forward.fill", label: "下一首", size: 28 * glyphScale,
                                 width: width / 5, height: height, action: player.next)
            AppleTransportButton(icon: player.repeatMode == .one ? "repeat.1" : "repeat",
                                 label: "循环模式", size: 17 * glyphScale, width: width / 5, height: height,
                                 active: player.repeatMode != .off, disabled: player.isFMMode,
                                 action: player.cycleRepeatMode)
        }
    }
}

/// One slot of the Apple Mode transport: the active state is a
/// rounded rect behind the glyph; disabled slots dim to 0.35.
struct AppleTransportButton: View {
    let icon: String
    let label: String
    var size: CGFloat = 28
    let width: CGFloat
    var height: CGFloat = 82
    var active = false
    var disabled = false
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: width, height: height)
                .background {
                    // Active slot is a glass chip (round 2 leg 4):
                    // top-light fill + rim, same language as the
                    // round buttons in the other modes.
                    RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous)
                        .fill(active ? AnyShapeStyle(Theme.Surface.onDarkGlassFill)
                                     : AnyShapeStyle(Color.clear))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.standard, style: .continuous)
                                .strokeBorder(active ? AnyShapeStyle(Theme.Surface.glassRim)
                                                     : AnyShapeStyle(Color.clear), lineWidth: 0.5)
                        )
                        .frame(width: min(width, size + 16), height: min(height, size + 12))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(AppleTransportButtonStyle(diameter: min(width, height, size + 16)))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: active)
        .disabled(disabled)
        .opacity(disabled ? 0.35 : 1)
        .accessibilityLabel(Text(label))
        .accessibilityValue(active ? "已开启" : "")
    }
}

/// Apple Mode transport press: shrink to 0.9 with a white circle
/// blooming behind the glyph.
struct AppleTransportButtonStyle: ButtonStyle {
    var diameter: CGFloat = 44
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .background {
                Circle()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.1 : 0))
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: configuration.isPressed ? 0.1 : 0.24),
                       value: configuration.isPressed)
    }
}

/// Apple Mode play/pause slot: the resolving spinner while the next
/// track is resolving, the morphing glyph otherwise.
struct ApplePlayPauseButton: View {
    let isPlaying: Bool
    let isLoading: Bool
    var size: CGFloat = 40
    let width: CGFloat
    var height: CGFloat = 82
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLoading {
                    ResolveSpinner(diameter: 64)
                } else {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: size, weight: .semibold))
                        .modifier(PlayPauseSymbolEffect())
                }
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .foregroundStyle(.white)
        }
        .buttonStyle(AppleTransportButtonStyle(diameter: min(width, height, size + 16)))
        .accessibilityLabel(isLoading ? "正在加载" : (isPlaying ? "暂停" : "播放"))
    }
}
