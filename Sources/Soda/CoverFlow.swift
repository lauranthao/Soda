import SwiftUI
import UIKit
import CoreImage

// Soda Cover Flow: a true spatial cover browser over the live
// play queue. One fractional offset drives every cover's 3D
// rotation, perspective, scale, translation, opacity, brightness
// and stacking order continuously, so dragging, inertia and the
// snap to centre are the same motion, never stepped positions.
// Only a window around the centre is rendered, so a queue of a
// thousand songs costs the same as a queue of ten.

struct CoverFlowTransform: Equatable {
    var rotationDegrees: Double
    var scale: Double
    /// Horizontal centre displacement, in cover widths.
    var xFactor: Double
    /// Vertical displacement, in cover widths.
    var yFactor: Double
    var opacity: Double
    var brightness: Double
    var zIndex: Double
}

enum CoverFlowMath {
    /// Covers rendered on each side of the centre.
    static let radius = 4
    /// Finger travel per cover, in cover widths. The centre
    /// cover moves at exactly this rate (see xFactor), so the
    /// artwork under the finger tracks it one-to-one instead of
    /// outrunning it near the centre and lagging at the sides.
    static let spacingFactor = 0.82
    /// Cover plus reflection, in cover widths. One constant so
    /// every layout that reserves flow height agrees.
    static let heightFactor = 1.30

