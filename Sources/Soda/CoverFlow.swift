import SwiftUI
import UIKit
import CoreImage

// Soda Cover Flow: the classic spatial cover row on a polished
// floor. The centred cover faces the viewer square-on; every
// other cover turns 66 degrees toward it, shrinks to 0.9, dims,
// and stacks tightly behind its neighbour — the first neighbour
// sits 0.62 cover-widths out, each one after that only 0.25
// further, so the row reads as overlapping sleeves, not a
// carousel of separated cards. One fractional offset drives
// rotation, scale, translation, dimming and stacking
// continuously, so dragging, inertia and the snap to centre are
// the same motion. Only a window around the centre is rendered,
// so a queue of a thousand songs costs the same as ten.

struct CoverFlowTransform: Equatable {
    var rotationDegrees: Double
    var scale: Double
    /// Horizontal centre displacement, in cover widths.
    var xFactor: Double
    /// Floor-colour overlay strength: side covers sink into
    /// the floor instead of fading out.
    var dimming: Double
    var zIndex: Double
}

enum CoverFlowMath {
    /// Covers rendered on each side of the centre. The tight
    /// 0.25 step means a landscape row shows about five a side.
    static let radius = 6
    /// Finger travel per cover, in cover widths.
    static let dragStepFactor = 0.42
    /// Cover plus its floor reflection, in cover widths
    /// (reflection is 0.42 of the cover, under a 1pt seam).
    static let heightFactor = 1.42
    static let reflectionFactor = 0.42
    /// Side covers turn this far toward the centre.
    static let sideAngle = 66.0
    /// Side covers shrink to this, then stay: depth comes from
    /// the turn and the overlap, not from endless shrinking.
    static let sideScale = 0.9
    /// Centre-to-first-neighbour distance, in cover widths.
    static let firstGap = 0.62
    /// Each further cover steps this much, in cover widths.
    static let step = 0.25

    static func transform(distance d: Double) -> CoverFlowTransform {
        let near = min(1, max(-1, d))
        let a = abs(d)
        return CoverFlowTransform(
            rotationDegrees: -near * sideAngle,
            scale: 1 - abs(near) * (1 - sideScale),
            xFactor: near * firstGap + (d - near) * step,
            dimming: min(0.6, min(1, a) * 0.16
                         + max(0, a - 1) * 0.05),
            zIndex: -a)
    }

    /// How far a flip pushes the neighbours aside, in cover
    /// widths. `flip` runs 0 (front) to 2 (back).
    static func flipSpread(distance d: Double, flip: Double) -> Double {
        min(1, max(-1, d)) * abs(flip) * 0.7
    }

    /// The turning cover comes a little closer mid-flip.
    static func flipLift(distance d: Double, flip: Double) -> Double {
        let near = min(1, max(-1, d))
        return 1 + 0.12 * abs(sin(flip * .pi / 2)) * (1 - abs(near))
    }

    /// Centre cover side for a landscape row: as tall as the
    /// room allows, never wider than 46% of the row, capped.
    static func landscapeSide(width: CGFloat, height: CGFloat) -> CGFloat {
        min(400, max(60, min(height * 0.66, width * 0.46)))
    }

    /// Which cover a tap lands on, by nearest rendered centre.
    /// Dividing the tap by the finger spacing mis-picks from
    /// the third cover out, because rendered centres bunch
    /// closer than the spacing while the finger mapping does
    /// not. tapXFactor is the tap's offset from the flow
    /// centre, in cover widths.
    static func tappedIndex(offset: Double, tapXFactor: Double,
                            count: Int) -> Int {
        guard count > 0 else { return 0 }
        var best = min(max(Int(offset.rounded()), 0), count - 1)
        var bestGap = Double.greatestFiniteMagnitude
        for index in visibleRange(offset: offset, count: count) {
            let gap = abs(transform(distance: Double(index) - offset)
                            .xFactor - tapXFactor)
            if gap < bestGap { bestGap = gap; best = index }
        }
        return best
    }

    /// Where a released drag lands: the release velocity (in
    /// covers per second) coasts for a fixed slice of a second
    /// and the row snaps to the cover that reaches.
    static func snapTarget(offset: Double, velocity: Double,
                           count: Int) -> Int {
        guard count > 0 else { return 0 }
        let coasted = offset + velocity * 0.22
        return min(max(Int(coasted.rounded()), 0), count - 1)
    }

    /// Indices worth rendering for a fractional centre offset.
    static func visibleRange(offset: Double, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        let centre = Int(offset.rounded())
        let lo = max(0, centre - radius)
        let hi = min(count - 1, centre + radius)
        guard lo <= hi else { return [] }
        return Array(lo...hi)
    }

    /// Soft clamp while dragging past either end: the row
    /// follows reluctantly, at a quarter of the finger.
    static func rubberBanded(_ raw: Double, count: Int) -> Double {
        guard count > 0 else { return 0 }
        let last = Double(count - 1)
        if raw < 0 { return raw * 0.25 }
        if raw > last { return last + (raw - last) * 0.25 }
        return raw
    }
}

/// Average cover colour for the dynamic backdrop, cached per
/// cover so swiping back and forth never recomputes it.
final class CoverFlowColourCache {
    static let shared = CoverFlowColourCache()
    private let cache = NSCache<NSString, UIColor>()
    private let context = CIContext(options: [.useSoftwareRenderer: false])

    func cached(_ key: String) -> Color? {
        cache.object(forKey: key as NSString).map { Color($0) }
    }

    func colour(for song: Song) async -> Color? {
        await colour(key: song.cover ?? song.id, cover: song.cover)
    }

    /// Same average colour keyed by a bare cover reference, for
    /// album / playlist covers that are not a song.
    func colour(forCover cover: String?) async -> Color? {
        guard let cover, !cover.isEmpty else { return nil }
        return await colour(key: cover, cover: cover)
    }

    private func colour(key: String, cover: String?) async -> Color? {
        if let hit = cached(key) { return hit }
        guard let image = await CoverCache.shared.image(for: cover),
              let cg = image.cgImage else { return nil }
        let context = self.context
        let colour = await Task.detached(priority: .userInitiated) { () -> UIColor? in
            let ci = CIImage(cgImage: cg)
            guard let filter = CIFilter(name: "CIAreaAverage",
                                        parameters: [kCIInputImageKey: ci,
                                                     kCIInputExtentKey: CIVector(cgRect: ci.extent)]),
                  let output = filter.outputImage else { return nil }
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(output, toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8,
                           colorSpace: CGColorSpaceCreateDeviceRGB())
            return UIColor(red: CGFloat(pixel[0]) / 255,
                           green: CGFloat(pixel[1]) / 255,
                           blue: CGFloat(pixel[2]) / 255, alpha: 1)
        }.value
        if let colour { cache.setObject(colour, forKey: key as NSString) }
        return colour.map { Color($0) }
    }
}

