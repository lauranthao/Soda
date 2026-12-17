import CoreText
import QuartzCore
import SwiftUI

/// The one display link behind every per-frame lyric consumer:
/// the player's line cursor and each karaoke host's wipe.
///
/// Each host used to run its own `CADisplayLink`, and the player
/// ran another for the cursor — with the immersive, minimal and
/// apple columns pre-mounted beside the visible one, three or four
/// links fired on every frame to advance one sung line. Subscribers
/// register a step closure under an identity; the link exists only
/// while at least one subscriber is registered, runs at up to
/// 60 fps (uncapped it runs at 120 Hz on ProMotion for no visible
/// gain — the wipe's 1/64-step check already skips still frames),
/// and steps subscribers in registration order. A step may
/// unregister itself or others (a line change tears hosts down
/// mid-frame), so iteration walks a snapshot and re-checks each
/// registration before calling it.
@MainActor
final class LyricFrameDriver {
    static let shared = LyricFrameDriver()

    private struct Entry {
        weak var owner: AnyObject?
        let step: () -> Void
    }
    private var steps: [Entry] = []
    private var displayLink: CADisplayLink?

    private init() {}

    func register(_ owner: AnyObject, step: @escaping () -> Void) {
        pruneDeadOwners()
        guard !steps.contains(where: { $0.owner === owner }) else { return }
        steps.append(Entry(owner: owner, step: step))
        startLinkIfNeeded()
    }

    func unregister(_ owner: AnyObject) {
        steps.removeAll { $0.owner == nil || $0.owner === owner }
        if steps.isEmpty {
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    /// Owners are held weakly: a host dropped without stopping
    /// leaves a dead entry, pruned here instead of firing into a
    /// reused identity.
    private func pruneDeadOwners() {
        steps.removeAll { $0.owner == nil }
        if steps.isEmpty {
            displayLink?.invalidate()
            displayLink = nil
        }
    }

    private func startLinkIfNeeded() {
        guard displayLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(tick))
        #if os(macOS)
        if #available(macOS 14.0, *) {
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        }
        #else
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        #endif
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    @objc private func tick() {
        pruneDeadOwners()
        for entry in steps where entry.owner != nil
            && steps.contains(where: { $0.owner === entry.owner }) {
            entry.step()
        }
    }
}

/// The active lyric line, drawn imperatively.
///
/// The wipe used to ride a `TimelineView`: a SwiftUI value changed on every
/// display frame, so SwiftUI re-measured the line — and the page's whole
/// layout chain above it — for as long as a verbatim line was on screen,
/// worth ~40% of a core to fade a handful of glyphs (the vinyl learnt the
/// same lesson). A display link now advances the per-character opacities and
/// redraws the Core Text line directly: the geometry never changes, so the
/// layout above it never hears a frame.
struct KaraokeLyricLine: PlatformViewRepresentable {
    let line: LyricLine
    let words: [LyricWord]
    let size: CGFloat
    let weight: Font.Weight
    var color: Color = .white
    var alignment: NSTextAlignment = .left
    var rounded: Bool = false
    /// The wipe only advances while this reads true; otherwise the line stays
    /// frozen exactly where it was.
    let playing: Bool

    #if os(macOS)
    func makeNSView(context: Context) -> KaraokeLineView {
        let view = KaraokeLineView()
        view.update(line: line, words: words, size: size, weight: weight,
                    color: color, alignment: alignment, rounded: rounded,
                    playing: playing)
        return view
    }

    func updateNSView(_ view: KaraokeLineView, context: Context) {
        view.update(line: line, words: words, size: size, weight: weight,
                    color: color, alignment: alignment, rounded: rounded,
                    playing: playing)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: KaraokeLineView, context: Context) -> CGSize? {
        KaraokeLineView.fittedSize(line: line, size: size, weight: weight,
                                   alignment: alignment, rounded: rounded,
                                   width: proposal.width)
    }
    #else
    func makeUIView(context: Context) -> KaraokeLineView {
        let view = KaraokeLineView()
        view.update(line: line, words: words, size: size, weight: weight,
                    color: color, alignment: alignment, rounded: rounded,
                    playing: playing)
        return view
    }

