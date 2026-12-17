import SwiftUI

/// The lyric itself, with furigana over the kanji when the reader asked for it
/// and the line has kanji worth annotating.
///
/// The karaoke wipe draws through the same `Canvas` as the furigana lines:
/// concatenating a `Text` per character here instead made SwiftUI rebuild and
/// re-resolve the whole line — and re-lay-out the page around it — on every
/// display frame while the song played. Lines with neither furigana nor a
/// wipe stay a plain `Text`.
struct LyricText: View {
    let line: LyricLine
    let size: CGFloat
    var weight: Font.Weight = .regular
    var color: Color = .primary
    var alignment: NSTextAlignment = .left
    var rounded: Bool = false
    /// Per-character opacity for the karaoke wipe, when there is one.
    var alphas: [Double]?
    /// Lay the line out with Core Text even when there is no wipe and no
    /// furigana. A word-timed line swaps between this view at rest and the
    /// karaoke overlay while it is sung; both are the same `RubyText` layout,
    /// so the swap never re-wraps the line. Left off, a plain line stays a
    /// plain `Text` — the cheaper path for lines that never wipe.
    var coreTextLayout = false

    @EnvironmentObject private var settings: SettingsManager

    private var displayText: String { line.displayText }
    /// Background-vocal lines sit smaller and dimmer than the lead.
    private var effectiveSize: CGFloat { line.isBackground ? size * 0.72 : size }

    var body: some View {
        if settings.lyricsAnnotation == .furigana, let furigana = line.furigana {
            RubyText(
                segments: furigana,
                size: effectiveSize,
                weight: weight,
                color: color,
                rubyColor: color.opacity(0.72),
                alignment: alignment,
                rounded: rounded,
                alphas: alphas
            )
            // The line is glyphs in a `Canvas`, which carries no text for
            // VoiceOver to read. Stand in the plain lyric; the readings are a
            // visual aid and would only clutter it spoken.
            .accessibilityRepresentation { Text(displayText.isEmpty ? "♪" : displayText) }
        } else if let alphas, !alphas.isEmpty {
            // The wipe used to be one `RubyText` per frame. Every frame that
            // view value changed, so SwiftUI re-measured it — and with it the
            // page's whole layout chain — while the karaoke line was up,
            // worth ~40% of a core. Laying the line out twice instead — dim
            // ink once, fixed, with the wiped ink as an overlay — keeps the
            // per-frame value inside the overlay: the row's layout inputs
            // never move, and only the overlay repaints.
            //
            // The overlay carries the wipe with the dim floor (0.28) removed,
            // so it composites *over* the base to exactly the intended
            // opacity: base 0.28 + overlay β reads 0.28 + 0.72β, which is the
            // wipe's own alpha when β = (α − 0.28) / 0.72. `Self.alphas` in
            // NowPlayingView is where that floor is defined.
            RubyText(
                segments: [RubySegment(displayText)],
                size: effectiveSize,
                weight: weight,
                color: color.opacity(0.28),
                alignment: alignment,
                rounded: rounded
            )
            .overlay {
                RubyText(
                    segments: [RubySegment(displayText)],
                    size: effectiveSize,
                    weight: weight,
                    color: color,
                    alignment: alignment,
                    rounded: rounded,
                    alphas: alphas.map { max(0, ($0 - 0.28) / 0.72) }
                )
            }
            // Keep the per-frame wipe inside this row's own geometry: without
            // it, every frame the overlay changes makes SwiftUI re-measure the
            // whole page above the line (#128 performance work).
            .geometryGroupIfAvailable()
            // The line is glyphs in a `Canvas`, which carries no text for
            // VoiceOver to read. Stand in the plain lyric.
            .accessibilityRepresentation { Text(displayText.isEmpty ? "♪" : displayText) }
        } else if coreTextLayout {
            // Same Core Text layout as the karaoke overlay, at rest: the
            // line keeps its wrap when the wipe takes over, instead of
            // jumping from SwiftUI `Text` layout to Core Text layout.
            RubyText(
                segments: [RubySegment(displayText)],
                size: effectiveSize,
                weight: weight,
                color: color,
                alignment: alignment,
                rounded: rounded
            )
            .accessibilityRepresentation { Text(displayText.isEmpty ? "♪" : displayText) }
        } else {
            Text(displayText.isEmpty ? "♪" : displayText)
                .font(.system(size: effectiveSize, weight: weight, design: rounded ? .rounded : .default))
                .foregroundStyle(color)
        }
    }
}

private extension View {
    /// `geometryGroup()` is iOS 17+; the iOS 16 build keeps the plain view.
    @ViewBuilder
    func geometryGroupIfAvailable() -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            geometryGroup()
        } else {
            self
        }
    }
}
