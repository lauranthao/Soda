import ActivityKit
import Foundation
import UIKit

/// Live Activity attributes for lyrics.
///
/// Shared by the app target and the HAoLyricsWidget extension target:
/// this file is a member of both — it must not import any app-only
/// module (no Theme, no SettingsManager, no PlayerService). The two
/// binaries each compile their own copy; ActivityKit matches them by
/// the attributes type, the way Apple's own Live Activity samples do.
///
/// iOS 16.1+ (the app deploys 16.0): every use is availability-gated.
@available(iOS 16.1, *)
struct HAoLyricsActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Song title.
        var title: String
        /// Artist names, joined.
        var artist: String
        /// The lyric line playing now ("" when the song has no lyrics
        /// or no line is active — the widget hides the line then).
        var lyricLine: String
        var isPlaying: Bool
        var progress: TimeInterval
        var duration: TimeInterval
        /// Downscaled cover JPEG (200px, set by the app controller).
        var artworkData: Data?
        /// The line for the compact island: the current lyric, falling
        /// back to the song title when there is no lyric (2026-12-06,
        /// chen: 灵动岛不显示歌词 — the compact island showed only
        /// icons). Defaults keep old payloads decoding.
        var compactText: String = ""
        /// Character offset into compactText where the compact scroll
        /// starts (0 = the line's start; this leg is static).
        var compactScrollOffset: Int = 0
        /// Scroll distance (pt) to reveal the end of compactText; nil
        /// while the text is static (the scrolling follow-up fills it).
        var compactScrollDistance: Double? = nil
        /// The next lyric line, shown under the title in the expanded
        /// island; nil when there is none.
        var nextLyric: String? = nil
        /// Wall-clock start of playback (now - progress) while playing,
        /// so the widget progress bar advances on its own between
        /// pushes; nil when paused. Old payloads decode nil.
        var playbackStartDate: Date? = nil
        /// The cover's pressed tint as sRGB components (leg 4, item
        /// 5), derived by the app from the artwork palette with the
        /// purple band already pushed out. The widget extension has
        /// no Theme, so the colour travels as numbers. Nil until the
        /// artwork lands; old payloads decode nil.
        var tintRed: Double? = nil
        var tintGreen: Double? = nil
        var tintBlue: Double? = nil
    }

    /// The song this activity belongs to; a new song requests a new
    /// activity instead of updating the old one.
    var songID: Int
}

/// Compact-island text layout (2026-12-06, chen: 灵动岛不显示歌词).
///
/// The compact island has two narrow text slots — leading ~38pt and
/// trailing ~62pt — and a lyric line is usually longer than both. This
/// splits a line across the two slots by measured width (semibold 12pt,
/// the island's lyric size): a line that fits is balanced
/// across the slots; a longer line is cut at the scroll offset (0 for
/// now — the text is static in this leg; scrolling follows the offset).
/// Rewritten for HAo; the formulas are the layout's, the code is ours.
/// Shared by the app target (the controller fills the split inputs)
/// and the widget target (which renders the two parts).
enum LyricsLiveActivityCompactLayout {
    /// The two compact slots' text widths, in points.
    static let leadingTextWidth = 38.0
    static let trailingTextWidth = 62.0
    /// The island lyric's point size (this app has no size setting).
    static let textPointSize = 12.0

    static func requiresScrolling(text: String, pointSize: Double) -> Bool {
        width(of: text, pointSize: pointSize) > leadingTextWidth + trailingTextWidth
    }

    static func scrollDistanceToRevealEnd(text: String, pointSize: Double) -> Double {
        max(width(of: text, pointSize: pointSize) - leadingTextWidth - trailingTextWidth, 0)
    }

    static func characterOffset(text: String, pointSize: Double, travelDistance: Double) -> Int {
        let characters = Array(text)
        guard !characters.isEmpty else { return 0 }
        let distance = max(travelDistance, 0)
        var accumulatedWidth = 0.0
        for (index, character) in characters.enumerated() {
            accumulatedWidth += characterWidth(character, pointSize: pointSize)
            if accumulatedWidth > distance { return index }
        }
        return characters.count
    }

    static func travelDistance(text: String, pointSize: Double, characterOffset: Int) -> Double {
        let characters = Array(text)
        let endIndex = min(max(characterOffset, characters.startIndex), characters.endIndex)
        return characters[..<endIndex].reduce(0) { $0 + characterWidth($1, pointSize: pointSize) }
    }