    static func transform(distance d: Double) -> CoverFlowTransform {
        let a = abs(d)
        let sign: Double = d < 0 ? -1 : 1
        // Derivative at the centre equals spacingFactor (exact
        // finger tracking), then covers bunch toward the edges
        // instead of marching off at a constant step. A power
        // curve here has an unbounded slope at zero, which made
        // the centre cover jump ahead of the finger.
        let x = sign * spacingFactor * a
            / (1 + 0.16 * a * a / (1 + a))
        // Rotation saturates: the neighbour is already turned
        // most of the way, farther covers barely turn more, and
        // the centre stays flat until it truly leaves.
        let rotation = -sign * 56 * tanh(1.55 * a)
        let scale = 1 / (1 + 0.12 * a + 0.015 * a * a)
        let opacity = max(0, 1 - 0.09 * a
                          - 0.035 * pow(max(0, a - 2), 2))
        return CoverFlowTransform(
            rotationDegrees: rotation,
            scale: scale,
            xFactor: x,
            // No vertical drift: covers share one baseline, the
            // line where artwork meets its reflection.
            yFactor: 0,
            opacity: opacity,
            brightness: -0.16 * (1 - exp(-1.4 * a)),
            zIndex: -a)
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

    /// Where a released drag lands: the gesture's predicted end
    /// carries the inertia, damped so a hard flick crosses
    /// several covers without flying to the end of the queue.
    static func snapTarget(offset: Double, projectedOffset: Double,
                           count: Int) -> Int {
        guard count > 0 else { return 0 }
        let projected = offset + (projectedOffset - offset) * 0.55
        return min(max(Int(projected.rounded()), 0), count - 1)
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

    /// Soft clamp while dragging past either end.
    static func rubberBanded(_ raw: Double, count: Int) -> Double {
        guard count > 0 else { return 0 }
        let last = Double(count - 1)
        if raw < 0 { return raw * 0.35 }
        if raw > last { return last + (raw - last) * 0.35 }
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

/// One cover in the flow, shared by the queue mode and the
/// library mode so both render the same artwork treatment.
struct CoverFlowArtwork: View {
    let cover: String?
    let size: CGFloat
    var body: some View {
        CoverImage(cover: cover, large: true)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
    }
}

/// The reflection is the same artwork flipped under a fading
/// mask and transformed with the cover, so side covers reflect
/// in their own perspective instead of pasted flat.
struct CoverFlowReflection: View {
    let cover: String?
    let size: CGFloat
    var body: some View {
        CoverFlowArtwork(cover: cover, size: size)
            .scaleEffect(x: 1, y: -1)
            .frame(width: size,
                   height: size * (CoverFlowMath.heightFactor - 1),
                   alignment: .top)
            .clipped()
            .mask(
                LinearGradient(colors: [.black.opacity(0.85), .clear],
                               startPoint: .top, endPoint: .bottom))
            .opacity(0.45)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One rendered cover with its reflection, shared by both
/// modes. Scale and rotation anchor on the seam where artwork
/// meets reflection, so every cover's baseline stays on the
/// same line however far it sits from the centre; anchoring on
/// the combined centre lifted side covers off that line.
struct CoverFlowCover: View {
    let cover: String?
    let size: CGFloat
    let distance: Double
    let isCentre: Bool
    let label: String
    let hint: String
    var onActivate: () -> Void
    var body: some View {
        let t = CoverFlowMath.transform(distance: distance)
        let seam = UnitPoint(x: 0.5, y: 1 / CoverFlowMath.heightFactor)
        return VStack(spacing: 0) {
            CoverFlowArtwork(cover: cover, size: size)
                .shadow(color: .black.opacity(isCentre ? 0.4 : 0.22),
                        radius: isCentre ? 22 : 10, y: 6)
            CoverFlowReflection(cover: cover, size: size)
        }
        .frame(width: size, height: size * CoverFlowMath.heightFactor,
               alignment: .top)
        .scaleEffect(t.scale, anchor: seam)
        .rotation3DEffect(.degrees(t.rotationDegrees),
                          axis: (x: 0, y: 1, z: 0),
                          anchor: seam, perspective: 0.45)
        .offset(x: t.xFactor * size, y: t.yFactor * size)
        .brightness(t.brightness)
        .opacity(t.opacity)
        .zIndex(t.zIndex)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityHint(hint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(isCentre ? .isSelected : [])
        .accessibilityAction { onActivate() }
    }
}

/// The drag both modes share: one-to-one tracking, direction
/// lock (a mostly-vertical swipe never scrubs sideways; a
/// downward swipe closes), inertia with a one-cover minimum
/// for a short fast flick, a travel cap so a hard flick cannot
/// fly to the end of a long queue, and a throttled selection
/// tick per cover crossed instead of a buzz chain at speed.
struct CoverFlowDragModifier: ViewModifier {
    @Binding var offset: Double
    @Binding var dragging: Bool
    let count: Int
    let cover: CGFloat
    let width: CGFloat
    var onTapCentre: () -> Void
    var onSettle: (Int) -> Void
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
                guard now.timeIntervalSince(lastTick) > 0.09 else { return }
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
                let spacing = cover * CoverFlowMath.spacingFactor
                let raw = start
                    - Double(value.translation.width / spacing)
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
                        onSettle(tapped)
                    }
                    return
                }
                if wasLock == .vertical {
                    if value.translation.height > 90 { onSwipeDown() }
                    return
                }
                let spacing = cover * CoverFlowMath.spacingFactor
                let projected = start
                    - Double(value.predictedEndTranslation.width / spacing)
                var target = CoverFlowMath.snapTarget(
                    offset: offset, projectedOffset: projected,
                    count: count)
                // A short fast flick whose damped projection
                // rounds back to the start still advances one:
                // the finger clearly meant to move.
                let startIndex = Int(start.rounded())
                if target == startIndex,
                   abs(offset - start) < 0.35,
                   abs(projected - offset) > 0.45 {
                    target = startIndex
                        + (projected > offset ? 1 : -1)
                }
                target = min(max(target, startIndex - 10),
                             startIndex + 10)
                onSettle(min(max(target, 0), count - 1))
            }
    }
}

/// Cover-colour backdrop as an equatable leaf: dragging
/// re-renders the flow every frame, and without this the
/// full-screen blur recomposited on every one of those frames
/// even though it only changes when the centre cover does.
struct CoverFlowBackdrop: View, Equatable {
    let cover: String?
    let base: Color
    let size: CGSize
    let reduceMotion: Bool
    var body: some View {
        ZStack {
            LinearGradient(colors: [base.opacity(0.85),
                                    base.opacity(0.45),
                                    Color.black.opacity(0.92)],
                           startPoint: .top, endPoint: .bottom)
            if let cover {
                CoverImage(cover: cover, large: true)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .blur(radius: 70)
                    .opacity(0.5)
                    .scaleEffect(1.25)
                    .animation(reduceMotion ? nil
                               : .easeInOut(duration: 0.45),
                               value: cover)
            }
            RadialGradient(colors: [.clear, .black.opacity(0.45)],
                           center: .center,
                           startRadius: size.width * 0.35,
                           endRadius: size.width * 0.95)
        }
        .ignoresSafeArea()
    }
}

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
    @State private var backdropColour: Color?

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
                backdrop(size: geo.size)
                if songs.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "music.note")
                            .font(.system(size: 44))
                            .foregroundStyle(.white.opacity(0.7))
                        Text("队列里还没有歌曲")
                            .foregroundStyle(.white.opacity(0.85))
                    }
                } else {
                    content(size: geo.size)
                }
                VStack {
                    HStack {
                        Button { dismiss() } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(.white.opacity(0.14), in: Circle())
                        }
                        .accessibilityLabel("关闭 Cover Flow")
                        Spacer()
                        Text("Cover Flow")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.85))
                        Spacer()
                        Button { showLibraryFlow = true } label: {
                            Image(systemName: "music.note.list")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(.white.opacity(0.14), in: Circle())
                        }
                        .accessibilityLabel("切换到音乐库 Cover Flow")
                    }
                    .padding(.horizontal, 16)
                    Spacer()
                }
                .padding(.top, 8)
                if showQueue { queueOverlay }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .preferredColorScheme(.dark)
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
            // External track changes (next/previous, auto-advance,
            // lock-screen controls) move the centre to match.
            // If the queue was replaced while a drag was in flight,
            // discard that gesture's stale origin before syncing.
            // A drag in flight wins: yanking the offset to the
            // new track mid-gesture fights the finger, and the
            // release settle re-syncs centre and player anyway.
            guard !dragging else { return }
            let target = Double(currentIndex)
            if abs(target - offset) > 8 {
                offset = target
            } else if target != offset {
                withAnimation(settleAnimation(distance: abs(target - offset))) { offset = target }
            }
        }
        .onChange(of: songs.count) { _ in
            offset = min(max(offset, 0), Double(max(songs.count - 1, 0)))
        }
        .task(id: centreSong?.id) {
            guard let song = centreSong else { return }
            if let colour = await CoverFlowColourCache.shared.colour(for: song),
               !Task.isCancelled, centreSong?.id == song.id {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
                    backdropColour = colour
                }
            }
            await preloadNeighbours()
        }
    }

    /// Warm the neighbours so a flick never lands on a
    /// placeholder; the cache dedupes and caps itself.
    private func preloadNeighbours() async {
        // Concurrent, not serial: a flick crosses several
        // covers faster than one-at-a-time loads can warm them.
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

    /// Longer travel gets a longer spring, and damping stays
    /// high enough that the centre cover lands instead of
    /// bouncing past its slot and back.
    private func settleAnimation(distance: Double) -> Animation? {
        reduceMotion ? .easeOut(duration: 0.18)
            : .spring(response: min(0.62, 0.38 + 0.045 * distance),
                      dampingFraction: 0.88)
    }

    // MARK: Backdrop

    private func backdrop(size: CGSize) -> some View {
        CoverFlowBackdrop(cover: centreSong?.cover,
                          base: backdropColour ?? themeStore.palette.accent,
                          size: size, reduceMotion: reduceMotion)
            .equatable()
    }

    // MARK: Flow + info + controls

    private func content(size: CGSize) -> some View {
        if size.width > size.height {
            // Landscape is the primary iPhone Cover Flow experience:
            // artwork owns the left side while playback information and
            // compact transport controls stay visible on the right.
            let cover = min(230, size.height * 0.48, size.width * 0.29)
            return AnyView(
                HStack(spacing: 12) {
                    flow(cover: cover, width: size.width * 0.56)
                        .frame(height: cover * CoverFlowMath.heightFactor)
                    VStack(spacing: 10) {
                        info
                        Spacer(minLength: 0)
                        CoverFlowProgress(clock: player.clock) {
                            player.seek($0)
                        }
                        .padding(.horizontal, 4)
                        controls(compact: true)
                    }
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16)
                .padding(.top, 52)
                .padding(.bottom, 12)
            )
        }

        let cover = max(120, min(size.width * 0.58,
                                 (size.height - 300) / CoverFlowMath.heightFactor, 320))
        return AnyView(
            VStack(spacing: 0) {
                Spacer(minLength: 56)
                flow(cover: cover, width: size.width)
                    .frame(height: cover * CoverFlowMath.heightFactor)
                info
                    .padding(.top, 10)
                Spacer(minLength: 8)
                CoverFlowProgress(clock: player.clock) { player.seek($0) }
                    .padding(.horizontal, 28)
                controls(compact: false)
                    .padding(.top, 6)
                    .padding(.bottom, 18)
            }
        )
    }

    private func flow(cover: CGFloat, width: CGFloat) -> some View {
        ZStack {
            ForEach(CoverFlowMath.visibleRange(offset: offset,
                                               count: songs.count),
                    id: \.self) { index in
                coverItem(songs[index], index: index, cover: cover)
            }
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .modifier(CoverFlowDragModifier(
            offset: $offset, dragging: $dragging,
            count: songs.count, cover: cover, width: width,
            onTapCentre: {
                if centreIndex == currentIndex { player.toggle() }
                else { settle(to: centreIndex) }
            },
            onSettle: { settle(to: $0) },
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
                           ? "播放或暂停当前歌曲" : "选择并播放这首歌") {
            if index == centreIndex, abs(offset - Double(index)) < 0.01 {
                player.toggle()
            } else {
                settle(to: index)
            }
        }
    }

    private var info: some View {
        VStack(spacing: 3) {
            Text(centreSong?.name ?? "")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Text(centreSong?.artist ?? "")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
            Text(infoDetail)
                .font(.caption)
                .foregroundStyle(.white.opacity(0.55))
                .lineLimit(1)
        }
        .padding(.horizontal, 32)
        .id(centreSong?.id)
        .transition(.opacity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2),
                   value: centreSong?.id)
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
        HStack(spacing: compact ? 8 : 26) {
            controlButton(player.shuffle ? "shuffle.circle.fill" : "shuffle",
                          label: "随机播放",
                          size: compact ? 15 : 19,
                          compact: compact,
                          tint: player.shuffle ? .white : .white.opacity(0.6)) {
                player.shuffle.toggle()
            }
            controlButton("backward.fill", label: "上一首",
                          size: compact ? 19 : 26, compact: compact) {
                player.previous()
            }
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: compact ? 23 : 30, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: compact ? 52 : 64, height: compact ? 52 : 64)
                    .background(.white, in: Circle())
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            }
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            controlButton("forward.fill", label: "下一首",
                          size: compact ? 19 : 26, compact: compact) {
                player.next()
            }
            controlButton(player.repeatOne ? "repeat.1" : "repeat",
                          label: "循环", size: compact ? 15 : 19,
                          compact: compact,
                          tint: player.repeatOne ? .white : .white.opacity(0.6)) {
                player.repeatOne.toggle()
            }
            controlButton("list.bullet", label: "播放列表",
                          compact: compact) {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    showQueue = true
                }
            }
        }
    }

    private func controlButton(_ icon: String, label: String,
                               size: CGFloat = 19,
                               compact: Bool = false,
                               tint: Color = .white,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: compact ? 34 : 44,
                       height: compact ? 38 : 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private var queueOverlay: some View {
        ZStack {
            Color.black.opacity(0.55)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                        showQueue = false
                    }
                }
            VStack(spacing: 0) {
                HStack {
                    Text("播放列表")
                        .font(.headline)
                        .foregroundStyle(.white)
                    Spacer()
                    Button { showQueue = false } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.white.opacity(0.7))
                            .frame(width: 36, height: 36)
                    }
                    .accessibilityLabel("关闭播放列表")
                }
                .padding(.horizontal, 18)
                .padding(.top, 14)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                            Button {
                                showQueue = false
                                settle(to: index)
                            } label: {
                                HStack(spacing: 12) {
                                    CoverImage(cover: song.cover)
                                        .frame(width: 40, height: 40)
                                        .clipShape(RoundedRectangle(cornerRadius: 7))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(song.name)
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text(song.artist)
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.6))
                                            .lineLimit(1)
                                    }
                                    Spacer()
                                    if index == currentIndex {
                                        Image(systemName: player.isPlaying
                                              ? "waveform" : "pause.fill")
                                            .foregroundStyle(.white)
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
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .padding(.horizontal, 20)
        }
        .transition(.opacity)
    }

    // MARK: Interaction

    private func step(_ delta: Int) {
        guard !songs.isEmpty else { return }
        settle(to: min(max(centreIndex + delta, 0), songs.count - 1))
    }

    /// Land on a cover and make it the playing song, so the centre
    /// and the player can never disagree.
    private func settle(to target: Int) {
        guard songs.indices.contains(target) else { return }
        withAnimation(settleAnimation(distance: abs(Double(target) - offset))) { offset = Double(target) }
        if target != currentIndex {
            player.play(songs[target], in: songs)
        }
    }
}