    func updateUIView(_ view: KaraokeLineView, context: Context) {
        view.update(line: line, words: words, size: size, weight: weight,
                    color: color, alignment: alignment, rounded: rounded,
                    playing: playing)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: KaraokeLineView, context: Context) -> CGSize? {
        KaraokeLineView.fittedSize(line: line, size: size, weight: weight,
                                   alignment: alignment, rounded: rounded,
                                   width: proposal.width)
    }
    #endif
}

/// What the line draws, shared by both platforms' hosts: rebuilds the
/// attributed line from the current playback time, one wipe step at a time.
@MainActor
private struct KaraokeLineContent {
    private var line: LyricLine?
    private var words: [LyricWord] = []
    private var style: RubyAttributedString.Style?
    private var lastQuantizedAlphas: [Int] = []
    /// Per-character ramp timing for the current line, resolved
    /// once when the line changes — never per frame.
    private var wipeTable: LyricWipeTable?
    /// This frame's opacities, computed by `wipeHasMoved` and
    /// reused by the draw it triggers, so a frame evaluates the
    /// wipe once instead of twice.
    private var frameAlphas: [Double] = []
    private var frameAlphasTime: TimeInterval?
    /// The inputs the live style was built from. SwiftUI re-evaluates the
    /// host on every state change above it and calls `update` with the same
    /// values; rebuilding the style and clearing the wipe's dedup state on
    /// each of those calls would throw away the 1/64-step check and force a
    /// full redraw of a line that has not moved. Only a real input change
    /// rebuilds.
    private var lastLine: LyricLine?
    private var lastWords: [LyricWord] = []
    private var lastSize: CGFloat = 0
    private var lastWeight: PlatformFont.Weight?
    private var lastColor: PlatformColor?
    private var lastAlignment: NSTextAlignment = .left
    private var lastRounded = false
    private var lastScript: LyricScript = .original

    /// Rebuilds the style when any input moved; returns whether it did.
    @discardableResult
    mutating func update(line: LyricLine, words: [LyricWord], size: CGFloat,
                         weight: Font.Weight, color: PlatformColor,
                         alignment: NSTextAlignment, rounded: Bool) -> Bool {
        let platformWeight = weight.platform
        guard line != lastLine || words != lastWords || size != lastSize
                || lastWeight.map({ $0 != platformWeight }) ?? true
                || lastColor.map({ $0 != color }) ?? true
                || alignment != lastAlignment || rounded != lastRounded
                || SettingsManager.shared.lyricScript != lastScript
        else { return false }
        lastLine = line
        lastWords = words
        lastSize = size
        lastWeight = platformWeight
        lastColor = color
        lastAlignment = alignment
        lastRounded = rounded
        lastScript = SettingsManager.shared.lyricScript
        self.line = line
        self.words = words
        wipeTable = LyricWipeTable(line: line, words: words)
        frameAlphas = []
        frameAlphasTime = nil
        lastQuantizedAlphas = []
        style = RubyAttributedString.Style(
            size: size,
            weight: weight.platform,
            color: color,
            rubyColor: color.withAlphaComponent(color.cgColor.alpha * 0.72),
            rubyScale: 0.5,
            alignment: alignment,
            rounded: rounded
        )
        return true
    }

    mutating func attributed(at time: TimeInterval) -> NSAttributedString? {
        guard let line, let style else { return nil }
        if frameAlphasTime != time {
            wipeTable?.alphas(at: time, into: &frameAlphas)
            frameAlphasTime = time
        }
        return RubyAttributedString.make(segments(for: line), style: style, alphas: frameAlphas)
    }

    /// Whether the wipe has visibly moved since the last redraw, judged in
    /// 1/64 alpha steps: the line holds still for whole seconds at a time, and
    /// there is no reason to rebuild the Core Text line on those frames.
    mutating func wipeHasMoved(at time: TimeInterval) -> Bool {
        guard line != nil, !words.isEmpty, let wipeTable else { return false }
        wipeTable.alphas(at: time, into: &frameAlphas)
        frameAlphasTime = time
        var moved = frameAlphas.count != lastQuantizedAlphas.count
        if !moved {
            for (index, alpha) in frameAlphas.enumerated()
            where Int((alpha * 64).rounded()) != lastQuantizedAlphas[index] {
                moved = true
                break
            }
        }
        guard moved else { return false }
        lastQuantizedAlphas = frameAlphas.map { Int(($0 * 64).rounded()) }
        return true
    }

    func fittedSize(width: CGFloat?) -> CGSize? {
        guard let line, let style else { return nil }
        let attributed = RubyAttributedString.make(segments(for: line), style: style)
        guard let proposed = width, proposed.isFinite, proposed > 0 else {
            let fitted = RubyAttributedString.fittedSize(attributed, width: .greatestFiniteMagnitude)
            return CGSize(width: ceil(fitted.width), height: ceil(fitted.height))
        }
        let fitted = RubyAttributedString.fittedSize(attributed, width: proposed)
        return CGSize(width: proposed, height: ceil(fitted.height))
    }

    /// The line's runs — the furigana segments when the reader has chosen
    /// them, else the plain text; the wipe rides either.
    private func segments(for line: LyricLine) -> [RubySegment] {
        if SettingsManager.shared.lyricsAnnotation == .furigana, let furigana = line.furigana {
            return furigana
        }
        return [RubySegment(line.displayText)]
    }
}

#if os(macOS)
/// The host for a karaoke line: draws the line, and runs a display link that
/// redraws it at up to 60 fps while the wipe is advancing.
final class KaraokeLineView: NSView {
    private var content = KaraokeLineContent()
    private var playing = false

