import SwiftUI

// LyricStyles.swift — alternate lyric renderers (2026-12-06).
//
// The alternate lyric renderers: the Melisma-style word-level backend
// (opt 7) and the TextPV templates (beaut 2), plus the size overrides for
// the skyline style (beaut 3). All are our own implementations:
// - The Melisma-style backend provides word highlight, readable while
//   paused, tap-to-jump with row follow — built in, no external package.
// - The TextPV templates are three original designs (neon / stamp /
//   handwriting).

extension LyricStyle {
    /// Skyline overrides the lyric sizes: oversized text that fills the
    /// page. Other styles keep the sizes the columns pass in.
    func mainSizes(active: CGFloat, inactive: CGFloat) -> (active: CGFloat, inactive: CGFloat) {
        switch self {
        case .skyline: return (min(active * 2.2, 64), min(inactive * 1.8, 40))
        default: return (active, inactive)
        }
    }
}

/// Flow layout: wraps word views like text, so each word can lift, scale
/// and glow on its own. A plain HStack cannot wrap; concatenated Text
/// cannot lift one word.
struct WordFlowLayout: Layout {
    var spacing: CGFloat = 4
    var lineSpacing: CGFloat = 6
    var centered: Bool = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var rows: [(width: CGFloat, height: CGFloat)] = []
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if rowWidth > 0, rowWidth + spacing + size.width > width {
                rows.append((rowWidth, rowHeight))
                rowWidth = 0
                rowHeight = 0
            }
            rowWidth += (rowWidth > 0 ? spacing : 0) + size.width
            rowHeight = max(rowHeight, size.height)
        }
        if rowWidth > 0 || rows.isEmpty { rows.append((rowWidth, rowHeight)) }
        let height = rows.map(\.height).reduce(0, +)
            + CGFloat(max(rows.count - 1, 0)) * lineSpacing
        return CGSize(width: rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width
        var rows: [[(index: Int, size: CGSize)]] = []
        var current: [(index: Int, size: CGSize)] = []
        var rowWidth: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if !current.isEmpty, rowWidth + spacing + size.width > width {
                rows.append(current)
                current = []
                rowWidth = 0
            }
            current.append((index, size))
            rowWidth += (current.count > 1 ? spacing : 0) + size.width
        }
        if !current.isEmpty { rows.append(current) }
        var y = bounds.minY
        for row in rows {
            let totalWidth = row.map(\.size.width).reduce(0, +) + CGFloat(max(row.count - 1, 0)) * spacing
            let rowHeight = row.map(\.size.height).max() ?? 0
            var x = bounds.minX + (centered ? max((width - totalWidth) / 2, 0) : 0)
            for (index, size) in row {
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (rowHeight - size.height) / 2),
                    proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += rowHeight + lineSpacing
        }
    }
}

/// A lyric line rendered word by word in SwiftUI, driven by a display
/// timeline while playing. The Melisma-style backend and the TextPV
/// templates share this host; they differ only in how a word is drawn.
struct WordTimedLyricLine: View {
    enum Template {
        /// Word highlight, readable while paused, the sung word lifts.
        case melisma
        /// TextPV own template: bright white + accent glow.
        case neon
        /// TextPV own template: black weight + an accent bar under the line.
        case stamp
        /// TextPV own template: rounded design, alternating word lift.
        case handwriting
    }

    let line: LyricLine
    let words: [LyricWord]
    let size: CGFloat
    let weight: Font.Weight
    var alignment: NSTextAlignment = .left
    let playing: Bool
    let template: Template

    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The line's wipe timing, resolved once per line instead of
    /// re-derived on every timeline tick. Rebuilt when the row is
    /// re-pointed at another line (see the onChange pair below);
    /// the buffers ride along so a tick allocates nothing.
    @State private var wipeTable: LyricWipeTable?
    @State private var wipeLine: LyricLine?
    @State private var wipeBuffer = LyricWipeBuffer()

