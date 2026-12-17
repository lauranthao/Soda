import Foundation

/// One timed word (or short run) inside a lyric line: the service's own verbatim
/// (`yrc`) timing, or — when the song only has line (`lrc`) timing — a share
/// of the line spread across its characters, see `LyricsParser.spreadWords`.
struct LyricWord: Hashable {
    let text: String
    let start: TimeInterval
    let duration: TimeInterval
    var end: TimeInterval { start + duration }

    func replacingText(_ text: String) -> LyricWord {
        LyricWord(text: text, start: start, duration: duration)
    }
}

struct LyricLine: Identifiable, Hashable {
    let id: Int
    let time: TimeInterval
    /// When the line's singing ends: the `yrc` line duration, or for an
    /// `lrc` line the next line's start, capped at six seconds.
    let end: TimeInterval
    let text: String
    var translation: String?
    var romaji: String?
    /// Base text split so each reading sits over the kanji it belongs to.
    /// Nil when there is nothing to annotate.
    var furigana: [RubySegment]?
    /// Per-word timings for karaoke highlighting — measured for a `yrc`
    /// line, spread across the characters for an `lrc` one — whose text
    /// joined is exactly `text`, so the wipe maps one opacity to one
    /// character. Nil when the line has nothing to sing (no letters).
    var words: [LyricWord]?
    /// Background-vocal (harmony) line: rendered smaller/dimmer.
    var isBackground = false
}

struct ParsedLyrics: Hashable {
    var lines: [LyricLine] = []
    var isInstrumental = false
    var contributor: String?
    var translationContributor: String?

    var isEmpty: Bool { lines.isEmpty }

    /// Index of the active line for a playback position.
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
        guard var index = result else { return nil }
        // A harmony line starting inside the main line must not steal
        // the highlight, and a same-timestamp second line (a
        // translation shipped as its own line) must not hide the
        // original: walk back to the main line at or before here.
        while index > 0,
              lines[index].isBackground
                || lines[index].time == lines[index - 1].time {
            index -= 1
        }
        return lines[index].isBackground && index == result ? nil : index
    }

    /// Gaps long enough to notice: a prelude counts
    /// from 5 s, an interlude between two lines from 3 s.
    static let preludeMinimum: TimeInterval = 5
    static let interludeMinimum: TimeInterval = 3

    /// The sung gap before `lines[index]`, if it is long enough to show:
    /// the prelude before the first line, or the pause after the previous
    /// line ends. Nil for ordinary line-to-line flow.
    func interludeBefore(lineAt index: Int) -> LyricInterlude? {
        guard lines.indices.contains(index) else { return nil }
        if index == 0 {
            let first = lines[0].time
            guard first >= Self.preludeMinimum else { return nil }
            return LyricInterlude(start: 0, end: first)
        }
        let gap = lines[index].time - lines[index - 1].end
        guard gap >= Self.interludeMinimum else { return nil }
        return LyricInterlude(start: lines[index - 1].end, end: lines[index].time)
    }
}

/// A sung gap: the prelude before the first line, or the interlude between
/// two lines. Rendered as a countdown row inside the lyric lists.
struct LyricInterlude: Hashable {
    let start: TimeInterval
    let end: TimeInterval
    var duration: TimeInterval { end - start }
    var isPrelude: Bool { start == 0 }
}

