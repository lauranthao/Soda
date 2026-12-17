import Foundation

/// Forced alignment of known lyrics against on-device speech
/// recognition, pure logic only. The recognizer's transcript of a
/// sung recording is rough — wrong characters, dropped syllables,
/// accompaniment bleeding through — but it does not need to be
/// accurate: the lyric text is already known, so the transcript is
/// only a timed character stream to align the known text against.
/// Matched characters anchor their lines; the rest of the timeline
/// is interpolated between anchors. When too little matches, the
/// result is nil and the caller keeps the original timeline —
/// a guessed retiming is worse than the one already showing.

/// One recognized run with its timing, as reported by the speech
/// recognizer (substring / timestamp / duration), already shifted
/// to whole-song time by the caller.
struct RecognizedSegment: Equatable {
    var text: String
    var start: TimeInterval
    var duration: TimeInterval
}

/// One lyric line as the aligner sees it. `isSung` is false for
/// credit lines and near-empty lines: they ride the mapping but
/// never anchor it and do not count toward coverage.
struct ForcedAlignmentLine: Equatable {
    var text: String
    var time: TimeInterval
    var end: TimeInterval
    var isSung: Bool
}

struct ForcedAlignmentResult: Equatable {
    /// New start for every input line, same order, monotonic.
    var lineTimes: [TimeInterval]
    /// New end for every input line, after its start.
    var lineEnds: [TimeInterval]
    var anchoredLineCount: Int
    var sungLineCount: Int
    var matchedCharacterCount: Int
    var lyricCharacterCount: Int
    /// Anchored share of sung lines, 0...1.
    var coverage: Double
    /// Median (new - old) over anchored lines: how far the showing
    /// timeline was off, in seconds.
    var medianShift: TimeInterval
}

/// A recognition window over the audio file. Long single requests
/// are unreliable even on-device, so a song is recognized in
/// overlapping windows and each window only contributes the middle
/// of its overlap (`acceptStart`..<`acceptEnd`).
struct SpeechChunk: Equatable {
    var start: TimeInterval
    var end: TimeInterval
    var acceptStart: TimeInterval
    var acceptEnd: TimeInterval
}

enum LyricsForcedAlignment {
    /// Below this anchored share of sung lines the transcript is
    /// not evidence about this recording and nothing is retimed.
    static let minimumCoverage = 0.35
    /// Below this matched share of lyric characters, likewise.
    static let minimumCharacterMatch = 0.25
    /// A handful of anchors cannot carry a whole song.
    static let minimumAnchoredLines = 4
    /// Recognition window and overlap, seconds.
    static let chunkWindow: TimeInterval = 50
    static let chunkOverlap: TimeInterval = 5

    /// Whether the recognition pass should run at all. It is the
    /// last resort, after duration scaling, the multi-source vote
    /// and the vocal-onset offset: it runs when every candidate
    /// belonged to a different-length recording (the vote could
    /// only pick the closest wrong one), or when the onset
    /// measurement was not confident enough to trust the showing
    /// timeline. Word-timed lyrics that fit the audio are trusted
    /// as they are — recognition of singing cannot beat measured
    /// word timing, and running it would only spend battery.
    static func shouldRun(voteMismatched: Bool,
                          onsetConfident: Bool,
                          winnerHasWordTiming: Bool,
                          gateNormal: Bool,
                          sungLineCount: Int) -> Bool {
        guard sungLineCount >= minimumAnchoredLines else { return false }
        // Word timing is only trusted when the duration gate also
        // fits AND the onset agreed: a scaled sheet can drift
        // non-linearly past the first line, and only recognition
        // can see that.
        if winnerHasWordTiming, gateNormal, !voteMismatched,
           onsetConfident { return false }
        return voteMismatched || !gateNormal || !onsetConfident
    }

    /// Windows covering `duration`, each `chunkWindow` long stepping
    /// by window minus overlap. A song that fits one window is one
    /// chunk accepting everything.
    static func chunks(duration: TimeInterval) -> [SpeechChunk] {
        guard duration > 0 else { return [] }
        if duration <= chunkWindow + chunkOverlap {
            return [SpeechChunk(start: 0, end: duration,
                                acceptStart: 0, acceptEnd: duration)]
        }
        var starts: [TimeInterval] = []
        var start: TimeInterval = 0
        while start < duration {
            starts.append(start)
            if start + chunkWindow >= duration { break }
            start += chunkWindow - chunkOverlap
        }
        return starts.enumerated().map { index, chunkStart in
            let chunkEnd = min(duration, chunkStart + chunkWindow)
            let acceptStart = index == 0
                ? 0 : chunkStart + chunkOverlap / 2
            let acceptEnd = index == starts.count - 1
                ? duration
                : starts[index + 1] + chunkOverlap / 2
            return SpeechChunk(start: chunkStart, end: chunkEnd,
                               acceptStart: acceptStart,
                               acceptEnd: acceptEnd)
        }
    }

