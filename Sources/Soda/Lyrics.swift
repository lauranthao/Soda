import Foundation
import SwiftUI
import UIKit
import MelismaKit

// MARK: - Lyric model

/// One timed word (or short run) inside a lyric line: the service's
/// own word timing, or a share of the line spread across its
/// characters when the song only carries line timing.
struct SodaLyricWord: Equatable {
    var text: String
    var start: TimeInterval
    var duration: TimeInterval
    var end: TimeInterval { start + duration }
}

struct SodaLyricLine: Identifiable, Equatable {
    var id: Int
    var time: TimeInterval
    /// When the line's singing ends: the word-timed line duration,
    /// or for a line-timed line the next line's start, capped at
    /// six seconds.
    var end: TimeInterval
    var text: String
    var translation: String?
    var romaji: String?
    /// Per-word timings for the karaoke wipe. Their text joined is
    /// exactly `text`, so the wipe maps one opacity to one
    /// character. Nil when the line has nothing to sing.
    var words: [SodaLyricWord]?
    /// True only for service word timing (YRC); spread LRC timing is estimated and must not drive karaoke.
    var hasWordTiming = false
    /// Background-vocal line: rendered smaller and dimmer.
    var isBackground = false
}

struct SodaLyricInterlude: Equatable {
    var start: TimeInterval
    var end: TimeInterval
    var duration: TimeInterval { end - start }
    var isPrelude: Bool { start == 0 }
}

struct SodaLyrics: Equatable {
    var lines: [SodaLyricLine] = []
    /// Renderable document for the stage lyrics, built by the
    /// multi-format pipeline when the raw body allows it.
    var document: LyricsDocument?
    var isInstrumental = false
    /// The request itself failed (network / service), as opposed
    /// to the service answering with no lyrics. The player page
    /// shows a retry for this and plain "暂无歌词" otherwise.
    var loadFailed = false

    var isEmpty: Bool { lines.isEmpty }

    /// True when any line carries service word timing, in the
    /// line sheet or in the renderable document.
    var hasWordTiming: Bool {
        if lines.contains(where: \.hasWordTiming) { return true }
        return document?.groups.contains {
            $0.main.isWordTimed || ($0.background?.isWordTimed ?? false)
        } ?? false
    }