enum LyricsParser {
    /// The LRC body's global `[offset:]` tag in seconds (0 when absent).
    /// A positive offset shows the lyrics sooner, so it is subtracted
    /// from each tag time; a negative offset delays them. A missing tag
    /// or `offset:0` is a no-op, and the last tag in file order wins when
    /// there are several. Scanned in its own pass so a tag anywhere in
    /// the body — even on a line that also carries a time tag — applies
    /// to the whole body. Shared with `parse(_:)`: the verbatim (YRC)
    /// lines carry the same shift when the LRC lines are dropped.
    static func lrcOffset(_ lrc: String) -> TimeInterval {
        let offsetTag = #/\[offset:\s*([+-]?\d+)\s*\]/#
        var offset: TimeInterval = 0
        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if let match = line.firstMatch(of: offsetTag),
               let ms = Double(match.output.1), ms.isFinite,
               abs(ms) <= 3_600_000 {
                offset = ms / 1000
            }
        }
        return offset
    }

    /// Parses an LRC body into (time, text) pairs. Handles multiple timestamps
    /// per line and both `.` / `:` millisecond separators.
    static func parseLRC(_ lrc: String) -> [(time: TimeInterval, text: String)] {
        var result: [(TimeInterval, String)] = []
        let timeTag = #/\[(\d+):(\d+)(?:[.:](\d+))?\]/#

        // A global `[offset:]` tag (milliseconds) shifts every timestamp
        // in this body — see `lrcOffset`.
        let offset = Self.lrcOffset(lrc)

        for rawLine in lrc.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            let matches = line.matches(of: timeTag)
            guard !matches.isEmpty else { continue }
            guard let lastMatch = matches.last else { continue }
            let content = String(line[lastMatch.range.upperBound...])
                .trimmingCharacters(in: .whitespaces)
            for match in matches {
                let min = Double(match.output.1) ?? 0
                let sec = Double(match.output.2) ?? 0
                var frac = 0.0
                if let msStr = match.output.3, let ms = Double(msStr) {
                    frac = ms / pow(10, Double(msStr.count))
                }
                // A timestamp past an hour is not a lyric line in any
                // song this player serves; it is a corrupt tag (or a
                // date-like bracket) and would poison the cursor's
                // binary search ordering at the tail. Drop it, keep
                // the rest of the sheet.
                let time = min * 60 + sec + frac - offset
                guard time.isFinite, time <= 3600 else { continue }
                result.append((max(0, time), content))
            }
        }
        return result.sorted { $0.0 < $1.0 }
    }

    /// Parses the service's verbatim `yrc` lyrics: each content line is
    /// `[lineStartMs,lineDurMs](wStartMs,wDurMs,0)word(...)word…`. JSON metadata
    /// (credits) lines at the top don't match the `[num,num]` head and are
    /// skipped. A blank token — the gap between two words — rides on the word
    /// before it, so the words' text joined is the line's text.
    static func parseYRC(_ yrc: String) -> [LyricLine] {
        let lineTag = #/^\[(\d+),(\d+)\]/#
        let wordTag = #/\((\d+),(\d+),\d+\)((?:(?!\((\d+),(\d+),\d+\)).)*)/#
        var lines: [LyricLine] = []
        for raw in yrc.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard let head = line.firstMatch(of: lineTag) else { continue }
            let lineStart = (Double(head.output.1) ?? 0) / 1000
            let lineDuration = (Double(head.output.2) ?? 0) / 1000
            // Same corrupt-tag guard as LRC: a line starting past an
            // hour (or at a non-finite time from an overlong digit
            // run) is dropped whole, never clamped into the sheet.
            guard lineStart.isFinite, lineStart <= 3600 else { continue }
            var words: [LyricWord] = []
            for w in line.matches(of: wordTag) {
                let piece = String(w.output.3)
                if piece.allSatisfy(\.isWhitespace) {
                    if let last = words.indices.last {
                        words[last] = words[last].replacingText(words[last].text + piece)
                    }
                    continue
                }
                let start = (Double(w.output.1) ?? 0) / 1000
                let duration = (Double(w.output.2) ?? 0) / 1000
                guard start.isFinite, start <= 3600 else { continue }
                words.append(LyricWord(
                    text: piece, start: start,
                    duration: duration.isFinite ? min(max(duration, 0), 3600) : 0))
            }
            if let first = words.indices.first {
                words[first] = words[first].replacingText(
                    String(words[first].text.drop(while: \.isWhitespace)))
            }
            if let last = words.indices.last {
                words[last] = words[last].replacingText(
                    trimmingTrailingWhitespace(words[last].text))
            }
            words.removeAll { $0.text.isEmpty }
            words.sort { $0.start < $1.start }
            let text = words.map(\.text).joined()
            guard !text.isEmpty else { continue }
            let rawEnd = lineDuration > 0 && lineDuration.isFinite
                ? lineStart + min(lineDuration, 3600)
                : (words.last?.end ?? lineStart)
            let end = rawEnd.isFinite ? rawEnd : lineStart
            lines.append(LyricLine(id: lines.count, time: max(0, lineStart), end: max(0, end), text: text, words: words))
        }
        // activeIndex binary-searches, so lines must be time-ordered
        // even when the service ships them shuffled.
        lines.sort { $0.time < $1.time }
        return lines.enumerated().map { index, line in
            LyricLine(id: index, time: line.time, end: line.end, text: line.text, words: line.words)
        }
    }

    static func parse(_ response: LyricResponse) -> ParsedLyrics {
        var out = ParsedLyrics()
        out.contributor = response.lyricUser?.nickname
        out.translationContributor = response.transUser?.nickname

        var main = parseLRC(response.lrc?.lyric ?? "")

        // Instrumental marker handling (mirrors YesPlayMusic).
        let instrumentalMarker = "纯音乐，请欣赏"
        if !main.isEmpty, main.count <= 10, main.contains(where: { $0.text.contains(instrumentalMarker) }) {
            out.isInstrumental = true
            main.removeAll { line in
                line.text.contains(instrumentalMarker)
                    || line.text.range(of: #"^作(词|曲)\s*[:：]"#, options: .regularExpression) != nil
            }
            if main.isEmpty {
                return out
            }
        }
        main.removeAll { $0.text.range(of: #"^作(词|曲)\s*[:：]\s*无$"#, options: .regularExpression) != nil }
        main.removeAll { $0.text.isEmpty }

        // Prefer verbatim (word-by-word) lines when the song has them — some
        // ship them without an lrc body. Otherwise each lrc line gets its
        // time spread across its characters, so the wipe runs there too.
        var lines = parseYRC(response.yrc?.lyric ?? "")
        if lines.isEmpty {
            lines = main.indices.map { index in
                let (time, text) = main[index]
                // A line is sung until the next one starts; the last line, or
                // one before a long break, for six seconds.
                let next = index + 1 < main.count ? main[index + 1].time : .infinity
                let end = min(max(next, time), time + 6)
                return LyricLine(id: index, time: time, end: end, text: text,
                                 words: spreadWords(text, from: time, to: end))
            }
        } else {
            // The LRC body's [offset:] also shifts the verbatim lines:
            // when YRC is present the LRC lines are dropped, and the
            // offset they carried went with them. No LRC body means no
            // offset to apply. The translation merge below parses each
            // secondary body with its own offset, untouched.
            let offset = Self.lrcOffset(response.lrc?.lyric ?? "")
            if offset != 0 {
                lines = lines.map { line in
                    LyricLine(id: line.id, time: max(0, line.time - offset), end: max(0, line.end - offset),
                              text: line.text,
                              words: line.words?.map {
                                  LyricWord(text: $0.text, start: $0.start - offset, duration: $0.duration)
                              })
                }
            }
        }
        guard !lines.isEmpty else { return out }

        func merge(_ body: String?, into keyPath: WritableKeyPath<LyricLine, String?>) {
            guard let body, !body.isEmpty else { return }
            let secondary = parseLRC(body).filter { !$0.text.isEmpty }
            guard !secondary.isEmpty else { return }
            // A line and a secondary line pair up when each is the other's
            // nearest in time, within 1.5 s. Verbatim (yrc) lines can start a
            // few hundred ms off the lrc grid a translation follows, so the
            // window is wide; the mutual check keeps a secondary line whose
            // own line is missing off a neighbour, and one from serving two.
            func nearest(to time: TimeInterval, in times: [TimeInterval]) -> Int? {
                var best: Int?
                for (index, candidate) in times.enumerated() {
                    if let current = best, abs(times[current] - time) <= abs(candidate - time) { continue }
                    best = index
                }
                return best
            }
            let lineTimes = lines.map(\.time)
            let secondaryTimes = secondary.map(\.time)
            let lineForSecondary = secondaryTimes.map { nearest(to: $0, in: lineTimes) }
            for (index, time) in lineTimes.enumerated() {
                guard let match = nearest(to: time, in: secondaryTimes),
                      lineForSecondary[match] == index,
                      abs(secondaryTimes[match] - time) < 1.5 else { continue }
                lines[index][keyPath: keyPath] = secondary[match].text
            }
        }

        merge([response.ytlrc?.lyric, response.tlyric?.lyric].compactMap { $0 }.first { !$0.isEmpty }, into: \.translation)
        merge([response.yromalrc?.lyric, response.romalrc?.lyric].compactMap { $0 }.first { !$0.isEmpty }, into: \.romaji)

        // Readings are only meaningful for Japanese lyrics: fill the romaji
        // gaps the service left, annotate the kanji, and drop stray annotations on
        // everything else. Both are done here rather than in the view so a line
        // is analysed once per track instead of once per frame.
        if RomajiTranscriber.isJapanese(lines.map(\.text)) {
            for i in lines.indices {
                if lines[i].romaji == nil {
                    lines[i].romaji = RomajiTranscriber.transcribe(lines[i].text)
                }
                lines[i].furigana = Furigana.segments(for: lines[i].text)
            }
        } else {
            for i in lines.indices {
                lines[i].romaji = nil
            }
        }

        out.lines = lines
        return out
    }

    /// Spreads a line's time across its characters for a song without word
    /// timing of its own, so the karaoke wipe still runs: each Chinese,
    /// Japanese or Korean character is a word of its own, anything else
    /// splits on whitespace (the gap rides on the word before it), and 85 %
    /// of the line — singing takes most of it, not the pause before the next
    /// line — is shared out by letter count. Nil when there is nothing to
    /// sing, or no time to sing it in.
    static func spreadWords(_ text: String, from start: TimeInterval, to end: TimeInterval) -> [LyricWord]? {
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
        var words: [LyricWord] = []
        for (unit, weight) in zip(units, weights) {
            let duration = span * Double(weight) / Double(total)
            words.append(LyricWord(text: unit, start: at, duration: duration))
            at += duration
        }
        return words
    }

    /// Chinese, Japanese and Korean characters are each sung as a word of
    /// their own.
    private static func isCJK(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first else { return false }
        if Kana.isKanji(scalar) || Kana.isKana(scalar) { return true }
        switch scalar.value {
        case 0x1100...0x11FF,   // hangul jamo
             0x3130...0x318F,   // hangul compatibility jamo
             0xA960...0xA97F,   // hangul jamo extended-A
             0xAC00...0xD7AF,   // hangul syllables
             0xD7B0...0xD7FF:   // hangul jamo extended-B
            return true
        default:
            return false
        }
    }

    private static func trimmingTrailingWhitespace(_ text: String) -> String {
        var trimmed = Substring(text)
        while let last = trimmed.last, last.isWhitespace { trimmed.removeLast() }
        return String(trimmed)
    }
}

/// Pure matcher for cross-platform lyric fallback: same recording
/// means normalized title equal, at least one artist in common, and
/// duration within 3 seconds. Title alone never matches.
enum LyricsFallbackMatcher {
    static func normalize(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    static func match(track: Track, candidates: [Track]) -> Track? {
        let title = normalize(track.name)
        let artists = Set(track.artists.map { normalize($0.name) }.filter { !$0.isEmpty })
        return candidates.first { candidate in
            candidate.id != 0
                && normalize(candidate.name) == title
                && !artists.isDisjoint(with: Set(candidate.artists.map { normalize($0.name) }))
                && abs(candidate.duration - track.duration) <= 3
        }
    }
}


/// Chorus start from the lyrics themselves: the chorus block
/// repeats (near-)verbatim, so the first occurrence of the most
/// repeated multi-line block is the climax entry. Works the
/// moment lyrics load, on every platform, no file or network.
enum ChorusDetector {
    static func chorusStart(in lines: [LyricLine]) -> TimeInterval? {
        // Drop credit lines (词/曲/编曲...) — they never repeat,
        // but they shift block boundaries.
        let usable = lines.filter { !isCreditLine($0.text) }
        let texts = usable.map { normalized($0.text) }
        guard texts.count >= 6 else { return nil }

        // Score every repeated block of 2...6 lines: more repeats
        // and longer blocks score higher; the first occurrence is
        // the jump target. Fuzzy line equality tolerates the
        // small wording changes choruses often carry. A repeat
        // only counts at its matched lines, and mismatched lines
        // cost extra, so a window shifted one line early (last
        // verse line plus the chorus) never outscores the exact
        // chorus block itself.
        var best: (score: Double, firstIndex: Int)?
        for blockSize in 2...6 {
            guard texts.count >= blockSize * 2 else { continue }
            for i in 0...(texts.count - blockSize) {
                let block = Array(texts[i..<(i + blockSize)])
                guard block.allSatisfy({ $0.count >= 2 }) else { continue }
                var repeats = 0
                var repeatScore = 0
                var j = i + blockSize
                while j + blockSize <= texts.count {
                    if let matched = blockMatchCount(
                        block, Array(texts[j..<(j + blockSize)])) {
                        repeats += 1
                        repeatScore += matched - 2 * (blockSize - matched)
                        j += blockSize
                    } else {
                        j += 1
                    }
                }
                guard repeats >= 1 else { continue }
                let score = Double(blockSize + repeatScore)
                if best == nil || score > best!.score
                    || (score == best!.score && i < best!.firstIndex) {
                    best = (score, i)
                }
            }
        }
        if best == nil {
            // Fallback: the most repeated single line (hook line
            // choruses where surrounding lines keep changing).
            var counts: [String: (count: Int, first: Int)] = [:]
            for (i, t) in texts.enumerated() where t.count >= 6 {
                if var e = counts[t] { e.count += 1; counts[t] = e }
                else { counts[t] = (1, i) }
            }
            if let top = counts.values.filter({ $0.count >= 3 })
                .sorted(by: { $0.count != $1.count ? $0.count > $1.count : $0.first < $1.first }).first {
                let start = usable[top.first].time
                return start >= 10 ? start : nil
            }
            return nil
        }
        let start = usable[best!.firstIndex].time
        // A chorus in the first seconds is a hook intro, not the
        // climax jump target.
        return start >= 10 ? start : nil
    }

    /// Two blocks match when most lines are near-identical and
    /// their first lines match: the first line anchors the block
    /// start, so a window beginning one line before the chorus
    /// does not count as the chorus repeating. Returns how many
    /// lines matched, nil when the blocks do not match.
    private static func blockMatchCount(_ a: [String], _ b: [String]) -> Int? {
        guard let firstA = a.first, let firstB = b.first,
              linesMatch(firstA, firstB) else { return nil }
        let matched = zip(a, b).filter { linesMatch($0, $1) }.count
        return matched >= max(2, (a.count * 2 + 2) / 3) ? matched : nil
    }

    private static func linesMatch(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard a.count >= 4, b.count >= 4 else { return false }
        // One contains the other (ad-libs, trailing repeats).
        if a.contains(b) || b.contains(a) { return true }
        // Shared prefix/suffix of at least 60% of the shorter line.
        let shorter = min(a.count, b.count)
        let need = max(4, shorter * 3 / 5)
        return a.prefix(need) == b.prefix(need) || a.suffix(need) == b.suffix(need)
    }

    /// Internal, not private: the lyric alignment's first-sung-line
    /// pick must skip the same credit lines the chorus detector does.
    static func isCreditLine(_ text: String) -> Bool {
        let t = text.trimmingCharacters(in: .whitespaces)
        let prefixes = ["词", "曲", "编曲", "制作人", "作词", "作曲", "演唱", "歌手", "专辑", "混音", "母带", "和声", "录音", "吉他", "贝斯", "鼓", "键盘", "弦乐", "发行", "出品"]
        return prefixes.contains { t.hasPrefix($0 + "：") || t.hasPrefix($0 + ":") || t.hasPrefix($0 + " ") }
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased()
            .filter { !$0.isWhitespace && !$0.isPunctuation }
    }
}


/// TTML word-timed lyrics (AMLL database format): each `<p>` is a
/// line, timed `<span>` children are its words, `x-translation` /
/// `x-roman` spans carry translation / romanization, and an
/// `x-bg` span is a background-vocal line of its own.
enum TTMLLyricsParser {
    static func parse(_ data: Data) -> ParsedLyrics? {
        let delegate = Delegate()
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.lines.isEmpty else { return nil }
        var lines = delegate.lines.sorted { $0.time < $1.time }
        for index in lines.indices { lines[index] = LyricLine(
            id: index, time: lines[index].time, end: lines[index].end,
            text: lines[index].text, translation: lines[index].translation,
            romaji: lines[index].romaji, words: lines[index].words,
            isBackground: lines[index].isBackground) }
        return ParsedLyrics(lines: lines)
    }

    /// "mm:ss.mmm" / "hh:mm:ss.mmm" / "ss.mmm" to seconds. Every
    /// component must be finite and non-negative: `Double` happily
    /// parses "inf" / "nan" / "-5", and a line timed at infinity or
    /// before zero poisons the cursor ordering for the whole sheet.
    /// An invalid time reads as no time — the caller keeps the text
    /// and falls back to the line's own timing.
    static func seconds(_ value: String) -> TimeInterval? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
            .map(String.init)
        guard !parts.isEmpty, parts.count <= 3 else { return nil }
        var total: TimeInterval = 0
        for part in parts {
            guard let number = Double(part), number.isFinite, number >= 0
            else { return nil }
            total = total * 60 + number
        }
        return total.isFinite ? total : nil
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var lines: [LyricLine] = []
        private var lineBegin: TimeInterval?
        private var lineEnd: TimeInterval?
        /// The main line in document order: timed word spans and the
        /// `<p>` element's own direct text between them. A line-level
        /// TTML file carries no spans at all — the whole line is
        /// direct text — and dropping it dropped the sheet.
        private struct Segment {
            var text: String
            var begin: TimeInterval?
            var end: TimeInterval?
        }
        private var segments: [Segment] = []
        private var inParagraph = false
        private var translation: String?
        private var romaji: String?
        private var bgWords: [LyricWord] = []

        /// One open `<span>`. Spans nest — an `x-bg` span wraps its
        /// timed word spans — so open spans are a stack, never a
        /// single set of fields: a flat field set is overwritten by
        /// the inner word span, the outer `x-bg` close then goes
        /// unrecognised, and every later line is misrouted as
        /// background vocals.
        private struct SpanFrame {
            var role: String?
            var begin: TimeInterval?
            var end: TimeInterval?
            var text = ""
            /// Segment counts when the span opened: a wrapper span
            /// around nested word spans must not re-append its own
            /// direct text after them — the words already landed,
            /// in order, and the wrapper's chunks have no known
            /// position among them.
            var segmentsAtStart = 0
            var bgWordsAtStart = 0
        }
        private var spanStack: [SpanFrame] = []

        func parser(_ parser: XMLParser, didStartElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?,
                    attributes: [String: String]) {
            switch elementName {
            case "p":
                lineBegin = attributes["begin"].flatMap(TTMLLyricsParser.seconds)
                lineEnd = attributes["end"].flatMap(TTMLLyricsParser.seconds)
                segments = []; bgWords = []; translation = nil; romaji = nil
                spanStack = []
                inParagraph = true
            case "span":
                spanStack.append(SpanFrame(
                    role: attributes["ttm:role"],
                    begin: attributes["begin"].flatMap(TTMLLyricsParser.seconds),
                    end: attributes["end"].flatMap(TTMLLyricsParser.seconds),
                    segmentsAtStart: segments.count,
                    bgWordsAtStart: bgWords.count))
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if !spanStack.isEmpty {
                spanStack[spanStack.count - 1].text += string
            } else if inParagraph {
                // Direct text of the `<p>`: the whole line in a
                // line-level file, or the gaps between word spans.
                if let last = segments.indices.last, segments[last].begin == nil {
                    segments[last].text += string
                } else {
                    segments.append(Segment(text: string, begin: nil, end: nil))
                }
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String,
                    namespaceURI: String?, qualifiedName qName: String?) {
            switch elementName {
            case "span":
                guard let frame = spanStack.popLast() else { return }
                if frame.role == "x-translation" {
                    translation = frame.text
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return
                }
                if frame.role == "x-roman" {
                    romaji = frame.text
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    return
                }
                let inBackground = frame.role == "x-bg"
                    || spanStack.contains { $0.role == "x-bg" }
                // A timed span with direct text is one word. An
                // `x-bg` wrapper around nested word spans has no
                // direct text (the words already landed in bgWords);
                // an `x-bg` span carrying its own timed text is a
                // background word itself. A span whose timing is
                // missing or invalid keeps its text as an untimed
                // segment — the line timing stands in for it at the
                // paragraph close instead of the text being dropped.
                guard !frame.text.isEmpty else { return }
                if inBackground {
                    guard let begin = frame.begin,
                          bgWords.count == frame.bgWordsAtStart else { return }
                    bgWords.append(LyricWord(
                        text: frame.text, start: begin,
                        duration: max(0.01, (frame.end ?? begin + 0.3) - begin)))
                } else if segments.count == frame.segmentsAtStart {
                    segments.append(Segment(
                        text: frame.text, begin: frame.begin, end: frame.end))
                }
            case "p":
                spanStack = []
                inParagraph = false
                let words = Self.words(from: segments,
                                       lineBegin: lineBegin, lineEnd: lineEnd)
                if !words.isEmpty {
                    let begin = lineBegin ?? words[0].start
                    lines.append(LyricLine(
                        id: lines.count, time: begin,
                        end: max(begin, lineEnd ?? words.last?.end ?? begin + 3),
                        text: words.map(\.text).joined(),
                        translation: translation,
                        romaji: romaji, words: words))
                }
                let bg = Self.trimmed(bgWords)
                if !bg.isEmpty, let bgBegin = bg.first?.start {
                    lines.append(LyricLine(
                        id: lines.count, time: bgBegin,
                        end: max(bgBegin, bg.last?.end ?? bgBegin + 3),
                        text: bg.map(\.text).joined(),
                        words: bg, isBackground: true))
                }
                lineBegin = nil; lineEnd = nil
                segments = []; bgWords = []; translation = nil; romaji = nil
            default:
                break
            }
        }

        /// Segments to words, with the invariant the karaoke wipe
        /// relies on: the words' text joined is exactly the line
        /// text. Whitespace-only gaps ride on the word before them
        /// (or prefix the next), untimed text takes the span
        /// between its neighbours, and the outer edges are trimmed
        /// off the words themselves — never off the joined text
        /// alone, which is how the two used to disagree.
        private static func words(from segments: [Segment],
                                  lineBegin: TimeInterval?,
                                  lineEnd: TimeInterval?) -> [LyricWord] {
            // A single untimed segment is a line-level line: spread
            // its time across the characters like an LRC line, so
            // the wipe runs there too.
            if segments.count == 1, segments[0].begin == nil {
                let text = segments[0].text
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { return [] }
                let begin = lineBegin ?? 0
                let end = max(begin + 0.01, lineEnd ?? begin + 3)
                if let spread = LyricsParser.spreadWords(text, from: begin, to: end),
                   spread.map(\.text).joined() == text {
                    return spread
                }
                return [LyricWord(text: text, start: begin, duration: end - begin)]
            }
            var words: [LyricWord] = []
            var pendingPrefix = ""
            for (index, segment) in segments.enumerated() {
                if segment.begin == nil,
                   segment.text.allSatisfy(\.isWhitespace) {
                    if let last = words.indices.last {
                        words[last] = words[last]
                            .replacingText(words[last].text + segment.text)
                    } else {
                        pendingPrefix += segment.text
                    }
                    continue
                }
                let start: TimeInterval
                let duration: TimeInterval
                if let begin = segment.begin {
                    start = begin
                    duration = max(0.01, (segment.end ?? begin + 0.3) - begin)
                } else {
                    let nextBegin = segments[(index + 1)...]
                        .first { $0.begin != nil }?.begin
                    start = words.last?.end ?? lineBegin ?? nextBegin ?? 0
                    let bound = nextBegin ?? lineEnd ?? start + 0.3
                    duration = max(0.01, bound - start)
                }
                words.append(LyricWord(
                    text: pendingPrefix + segment.text,
                    start: start, duration: duration))
                pendingPrefix = ""
            }
            return trimmed(words)
        }

        /// Outer whitespace off the edge words, empty words out.
        private static func trimmed(_ words: [LyricWord]) -> [LyricWord] {
            var words = words
            while let first = words.indices.first {
                let text = String(words[first].text.drop(while: \.isWhitespace))
                if text.isEmpty { words.removeFirst() } else {
                    words[first] = words[first].replacingText(text)
                    break
                }
            }
            while let last = words.indices.last {
                var text = Substring(words[last].text)
                while let tail = text.last, tail.isWhitespace { text = text.dropLast() }
                if text.isEmpty { words.removeLast() } else {
                    words[last] = words[last].replacingText(String(text))
                    break
                }
            }
            return words
        }
    }
}

/// Fetches word-timed TTML from the AMLL lyrics database by the
/// track's NetEase id or QQ mid. A miss (404) or any failure
/// returns nil and the existing lyric chain stands — no placeholder.
enum TTMLLyricsSource {
    static func fetch(track: Track) async -> ParsedLyrics? {
        let path: String?
        if let qqMid = track.qqMid, !qqMid.isEmpty {
            path = "qq-lyrics/\(qqMid).ttml"
        } else if track.id > 0, track.platformSong == nil {
            path = "ncm-lyrics/\(track.id).ttml"
        } else {
            path = nil
        }
        guard let path,
              let url = URL(string: "https://raw.githubusercontent.com/amll-dev/amll-ttml-db/main/" + path)
        else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200
        else { return nil }
        return TTMLLyricsParser.parse(data)
    }
}
