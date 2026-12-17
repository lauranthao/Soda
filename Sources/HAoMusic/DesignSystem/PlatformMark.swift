import SwiftUI

/// The platform's mark as a single-color filled silhouette on a 24-point
/// grid (chen 2026-12-06: platforms may use their own logos — this
/// supersedes the Phase-10 "text short names only" rule; chen 2026-12-07:
/// the marks must be the real brand marks).
///
/// Geometry: a NetEase note that is one continuous spiral stroke,
/// a QQ note inside a ring, a filled K inside a ring, Qishui's stepped
/// S-ribbon with a round bowl, and Bodian's b-outline with a play
/// triangle in the bowl; the ring is a stroked circle. Every outline
/// was traced onto HAo's own 0.1 grid with HAo's own control points.
/// One color only — the glyph takes
/// the surrounding foreground, so it reads the same in light and dark
/// mode and across all four themes; no per-platform colors.
struct PlatformGlyph: Shape {
    let provider: MusicProvider

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        var glyph = Path()
        switch provider {
        case .netease: Self.note(&glyph)
        case .qq: Self.q(&glyph)
        case .kugou: Self.k(&glyph)
        case .qishui: Self.bubble(&glyph)
        case .bodian: Self.b(&glyph)
        }
        return glyph.applying(CGAffineTransform(
            translationX: rect.midX - 12 * scale, y: rect.midY - 12 * scale
        ).scaledBy(x: scale, y: scale))
    }

    /// The 2pt line the spiral marks are drawn with (lineWidth 2,
    /// round cap and join), turned into a filled ribbon.
    private static let lineStyle = StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)

    /// The ring QQ and Kugou sit in: a circle centred on (12, 12) with
    /// radius 9.6, drawn as a 1.8pt annulus.
    private static var ring: Path {
        Path(ellipseIn: CGRect(x: 2.4, y: 2.4, width: 19.2, height: 19.2))
            .strokedPath(StrokeStyle(lineWidth: 1.8))
    }

    /// NetEase: one continuous spiral, not a ring
    /// plus a separate note. A small flag hook at the top curls down
    /// into the stem, the stem runs diagonally down to the note head,
    /// the head loops once (oval centred near (12, 11.6), about
    /// 6.8 wide and 8.8 tall), and the stroke then sweeps out into the
    /// big disc — right edge x 20.7, bottom y 22.0, left edge x 2.5 —
    /// ending open at the top left (8.4, 3.9). The disc is the spiral's
    /// continuation, so it is open, not a closed circle.
    private static func note(_ path: inout Path) {
        var spiral = Path()
        spiral.move(to: CGPoint(x: 17.6, y: 3.0))
        spiral.addCurve(to: CGPoint(x: 15.6, y: 2.0),
                        control1: CGPoint(x: 16.9, y: 2.3),
                        control2: CGPoint(x: 16.4, y: 2.0))
        spiral.addCurve(to: CGPoint(x: 13.4, y: 5.1),
                        control1: CGPoint(x: 13.9, y: 2.0),
                        control2: CGPoint(x: 13.0, y: 3.3))
        spiral.addLine(to: CGPoint(x: 15.0, y: 10.7))
        spiral.addCurve(to: CGPoint(x: 15.3, y: 12.6),
                        control1: CGPoint(x: 15.2, y: 11.5),
                        control2: CGPoint(x: 15.3, y: 12.0))
        spiral.addCurve(to: CGPoint(x: 12.0, y: 16.0),
                        control1: CGPoint(x: 15.3, y: 14.5),
                        control2: CGPoint(x: 13.8, y: 16.0))
        spiral.addCurve(to: CGPoint(x: 8.5, y: 12.6),
                        control1: CGPoint(x: 10.0, y: 16.0),
                        control2: CGPoint(x: 8.5, y: 14.5))
        spiral.addCurve(to: CGPoint(x: 14.1, y: 7.2),
                        control1: CGPoint(x: 8.5, y: 9.5),
                        control2: CGPoint(x: 10.9, y: 7.2))
        spiral.addCurve(to: CGPoint(x: 20.7, y: 13.7),
                        control1: CGPoint(x: 17.9, y: 7.2),
                        control2: CGPoint(x: 20.7, y: 10.1))
        spiral.addCurve(to: CGPoint(x: 11.9, y: 22.0),
                        control1: CGPoint(x: 20.7, y: 18.4),
                        control2: CGPoint(x: 16.8, y: 22.0))
        spiral.addCurve(to: CGPoint(x: 2.5, y: 12.7),
                        control1: CGPoint(x: 6.7, y: 22.0),
                        control2: CGPoint(x: 2.5, y: 17.9))
        spiral.addCurve(to: CGPoint(x: 8.4, y: 3.9),
                        control1: CGPoint(x: 2.5, y: 8.7),
                        control2: CGPoint(x: 4.9, y: 5.2))
        path.addPath(spiral.strokedPath(lineStyle))
    }

    /// QQ: the QQ Music note as one filled shape
    /// inside the ring — not a ring with a straight tail. A thick
    /// diagonal stroke runs from the top (15.9, 4.8) down-left to the
    /// note head at the bottom left (head spans x 8.0-15.3, y 13.2-19.5,
    /// its inner edge rising to (11.6, 13.2)); the tail kinks out to
    /// the lower right (14.8, 14.7) before the head's bottom curve.
    /// The ring is added on top of the filled note.
    private static func q(_ path: inout Path) {
        path.move(to: CGPoint(x: 15.9, y: 4.8))
        path.addCurve(to: CGPoint(x: 11.8, y: 9.6),
                      control1: CGPoint(x: 15.4, y: 6.9),
                      control2: CGPoint(x: 13.9, y: 8.5))
        path.addLine(to: CGPoint(x: 14.8, y: 14.7))
        path.addCurve(to: CGPoint(x: 15.3, y: 16.3),
                      control1: CGPoint(x: 15.1, y: 15.2),
                      control2: CGPoint(x: 15.3, y: 15.7))
        path.addCurve(to: CGPoint(x: 11.5, y: 19.5),
                      control1: CGPoint(x: 15.3, y: 18.1),
                      control2: CGPoint(x: 13.6, y: 19.5))
        path.addCurve(to: CGPoint(x: 8.0, y: 16.4),
                      control1: CGPoint(x: 9.5, y: 19.5),
                      control2: CGPoint(x: 8.0, y: 18.2))
        path.addCurve(to: CGPoint(x: 11.6, y: 13.2),
                      control1: CGPoint(x: 8.0, y: 14.6),
                      control2: CGPoint(x: 9.6, y: 13.2))
        path.addCurve(to: CGPoint(x: 12.5, y: 13.4),
                      control1: CGPoint(x: 11.9, y: 13.2),
                      control2: CGPoint(x: 12.1, y: 13.3))
        path.addLine(to: CGPoint(x: 8.8, y: 7.2))
        path.addCurve(to: CGPoint(x: 9.2, y: 6.3),
                      control1: CGPoint(x: 8.4, y: 6.8),
                      control2: CGPoint(x: 8.6, y: 6.3))
        path.addCurve(to: CGPoint(x: 15.6, y: 4.6),
                      control1: CGPoint(x: 11.9, y: 6.3),
                      control2: CGPoint(x: 14.1, y: 5.8))
        path.addCurve(to: CGPoint(x: 15.9, y: 4.8),
                      control1: CGPoint(x: 15.8, y: 4.4),
                      control2: CGPoint(x: 16.0, y: 4.6))
        path.closeSubpath()
        path.addPath(ring)
    }

    /// Kugou: the letter K as a filled block
    /// letterform inside the ring — not three thin strokes. The stem
    /// is a slanted bar (left edge x 7.4 at the bottom rising to 8.3
    /// at the top, right edge 9.5 to 10.4), the upper arm runs from
    /// the stem's middle (10.0, 10.7) up to the top bar (13.5-15.9,
    /// y 7.3), and the leg runs from the middle (11.7, 11.6) down to
    /// the bottom bar (12.9-15.3, y 16.1). The whole K spans
    /// y 7.3-16.1, centred in the ring.
    private static func k(_ path: inout Path) {
        path.move(to: CGPoint(x: 10.0, y: 10.7))
        path.addLine(to: CGPoint(x: 13.5, y: 7.3))
        path.addLine(to: CGPoint(x: 15.9, y: 7.3))
        path.addLine(to: CGPoint(x: 11.7, y: 11.6))
        path.addLine(to: CGPoint(x: 15.3, y: 16.0))
        path.addLine(to: CGPoint(x: 15.2, y: 16.1))
        path.addLine(to: CGPoint(x: 12.9, y: 16.1))
        path.addLine(to: CGPoint(x: 9.9, y: 12.5))
        path.addLine(to: CGPoint(x: 9.5, y: 16.1))
        path.addLine(to: CGPoint(x: 7.4, y: 16.1))
        path.addLine(to: CGPoint(x: 8.3, y: 7.3))
        path.addLine(to: CGPoint(x: 10.4, y: 7.3))
        path.closeSubpath()
        path.addPath(ring)
    }

    /// Qishui: the 汽水 mark as one filled
    /// S-shaped ribbon — no circle, no straw. A small tab at the top
    /// right (18.9-20.1, y 2.7-7.1), two steps down the right edge
    /// (y 7.1, then 14.3-16.8), a big round bowl at the bottom
    /// (curving through (12.0, 21.3), left edge to (6.0, 15.9)), a
    /// point at the far left (2.7, 15.9), and an inner curve rising
    /// back up to (11.9, 9.5) before the top edge returns to the tab.
    /// The ribbon spans nearly the whole grid, x 2.7-21.3, y 2.7-21.3.
    private static func bubble(_ path: inout Path) {
        path.move(to: CGPoint(x: 18.9, y: 2.7))
        path.addLine(to: CGPoint(x: 20.1, y: 7.1))
        path.addLine(to: CGPoint(x: 16.0, y: 7.1))
        path.addLine(to: CGPoint(x: 17.9, y: 14.3))
        path.addLine(to: CGPoint(x: 21.3, y: 14.3))
        path.addLine(to: CGPoint(x: 13.8, y: 16.8))
        path.addLine(to: CGPoint(x: 17.9, y: 16.8))
        path.addCurve(to: CGPoint(x: 12.0, y: 21.3),
                      control1: CGPoint(x: 17.4, y: 19.5),
                      control2: CGPoint(x: 15.0, y: 21.3))
        path.addCurve(to: CGPoint(x: 6.0, y: 15.9),
                      control1: CGPoint(x: 8.8, y: 21.3),
                      control2: CGPoint(x: 6.0, y: 18.8))
        path.addLine(to: CGPoint(x: 2.7, y: 15.9))
        path.addLine(to: CGPoint(x: 10.6, y: 13.5))
        path.addLine(to: CGPoint(x: 6.3, y: 13.5))
        path.addCurve(to: CGPoint(x: 11.9, y: 9.5),
                      control1: CGPoint(x: 7.2, y: 11.1),
                      control2: CGPoint(x: 9.4, y: 9.5))
        path.addLine(to: CGPoint(x: 10.1, y: 2.7))
        path.closeSubpath()
    }

    /// Bodian: the letter b as a 2pt outline plus
    /// a filled play triangle in its bowl. The b-outline is one
    /// stroked loop: a tall stem on the left with a rounded top
    /// (x 5.4-10.4, top y 2.2) running down to y 20.5, and a round
    /// bowl on the right (x up to 18.6, y 10.2-21.7, bottom edge
    /// through (13.7, 21.7)). The triangle points right inside the
    /// bowl (x 9.5-15.2, y 12.5-17.8, tip near (14.8, 15.1)).
    private static func b(_ path: inout Path) {
        var outline = Path()
        outline.move(to: CGPoint(x: 10.4, y: 5.2))
        outline.addLine(to: CGPoint(x: 10.4, y: 9.1))
        outline.addLine(to: CGPoint(x: 15.1, y: 10.2))
        outline.addCurve(to: CGPoint(x: 18.6, y: 14.3),
                         control1: CGPoint(x: 17.3, y: 10.8),
                         control2: CGPoint(x: 18.6, y: 12.3))
        outline.addLine(to: CGPoint(x: 18.6, y: 17.9))
        outline.addCurve(to: CGPoint(x: 13.7, y: 21.7),
                         control1: CGPoint(x: 18.6, y: 20.5),
                         control2: CGPoint(x: 16.5, y: 22.1))
        outline.addLine(to: CGPoint(x: 8.1, y: 20.5))
        outline.addCurve(to: CGPoint(x: 5.4, y: 16.5),
                         control1: CGPoint(x: 6.4, y: 20.0),
                         control2: CGPoint(x: 5.4, y: 18.4))
        outline.addLine(to: CGPoint(x: 5.4, y: 5.2))
        outline.addCurve(to: CGPoint(x: 7.9, y: 2.2),
                         control1: CGPoint(x: 5.4, y: 3.3),
                         control2: CGPoint(x: 6.4, y: 2.2))
        outline.addCurve(to: CGPoint(x: 10.4, y: 5.2),
                         control1: CGPoint(x: 9.4, y: 2.2),
                         control2: CGPoint(x: 10.4, y: 3.5))
        outline.closeSubpath()
        path.addPath(outline.strokedPath(lineStyle))
        path.move(to: CGPoint(x: 10.3, y: 12.8))
        path.addLine(to: CGPoint(x: 14.8, y: 15.1))
        path.addCurve(to: CGPoint(x: 14.7, y: 16.0),
                      control1: CGPoint(x: 15.2, y: 15.3),
                      control2: CGPoint(x: 15.2, y: 15.9))
        path.addLine(to: CGPoint(x: 10.3, y: 17.6))
        path.addCurve(to: CGPoint(x: 9.5, y: 17.1),
                      control1: CGPoint(x: 9.9, y: 17.8),
                      control2: CGPoint(x: 9.5, y: 17.5))
        path.addLine(to: CGPoint(x: 9.5, y: 13.3))
        path.addCurve(to: CGPoint(x: 10.3, y: 12.8),
                      control1: CGPoint(x: 9.5, y: 12.8),
                      control2: CGPoint(x: 9.9, y: 12.5))
        path.closeSubpath()
    }
}