    /// Index of the active line for a playback position. A harmony
    /// line starting inside the main line must not steal the
    /// highlight, and a same-timestamp second line must not hide
    /// the original: walk back to the main line at or before here.
    func activeIndex(at time: TimeInterval) -> Int? {
        guard !lines.isEmpty else { return nil }
        var low = 0, high = lines.count - 1, result: Int? = nil
        while low <= high {
            let mid = (low + high) / 2
            if lines[mid].time <= time {
                result = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        guard let found = result else { return nil }
        if lines[found].isBackground {
            // A harmony line never takes the highlight from the
            // main line it sings over; with no main line yet
            // there is nothing to highlight.
            var index = found
            while index > 0, lines[index].isBackground { index -= 1 }
            return lines[index].isBackground ? nil : index
        }
        // Same-timestamp main lines: the first one stays lit
        // instead of the second hiding it in the same instant.
        // A background line at that timestamp does not count.
        var index = found
        while index > 0, lines[index - 1].time == lines[found].time,
              !lines[index - 1].isBackground {
            index -= 1
        }
        return index
    }

    /// The sung gap before `lines[index]`, if it is long enough to
    /// show: the prelude before the first line counts from 5 s, an
    /// interlude between two lines from 3 s.
    func interludeBefore(lineAt index: Int) -> SodaLyricInterlude? {
        guard lines.indices.contains(index) else { return nil }
        if index == 0 {
            let first = lines[0].time
            guard first >= 5 else { return nil }
            return SodaLyricInterlude(start: 0, end: first)
        }
        let gap = lines[index].time - lines[index - 1].end
        guard gap >= 3 else { return nil }
        return SodaLyricInterlude(start: lines[index - 1].end, end: lines[index].time)
    }
}

// MARK: - Parsing

enum SodaLyricsParser {
    /// Builds the lyric sheet from the bodies a service returns.
    /// Word-timed lines win when present; otherwise each line-timed
    /// line gets its time spread across its characters so the wipe
    /// runs there too. Credit rows (词 / 曲 / 编曲 …) never enter
    /// the sheet: they are metadata, not sung lines, and the
    /// word-timed body carries them as JSON the parser skips.
    static func parse(lrc: String, yrc: String, translation: String, romaji: String = "") -> SodaLyrics {
        var out = SodaLyrics()
        var main = parseLRC(lrc)

        let instrumentalMarker = "纯音乐，请欣赏"
        if !main.isEmpty, main.count <= 10,
           main.contains(where: { $0.text.contains(instrumentalMarker) }) {
            out.isInstrumental = true
            main.removeAll {
                $0.text.contains(instrumentalMarker) || isCreditLine($0.text)
            }
            if main.isEmpty { return out }
        }
        main.removeAll { $0.text.isEmpty || isCreditLine($0.text) }

        var lines = parseYRC(yrc).filter { !isCreditLine($0.text) }
        if lines.isEmpty {
            lines = main.indices.map { index in
                let (time, text) = main[index]
                let next = index + 1 < main.count ? main[index + 1].time : TimeInterval.infinity
                let end = min(max(next, time), time + 6)
                return SodaLyricLine(id: index, time: time, end: end, text: text,
                                     words: spreadWords(text, from: time, to: end))
            }
        } else {
            // The line body's [offset:] also shifts the word-timed
            // lines: when those are present the line body is dropped
            // and the offset it carried went with it.
            let offset = lrcOffset(lrc)
            if offset != 0 {
                // Shift in place: rebuilding the line here used
                // to drop hasWordTiming, so an offset tag silently
                // killed the karaoke wipe for the whole song.
                lines = lines.map { line in
                    var line = line
                    line.time = max(0, line.time - offset)
                    line.end = max(line.time, line.end - offset)
                    line.words = line.words?.map {
                        SodaLyricWord(text: $0.text,
                                      start: max(0, $0.start - offset),
                                      duration: $0.duration)
                    }
                    return line
                }
            }
        }
        guard !lines.isEmpty else {
            if let document = SodaLyricDocumentBuilder.pipelineDocument(
                lrc: lrc, yrc: yrc, translation: translation,
                romaji: romaji) {
                out.document = document
                out.lines = SodaLyricDocumentBuilder.lines(from: document)
            }
            return out
        }

        // Translation and romaji pairing: a line and a secondary
        // line pair up when each is the other's nearest in time,
        // within 1.5 s. Word-timed lines can start a few hundred
        // ms off the grid a translation follows, so the window is
        // wide; the mutual check keeps a stray secondary line off
        // a neighbour and one from serving two lines (romaji used
        // to pair one-to-many where translation did not).
        func pair(_ secondary: [(time: TimeInterval, text: String)])
            -> [(index: Int, text: String)] {
            guard !secondary.isEmpty else { return [] }
            func nearest(to time: TimeInterval,
                         in times: [TimeInterval]) -> Int? {
                var best: Int?
                for (index, candidate) in times.enumerated() {
                    if let current = best,
                       abs(times[current] - time) <= abs(candidate - time) {
                        continue
                    }
                    best = index
                }
                return best
            }
            let lineTimes = lines.map(\.time)
            let secondaryTimes = secondary.map(\.time)
            let lineForSecondary = secondaryTimes.map {
                nearest(to: $0, in: lineTimes)
            }
            var paired: [(index: Int, text: String)] = []
            for (index, time) in lineTimes.enumerated() {
                guard let match = nearest(to: time, in: secondaryTimes),
                      lineForSecondary[match] == index,
                      abs(secondaryTimes[match] - time) < 1.5,
                      secondary[match].text != lines[index].text
                else { continue }
                paired.append((index, secondary[match].text))
            }
            return paired
        }
        for hit in pair(parseLRC(translation).filter {
            !$0.text.isEmpty && !isCreditLine($0.text)
        }) { lines[hit.index].translation = hit.text }
        // Romaji only when the service actually carries it;
        // nothing is generated locally.
        for hit in pair(parseLRC(romaji).filter {
            !$0.text.isEmpty && !isCreditLine($0.text)
        }) { lines[hit.index].romaji = hit.text }

        // Background vocals arrive as a parenthesised line sung
        // over a main line. Mark those (and only those: a lone
        // parenthesised line is the lyric, not a harmony) so
        // they render smaller and never steal the highlight.
        for index in lines.indices where isParenthesised(lines[index].text) {
            let line = lines[index]
            let overlapsMain = lines.indices.contains { other in
                other != index && !isParenthesised(lines[other].text)
                    && lines[other].time < max(line.end, line.time + 0.5)
                    && line.time < max(lines[other].end, lines[other].time + 0.5)
            }
            if overlapsMain { lines[index].isBackground = true }
        }
        out.lines = lines.enumerated().map { index, line in
            var line = line
            line.id = index
            return line
        }
        // A shifted sheet keeps its own timing: the raw word
        // body does not carry the line body's offset tag.
        if lrcOffset(lrc) == 0 {
            out.document = SodaLyricDocumentBuilder.pipelineDocument(
                lrc: lrc, yrc: yrc, translation: translation,
                romaji: romaji)
        }
        if out.document == nil || lines.contains(where: \.hasWordTiming) {
            // The sheet's own word timing wins over the
            // pipeline document: rebuild from the sheet so
            // every authored word time reaches the stage
            // exactly as parsed, with translation, romaji and
            // background marking already paired. The pipeline
            // document only stands for bodies the sheet parser
            // does not read itself.
            out.document = SodaLyricDocumentBuilder.document(from: out.lines)
        }
        return out
    }

    static func isCreditLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        let prefixes = ["词", "曲", "编曲", "制作人", "作词", "作曲", "演唱", "歌手",
                        "专辑", "混音", "母带", "和声", "录音", "吉他", "贝斯", "鼓",
                        "键盘", "弦乐", "发行", "出品", "OP", "SP"]
        return prefixes.contains {
            t.hasPrefix($0 + "：") || t.hasPrefix($0 + ":") || t.hasPrefix($0 + " ")
        }
    }

    static func isParenthesised(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return false }
        return (t.hasPrefix("(") && t.hasSuffix(")"))
            || (t.hasPrefix("（") && t.hasSuffix("）"))
    }