/// Hardware-keyboard arrows for iPad: left/right step the flow,
/// space toggles playback.
struct CoverFlowKeyCatcher: UIViewRepresentable {
    var onLeft: () -> Void
    var onRight: () -> Void
    var onSpace: () -> Void

    final class View: UIView {
        var onLeft: (() -> Void)?
        var onRight: (() -> Void)?
        var onSpace: (() -> Void)?
        override var canBecomeFirstResponder: Bool { true }
        override var keyCommands: [UIKeyCommand]? {
            [
                UIKeyCommand(input: UIKeyCommand.inputLeftArrow,
                             modifierFlags: [], action: #selector(left)),
                UIKeyCommand(input: UIKeyCommand.inputRightArrow,
                             modifierFlags: [], action: #selector(right)),
                UIKeyCommand(input: " ", modifierFlags: [],
                             action: #selector(space)),
            ]
        }
        @objc private func left() { onLeft?() }
        @objc private func right() { onRight?() }
        @objc private func space() { onSpace?() }
    }

    func makeUIView(context: Context) -> View {
        let view = View()
        view.backgroundColor = .clear
        view.onLeft = onLeft; view.onRight = onRight; view.onSpace = onSpace
        DispatchQueue.main.async { view.becomeFirstResponder() }
        return view
    }

    func updateUIView(_ view: View, context: Context) {
        view.onLeft = onLeft; view.onRight = onRight; view.onSpace = onSpace
    }
}

/// The floor the row stands on: black in dark themes, white
/// in light ones, with ink to match. No blurred backdrop —
/// the covers and their reflections are the picture.
struct CoverFlowFloor {
    let isDark: Bool
    var floor: Color { isDark ? .black : .white }
    var ink: Color { isDark ? .white : .black }
    var secondaryInk: Color {
        ink.opacity(isDark ? 0.65 : 0.4)
    }
    var chip: Color { ink.opacity(0.14) }
}

/// One square cover face. No rounded corners, no shadow: a
/// sleeve standing on the floor, dimmed by a floor-colour
/// overlay as it leaves the centre.
struct CoverFlowArtwork: View {
    let cover: String?
    let size: CGFloat
    var dimming: Double = 0
    let floor: Color
    var body: some View {
        CoverImage(cover: cover, large: true)
            .frame(width: size, height: size)
            .clipped()
            .overlay(floor.opacity(dimming))
    }
}

/// The reflection is the same artwork flipped under the seam
/// and dissolved into the floor: 0.55 floor at the seam, 0.9
/// just past halfway, fully floor at the end. It turns with
/// its cover, so side covers reflect in their own perspective.
struct CoverFlowReflection: View {
    let cover: String?
    let size: CGFloat
    var dimming: Double = 0
    let floor: Color
    /// Back-face content shown instead of the artwork once a
    /// flip passes edge-on; nil is the plain artwork.
    var back: AnyView? = nil
    var body: some View {
        Group {
            if let back {
                back.frame(width: size, height: size)
            } else {
                CoverFlowArtwork(cover: cover, size: size,
                                 dimming: dimming, floor: floor)
            }
        }
        .scaleEffect(x: 1, y: -1)
        .frame(width: size,
               height: size * CoverFlowMath.reflectionFactor,
               alignment: .top)
        .clipped()
        .overlay {
            LinearGradient(
                stops: [
                    .init(color: floor.opacity(0.55), location: 0),
                    .init(color: floor.opacity(0.9), location: 0.55),
                    .init(color: floor, location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// One rendered cover with its reflection, shared by both
/// modes. The turn anchors on the cover's own centre and the
/// reflection follows, so the seam stays on one line across
/// the row. `flip` (0 front, 2 back) turns the centred cover
/// over to its back face while neighbours spread and fade.
struct CoverFlowCover: View {
    let cover: String?
    let size: CGFloat
    let distance: Double
    let isCentre: Bool
    let label: String
    let hint: String
    let floor: CoverFlowFloor
    var flip: Double = 0
    var backTitle: String? = nil
    var backSubtitle: String? = nil
    var onActivate: () -> Void
    var body: some View {
        let t = CoverFlowMath.transform(distance: distance)
        let near = min(1, max(-1, distance))
        let centred = 1 - abs(near)
        let flipAngle = flip * centred * 90
        let showBack = flip > 1 && centred > 0.5 && backTitle != nil
        let neighbourFade = centred > 0.5
            ? 1.0 : max(0, 1 - min(1, abs(flip)))
        let anchor = UnitPoint(
            x: 0.5, y: 0.5 / CoverFlowMath.heightFactor)
        return VStack(spacing: 1) {
            Group {
                if showBack {
                    backFace
                        // Counter the half-turn so the back
                        // reads correctly at rest.
                        .scaleEffect(x: -1, y: 1)
                } else {
                    CoverFlowArtwork(cover: cover, size: size,
                                     dimming: t.dimming,
                                     floor: floor.floor)
                }
            }
            .frame(width: size, height: size)
            CoverFlowReflection(
                cover: cover, size: size, dimming: t.dimming,
                floor: floor.floor,
                back: showBack ? AnyView(
                    backFace.scaleEffect(x: -1, y: 1)) : nil)
        }
        .frame(width: size,
               height: size * CoverFlowMath.heightFactor + 1,
               alignment: .top)
        .background(floor.floor)
        .scaleEffect(t.scale
                     * CoverFlowMath.flipLift(distance: distance,
                                              flip: flip),
                     anchor: anchor)
        .rotation3DEffect(.degrees(t.rotationDegrees + flipAngle),
                          axis: (x: 0, y: 1, z: 0),
                          anchor: anchor, perspective: 0.24)
        .offset(x: (t.xFactor
                    + CoverFlowMath.flipSpread(distance: distance,
                                               flip: flip)) * size)
        .opacity(neighbourFade)
        .zIndex(t.zIndex)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isCentre ? .isSelected : [])
        .accessibilityAction { onActivate() }
    }

    private var backFace: some View {
        ZStack {
            sodaGradient
            Color.black.opacity(0.25)
            VStack(spacing: 8) {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.16,
                                  weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                Text(backTitle ?? "")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if let backSubtitle, !backSubtitle.isEmpty {
                    Text(backSubtitle)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
                Label("打开", systemImage: "chevron.right")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .background(.white.opacity(0.18), in: Capsule())
                    .padding(.top, 6)
            }
            .padding(20)
        }
        .frame(width: size, height: size)
        .clipped()
    }
}

/// Play / pause disc riding the centred cover's top corner,
/// fading out as the cover leaves the centre.
struct CoverFlowPlayButton: View {
    let side: CGFloat
    let isPlaying: Bool
    let label: String
    var onPlay: () -> Void
    private var size: CGFloat { max(36, min(48, side * 0.17)) }
    var body: some View {
        Button(action: onPlay) {
            ZStack {
                Circle().fill(.black.opacity(0.45))
                Circle().strokeBorder(.white.opacity(0.25),
                                      lineWidth: 0.5)
                Image(systemName: isPlaying
                      ? "pause.fill" : "play.fill")
                    .font(.system(size: size * 0.42,
                                  weight: .semibold))
                    .foregroundStyle(.white)
                    .offset(x: isPlaying ? 0 : size * 0.03)
            }
            .frame(width: size, height: size)
            .padding(8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// The drag both modes share: the row follows the finger at
/// 0.42 cover-widths per cover, direction lock (a mostly
/// vertical swipe never scrubs sideways; a downward swipe
/// closes), release velocity in covers per second coasting
/// into the snap, and a throttled selection tick per cover
/// crossed instead of a buzz chain at speed.
struct CoverFlowDragModifier: ViewModifier {
    @Binding var offset: Double
    @Binding var dragging: Bool
    let count: Int
    let cover: CGFloat
    let width: CGFloat
    var onTapCentre: () -> Void
    /// Target cover plus release velocity in covers/second,
    /// so the settle spring can start at the finger's speed.
    var onSettle: (Int, Double) -> Void
    var onSwipeDown: () -> Void
    @State private var startOffset: Double?
    @State private var lock: Lock = .undecided
    @State private var lastTick = Date.distantPast
    private enum Lock { case undecided, horizontal, vertical }

    private var centre: Int {
        guard count > 0 else { return 0 }
        return min(max(Int(offset.rounded()), 0), count - 1)
    }

    func body(content: Content) -> some View {
        content
            .gesture(drag)
            .onChange(of: centre) { _ in
                guard dragging, lock == .horizontal else { return }
                let now = Date()
                guard now.timeIntervalSince(lastTick) > 0.04 else { return }
                lastTick = now
                UISelectionFeedbackGenerator().selectionChanged()
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if startOffset == nil {
                    startOffset = offset
                    lock = .undecided
                }
                if lock == .undecided {
                    let w = abs(value.translation.width)
                    let h = abs(value.translation.height)
                    if h > 12, h > w * 1.3 { lock = .vertical }
                    else if w > 8 { lock = .horizontal }
                }
                guard lock == .horizontal, let start = startOffset
                else { return }
                dragging = true
                let step = cover * CoverFlowMath.dragStepFactor
                let raw = start
                    - Double(value.translation.width / step)
                offset = CoverFlowMath.rubberBanded(raw, count: count)
            }
            .onEnded { value in
                let start = startOffset ?? offset
                let wasLock = lock
                startOffset = nil
                lock = .undecided
                dragging = false
                guard count > 0 else { return }
                if abs(value.translation.width) < 8,
                   abs(value.translation.height) < 8 {
                    let tapped = CoverFlowMath.tappedIndex(
                        offset: offset,
                        tapXFactor: Double((value.location.x
                                            - width / 2) / cover),
                        count: count)
                    if tapped == centre, abs(offset - Double(tapped)) < 0.01 {
                        onTapCentre()
                    } else {
                        onSettle(tapped, 0)
                    }
                    return
                }
                if wasLock == .vertical {
                    if value.translation.height > 90 { onSwipeDown() }
                    // Snap back to the cover the row rests on.
                    onSettle(centre, 0)
                    return
                }
                let step = cover * CoverFlowMath.dragStepFactor
                // The gesture predicts a quarter second ahead
                // of the release; that difference is the
                // release velocity.
                let velocity = -Double(
                    (value.predictedEndTranslation.width
                     - value.translation.width) / step / 0.25)
                var target = CoverFlowMath.snapTarget(
                    offset: offset, velocity: velocity, count: count)
                // A short fast flick whose coast rounds back
                // to the start still advances one: the finger
                // clearly meant to move.
                let startIndex = Int(start.rounded())
                if target == startIndex,
                   abs(offset - start) < 0.35,
                   abs(velocity) > 1.5 {
                    target = startIndex + (velocity > 0 ? 1 : -1)
                }
                target = min(max(target, startIndex - 12),
                             startIndex + 12)
                onSettle(min(max(target, 0), count - 1), velocity)
            }
    }
}

/// The settle spring both modes share: critically damped, so
/// the row never swings past its cover, starting at the
/// release velocity. Longer travel runs a softer spring.
func coverFlowSettleAnimation(distance: Double, velocity: Double,
                              reduceMotion: Bool) -> Animation? {
    if reduceMotion { return .easeOut(duration: 0.18) }
    guard distance != 0 else { return nil }
    let frequency: Double = abs(distance) > 4 ? 7 : 10
    let initial = max(-frequency,
                      min(frequency, velocity / distance))
    return .interpolatingSpring(mass: 1,
                                stiffness: frequency * frequency,
                                damping: 2 * frequency,
                                initialVelocity: initial)
}

/// Queue Cover Flow: the play queue as a row of sleeves on
/// the floor, caption under the centred cover, transport at
/// the bottom. Landscape is the full row; portrait keeps the
/// same row and proportions in a narrower room.
struct CoverFlowView: View {
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @ObservedObject private var themeStore = ThemeStore.shared

    @State private var orientationToken = UUID()
    @State private var offset: Double = 0
    @State private var dragging = false
    @State private var showQueue = false
    @State private var showLibraryFlow = false

    private var floor: CoverFlowFloor {
        CoverFlowFloor(isDark: themeStore.palette.isDark)
    }
    private var songs: [Song] {
        if !player.queue.isEmpty { return player.queue }
        return player.current.map { [$0] } ?? []
    }
    private var currentIndex: Int {
        guard let current = player.current else { return 0 }
        return songs.firstIndex { $0.id == current.id } ?? 0
    }
    private var centreIndex: Int {
        guard !songs.isEmpty else { return 0 }
        return min(max(Int(offset.rounded()), 0), songs.count - 1)
    }
    private var centreSong: Song? {
        songs.indices.contains(centreIndex) ? songs[centreIndex] : nil
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                floor.floor.ignoresSafeArea()
                if songs.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note")
                            .font(.system(size: 44))
                            .foregroundStyle(floor.secondaryInk)
                        Text("队列里还没有歌曲")
                            .foregroundStyle(floor.ink.opacity(0.85))
                    }
                } else {
                    content(size: geo.size)
                }
                VStack {
                    topBar
                    Spacer()
                }
                .padding(.top, 8)
                if showQueue { queueOverlay }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .fullScreenCover(isPresented: $showLibraryFlow) {
            LibraryCoverFlowView()
                .environmentObject(player)
                .environmentObject(Library.shared)
        }
        .background(CoverFlowKeyCatcher(
            onLeft: { step(-1) }, onRight: { step(1) },
            onSpace: { player.toggle() }).frame(width: 0, height: 0))
        .onAppear {
            SodaOrientationController.enterCoverFlow(token: orientationToken)
            offset = Double(currentIndex)
        }
        .onDisappear {
            SodaOrientationController.leaveCoverFlow(token: orientationToken)
        }
        .onChange(of: player.current?.id) { _ in
            // External track changes move the centre to match.
            // A drag in flight wins: yanking the offset to the
            // new track mid-gesture fights the finger, and the
            // release settle re-syncs centre and player anyway.
            guard !dragging else { return }
            let target = Double(currentIndex)
            if abs(target - offset) > 8 {
                offset = target
            } else if target != offset {
                withAnimation(coverFlowSettleAnimation(
                    distance: target - offset, velocity: 0,
                    reduceMotion: reduceMotion)) { offset = target }
            }
        }
        .onChange(of: songs.count) { _ in
            offset = min(max(offset, 0), Double(max(songs.count - 1, 0)))
        }
        .task(id: centreSong?.id) {
            await preloadNeighbours()
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(floor.ink)
                    .frame(width: 44, height: 44)
                    .background(floor.chip, in: Circle())
            }
            .accessibilityLabel("关闭 Cover Flow")
            Spacer()
            Text("Cover Flow")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(floor.ink)
                .lineLimit(1)
            Spacer()
            Button { showLibraryFlow = true } label: {
                Image(systemName: "music.note.list")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(floor.ink)
                    .frame(width: 44, height: 44)
                    .background(floor.chip, in: Circle())
            }
            .accessibilityLabel("切换到音乐库 Cover Flow")
        }
        .padding(.horizontal, 16)
    }

    /// Warm the neighbours so a flick never lands on a
    /// placeholder; the cache dedupes and caps itself.
    private func preloadNeighbours() async {
        let covers = CoverFlowMath.visibleRange(offset: offset,
                                                count: songs.count)
            .filter { $0 != centreIndex }
            .map { songs[$0].cover }
        await withTaskGroup(of: Void.self) { group in
            for cover in covers {
                group.addTask {
                    _ = await CoverCache.shared.image(for: cover)
                }
            }
        }
    }

    // MARK: Row + caption + controls

    private func content(size: CGSize) -> some View {
        let landscape = size.width > size.height
        // Landscape takes the classic proportions; portrait
        // keeps the same row with a cover the width allows.
        let cover = landscape
            ? min(340, max(120, min(size.height * 0.50,
                                    size.width * 0.40)))
            : max(120, min(size.width * 0.66,
                           (size.height - 320)
                               / CoverFlowMath.heightFactor, 320))
        return VStack(spacing: 0) {
            Spacer(minLength: landscape ? 44 : 56)
            flow(cover: cover, width: size.width)
                .frame(height: cover * CoverFlowMath.heightFactor + 1)
            // Caption rides over the fading reflection, 14pt
            // under the seam, naming the cover centred this
            // frame as the row coasts through it.
            caption
                .frame(maxWidth: max(0, size.width - 120))
                .padding(.top, -(cover * CoverFlowMath.reflectionFactor
                                 - 14))
            Spacer(minLength: 8)
            if landscape {
                // One bottom bar: progress beside transport,
                // so the row keeps the height.
                HStack(spacing: 20) {
                    CoverFlowProgress(clock: player.clock,
                                      tint: floor.ink) {
                        player.seek($0)
                    }
                    controls(compact: true)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 10)
            } else {
                CoverFlowProgress(clock: player.clock,
                                  tint: floor.ink) {
                    player.seek($0)
                }
                .padding(.horizontal, 28)
                controls(compact: false)
                    .padding(.top, 4)
                    .padding(.bottom, 18)
            }
        }
    }

    private func flow(cover: CGFloat, width: CGFloat) -> some View {
        ZStack {
            ForEach(CoverFlowMath.visibleRange(offset: offset,
                                               count: songs.count),
                    id: \.self) { index in
                coverItem(songs[index], index: index, cover: cover)
            }
            // Play disc on the centred cover's top corner,
            // fading as that cover leaves the centre.
            let centreDistance = abs(Double(centreIndex) - offset)
            if centreDistance < 0.5 {
                CoverFlowPlayButton(
                    side: cover,
                    isPlaying: centreIndex == currentIndex
                        && player.isPlaying,
                    label: centreIndex == currentIndex
                        && player.isPlaying ? "暂停" : "播放") {
                    if centreIndex == currentIndex {
                        player.toggle()
                    } else {
                        settle(to: centreIndex)
                    }
                }
                .opacity(1 - centreDistance * 2)
                .offset(x: cover / 2 - 30, y: -cover / 2 + 30
                        - cover * CoverFlowMath.reflectionFactor / 2)
            }
        }
        .frame(width: width)
        .clipped()
        .contentShape(Rectangle())
        .modifier(CoverFlowDragModifier(
            offset: $offset, dragging: $dragging,
            count: songs.count, cover: cover, width: width,
            onTapCentre: {
                if centreIndex == currentIndex { player.toggle() }
                else { settle(to: centreIndex) }
            },
            onSettle: { settle(to: $0, velocity: $1) },
            onSwipeDown: { dismiss() }))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Cover Flow，当前 \(centreSong?.name ?? "")")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func coverItem(_ song: Song, index: Int,
                           cover: CGFloat) -> some View {
        CoverFlowCover(cover: song.cover, size: cover,
                       distance: Double(index) - offset,
                       isCentre: index == centreIndex,
                       label: "\(song.name)，\(song.artist)",
                       hint: index == centreIndex
                           ? "播放或暂停当前歌曲" : "选择并播放这首歌",
                       floor: floor) {
            if index == centreIndex, abs(offset - Double(index)) < 0.01 {
                player.toggle()
            } else {
                settle(to: index)
            }
        }
    }

    private var caption: some View {
        VStack(spacing: 3) {
            Text(centreSong?.name ?? "")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(floor.ink)
                .lineLimit(1)
            Text(centreSong?.artist ?? "")
                .font(.system(size: 13))
                .foregroundStyle(floor.secondaryInk)
                .lineLimit(1)
            Text(infoDetail)
                .font(.caption)
                .foregroundStyle(floor.secondaryInk)
                .lineLimit(1)
        }
        .shadow(color: floor.floor.opacity(0.8), radius: 4)
        .accessibilityElement(children: .combine)
    }

    private var infoDetail: String {
        var parts: [String] = []
        if let album = centreSong?.album, !album.isEmpty {
            parts.append(album)
        }
        parts.append(player.quality.name)
        parts.append(player.isPlaying ? "正在播放"
                     : (player.isLoading ? "加载中" : "已暂停"))
        return parts.joined(separator: " · ")
    }

    private func controls(compact: Bool) -> some View {
        HStack(spacing: compact ? 14 : 26) {
            controlButton(player.shuffle ? "shuffle.circle.fill" : "shuffle",
                          label: "随机播放",
                          size: compact ? 16 : 19,
                          tint: player.shuffle ? floor.ink
                              : floor.secondaryInk) {
                player.shuffle.toggle()
            }
            controlButton("backward.fill", label: "上一首",
                          size: compact ? 20 : 26) {
                player.previous()
            }
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying
                      ? "pause.fill" : "play.fill")
                    .font(.system(size: compact ? 24 : 30,
                                  weight: .semibold))
                    .foregroundStyle(floor.floor)
                    .frame(width: compact ? 54 : 64,
                           height: compact ? 54 : 64)
                    .background(floor.ink, in: Circle())
                    .shadow(color: .black.opacity(0.35),
                            radius: 14, y: 6)
            }
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            controlButton("forward.fill", label: "下一首",
                          size: compact ? 20 : 26) {
                player.next()
            }
            controlButton(player.repeatOne ? "repeat.1" : "repeat",
                          label: "循环", size: compact ? 16 : 19,
                          tint: player.repeatOne ? floor.ink
                              : floor.secondaryInk) {
                player.repeatOne.toggle()
            }
            controlButton("list.bullet", label: "播放列表") {
                withAnimation(reduceMotion ? nil
                              : .easeInOut(duration: 0.22)) {
                    showQueue = true
                }
            }
        }
    }

    private func controlButton(_ icon: String, label: String,
                               size: CGFloat = 19,
                               tint: Color? = nil,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint ?? floor.ink)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private var queueOverlay: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(reduceMotion ? nil
                                  : .easeInOut(duration: 0.22)) {
                        showQueue = false
                    }
                }
            VStack(spacing: 0) {
                HStack {
                    Text("播放列表")
                        .font(.headline)
                        .foregroundStyle(floor.ink)
                    Spacer()
                    Button { showQueue = false } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(floor.secondaryInk)
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("关闭播放列表")
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(songs.enumerated()),
                                id: \.offset) { index, song in
                            Button {
                                showQueue = false
                                settle(to: index)
                            } label: {
                                HStack(spacing: 12) {
                                    CoverImage(cover: song.cover)
                                        .frame(width: 40, height: 40)
                                        .clipped()
                                    VStack(alignment: .leading,
                                           spacing: 1) {
                                        Text(song.name)
                                            .foregroundStyle(floor.ink)
                                            .lineLimit(1)
                                        Text(song.artist)
                                            .font(.caption)
                                            .foregroundStyle(
                                                floor.secondaryInk)
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if index == currentIndex {
                                        Image(systemName: player.isPlaying
                                              ? "waveform" : "pause.fill")
                                            .foregroundStyle(floor.ink)
                                    }
                                }
                                .padding(.horizontal, 18)
                                .padding(.vertical, 7)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.bottom, 14)
                }
            }
            .frame(maxWidth: 460, maxHeight: 520)
            .background(.ultraThinMaterial,
                        in: RoundedRectangle(cornerRadius: 22,
                                             style: .continuous))
            .padding(.horizontal, 20)
        }
        .transition(.opacity)
    }

    // MARK: Interaction

    private func step(_ delta: Int) {
        guard !songs.isEmpty else { return }
        settle(to: min(max(centreIndex + delta, 0), songs.count - 1))
    }

    /// Land on a cover and make it the playing song, so the
    /// centre and the player can never disagree.
    private func settle(to target: Int, velocity: Double = 0) {
        guard songs.indices.contains(target) else { return }
        withAnimation(coverFlowSettleAnimation(
            distance: Double(target) - offset, velocity: velocity,
            reduceMotion: reduceMotion)) { offset = Double(target) }
        if target != currentIndex {
            player.play(songs[target], in: songs)
        }
    }
}

/// Progress bound to the playback clock only, so the flow itself
/// does not re-render on every position tick.
private struct CoverFlowProgress: View {
    @ObservedObject var clock: PlaybackClock
    var tint: Color = .white
    var onSeek: (Double) -> Void
    @State private var scrubbing: Double?

    var body: some View {
        VStack(spacing: 2) {
            Slider(value: Binding(
                get: { scrubbing ?? clock.position },
                set: { scrubbing = $0 }),
                   in: 0...max(clock.duration, 1)) { editing in
                if !editing, let scrubbing {
                    onSeek(scrubbing)
                    self.scrubbing = nil
                }
            }
            .tint(tint)
            HStack {
                Text(timeText(scrubbing ?? clock.position))
                Spacer()
                Text(timeText(clock.duration))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(tint.opacity(0.6))
        }
    }

    private func timeText(_ seconds: Double) -> String {
        let total = max(Int(seconds.rounded()), 0)
        return "\(total / 60):\(String(format: "%02d", total % 60))"
    }
}

// MARK: - Library mode

/// The second Cover Flow mode: browsing what the user owns —
/// favourited / liked albums, their playlists and what they
/// played recently — with the same spatial motion as the queue
/// mode. Tapping the centred cover (or 打开) enters its detail
/// page; 播放 starts it without leaving the flow.
enum LibraryCoverFlowCategory: String, CaseIterable, Identifiable {
    case smart, albums, playlists, recent, artists
    var id: String { rawValue }
    var title: String {
        switch self {
        case .smart: return "智能分类"
        case .albums: return "收藏专辑"
        case .playlists: return "我的歌单"
        case .recent: return "最近播放"
        case .artists: return "关注歌手"
        }
    }
    var emptyMessage: String {
        switch self {
        case .smart: return "收藏和最近播放里常出现的专辑与歌手会出现在这里。"
        case .albums: return "在专辑页点收藏，或先喜欢几首歌，这里就会有专辑封面。"
        case .playlists: return "新建或导入一个歌单，这里就会有歌单封面。"
        case .recent: return "播几首歌，最近播放的封面会出现在这里。"
        case .artists: return "在歌手页点收藏歌手，这里就会有他们的封面。"
        }
    }
}

struct LibraryCoverFlowItem: Identifiable {
    enum Destination {
        case album(AlbumHit)
        case artist(ArtistHit)
        case localSongs(title: String, subtitle: String?, cover: String?, songs: [Song])
        case liked
        case playlist(id: String, title: String, songs: [Song])
    }
    let id: String
    let title: String
    let subtitle: String
    let cover: String?
    /// Songs 播放 starts, in order. Empty only for a favourited
    /// album whose tracks have not been loaded yet; 打开 loads
    /// them on its detail page instead of guessing here.
    let playSongs: [Song]
    let destination: Destination
}

/// Pure catalogue building for the library mode, kept apart
/// from the view so the grouping rules are testable: favourited
/// albums first, then albums grouped out of liked songs;
/// playlists led by 我喜欢的音乐; recent songs de-duplicated.
enum LibraryCoverFlowCatalog {
    static func items(category: LibraryCoverFlowCategory,
                      liked: [Song], playlists: [Playlist],
                      recent: [Song],
                      favouriteAlbums: [AlbumHit],
                      favouriteArtists: [ArtistHit] = [])
        -> [LibraryCoverFlowItem] {
        switch category {
        case .smart:
            return smartItems(liked: liked, recent: recent,
                              favouriteAlbums: favouriteAlbums,
                              favouriteArtists: favouriteArtists)
        case .albums: return albumItems(liked: liked, favourites: favouriteAlbums)
        case .playlists: return playlistItems(liked: liked, playlists: playlists)
        case .recent: return recentItems(recent: recent, liked: liked)
        case .artists:
            return artistItems(favourites: favouriteArtists,
                               liked: liked, recent: recent)
        }
    }

    /// Smart shelf: albums and artists ranked by how often
    /// they actually appear across liked + recent, favourited
    /// ones first. Real counts only, no invented taste.
    private static func smartItems(liked: [Song], recent: [Song],
                                   favouriteAlbums: [AlbumHit],
                                   favouriteArtists: [ArtistHit])
        -> [LibraryCoverFlowItem] {
        var albumCounts: [String: Int] = [:]
        var artistCounts: [String: Int] = [:]
        for song in liked + recent {
            if !song.album.isEmpty {
                albumCounts[albumKey(name: song.album, artist: song.artist),
                            default: 0] += 1
            }
            let artist = Soda30Logic.primaryArtist(song.artist)
            if !artist.isEmpty {
                artistCounts[Soda30Logic.normalize(artist), default: 0] += 1
            }
        }
        let albums = albumItems(liked: liked, favourites: favouriteAlbums)
            .sorted {
                (albumCounts[albumKey(name: $0.title,
                                      artist: $0.playSongs.first?.artist ?? "")] ?? 0)
                    > (albumCounts[albumKey(name: $1.title,
                                            artist: $1.playSongs.first?.artist ?? "")] ?? 0)
            }
        let artists = artistItems(favourites: favouriteArtists,
                                  liked: liked, recent: recent)
            .sorted {
                (artistCounts[Soda30Logic.normalize($0.title)] ?? 0)
                    > (artistCounts[Soda30Logic.normalize($1.title)] ?? 0)
            }
        // Interleave so the shelf mixes albums and artists
        // instead of two separate blocks.
        var out: [LibraryCoverFlowItem] = []
        var albumIndex = 0
        var artistIndex = 0
        while albumIndex < albums.count || artistIndex < artists.count {
            if albumIndex < albums.count {
                out.append(albums[albumIndex])
                albumIndex += 1
            }
            if artistIndex < artists.count {
                out.append(artists[artistIndex])
                artistIndex += 1
            }
            if out.count >= 60 { break }
        }
        return out
    }

    /// Followed (favourited) artists, in the order they were
    /// favourited. Play starts from the copies already owned
    /// (liked + recent by that artist); 打开 goes to the real
    /// artist page, which loads the full catalogue.
    private static func artistItems(favourites: [ArtistHit],
                                    liked: [Song],
                                    recent: [Song]) -> [LibraryCoverFlowItem] {
        var seen = Set<String>()
        return favourites.compactMap { artist in
            guard seen.insert(artist.id).inserted else { return nil }
            let own = Soda30Logic.deduped((liked + recent).filter {
                Soda30Logic.normalize(
                    Soda30Logic.primaryArtist($0.artist))
                    == Soda30Logic.normalize(artist.name)
            })
            return LibraryCoverFlowItem(
                id: "artist-\(artist.id)", title: artist.name,
                subtitle: own.isEmpty
                    ? (artist.detail.isEmpty ? "歌手" : artist.detail)
                    : "资料库里 \(own.count) 首",
                cover: artist.cover, playSongs: own,
                destination: .artist(artist))
        }
    }

    private static func albumKey(name: String, artist: String) -> String {
        name.lowercased() + "|" + artist.lowercased()
    }

    private static func albumItems(liked: [Song],
                                   favourites: [AlbumHit]) -> [LibraryCoverFlowItem] {
        var items: [LibraryCoverFlowItem] = []
        var seen = Set<String>()
        for album in favourites {
            let key = albumKey(name: album.name, artist: album.artist)
            guard seen.insert(key).inserted else { continue }
            let own = liked.filter {
                albumKey(name: $0.album, artist: $0.artist) == key
            }
            items.append(LibraryCoverFlowItem(
                id: "album-\(album.id)", title: album.name,
                subtitle: album.detail.isEmpty ? album.artist
                    : "\(album.artist) · \(album.detail)",
                cover: album.cover, playSongs: own,
                destination: .album(album)))
        }
        // Albums the user has liked songs from, in first-liked
        // order, so the shelf is useful before anything is
        // explicitly favourited.
        var groups: [(key: String, songs: [Song])] = []
        var groupIndex: [String: Int] = [:]
        for song in liked where !song.album.isEmpty {
            let key = albumKey(name: song.album, artist: song.artist)
            if let i = groupIndex[key] {
                groups[i].songs.append(song)
            } else {
                groupIndex[key] = groups.count
                groups.append((key, [song]))
            }
        }
        for group in groups where !seen.contains(group.key) {
            guard let first = group.songs.first else { continue }
            items.append(LibraryCoverFlowItem(
                id: "liked-album-\(group.key)", title: first.album,
                subtitle: "\(first.artist) · 喜欢里 \(group.songs.count) 首",
                cover: group.songs.first { $0.cover != nil }?.cover,
                playSongs: group.songs,
                destination: .localSongs(
                    title: first.album, subtitle: first.artist,
                    cover: group.songs.first { $0.cover != nil }?.cover,
                    songs: group.songs)))
        }
        return items
    }

    private static func playlistItems(liked: [Song],
                                      playlists: [Playlist]) -> [LibraryCoverFlowItem] {
        var items: [LibraryCoverFlowItem] = []
        if !liked.isEmpty {
            items.append(LibraryCoverFlowItem(
                id: "liked", title: "我喜欢的音乐",
                subtitle: "\(liked.count) 首",
                cover: liked.first { $0.cover != nil }?.cover,
                playSongs: liked, destination: .liked))
        }
        for playlist in playlists {
            let cover = playlist.coverFile.map { Library.coverURL($0).path }
                ?? playlist.songs.first { $0.cover != nil }?.cover
            items.append(LibraryCoverFlowItem(
                id: "playlist-\(playlist.id)", title: playlist.name,
                subtitle: "\(playlist.songs.count) 首", cover: cover,
                playSongs: playlist.songs,
                destination: .playlist(id: playlist.id, title: playlist.name,
                                        songs: playlist.songs)))
        }
        return items
    }

    private static func recentItems(recent: [Song],
                                    liked: [Song]) -> [LibraryCoverFlowItem] {
        var seen = Set<String>()
        var items: [LibraryCoverFlowItem] = []
        for song in recent where seen.insert(song.id).inserted {
            // Detail for a recent song is its album as the user
            // owns it (recent + liked copies), never a guess.
            var related: [Song] = []
            var relatedSeen = Set<String>()
            for candidate in recent + liked
            where candidate.album == song.album
                && candidate.artist == song.artist
                && relatedSeen.insert(candidate.id).inserted {
                related.append(candidate)
            }
            if related.isEmpty { related = [song] }
            items.append(LibraryCoverFlowItem(
                id: "recent-\(song.id)", title: song.name,
                subtitle: song.album.isEmpty ? song.artist
                    : "\(song.artist) · \(song.album)",
                cover: song.cover, playSongs: [song],
                destination: .localSongs(
                    title: song.album.isEmpty ? song.name : song.album,
                    subtitle: song.artist, cover: song.cover,
                    songs: related)))
            if items.count >= 60 { break }
        }
        return items
    }
}

struct LibraryCoverFlowView: View {
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @ObservedObject private var themeStore = ThemeStore.shared

    @State private var orientationToken = UUID()
    @State private var category: LibraryCoverFlowCategory =
        LibraryCoverFlowCategory(
            rawValue: UserDefaults.standard
                .string(forKey: "soda.coverflow.category") ?? "") ?? .smart
    @State private var offset: Double = 0
    @State private var savedOffsets: [LibraryCoverFlowCategory: Double] =
        LibraryCoverFlowView.loadSavedOffsets()
    @State private var dragging = false
    @State private var detailItem: LibraryCoverFlowItem?
    @State private var showQueueFlow = false
    /// 0 front, 2 back: tapping the centred cover turns it
    /// over to its back face while the neighbours spread and
    /// fade, then the detail page opens.
    @State private var flip: Double = 0
    @State private var flipTask: Task<Void, Never>?

    private static func loadSavedOffsets()
        -> [LibraryCoverFlowCategory: Double] {
        guard let raw = UserDefaults.standard
            .dictionary(forKey: "soda.coverflow.offsets") else { return [:] }
        var out: [LibraryCoverFlowCategory: Double] = [:]
        for (key, value) in raw {
            if let category = LibraryCoverFlowCategory(rawValue: key),
               let number = value as? NSNumber {
                out[category] = number.doubleValue
            }
        }
        return out
    }

    private func persistPosition() {
        var raw: [String: Double] = [:]
        for (key, value) in savedOffsets { raw[key.rawValue] = value }
        raw[category.rawValue] = offset
        UserDefaults.standard.set(raw, forKey: "soda.coverflow.offsets")
        UserDefaults.standard.set(category.rawValue,
                                  forKey: "soda.coverflow.category")
    }

    private var floor: CoverFlowFloor {
        CoverFlowFloor(isDark: themeStore.palette.isDark)
    }
    private var items: [LibraryCoverFlowItem] {
        LibraryCoverFlowCatalog.items(
            category: category, liked: library.liked,
            playlists: library.playlists, recent: library.recent,
            favouriteAlbums: library.favouriteAlbums,
            favouriteArtists: library.favouriteArtists)
    }
    private var centreIndex: Int {
        guard !items.isEmpty else { return 0 }
        return min(max(Int(offset.rounded()), 0), items.count - 1)
    }
    private var centreItem: LibraryCoverFlowItem? {
        items.indices.contains(centreIndex) ? items[centreIndex] : nil
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                floor.floor.ignoresSafeArea()
                VStack(spacing: 0) {
                    topBar
                    categoryBar
                        .padding(.top, 4)
                    if items.isEmpty {
                        emptyState
                    } else {
                        content(size: geo.size)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(CoverFlowKeyCatcher(
            onLeft: { step(-1) }, onRight: { step(1) },
            onSpace: { playCentre() }).frame(width: 0, height: 0))
        .fullScreenCover(isPresented: $showQueueFlow) {
            CoverFlowView()
                .environmentObject(player)
                .environmentObject(library)
        }
        .sheet(item: $detailItem, onDismiss: {
            // The row is back to its front faces when the
            // detail page closes.
            flip = 0
        }) { item in
            NavigationStack {
                destinationView(item)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { detailItem = nil }
                        }
                    }
            }
            .environmentObject(player)
            .environmentObject(library)
            .tint(sodaColor)
        }
        .onAppear {
            SodaOrientationController.enterCoverFlow(token: orientationToken)
            offset = min(savedOffsets[category] ?? 0,
                         Double(max(items.count - 1, 0)))
        }
        .onDisappear {
            persistPosition()
            flipTask?.cancel()
            flipTask = nil
            SodaOrientationController.leaveCoverFlow(token: orientationToken)
        }
        .onChange(of: category) { newValue in
            flip = 0
            offset = min(savedOffsets[newValue] ?? 0,
                         Double(max(items.count - 1, 0)))
            persistPosition()
        }
        .onChange(of: offset) { _ in
            savedOffsets[category] = offset
        }
        .onChange(of: items.count) { _ in
            offset = min(max(offset, 0), Double(max(items.count - 1, 0)))
        }
        .task(id: centreItem?.id) {
            let covers = CoverFlowMath.visibleRange(offset: offset,
                                                    count: items.count)
                .filter { $0 != centreIndex }
                .map { items[$0].cover }
            await withTaskGroup(of: Void.self) { group in
                for cover in covers {
                    group.addTask {
                        _ = await CoverCache.shared.image(for: cover)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func destinationView(_ item: LibraryCoverFlowItem) -> some View {
        switch item.destination {
        case .album(let album):
            AlbumView(album: album)
        case .artist(let artist):
            ArtistView(artist: artist)
        case .localSongs(let title, let subtitle, let cover, let songs):
            SongListView(title: title, songs: songs, cover: cover,
                         subtitle: subtitle, albumStyle: true)
        case .liked:
            SongListView(title: "我喜欢的音乐", songs: library.liked,
                         live: .liked)
        case .playlist(let id, let title, let songs):
            SongListView(title: title, songs: songs, live: .playlist(id))
        }
    }

    private var topBar: some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(floor.ink)
                    .frame(width: 44, height: 44)
                    .background(floor.chip, in: Circle())
            }
            .accessibilityLabel("关闭 Cover Flow")
            Spacer()
            Text("Cover Flow")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(floor.ink)
                .lineLimit(1)
            Spacer()
            Button { showQueueFlow = true } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(floor.ink)
                    .frame(width: 44, height: 44)
                    .background(floor.chip, in: Circle())
            }
            .accessibilityLabel("切换到播放队列 Cover Flow")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var categoryBar: some View {
        // Five categories no longer fit a narrow phone in one
        // fixed row; scroll sideways instead of squeezing.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(LibraryCoverFlowCategory.allCases) { item in
                    Button {
                        savedOffsets[category] = offset
                        withAnimation(reduceMotion ? nil
                                      : .easeInOut(duration: 0.22)) {
                            category = item
                        }
                    } label: {
                        Text(item.title)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(category == item
                                             ? floor.floor : floor.ink)
                            .padding(.horizontal, 16)
                            .frame(minHeight: 44)
                            .background(category == item
                                        ? AnyShapeStyle(floor.ink)
                                        : AnyShapeStyle(floor.chip),
                                        in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.title)
                    .accessibilityHint(category == item
                                       ? "当前浏览分类"
                                       : "切换到\(item.title)")
                    .accessibilityAddTraits(category == item
                                            ? [.isSelected] : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .accessibilityLabel("Cover Flow 浏览分类")
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "rectangle.stack")
                .font(.system(size: 44))
                .foregroundStyle(floor.secondaryInk)
            Text("\(category.title)还是空的")
                .font(.headline)
                .foregroundStyle(floor.ink)
            Text(category.emptyMessage)
                .font(.subheadline)
                .foregroundStyle(floor.secondaryInk)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
    }

    private func content(size: CGSize) -> some View {
        if size.width > size.height {
            // Landscape: the row owns the left of the floor,
            // caption and actions sit beside it so the cover
            // keeps its height.
            let cover = min(340, max(110, min(
                (size.height - 110) / CoverFlowMath.heightFactor,
                size.width * 0.30)))
            return AnyView(
                HStack(spacing: 8) {
                    flow(cover: cover, width: size.width * 0.66)
                        .frame(width: size.width * 0.66,
                               height: cover
                                   * CoverFlowMath.heightFactor + 1)
                    VStack(alignment: .leading, spacing: 18) {
                        caption(alignment: .leading)
                        actions
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, 24)
                }
                .frame(maxHeight: .infinity)
            )
        }
        let cover = max(110, min(size.width * 0.64,
                                 (size.height - 380)
                                     / CoverFlowMath.heightFactor, 320))
        return AnyView(
            VStack(spacing: 0) {
                Spacer(minLength: 10)
                flow(cover: cover, width: size.width)
                    .frame(height: cover
                           * CoverFlowMath.heightFactor + 1)
                caption()
                    .frame(maxWidth: max(0, size.width - 120))
                    .padding(.top, -(cover
                                     * CoverFlowMath.reflectionFactor
                                     - 14))
                Spacer(minLength: 8)
                actions
                    .padding(.bottom, 22)
            }
        )
    }

    private func flow(cover: CGFloat, width: CGFloat) -> some View {
        ZStack {
            ForEach(CoverFlowMath.visibleRange(offset: offset,
                                               count: items.count),
                    id: \.self) { index in
                coverItem(items[index], index: index, cover: cover)
            }
            let centreDistance = abs(Double(centreIndex) - offset)
            if centreDistance < 0.5, flip == 0,
               let centreItem, !centreItem.playSongs.isEmpty {
                CoverFlowPlayButton(
                    side: cover, isPlaying: false,
                    label: "播放\(centreItem.title)") {
                    playCentre()
                }
                .opacity(1 - centreDistance * 2)
                .offset(x: cover / 2 - 30,
                        y: -cover * 0.71 + 30)
            }
        }
        .frame(width: width)
        .clipped()
        .contentShape(Rectangle())
        .modifier(CoverFlowDragModifier(
            offset: $offset, dragging: $dragging,
            count: items.count, cover: cover, width: width,
            onTapCentre: { openCentre() },
            onSettle: { settle(to: $0, velocity: $1) },
            onSwipeDown: { dismiss() }))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(category.title)，当前 \(centreItem?.title ?? "")")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private func coverItem(_ item: LibraryCoverFlowItem, index: Int,
                           cover: CGFloat) -> some View {
        CoverFlowCover(cover: item.cover, size: cover,
                       distance: Double(index) - offset,
                       isCentre: index == centreIndex,
                       label: "\(item.title)，\(item.subtitle)",
                       hint: index == centreIndex
                           ? "打开此项目" : "选择此封面",
                       floor: floor,
                       flip: flip,
                       backTitle: item.title,
                       backSubtitle: item.subtitle) {
            if index == centreIndex,
               abs(offset - Double(index)) < 0.01 {
                openCentre()
            } else {
                settle(to: index)
            }
        }
    }

    private func caption(
        alignment: HorizontalAlignment = .center) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(centreItem?.title ?? "")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(floor.ink)
                .lineLimit(1)
                .multilineTextAlignment(
                    alignment == .center ? .center : .leading)
            Text(centreItem?.subtitle ?? "")
                .font(.system(size: 13))
                .foregroundStyle(floor.secondaryInk)
                .lineLimit(1)
            Text(items.isEmpty ? ""
                 : "\(centreIndex + 1) / \(items.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(floor.secondaryInk)
        }
        .shadow(color: floor.floor.opacity(0.8), radius: 4)
        .accessibilityElement(children: .combine)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button { playCentre() } label: {
                Label("播放", systemImage: "play.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(floor.floor)
                    .padding(.horizontal, 26)
                    .frame(minHeight: 52)
                    .background(floor.ink, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(centreItem?.playSongs.isEmpty ?? true)
            .opacity((centreItem?.playSongs.isEmpty ?? true)
                     ? 0.45 : 1)
            Button { openCentre() } label: {
                Label("打开", systemImage: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(floor.ink)
                    .padding(.horizontal, 26)
                    .frame(minHeight: 52)
                    .background(floor.chip, in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func step(_ delta: Int) {
        guard !items.isEmpty, flip == 0 else { return }
        settle(to: min(max(centreIndex + delta, 0), items.count - 1))
    }

    private func settle(to target: Int, velocity: Double = 0) {
        guard items.indices.contains(target), flip == 0 else { return }
        withAnimation(coverFlowSettleAnimation(
            distance: Double(target) - offset, velocity: velocity,
            reduceMotion: reduceMotion)) { offset = Double(target) }
    }

    /// Turn the centred cover over (0.62s, neighbours spread
    /// and fade with it), then open its detail page. Reduce
    /// Motion opens directly.
    private func openCentre() {
        guard let item = centreItem, flip == 0 else { return }
        guard !reduceMotion else {
            detailItem = item
            return
        }
        withAnimation(.easeInOut(duration: 0.62)) { flip = 2 }
        flipTask?.cancel()
        flipTask = Task {
            try? await Task.sleep(nanoseconds: 620_000_000)
            guard !Task.isCancelled else { return }
            detailItem = item
        }
    }

    private func playCentre() {
        guard let item = centreItem, let first = item.playSongs.first
        else { return }
        player.shuffle = false
        if category == .recent {
            player.play(first, in: library.recent)
        } else {
            player.play(first, in: item.playSongs)
        }
    }
}