/// Progress bound to the playback clock only, so the flow itself
/// does not re-render on every position tick.
private struct CoverFlowProgress: View {
    @ObservedObject var clock: PlaybackClock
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
            .tint(.white)
            HStack {
                Text(timeText(scrubbing ?? clock.position))
                Spacer()
                Text(timeText(clock.duration))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.white.opacity(0.6))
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
    @State private var dragging = false
    @State private var backdropColour: Color?
    @State private var detailItem: LibraryCoverFlowItem?
    @State private var showQueueFlow = false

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

    /// Longer travel gets a longer spring, and damping stays
    /// high enough that the centre cover lands instead of
    /// bouncing past its slot and back.
    private func settleAnimation(distance: Double) -> Animation? {
        reduceMotion ? .easeOut(duration: 0.18)
            : .spring(response: min(0.62, 0.38 + 0.045 * distance),
                      dampingFraction: 0.88)
    }

    var body: some View {
        GeometryReader { geo in
            let landscape = geo.size.width > geo.size.height
            ZStack {
                backdrop(size: geo.size)
                VStack(spacing: 0) {
                    topBar
                    categoryBar
                        .padding(.top, 4)
                    if items.isEmpty {
                        emptyState
                    } else if landscape {
                        landscapeContent(size: geo.size)
                    } else {
                        portraitContent(size: geo.size)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .preferredColorScheme(.dark)
        .background(CoverFlowKeyCatcher(
            onLeft: { step(-1) }, onRight: { step(1) },
            onSpace: { playCentre() }).frame(width: 0, height: 0))
        .fullScreenCover(isPresented: $showQueueFlow) {
            CoverFlowView()
                .environmentObject(player)
                .environmentObject(library)
        }
        .sheet(item: $detailItem) { item in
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
            SodaOrientationController.leaveCoverFlow(token: orientationToken)
        }
        .onChange(of: category) { newValue in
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
            guard let item = centreItem else { return }
            if let colour = await CoverFlowColourCache.shared
                .colour(forCover: item.cover),
               !Task.isCancelled, centreItem?.id == item.id {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.45)) {
                    backdropColour = colour
                }
            }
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
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("关闭 Cover Flow")
            Spacer()
            Text("Cover Flow")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))
            Spacer()
            Button { showQueueFlow = true } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.14), in: Circle())
            }
            .accessibilityLabel("切换到播放队列 Cover Flow")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    private var categoryBar: some View {
        // Four categories no longer fit a narrow phone in one
        // fixed row; scroll sideways instead of squeezing.
        ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
            ForEach(LibraryCoverFlowCategory.allCases) { item in
                Button {
                    savedOffsets[category] = offset
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                        category = item
                    }
                } label: {
                    Text(item.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(category == item ? .black : .white)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .background(category == item
                                    ? AnyShapeStyle(Color.white)
                                    : AnyShapeStyle(Color.white.opacity(0.14)),
                                    in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.title)
                .accessibilityHint(category == item ? "当前浏览分类" : "切换到\(item.title)")
                .accessibilityAddTraits(category == item ? [.isSelected] : [])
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
                .foregroundStyle(.white.opacity(0.7))
            Text("\(category.title)还是空的")
                .font(.headline)
                .foregroundStyle(.white)
            Text(category.emptyMessage)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
        }
    }

    private func portraitContent(size: CGSize) -> some View {
        let cover = max(96, min(size.width * 0.58,
                                (size.height - 330) / CoverFlowMath.heightFactor, 320))
        return VStack(spacing: 0) {
            Spacer(minLength: 12)
            flow(cover: cover, width: size.width)
                .frame(height: cover * CoverFlowMath.heightFactor)
            info().padding(.top, 10)
            Spacer(minLength: 8)
            actions
                .padding(.bottom, 22)
        }
    }

    /// Landscape is the immersive shelf: covers take the height
    /// of the screen and the title / actions sit beside them
    /// instead of squeezing under.
    private func landscapeContent(size: CGSize) -> some View {
        let cover = max(96, min((size.height - 150) / CoverFlowMath.heightFactor,
                                size.width * 0.34, 340))
        return HStack(spacing: 8) {
            flow(cover: cover, width: size.width * 0.68)
                .frame(width: size.width * 0.68, height: cover * CoverFlowMath.heightFactor)
            VStack(alignment: .leading, spacing: 14) {
                info(alignment: .leading)
                actions
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.trailing, 24)
        }
        .frame(maxHeight: .infinity)
    }

    private func flow(cover: CGFloat, width: CGFloat) -> some View {
        ZStack {
            ForEach(CoverFlowMath.visibleRange(offset: offset,
                                               count: items.count),
                    id: \.self) { index in
                coverItem(items[index], index: index, cover: cover)
            }
        }
        .frame(width: width)
        .contentShape(Rectangle())
        .modifier(CoverFlowDragModifier(
            offset: $offset, dragging: $dragging,
            count: items.count, cover: cover, width: width,
            onTapCentre: { detailItem = centreItem },
            onSettle: { settle(to: $0) },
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
                           ? "打开此项目" : "选择此封面") {
            if index == centreIndex,
               abs(offset - Double(index)) < 0.01 {
                detailItem = item
            } else {
                settle(to: index)
            }
        }
    }

    private func info(alignment: HorizontalAlignment = .center) -> some View {
        VStack(alignment: alignment, spacing: 3) {
            Text(centreItem?.title ?? "")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(2)
                .multilineTextAlignment(alignment == .center ? .center : .leading)
            Text(centreItem?.subtitle ?? "")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.75))
                .lineLimit(1)
            Text(items.isEmpty ? "" : "\(centreIndex + 1) / \(items.count)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
        }
        .padding(.horizontal, alignment == .center ? 32 : 0)
        .id(centreItem?.id)
        .transition(.opacity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2),
                   value: centreItem?.id)
    }

    private var actions: some View {
        HStack(spacing: 12) {
            Button { playCentre() } label: {
                Label("播放", systemImage: "play.fill")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 48)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(centreItem?.playSongs.isEmpty ?? true)
            .opacity((centreItem?.playSongs.isEmpty ?? true) ? 0.45 : 1)
            Button {
                if let centreItem { detailItem = centreItem }
            } label: {
                Label("打开", systemImage: "chevron.right")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 48)
                    .background(.white.opacity(0.16), in: Capsule())
            }
            .buttonStyle(.plain)
        }
    }

    private func backdrop(size: CGSize) -> some View {
        CoverFlowBackdrop(cover: centreItem?.cover,
                          base: backdropColour ?? themeStore.palette.accent,
                          size: size, reduceMotion: reduceMotion)
            .equatable()
    }

    private func step(_ delta: Int) {
        guard !items.isEmpty else { return }
        settle(to: min(max(centreIndex + delta, 0), items.count - 1))
    }

    private func settle(to target: Int) {
        guard items.indices.contains(target) else { return }
        withAnimation(settleAnimation(distance: abs(Double(target) - offset))) { offset = Double(target) }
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