    /// The LRC body's global `[offset:]` tag in seconds (0 when
    /// absent). A positive offset shows the lyrics sooner, so it is
    /// subtracted from each tag time.
    static func lrcOffset(_ lrc: String) -> TimeInterval {
        var offset: TimeInterval = 0
        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("[offset:") || line.hasPrefix("[offset :") else { continue }
            let inner = line.dropFirst("[offset".count)
                .trimmingCharacters(in: CharacterSet(charactersIn: " :[]"))
            if let ms = Double(inner), ms.isFinite, abs(ms) <= 3_600_000 {
                offset = ms / 1000
            }
        }
        return offset
    }

    /// Parses an LRC body into (time, text) pairs. Handles multiple
    /// timestamps per line and both `.` / `:` millisecond
    /// separators.
    static func parseLRC(_ lrc: String) -> [(time: TimeInterval, text: String)] {
        var result: [(time: TimeInterval, text: String)] = []
        let offset = lrcOffset(lrc)
        for rawLine in lrc.components(separatedBy: .newlines) {
            var line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            var stamps: [TimeInterval] = []
            while line.hasPrefix("["), let close = line.firstIndex(of: "]") {
                let stamp = String(line[line.index(after: line.startIndex)..<close])
                guard let time = timestamp(stamp) else { break }
                stamps.append(time)
                line = String(line[line.index(after: close)...])
                    .trimmingCharacters(in: .whitespaces)
            }
            guard !stamps.isEmpty else { continue }
            for stamp in stamps {
                let time = stamp - offset
                // A timestamp past an hour is a corrupt tag, not a
                // lyric line; it would poison the cursor ordering.
                guard time.isFinite, time <= 3600 else { continue }
                result.append((max(0, time), line))
            }
        }
        return result.sorted { $0.time < $1.time }
    }

    private static func timestamp(_ stamp: String) -> TimeInterval? {
        let parts = stamp.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let minutes = Double(parts[0]) else { return nil }
        let secondParts = parts[1].split(whereSeparator: { $0 == "." || $0 == ":" })
        guard let seconds = secondParts.first.flatMap({ Double($0) }) else { return nil }
        var fraction = 0.0
        if secondParts.count > 1, let ms = Double(secondParts[1]) {
            fraction = ms / pow(10, Double(secondParts[1].count))
        }
        guard minutes >= 0, seconds >= 0, fraction >= 0 else { return nil }
        let time = minutes * 60 + seconds + fraction
        return time.isFinite ? time : nil
    }

    /// Parses word-timed lyrics: each content line is
    /// `[lineStartMs,lineDurMs](wStartMs,wDurMs,0)word…`. JSON
    /// metadata (credits) lines at the top do not match the
    /// `[num,num]` head and are skipped. A blank token rides on
    /// the word before it, so the words' text joined is the line's
    /// text.
    static func parseYRC(_ yrc: String) -> [SodaLyricLine] {
        var lines: [SodaLyricLine] = []
        for raw in yrc.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("["), let close = line.firstIndex(of: "]") else { continue }
            let head = String(line[line.index(after: line.startIndex)..<close])
                .split(separator: ",")
            guard head.count == 2,
                  let startMs = Double(head[0]), let durationMs = Double(head[1])
            else { continue }
            let lineStart = startMs / 1000
            let lineDuration = durationMs / 1000
            guard lineStart.isFinite, lineStart >= 0, lineStart <= 3600 else { continue }

            var rest = Substring(line[line.index(after: close)...])
            var words: [SodaLyricWord] = []
            while rest.hasPrefix("("), let parenClose = rest.firstIndex(of: ")") {
                let fields = String(rest[rest.index(after: rest.startIndex)..<parenClose])
                    .split(separator: ",")
                guard fields.count >= 2,
                      let wordStartMs = Double(fields[0]),
                      let wordDurationMs = Double(fields[1]) else { break }
                rest = rest[rest.index(after: parenClose)...]
                // The word text runs up to the next word tag.
                var textEnd = rest.endIndex
                var scan = rest.startIndex
                while scan < rest.endIndex {
                    if rest[scan] == "(" {
                        let tail = rest[scan...]
                        if let tailClose = tail.firstIndex(of: ")") {
                            let tailFields = String(tail[tail.index(after: tail.startIndex)..<tailClose])
                                .split(separator: ",")
                            if tailFields.count >= 2,
                               Double(tailFields[0]) != nil, Double(tailFields[1]) != nil {
                                textEnd = scan
                                break
                            }
                        }
                    }
                    scan = rest.index(after: scan)
                }
                let piece = String(rest[..<textEnd])
                rest = rest[textEnd...]
                let start = wordStartMs / 1000
                let duration = wordDurationMs / 1000
                guard start.isFinite, start >= 0, start <= 3600 else { continue }
                if piece.allSatisfy(\.isWhitespace) {
                    if let last = words.indices.last {
                        words[last].text += piece
                    }
                    continue
                }
                words.append(SodaLyricWord(
                    text: piece, start: start,
                    duration: duration.isFinite ? min(max(duration, 0), 3600) : 0))
            }
            if let first = words.indices.first {
                words[first].text = String(words[first].text.drop(while: \.isWhitespace))
            }
            if let last = words.indices.last {
                var text = Substring(words[last].text)
                while let tail = text.last, tail.isWhitespace { text = text.dropLast() }
                words[last].text = String(text)
            }
            words.removeAll { $0.text.isEmpty }
            words.sort { $0.start < $1.start }
            let text = words.map(\.text).joined()
            guard !text.isEmpty else { continue }
            let rawEnd = lineDuration > 0 && lineDuration.isFinite
                ? lineStart + min(lineDuration, 3600)
                : (words.last?.end ?? lineStart)
            lines.append(SodaLyricLine(
                id: lines.count, time: lineStart,
                end: max(lineStart, rawEnd.isFinite ? rawEnd : lineStart),
                text: text, words: words, hasWordTiming: true))
        }
        lines.sort { $0.time < $1.time }
        return lines.enumerated().map { index, line in
            var line = line
            line.id = index
            return line
        }
    }

    /// Spreads a line's time across its characters for a song
    /// without word timing of its own, so the wipe still runs:
    /// each CJK character is a word of its own, anything else
    /// splits on whitespace (the gap rides on the word before it),
    /// and 85 % of the line is shared out by letter count.
    static func spreadWords(_ text: String, from start: TimeInterval,
                            to end: TimeInterval) -> [SodaLyricWord]? {
        var units: [String] = []
        var current = ""
        func flush() {
            guard !current.isEmpty else { return }
            units.append(current)
            current = ""
        }
        for character in text {
            if character.isWhitespace {
                if current.isEmpty, let last = units.indices.last {
                    units[last].append(character)
                } else {
                    current.append(character)
                    if !current.allSatisfy(\.isWhitespace) { flush() }
                }
            } else if isCJK(character) {
                flush()
                units.append(String(character))
            } else {
                current.append(character)
            }
        }
        flush()
        let weights = units.map { $0.filter { $0.isLetter || $0.isNumber }.count }
        let total = weights.reduce(0, +)
        guard total > 0, end > start else { return nil }
        let span = (end - start) * 0.85
        var at = start
        var words: [SodaLyricWord] = []
        for (unit, weight) in zip(units, weights) {
            let duration = span * Double(weight) / Double(total)
            words.append(SodaLyricWord(text: unit, start: at, duration: duration))
            at += duration
        }
        return words
    }

    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        switch scalar.value {
        case 0x1100...0x11FF, 0x2E80...0x9FFF, 0xAC00...0xD7AF,
             0xF900...0xFAFF, 0x20000...0x2FA1F:
            return true
        default:
            return false
        }
    }
}

