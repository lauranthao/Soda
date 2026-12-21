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
    /// Centre-to-centre spacing at distance one, in cover widths.
    static let spacingFactor = 0.82

    static func transform(distance d: Double) -> CoverFlowTransform {
        let a = abs(d)
        let sign: Double = d < 0 ? -1 : 1
        // Far covers compress toward the centre line instead of
        // marching off at a constant step: the classic spatial
        // bunching at the edges of the flow.
        let x = sign * spacingFactor * pow(a, 0.86)
        let rotation = -min(max(d, -1.15), 1.15) * 52
        let scale = 1 / (1 + 0.17 * a)
        let opacity: Double
        if a <= 3 {
            opacity = 1 - 0.08 * a
        } else {
            opacity = max(0, 0.76 - (a - 3) * 0.5)
        }
        return CoverFlowTransform(
            rotationDegrees: rotation,
            scale: scale,
            xFactor: x,
            yFactor: 0.012 * min(a, 3),
            opacity: opacity,
            brightness: -0.13 * min(a, 3),
            zIndex: -a)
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
private final class CoverFlowColourCache {
    static let shared = CoverFlowColourCache()
    private let cache = NSCache<NSString, UIColor>()
    private let context = CIContext(options: [.useSoftwareRenderer: false])

    func cached(_ key: String) -> Color? {
        cache.object(forKey: key as NSString).map { Color($0) }
    }

    func colour(for song: Song) async -> Color? {
        let key = song.cover ?? song.id
        if let hit = cached(key) { return hit }
        guard let image = await CoverCache.shared.image(for: song.cover),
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
private struct CoverFlowKeyCatcher: UIViewRepresentable {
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

struct CoverFlowView: View {
    @EnvironmentObject var player: Player
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @ObservedObject private var themeStore = ThemeStore.shared

    @State private var offset: Double = 0
    @State private var dragStartOffset: Double?
    @State private var dragging = false
    @State private var showQueue = false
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
                        Color.clear.frame(width: 44, height: 44)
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
        .background(CoverFlowKeyCatcher(
            onLeft: { step(-1) }, onRight: { step(1) },
            onSpace: { player.toggle() }).frame(width: 0, height: 0))
        .onAppear { offset = Double(currentIndex) }
        .onChange(of: player.current?.id) { _ in
            // External track changes (next/previous, auto-advance,
            // lock-screen controls) move the centre to match.
            guard !dragging else { return }
            let target = Double(currentIndex)
            if abs(target - offset) > 8 {
                offset = target
            } else if target != offset {
                withAnimation(settleAnimation) { offset = target }
            }
        }
        .onChange(of: centreIndex) { _ in
            if dragging {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            }
            Task { await preloadNeighbours() }
        }
        .onChange(of: songs.count) { _ in
            offset = min(max(offset, 0), Double(max(songs.count - 1, 0)))
        }
        .task(id: centreSong?.id) {
            guard let song = centreSong else { return }
            if let colour = await CoverFlowColourCache.shared.colour(for: song),
               centreSong?.id == song.id {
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
        for index in CoverFlowMath.visibleRange(offset: offset,
                                                count: songs.count)
        where index != centreIndex {
            _ = await CoverCache.shared.image(for: songs[index].cover)
        }
    }

    private var settleAnimation: Animation? {
        reduceMotion ? .easeOut(duration: 0.18)
            : .spring(response: 0.45, dampingFraction: 0.82)
    }

    // MARK: Backdrop

    private func backdrop(size: CGSize) -> some View {
        let base = backdropColour ?? themeStore.palette.accent
        return ZStack {
            LinearGradient(colors: [base.opacity(0.85),
                                    base.opacity(0.45),
                                    Color.black.opacity(0.92)],
                           startPoint: .top, endPoint: .bottom)
            if let song = centreSong {
                CoverImage(cover: song.cover, large: true)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .blur(radius: 70)
                    .opacity(0.5)
                    .scaleEffect(1.25)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.45),
                               value: song.id)
            }
            RadialGradient(colors: [.clear, .black.opacity(0.45)],
                           center: .center,
                           startRadius: size.width * 0.35,
                           endRadius: size.width * 0.95)
        }
        .ignoresSafeArea()
    }

    // MARK: Flow + info + controls

    private func content(size: CGSize) -> some View {
        let cover = max(96, min(size.width * 0.58, (size.height - 300) / 1.42, 320))
        return VStack(spacing: 0) {
            Spacer(minLength: 56)
            flow(cover: cover, width: size.width)
                .frame(height: cover * 1.42)
            info
                .padding(.top, 10)
            Spacer(minLength: 8)
            CoverFlowProgress(clock: player.clock) { player.seek($0) }
                .padding(.horizontal, 28)
            controls
                .padding(.top, 6)
                .padding(.bottom, 18)
        }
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
        .gesture(dragGesture(cover: cover, width: width))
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
        let t = CoverFlowMath.transform(distance: Double(index) - offset)
        let isCentre = index == centreIndex
        return VStack(spacing: 6) {
            artwork(song, size: cover)
                .shadow(color: .black.opacity(isCentre ? 0.45 : 0.3),
                        radius: isCentre ? 24 : 12, y: 10)
            reflection(song, size: cover)
        }
        .frame(width: cover, height: cover * 1.42, alignment: .top)
        .scaleEffect(t.scale)
        .rotation3DEffect(.degrees(t.rotationDegrees),
                          axis: (x: 0, y: 1, z: 0),
                          anchor: .center, perspective: 0.45)
        .offset(x: t.xFactor * cover, y: t.yFactor * cover)
        .brightness(t.brightness)
        .opacity(t.opacity)
        .zIndex(t.zIndex)
        .accessibilityLabel("\(song.name)，\(song.artist)")
        .accessibilityAddTraits(isCentre ? [.isSelected] : [])
    }

    private func artwork(_ song: Song, size: CGFloat) -> some View {
        CoverImage(cover: song.cover, large: true)
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(.white.opacity(0.16), lineWidth: 0.5))
    }

    /// The reflection is the same artwork flipped under a fading
    /// mask and transformed with the cover, so side covers reflect
    /// in their own perspective instead of pasted flat.
    private func reflection(_ song: Song, size: CGFloat) -> some View {
        artwork(song, size: size)
            .scaleEffect(x: 1, y: -1)
            .frame(width: size, height: size * 0.34, alignment: .top)
            .clipped()
            .mask(
                LinearGradient(colors: [.black.opacity(0.55), .clear],
                               startPoint: .top, endPoint: .bottom))
            .opacity(0.5)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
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

    private var controls: some View {
        HStack(spacing: 26) {
            controlButton(player.shuffle ? "shuffle.circle.fill" : "shuffle",
                          label: "随机播放",
                          tint: player.shuffle ? .white : .white.opacity(0.6)) {
                player.shuffle.toggle()
            }
            controlButton("backward.fill", label: "上一首", size: 26) {
                player.previous()
            }
            Button { player.toggle() } label: {
                Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.black)
                    .frame(width: 64, height: 64)
                    .background(.white, in: Circle())
                    .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            }
            .accessibilityLabel(player.isPlaying ? "暂停" : "播放")
            controlButton("forward.fill", label: "下一首", size: 26) {
                player.next()
            }
            controlButton(player.repeatOne ? "repeat.1" : "repeat",
                          label: "循环",
                          tint: player.repeatOne ? .white : .white.opacity(0.6)) {
                player.repeatOne.toggle()
            }
            controlButton("list.bullet", label: "播放列表") {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    showQueue = true
                }
            }
        }
    }

    private func controlButton(_ icon: String, label: String,
                               size: CGFloat = 19,
                               tint: Color = .white,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(tint)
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

    private func dragGesture(cover: CGFloat, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if dragStartOffset == nil {
                    dragStartOffset = offset
                    dragging = true
                }
                guard let start = dragStartOffset else { return }
                let spacing = cover * CoverFlowMath.spacingFactor
                let raw = start - Double(value.translation.width / spacing)
                offset = CoverFlowMath.rubberBanded(raw, count: songs.count)
            }
            .onEnded { value in
                let start = dragStartOffset ?? offset
                dragStartOffset = nil
                dragging = false
                let spacing = cover * CoverFlowMath.spacingFactor
                if abs(value.translation.width) < 8,
                   abs(value.translation.height) < 8 {
                    // A tap: which cover sits under the finger?
                    let dx = Double((value.location.x - width / 2) / spacing)
                    let tapped = min(max(Int((offset + dx).rounded()), 0),
                                     songs.count - 1)
                    if tapped == centreIndex && offset == Double(tapped) {
                        player.toggle()
                    } else {
                        settle(to: tapped)
                    }
                    return
                }
                let projected = start
                    - Double(value.predictedEndTranslation.width / spacing)
                let target = CoverFlowMath.snapTarget(
                    offset: offset, projectedOffset: projected,
                    count: songs.count)
                settle(to: target)
            }
    }

    private func step(_ delta: Int) {
        guard !songs.isEmpty else { return }
        settle(to: min(max(centreIndex + delta, 0), songs.count - 1))
    }

    /// Land on a cover and make it the playing song, so the centre
    /// and the player can never disagree.
    private func settle(to target: Int) {
        guard songs.indices.contains(target) else { return }
        withAnimation(settleAnimation) { offset = Double(target) }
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