    /// The recognizer locale for these lyrics, by dominant script:
    /// kana means Japanese, hangul Korean, Han Chinese, anything
    /// else English. One locale per song — mixing recognizers
    /// mid-song would cost more than it earns.
    static func localeIdentifier(forTexts texts: [String]) -> String {
        var kana = 0, hangul = 0, han = 0, latin = 0
        for text in texts {
            for scalar in text.unicodeScalars {
                switch scalar.value {
                case 0x3040...0x30FF: kana += 1
                case 0xAC00...0xD7AF: hangul += 1
                case 0x4E00...0x9FFF: han += 1
                case 0x41...0x5A, 0x61...0x7A: latin += 1
                default: break
                }
            }
        }
        if kana > 0, kana * 4 >= han { return "ja-JP" }
        if hangul > han, hangul > latin { return "ko-KR" }
        if han >= latin, han > 0 { return "zh-CN" }
        return "en-US"
    }

    /// Characters that carry timing evidence: letters and numbers,
    /// lowercased. Punctuation, spaces and symbols are dropped from
    /// both sides so the two streams compare character to character.
    static func normalizedCharacters(of text: String) -> [Character] {
        text.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Retime `lines` against the recognized segments, or nil when
    /// the match is too weak to trust (see the coverage gates).
    /// `audioDuration` clamps the result; pass 0 when unknown.
    static func retime(lines: [ForcedAlignmentLine],
                       segments: [RecognizedSegment],
                       audioDuration: TimeInterval) -> ForcedAlignmentResult? {
        // Lyric character stream, each character knowing its line
        // and its position inside the line.
        struct LyricChar {
            var character: Character
            var line: Int
            var positionInLine: Int
            var lineLength: Int
        }
        var lyricChars: [LyricChar] = []
        var sungLineCount = 0
        for (index, line) in lines.enumerated() where line.isSung {
            let characters = normalizedCharacters(of: line.text)
            guard characters.count >= 2 else { continue }
            sungLineCount += 1
            for (position, character) in characters.enumerated() {
                lyricChars.append(LyricChar(
                    character: character, line: index,
                    positionInLine: position, lineLength: characters.count))
            }
        }
        guard sungLineCount >= minimumAnchoredLines,
              !lyricChars.isEmpty else { return nil }

        // Recognized character stream with per-character times,
        // spread evenly across each segment.
        var recognizedChars: [Character] = []
        var recognizedTimes: [TimeInterval] = []
        for segment in segments.sorted(by: { $0.start < $1.start }) {
            let characters = normalizedCharacters(of: segment.text)
            guard !characters.isEmpty else { continue }
            let span = max(segment.duration, 0.1)
            for (position, character) in characters.enumerated() {
                recognizedChars.append(character)
                recognizedTimes.append(
                    segment.start + span * Double(position) / Double(characters.count))
            }
        }
        guard recognizedChars.count >= 20 else { return nil }

        let matches = align(lyric: lyricChars.map(\.character),
                            recognized: recognizedChars)
        guard !matches.isEmpty else { return nil }

        // Per line, the anchored start estimates from its matched
        // characters: a character matched partway into the line
        // implies the line started that fraction of its span earlier.
        var estimates: [Int: [TimeInterval]] = [:]
        var matchedPerLine: [Int: Int] = [:]
        for (lyricIndex, recognizedIndex) in matches {
            let lyricChar = lyricChars[lyricIndex]
            let line = lines[lyricChar.line]
            let span = min(max(line.end - line.time, 0.5), 8)
            let fraction = Double(lyricChar.positionInLine)
                / Double(max(lyricChar.lineLength, 1))
            estimates[lyricChar.line, default: []].append(
                recognizedTimes[recognizedIndex] - fraction * span)
            matchedPerLine[lyricChar.line, default: 0] += 1
        }
        var anchors: [(old: TimeInterval, new: TimeInterval)] = []
        for (lineIndex, lineEstimates) in estimates {
            let line = lines[lineIndex]
            let lineLength = normalizedCharacters(of: line.text).count
            let matched = matchedPerLine[lineIndex] ?? 0
            // A line anchors only when a real share of it matched;
            // one stray character in a long line is coincidence.
            guard matched >= 2,
                  Double(matched) >= 0.3 * Double(lineLength) else { continue }
            anchors.append((old: line.time, new: median(lineEstimates)))
        }
        anchors.sort { $0.old < $1.old }
        // Anchor times must not run backwards; the character
        // alignment is order-preserving, so a backwards anchor is a
        // misheard repeat and is dropped, not averaged in.
        var monotonic: [(old: TimeInterval, new: TimeInterval)] = []
        for anchor in anchors {
            if let last = monotonic.last, anchor.new < last.new - 0.5 {
                continue
            }
            monotonic.append(anchor)
        }
        anchors = monotonic

        let coverage = Double(anchors.count) / Double(sungLineCount)
        let characterMatch = Double(matches.count) / Double(lyricChars.count)
        guard anchors.count >= minimumAnchoredLines,
              coverage >= minimumCoverage,
              characterMatch >= minimumCharacterMatch else { return nil }

        // Piecewise-linear map from showing time to recognized
        // time through the anchors; outside the anchored range the
        // nearest anchor's shift applies, preserving spacing.
        func mapped(_ time: TimeInterval) -> TimeInterval {
            guard let first = anchors.first, let last = anchors.last else {
                return time
            }
            if time <= first.old { return time + (first.new - first.old) }
            if time >= last.old { return time + (last.new - last.old) }
            for index in 1..<anchors.count where time <= anchors[index].old {
                let lower = anchors[index - 1]
                let upper = anchors[index]
                let span = upper.old - lower.old
                guard span > 0 else { return upper.new }
                let fraction = (time - lower.old) / span
                return lower.new + fraction * (upper.new - lower.new)
            }
            return time + (last.new - last.old)
        }

        var lineTimes: [TimeInterval] = []
        var lineEnds: [TimeInterval] = []
        var previous: TimeInterval = 0
        for line in lines {
            var start = mapped(line.time)
            var end = mapped(line.end)
            if audioDuration > 0 {
                start = min(max(start, 0), audioDuration)
                end = min(max(end, 0), audioDuration)
            } else {
                start = max(start, 0)
                end = max(end, 0)
            }
            start = max(start, previous)
            end = max(end, start + 0.3)
            if audioDuration > 0 { end = min(end, audioDuration) }
            lineTimes.append(start)
            lineEnds.append(end)
            previous = start
        }
        return ForcedAlignmentResult(
            lineTimes: lineTimes, lineEnds: lineEnds,
            anchoredLineCount: anchors.count,
            sungLineCount: sungLineCount,
            matchedCharacterCount: matches.count,
            lyricCharacterCount: lyricChars.count,
            coverage: coverage,
            medianShift: median(anchors.map { $0.new - $0.old }))
    }

    /// Global character alignment (Needleman–Wunsch): equal
    /// characters score, substitutions and gaps cost. Returns the
    /// equal-character pairs as (lyric index, recognized index),
    /// in order. Sung transcripts drop and invent characters
    /// freely; a global alignment keeps a repeated chorus matched
    /// to its own occurrence instead of the first one.
    private static func align(lyric: [Character],
                              recognized: [Character]) -> [(Int, Int)] {
        let lyricCount = lyric.count
        let recognizedCount = recognized.count
        guard lyricCount > 0, recognizedCount > 0 else { return [] }
        // Direction per cell: 0 diagonal, 1 up (lyric gap),
        // 2 left (recognized gap).
        var direction = [UInt8](repeating: 0, count: (lyricCount + 1) * (recognizedCount + 1))
        var previousRow = (0...recognizedCount).map { -$0 }
        var currentRow = [Int](repeating: 0, count: recognizedCount + 1)
        for lyricIndex in 1...lyricCount {
            currentRow[0] = -lyricIndex
            direction[lyricIndex * (recognizedCount + 1)] = 1
            for recognizedIndex in 1...recognizedCount {
                let diagonal = previousRow[recognizedIndex - 1]
                    + (lyric[lyricIndex - 1] == recognized[recognizedIndex - 1] ? 2 : -1)
                let up = previousRow[recognizedIndex] - 1
                let left = currentRow[recognizedIndex - 1] - 1
                let cell = lyricIndex * (recognizedCount + 1) + recognizedIndex
                if diagonal >= up, diagonal >= left {
                    currentRow[recognizedIndex] = diagonal
                    direction[cell] = 0
                } else if up >= left {
                    currentRow[recognizedIndex] = up
                    direction[cell] = 1
                } else {
                    currentRow[recognizedIndex] = left
                    direction[cell] = 2
                }
            }
            swap(&previousRow, &currentRow)
        }
        var matches: [(Int, Int)] = []
        var lyricIndex = lyricCount
        var recognizedIndex = recognizedCount
        while lyricIndex > 0, recognizedIndex > 0 {
            switch direction[lyricIndex * (recognizedCount + 1) + recognizedIndex] {
            case 0:
                if lyric[lyricIndex - 1] == recognized[recognizedIndex - 1] {
                    matches.append((lyricIndex - 1, recognizedIndex - 1))
                }
                lyricIndex -= 1
                recognizedIndex -= 1
            case 1:
                lyricIndex -= 1
            default:
                recognizedIndex -= 1
            }
        }
        return matches.reversed()
    }

    private static func median(_ values: [TimeInterval]) -> TimeInterval {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let middle = sorted.count / 2
        if sorted.count % 2 == 1 { return sorted[middle] }
        return (sorted[middle - 1] + sorted[middle]) / 2
    }
}