// MARK: - Lyrics column

/// The portrait lyrics column: big synced lyrics with the current
/// line pinned at 36 % of the viewport, the sung line wiping
/// character by character, translation under each line, interlude
/// markers in the gaps, distance-graded opacity and blur, and a
/// mask that fades the lyrics out under the floating controls.
enum LyricsPresentationStyle: String, CaseIterable {
    case classic, karaoke, poster, turntable, glass, vinyl
    var anchorY: CGFloat { switch self { case .karaoke: return 0.50; case .poster: return 0.42; case .glass: return 0.45; default: return 0.36 } }
    var spacing: CGFloat { switch self { case .karaoke: return 34; case .poster: return 40; case .turntable: return 18; case .glass: return 22; case .vinyl: return 14; case .classic: return 25 } }
    var centered: Bool { self == .karaoke || self == .glass }
    var fontScale: CGFloat { switch self { case .karaoke: return 1.15; case .poster: return 1.08; case .turntable, .vinyl: return 0.72; case .glass: return 0.9; case .classic: return 1 } }
    /// Structural identity of each layout, asserted by tests so
    /// the six styles can never silently collapse into one list.
    var layoutKind: String { rawValue }
    var showsTimelineRail: Bool { self == .turntable }
    var showsTrackNumber: Bool { self == .vinyl }
    var showsGlassCard: Bool { self == .glass }
    var showsLeadingMark: Bool { self == .classic }
    var showsTimeMark: Bool { self == .poster }
    var showsProgressBar: Bool { self == .karaoke }
    /// Distance grading for inactive lines. Browsing and
    /// increased contrast flatten the grade so every line the
    /// reader is scanning stays legible.
    static func inactiveOpacity(distance: Int, browsing: Bool,
                                increasedContrast: Bool) -> Double {
        if browsing || increasedContrast { return 0.72 }
        if distance < 0 { return 0.30 }
        return max(0.30, 0.58 - Double(abs(distance)) * 0.055)
    }
    /// Soft focus for near lines only; far lines, browsing,
    /// increased contrast and Reduce Transparency never blur,
    /// which also caps the number of blurred rows on screen.
    static func inactiveBlur(distance: Int, browsing: Bool,
                             increasedContrast: Bool,
                             reduceTransparency: Bool) -> CGFloat {
        if browsing || increasedContrast || reduceTransparency
            || abs(distance) > 4 { return 0 }
        return min(2.4, CGFloat(abs(distance)) * 0.6)
    }
    /// Distance-graded row scale, the third leg of the
    /// focus hierarchy beside opacity and blur: the sung
    /// line sits at full size and neighbours step down
    /// gently instead of every inactive line sharing one
    /// flat 0.98. Browsing flattens the grade (the reader
    /// is scanning, not following) and the seek target
    /// reads at full size like the active line. Scale is
    /// visual only, so rows never reflow as focus moves.
    static func rowScale(distance: Int, browsing: Bool,
                         isSeekTarget: Bool) -> CGFloat {
        if browsing || isSeekTarget || distance == 0 { return 1 }
        switch abs(distance) {
        case 1: return 0.97
        case 2: return 0.94
        case 3: return 0.92
        default: return 0.90
        }
    }
}
extension PlayerStyle {
    var lyricsPresentation: LyricsPresentationStyle {
        switch self { case .classic: return .classic; case .fullscreen: return .karaoke; case .poster: return .poster; case .turntable: return .turntable; case .glass: return .glass; case .vinyl: return .vinyl }
    }
}
struct LyricsView: View {
    var session: SodaStageSession
    var presentation: LyricsPresentationStyle = .classic
    var bottomOverlayHeight: CGFloat = 0
    var tint: Color = .white
    var serif: Bool = false
    var onTapBlank: () -> Void = {}
    var onSeek: () -> Void = {}
    var onControlsVisibility: (Bool) -> Void = { _ in }

    /// Pure form of the size maths, unit-tested directly.
    static func lyricFontSize(containerWidth: CGFloat, appScale: Double,
                              dynamicFactor: CGFloat) -> CGFloat {
        let base = min(48, max(36, 36 + (containerWidth - 600) * 0.035))
        let scale = min(1.6, max(0.8, appScale))
        let dynamic = min(1.8, max(0.85, dynamicFactor))
        return min(96, max(24, base * scale * dynamic))
    }

    var body: some View {
        SodaStageLyricsView(
            session: session,
            presentation: presentation,
            bottomOverlayHeight: bottomOverlayHeight,
            tint: tint, serif: serif,
            onTapBlank: onTapBlank, onSeek: onSeek,
            onControlsVisibility: onControlsVisibility)
    }
}
