import ActivityKit
import AppIntents
import Foundation
import UIKit

/// Live Activity attributes for lyrics. The widget extension
/// compiles its own identical copy; ActivityKit matches the two
/// by the attributes type.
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
        /// Cover tint as sRGB components, derived by the app; the
        /// widget has no theme of its own. Nil until artwork lands.
        var tintRed: Double? = nil
        var tintGreen: Double? = nil
        var tintBlue: Double? = nil
    }
    var songID: String
}

/// Compact-island text layout: the island has two narrow text
/// slots (leading ~38pt, trailing ~62pt); a lyric line is split
/// across them by measured width at semibold 12pt.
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

/// Cover tint for the island waveform / progress, pressed for
/// the island's black ground the way HAo Music derives it: the
/// cover's average colour, lifted when too dark to read, with
/// the purple band pushed out. A neutral cover yields nil and
/// the widget falls back to the accent red.
enum SodaCoverTint {
    static func make(from image: UIImage) -> (red: Double, green: Double, blue: Double)? {
        let side = 24
        let size = CGSize(width: side, height: side)
        let small = UIGraphicsImageRenderer(size: size).image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        guard let cg = small.cgImage,
              let data = cg.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else { return nil }
        let bytesPerPixel = cg.bitsPerPixel / 8
        guard bytesPerPixel >= 3 else { return nil }
        var r = 0.0, g = 0.0, b = 0.0, count = 0.0
        for y in 0..<cg.height {
            for x in 0..<cg.width {
                let offset = y * cg.bytesPerRow + x * bytesPerPixel
                let pr = Double(bytes[offset]) / 255
                let pg = Double(bytes[offset + 1]) / 255
                let pb = Double(bytes[offset + 2]) / 255
                // Weight saturated pixels up: a cover's colour
                // lives in them, not in its grey ground.
                let weight = 0.25 + (max(pr, pg, pb) - min(pr, pg, pb))
                r += pr * weight; g += pg * weight; b += pb * weight
                count += weight
            }
        }
        guard count > 0 else { return nil }
        r /= count; g /= count; b /= count
        let saturation = max(r, g, b) - min(r, g, b)
        guard saturation > 0.08 else { return nil }
        var hue: CGFloat = 0, sat: CGFloat = 0, bright: CGFloat = 0, alpha: CGFloat = 0
        UIColor(red: r, green: g, blue: b, alpha: 1)
            .getHue(&hue, saturation: &sat, brightness: &bright, alpha: &alpha)
        if hue > 0.70, hue < 0.90 { hue = 0.96 }
        sat = min(max(sat, 0.55), 0.95)
        bright = min(max(bright, 0.72), 1.0)
        let pressed = UIColor(hue: hue, saturation: sat, brightness: bright, alpha: 1)
        var pr: CGFloat = 0, pg: CGFloat = 0, pb: CGFloat = 0
        pressed.getRed(&pr, green: &pg, blue: &pb, alpha: &alpha)
        return (Double(pr), Double(pg), Double(pb))
    }
}

/// Island like button. AudioPlaybackIntent runs in the main app
/// process in the background; the extension carries a same-named
/// stub declaration only.
struct ToggleLikeIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "喜欢或取消喜欢"
    static let description = IntentDescription("喜欢或取消喜欢 Soda 当前歌曲")
    func perform() async throws -> some IntentResult {
        await MainActor.run {
            if let song = Player.shared.current {
                Library.shared.toggleLike(song)
                Player.shared.syncLiveActivity(force: true)
            }
        }
        return .result()
    }
}

/// Owns the lyrics Live Activity (iOS 16.2+): one at a time,
/// updated only when song, line, play state, liked state or
/// duration changes; progress advances from the start date.
@available(iOS 16.2, *)
@MainActor
final class LyricsLiveActivityController {
    static let shared = LyricsLiveActivityController()
    private init() {
        activity = Activity<SodaLyricsActivityAttributes>.activities.first
    }

    private struct State: Equatable {
        var songID: String
        var title: String
        var artist: String
        var lyricLine: String
        var nextLyric: String?
        var isPlaying: Bool
        var isLiked: Bool
        var progress: TimeInterval
        var duration: TimeInterval
        var artworkData: Data?
        var tintRed: Double?
        var tintGreen: Double?
        var tintBlue: Double?
    }

