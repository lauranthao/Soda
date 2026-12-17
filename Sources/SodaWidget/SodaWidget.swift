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
                DynamicIslandExpandedRegion(.center) {
                    Text(centerText(context: context))
                        .font(.headline)
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, alignment: .center)
                }
                DynamicIslandExpandedRegion(.trailing) { EmptyView() }
                DynamicIslandExpandedRegion(.bottom) { EmptyView() }
            } compactLeading: {
                // Island lyrics only, split across the two compact
                // slots. No waveform, no icons: with no lyric line
                // the song title takes the slots instead.
                Text(compactParts(context: context).leading)
                    .font(.system(size: SodaCompactLayout.textPointSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: SodaCompactLayout.leadingTextWidth, alignment: .trailing)
            } compactTrailing: {
                Text(compactParts(context: context).trailing)
                    .font(.system(size: SodaCompactLayout.textPointSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: SodaCompactLayout.trailingTextWidth, alignment: .leading)
            } minimal: {
                EmptyView()
            }
        }
    }

    private func centerText(context: ActivityViewContext<SodaLyricsActivityAttributes>) -> String {
        if !context.state.lyricLine.isEmpty { return context.state.lyricLine }
        if !context.state.compactText.isEmpty { return context.state.compactText }
        if !context.state.title.isEmpty { return context.state.title }
        return context.state.artist.isEmpty ? "Soda" : context.state.artist
    }

    private func compactParts(context: ActivityViewContext<SodaLyricsActivityAttributes>) -> (leading: String, trailing: String) {
        let text = centerText(context: context)
        return SodaCompactLayout.visibleParts(text: text,
                                              scrollOffset: context.state.compactScrollOffset)
    }

}