    static func pageOffset(text: String, pointSize: Double, travelDistance: Double) -> Int {
        let desiredOffset = characterOffset(text: text, pointSize: pointSize, travelDistance: travelDistance)
        return pageOffsets(text: text, pointSize: pointSize)
            .last(where: { $0 <= desiredOffset }) ?? 0
    }

    /// Splits `text` into the leading/trailing compact parts at
    /// `scrollOffset`. Fits: balanced across the two slots. Longer:
    /// the leading slot takes what fits from the offset, the trailing
    /// slot takes what follows.
    static func visibleParts(text: String, pointSize: Double, scrollOffset: Int) -> (leading: String, trailing: String) {
        guard requiresScrolling(text: text, pointSize: pointSize) else {
            return balancedParts(of: text, pointSize: pointSize)
        }
        let characters = Array(text)
        guard !characters.isEmpty else { return ("", "") }
        var index = min(max(scrollOffset, characters.startIndex), characters.endIndex)
        let leading = segment(in: characters, index: &index, maximumWidth: leadingTextWidth, pointSize: pointSize)
        let trailing = segment(in: characters, index: &index, maximumWidth: trailingTextWidth, pointSize: pointSize)
        return (leading, trailing)
    }

    /// Measured width of `text` in the island lyric font.
    static func width(of text: String, pointSize: Double) -> Double {
        Double((text as NSString).size(
            withAttributes: [.font: UIFont.systemFont(ofSize: pointSize, weight: .semibold)]
        ).width)
    }

    private static func balancedParts(of text: String, pointSize: Double) -> (leading: String, trailing: String) {
        let characters = Array(text)
        guard characters.count > 1 else { return ("", text) }
        let widths = characters.map { characterWidth($0, pointSize: pointSize) }
        let totalWidth = widths.reduce(0, +)
        let totalAvailableWidth = leadingTextWidth + trailingTextWidth
        let targetLeadingWidth = totalWidth * leadingTextWidth / totalAvailableWidth
        var accumulatedWidth = 0.0
        var bestIndex = 1
        var bestDistance = Double.greatestFiniteMagnitude
        for index in 1..<characters.count {
            accumulatedWidth += widths[index - 1]
            let distance = abs(accumulatedWidth - targetLeadingWidth)
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        return (String(characters[..<bestIndex]), String(characters[bestIndex...]))
    }

    private static func segment(in characters: [Character], index: inout Int, maximumWidth: Double, pointSize: Double) -> String {
        var result = ""
        var resultWidth = 0.0
        var visitedCount = 0
        while index < characters.endIndex, visitedCount < characters.count {
            let character = characters[index]
            let width = characterWidth(character, pointSize: pointSize)
            if !result.isEmpty, resultWidth + width > maximumWidth { break }
            result.append(character)
            resultWidth += width
            index += 1
            visitedCount += 1
        }
        return result
    }

    private static func visibleEndIndex(in characters: [Character], startingAt startIndex: Int, pointSize: Double) -> Int {
        var index = startIndex
        index = endIndex(in: characters, startingAt: index, maximumWidth: leadingTextWidth, pointSize: pointSize)
        return endIndex(in: characters, startingAt: index, maximumWidth: trailingTextWidth, pointSize: pointSize)
    }

    private static func pageOffsets(text: String, pointSize: Double) -> [Int] {
        let characters = Array(text)
        guard !characters.isEmpty else { return [0] }
        var finalStartIndex = characters.startIndex
        for startIndex in characters.indices {
            if visibleEndIndex(in: characters, startingAt: startIndex, pointSize: pointSize) >= characters.endIndex {
                finalStartIndex = startIndex
                break
            }
        }
        var result = [characters.startIndex]
        var startIndex = characters.startIndex
        while startIndex < finalStartIndex {
            let visibleEnd = visibleEndIndex(in: characters, startingAt: startIndex, pointSize: pointSize)
            let nextStart = min(max(visibleEnd, startIndex + 1), finalStartIndex)
            result.append(nextStart)
            startIndex = nextStart
        }
        return result
    }

    private static func endIndex(in characters: [Character], startingAt startIndex: Int, maximumWidth: Double, pointSize: Double) -> Int {
        var index = startIndex
        var usedWidth = 0.0
        while index < characters.endIndex {
            let nextWidth = characterWidth(characters[index], pointSize: pointSize)
            if index > startIndex, usedWidth + nextWidth > maximumWidth { break }
            usedWidth += nextWidth
            index += 1
        }
        return index
    }

    private static func characterWidth(_ character: Character, pointSize: Double) -> Double {
        width(of: String(character), pointSize: pointSize)
    }
}
