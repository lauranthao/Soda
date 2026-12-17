import ActivityKit
import SwiftUI
import WidgetKit

/// Identical copy of the app target's attributes; ActivityKit
/// matches the two binaries by the attributes type.
@available(iOS 16.1, *)
struct SodaLyricsActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var lyricLine: String
        var isPlaying: Bool
        var progress: TimeInterval
        var duration: TimeInterval
        var artworkData: Data?
        var compactText: String = ""
        var compactScrollOffset: Int = 0
        var compactScrollDistance: Double? = nil
        var nextLyric: String? = nil
        var playbackStartDate: Date? = nil
        var isLiked: Bool = false
        var tintRed: Double? = nil
        var tintGreen: Double? = nil
        var tintBlue: Double? = nil
    }
    var songID: String
}

enum SodaCompactLayout {
    static let leadingTextWidth = 38.0
    static let trailingTextWidth = 62.0
    static let textPointSize = 12.0

    static func visibleParts(text: String, scrollOffset: Int = 0) -> (leading: String, trailing: String) {
        let characters = Array(text)
        guard !characters.isEmpty else { return ("", "") }
        let widths = characters.map { width(of: String($0)) }
        let total = widths.reduce(0, +)
        if total <= leadingTextWidth + trailingTextWidth {
            guard characters.count > 1 else { return ("", text) }
            let target = total * leadingTextWidth / (leadingTextWidth + trailingTextWidth)
            var acc = 0.0, best = 1, bestDist = Double.greatestFiniteMagnitude
            for i in 1..<characters.count {
                acc += widths[i - 1]
                let d = abs(acc - target)
                if d < bestDist { bestDist = d; best = i }
            }
            return (String(characters[..<best]), String(characters[best...]))
        }
        var index = min(max(scrollOffset, 0), characters.count)
        func segment(_ maxWidth: Double) -> String {
            var result = "", w = 0.0
            while index < characters.count {
                if !result.isEmpty, w + widths[index] > maxWidth { break }
                result.append(characters[index]); w += widths[index]; index += 1
            }
            return result
        }
        return (segment(leadingTextWidth), segment(trailingTextWidth))
    }

    private static func width(of text: String) -> Double {
        Double((text as NSString).size(
            withAttributes: [.font: UIFont.systemFont(ofSize: textPointSize, weight: .semibold)]
        ).width)
    }
}

@main
struct SodaWidgetBundle: WidgetBundle {
    var body: some Widget {
        SodaLyricsActivityWidget()
    }
}

@available(iOS 16.1, *)
struct SodaLyricsActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SodaLyricsActivityAttributes.self) { _ in
            // No lock-screen card: lyrics live in the Dynamic Island
            // and the system Now Playing card only.
            EmptyView()
                .frame(width: 0, height: 0)
                .activityBackgroundTint(.clear)
        } dynamicIsland: { context in
            DynamicIsland {
                // No expanded card: the island is compact lyrics
                // only. The system still asks for an expanded
                // presentation on touch-and-hold, so every region
                // stays empty and no card content renders.
                DynamicIslandExpandedRegion(.leading) { EmptyView() }
                DynamicIslandExpandedRegion(.center) { EmptyView() }
                DynamicIslandExpandedRegion(.trailing) { EmptyView() }
                DynamicIslandExpandedRegion(.bottom) { EmptyView() }
            } compactLeading: {
                if context.state.compactText.isEmpty {
                    IslandWaveform(color: tintColor(context: context), isPlaying: context.state.isPlaying)
                } else {
                    Text(compactParts(context: context).leading)
                        .font(.system(size: SodaCompactLayout.textPointSize, weight: .semibold))
                        .lineLimit(1)
                }
            } compactTrailing: {
                if context.state.compactText.isEmpty {
                    Image(systemName: context.state.isPlaying ? "pause.fill" : "play.fill")
                        .font(.caption)
                } else {
                    Text(compactParts(context: context).trailing)
                        .font(.system(size: SodaCompactLayout.textPointSize, weight: .semibold))
                        .lineLimit(1)
                }
            } minimal: {
                IslandWaveform(color: tintColor(context: context), isPlaying: context.state.isPlaying)
            }
        }
    }

    /// Cover tint the app derived; accent red until artwork lands.
    private func tintColor(context: ActivityViewContext<SodaLyricsActivityAttributes>) -> Color {
        guard let red = context.state.tintRed,
              let green = context.state.tintGreen,
              let blue = context.state.tintBlue else {
            return Color(red: 0.925, green: 0.286, blue: 0.286)
        }
        return Color(red: red, green: green, blue: blue)
    }

    private func compactParts(context: ActivityViewContext<SodaLyricsActivityAttributes>) -> (leading: String, trailing: String) {
        SodaCompactLayout.visibleParts(text: context.state.compactText,
                                       scrollOffset: context.state.compactScrollOffset)
    }

}

private struct IslandWaveform: View {
    let color: Color
    let isPlaying: Bool
    private static let heights: [CGFloat] = [6, 11, 15, 9, 13]
    var body: some View {
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(Self.heights.enumerated()), id: \.offset) { _, height in
                Capsule()
                    .fill(color)
                    .frame(width: 3, height: isPlaying ? height : max(height * 0.4, 3))
            }
        }
        .frame(height: 15)
        .opacity(isPlaying ? 1 : 0.55)
        .accessibilityHidden(true)
    }
}