    /// Per-word alpha (mean of the word's character alphas) and the index
    /// of the word being sung now, if any.
    private func wordStates(at time: TimeInterval) -> (alphas: [Double], current: Int?) {
        // The table is built in onAppear/onChange; the first tick
        // can land before either, so fall back to a one-shot build
        // rather than painting a dim line for a frame.
        let table = wipeTable ?? LyricWipeTable(line: line, words: words)
        table.alphas(at: time, into: &wipeBuffer.alphas)
        let chars = wipeBuffer.alphas
        var alphas: [Double] = []
        alphas.reserveCapacity(words.count)
        var current: Int?
        var offset = 0
        for (index, word) in words.enumerated() {
            let count = word.text.count
            let slice = chars.dropFirst(offset).prefix(count)
            offset += count
            alphas.append(slice.isEmpty ? 0.28 : slice.reduce(0, +) / Double(slice.count))
            if word.start <= time, time < word.end { current = index }
        }
        return (alphas, current)
    }

    private func rebuildWipeTable() {
        wipeTable = LyricWipeTable(line: line, words: words)
        wipeLine = line
        wipeBuffer.alphas = []
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !playing)) { _ in
            // Paused, the Melisma-style line reads at full brightness
            // (opt 7: "暂停时可看歌词"); the TextPV templates freeze on
            // the last frame instead, so a paused PV still shows its art.
            let time = player.lyricPlaybackTime
            let (alphas, current) = playing
                ? wordStates(at: time)
                : (alphas: [Double](repeating: 1, count: words.count), current: nil as Int?)
            let lineView = WordFlowLayout(centered: alignment == .center) {
                ForEach(words.indices, id: \.self) { index in
                    wordView(words[index], alpha: alphas[index],
                             isCurrent: current == index, index: index)
                }
            }
            if template == .stamp {
                lineView.overlay(alignment: .bottomLeading) {
                    Theme.accent
                        .frame(height: 4)
                        .frame(maxWidth: 72)
                        .clipShape(Capsule())
                        .padding(.top, Theme.Spacing.tight)
                        .offset(y: 8)
                }
            } else {
                lineView
            }
        }
        .onAppear { if wipeLine != line { rebuildWipeTable() } }
        .onChange(of: line) { _ in rebuildWipeTable() }
        .onChange(of: words) { _ in rebuildWipeTable() }
    }

    @ViewBuilder
    private func wordView(_ word: LyricWord, alpha: Double, isCurrent: Bool, index: Int) -> some View {
        let lift: CGFloat = {
            guard !reduceMotion else { return 0 }
            switch template {
            case .melisma: return isCurrent ? -3 : 0
            case .handwriting: return CGFloat(index % 2 == 0 ? -2 : 2)
            default: return 0
            }
        }()
        let scale: CGFloat = {
            guard !reduceMotion else { return 1 }
            switch template {
            case .melisma: return isCurrent && word.duration >= 1 ? 1.06 : 1
            default: return 1
            }
        }()
        Text(word.displayText)
            .font(.system(size: size,
                          weight: template == .stamp ? .black
                            : (isCurrent && template == .melisma ? .bold : weight),
                          design: template == .handwriting ? .rounded : .default))
            .foregroundStyle(.white.opacity(alpha))
            .offset(y: lift)
            .scaleEffect(scale, anchor: .bottom)
            .shadow(color: shadowColor(isCurrent: isCurrent), radius: shadowRadius(isCurrent: isCurrent))
            .animation(reduceMotion ? nil : AppAnimation.quick, value: isCurrent)
    }

    private func shadowColor(isCurrent: Bool) -> Color {
        switch template {
        case .neon: return Theme.accent.opacity(0.55)
        case .melisma: return isCurrent ? .white.opacity(0.5) : .clear
        default: return .clear
        }
    }

    private func shadowRadius(isCurrent: Bool) -> CGFloat {
        switch template {
        case .neon: return 10
        case .melisma: return isCurrent ? 8 : 0
        default: return 0
        }
    }
}