    // No deinit teardown: the driver holds owners weakly and
    // prunes a dropped host's step on its next tick.

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(line: LyricLine, words: [LyricWord], size: CGFloat,
                weight: Font.Weight, color: Color, alignment: NSTextAlignment,
                rounded: Bool, playing: Bool) {
        let changed = content.update(line: line, words: words, size: size, weight: weight,
                       color: PlatformColor(color), alignment: alignment,
                       rounded: rounded)
        let playingChanged = playing != self.playing
        if playingChanged {
            self.playing = playing
            if playing {
                startDisplayLink()
            } else {
                stopDisplayLink()
            }
        }
        if changed || playingChanged {
            needsDisplay = true
        }
    }

    static func fittedSize(line: LyricLine, size: CGFloat, weight: Font.Weight,
                           alignment: NSTextAlignment, rounded: Bool,
                           width: CGFloat?) -> CGSize? {
        var content = KaraokeLineContent()
        content.update(line: line, words: [], size: size, weight: weight,
                       color: .white, alignment: alignment, rounded: rounded)
        return content.fittedSize(width: width)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            stopDisplayLink()
        } else if playing {
            startDisplayLink()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext,
              let attributed = content.attributed(at: PlayerService.shared.lyricPlaybackTime)
        else { return }
        RubyAttributedString.draw(attributed, in: bounds, context: context)
    }

    private func startDisplayLink() {
        LyricFrameDriver.shared.register(self) { [weak self] in
            guard let self,
                  content.wipeHasMoved(at: PlayerService.shared.lyricPlaybackTime)
            else { return }
            needsDisplay = true
        }
    }

    private func stopDisplayLink() {
        LyricFrameDriver.shared.unregister(self)
    }
}
#else
/// The host for a karaoke line: draws the line, and runs a display link that
/// redraws it at up to 60 fps while the wipe is advancing.
final class KaraokeLineView: UIView {
    private var content = KaraokeLineContent()
    private var playing = false

    // No deinit teardown: the driver holds owners weakly and
    // prunes a dropped host's step on its next tick.

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        // The wipe redraws itself through the display link; the view only
        // needs a fresh draw when its size actually changes (see
        // `layoutSubviews`). `.redraw` redrew on every bounds change,
        // including the ones the size animation drives each frame.
        contentMode = .topLeft
        contentScaleFactor = max(2, traitCollection.displayScale)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func update(line: LyricLine, words: [LyricWord], size: CGFloat,
                weight: Font.Weight, color: Color, alignment: NSTextAlignment,
                rounded: Bool, playing: Bool) {
        let changed = content.update(line: line, words: words, size: size, weight: weight,
                       color: PlatformColor(color), alignment: alignment,
                       rounded: rounded)
        let playingChanged = playing != self.playing
        if playingChanged {
            self.playing = playing
            if playing {
                startDisplayLink()
            } else {
                stopDisplayLink()
            }
        }
        if changed || playingChanged {
            setNeedsDisplay()
        }
    }

    static func fittedSize(line: LyricLine, size: CGFloat, weight: Font.Weight,
                           alignment: NSTextAlignment, rounded: Bool,
                           width: CGFloat?) -> CGSize? {
        var content = KaraokeLineContent()
        content.update(line: line, words: [], size: size, weight: weight,
                       color: .white, alignment: alignment, rounded: rounded)
        return content.fittedSize(width: width)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stopDisplayLink()
        } else if playing {
            startDisplayLink()
        }
    }

    /// The size this view last drew at. With `contentMode = .topLeft` the
    /// system no longer redraws on bounds changes, so the view redraws
    /// itself — but only when the size actually moved, not on every layout
    /// pass the highlight animation triggers.
    private var drawnSize: CGSize = .zero

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != drawnSize else { return }
        drawnSize = bounds.size
        setNeedsDisplay()
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        contentScaleFactor = max(2, traitCollection.displayScale)
    }

    override func draw(_ rect: CGRect) {
        guard let context = UIGraphicsGetCurrentContext(),
              let attributed = content.attributed(at: PlayerService.shared.lyricPlaybackTime)
        else { return }
        context.saveGState()
        context.textMatrix = .identity
        // Core Text draws bottom-up; UIKit hands over a top-down context.
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        RubyAttributedString.draw(attributed, in: bounds, context: context)
        context.restoreGState()
    }

    private func startDisplayLink() {
        LyricFrameDriver.shared.register(self) { [weak self] in
            guard let self,
                  content.wipeHasMoved(at: PlayerService.shared.lyricPlaybackTime)
            else { return }
            setNeedsDisplay()
        }
    }

    private func stopDisplayLink() {
        LyricFrameDriver.shared.unregister(self)
    }
}
#endif