/// The platform's mark in the surrounding foreground color. The glyphs
/// are filled silhouettes (the bare Shape fills with the
/// foreground), so the stroke weight lives in
/// the paths themselves (2pt spiral/b-outline, 1.8pt ring, on the
/// 24pt grid) and scales with `size` automatically.
struct PlatformMark: View {
    let provider: MusicProvider
    var size: CGFloat = 20

    var body: some View {
        PlatformGlyph(provider: provider)
            .frame(width: size, height: size)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(provider.name)
    }
}

/// The platforms offering one merged result (search rows): one small
/// glyph per platform, in the row's secondary color.
struct PlatformMarkRow: View {
    let providers: [MusicProvider]
    var size: CGFloat = 14

    var body: some View {
        if !providers.isEmpty {
            HStack(spacing: size * 0.25) {
                ForEach(providers) { PlatformMark(provider: $0, size: size) }
            }
            .foregroundStyle(.secondary)
            .fixedSize()
        }
    }
}

extension PlatformMark {
    /// Corner mark on a cover: white glyphs, top-leading, sized to the
    /// cover (`side * 0.06`, 12pt floor) over a dark scrim capsule so
    /// they read on any artwork. One rule for the explore toplist cards
    /// and the Cover Flow cards alike. The slot and capsule are HAo's
    /// existing OnCover; only the text pills became glyphs.
    struct OnCover: View {
        let providers: [MusicProvider]
        var side: CGFloat = 200

        var body: some View {
            if !providers.isEmpty {
                HStack(spacing: 4) {
                    ForEach(providers, id: \.self) { provider in
                        PlatformMark(provider: provider, size: max(12, side * 0.06))
                    }
                }
                .foregroundStyle(Theme.OnDark.primary)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Theme.Surface.scrim, in: Capsule())
                .padding(6)
            }
        }
    }
}