    var hasUsableActivity: Bool {
        guard let activity else { return false }
        return isUsable(activity)
    }
    private var activity: Activity<SodaLyricsActivityAttributes>?
    private var lastKey: State?
    private var pending: State?
    private var drainTask: Task<Void, Never>?
    private var generation = 0

    func sync(song: Song?, lyricLine: String, nextLyric: String?,
              isPlaying: Bool, isLiked: Bool,
              progress: TimeInterval, duration: TimeInterval,
              artworkData: Data?,
              tint: (red: Double, green: Double, blue: Double)? = nil,
              force: Bool = false) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled, let song else {
            end(); return
        }
        let state = State(songID: song.id, title: song.name, artist: song.artist,
                          lyricLine: lyricLine, nextLyric: nextLyric,
                          isPlaying: isPlaying, isLiked: isLiked,
                          progress: progress, duration: duration,
                          artworkData: artworkData,
                          tintRed: tint?.red, tintGreen: tint?.green,
                          tintBlue: tint?.blue)
        if let activity, !isUsable(activity) {
            self.activity = nil; lastKey = nil
        }
        if !force, let last = lastKey,
           last.songID == state.songID, last.lyricLine == state.lyricLine,
           last.nextLyric == state.nextLyric, last.isPlaying == state.isPlaying,
           last.isLiked == state.isLiked, last.duration == state.duration,
           (last.artworkData == nil) == (state.artworkData == nil),
           last.tintRed == state.tintRed, last.tintGreen == state.tintGreen,
           last.tintBlue == state.tintBlue {
            return
        }
        pending = state
        guard drainTask == nil else { return }
        drainTask = Task { [weak self] in
            guard let self else { return }
            while let next = self.pending {
                self.pending = nil
                await self.push(next)
            }
            self.drainTask = nil
        }
    }

    func end() {
        generation += 1
        pending = nil
        drainTask?.cancel(); drainTask = nil
        lastKey = nil
        guard let activity else { return }
        self.activity = nil
        Task { await activity.end(nil, dismissalPolicy: .immediate) }
    }

    private func isUsable(_ activity: Activity<SodaLyricsActivityAttributes>) -> Bool {
        if activity.activityState == .active { return true }
        if #available(iOS 26.0, *) { return activity.activityState == .pending }
        return false
    }

    private func push(_ state: State) async {
        let generation = generation
        lastKey = state
        let compactText = state.lyricLine.isEmpty ? state.title : state.lyricLine
        let contentState = SodaLyricsActivityAttributes.ContentState(
            title: state.title, artist: state.artist, lyricLine: state.lyricLine,
            isPlaying: state.isPlaying, progress: state.progress,
            duration: state.duration, artworkData: state.artworkData,
            compactText: compactText, compactScrollOffset: 0,
            compactScrollDistance: nil, nextLyric: state.nextLyric,
            playbackStartDate: state.isPlaying && state.duration > 0
                ? Date().addingTimeInterval(-state.progress) : nil,
            isLiked: state.isLiked,
            tintRed: state.tintRed, tintGreen: state.tintGreen,
            tintBlue: state.tintBlue)
        let content = ActivityContent(state: contentState, staleDate: nil, relevanceScore: 100)
        if let activity, activity.attributes.songID == state.songID, isUsable(activity) {
            await activity.update(content)
            return
        }
        let old = activity
        activity = nil
        if let old { await old.end(nil, dismissalPolicy: .immediate) }
        guard generation == self.generation, !Task.isCancelled else { return }
        do {
            let requested = try Activity.request(
                attributes: SodaLyricsActivityAttributes(songID: state.songID),
                content: content, pushType: nil)
            guard generation == self.generation, !Task.isCancelled else {
                await requested.end(nil, dismissalPolicy: .immediate)
                return
            }
            activity = requested
        } catch {
            activity = nil
            lastKey = nil
            // Payload too large / transient refusal: retry once
            // without artwork so the lyric still reaches the island.
            if state.artworkData != nil {
                var bare = state
                bare.artworkData = nil
                await push(bare)
            }
        }
    }
}
