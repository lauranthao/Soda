import Foundation
import SwiftUI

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
    /// Per-word timings for the karaoke wipe. Their text joined is
    /// exactly `text`, so the wipe maps one opacity to one
    /// character. Nil when the line has nothing to sing.
    var words: [SodaLyricWord]?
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
    var isInstrumental = false

    var isEmpty: Bool { lines.isEmpty }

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
        guard var index = result else { return nil }
        while index > 0,
              lines[index].isBackground || lines[index].time == lines[index - 1].time {
            index -= 1
        }
        return lines[index].isBackground && index == result ? nil : index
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
    static func parse(lrc: String, yrc: String, translation: String) -> SodaLyrics {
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
                lines = lines.map { line in
                    SodaLyricLine(
                        id: line.id,
                        time: max(0, line.time - offset),
                        end: max(0, line.end - offset),
                        text: line.text,
                        words: line.words?.map {
                            SodaLyricWord(text: $0.text, start: $0.start - offset,
                                          duration: $0.duration)
                        })
                }
            }
        }
        guard !lines.isEmpty else { return out }

        // Translation pairing: a line and a translation line pair
        // up when each is the other's nearest in time, within
        // 1.5 s. Word-timed lines can start a few hundred ms off
        // the grid a translation follows, so the window is wide;
        // the mutual check keeps a stray translation line off a
        // neighbour and one from serving two.
        let secondary = parseLRC(translation).filter { !$0.text.isEmpty && !isCreditLine($0.text) }
        if !secondary.isEmpty {
            func nearest(to time: TimeInterval, in times: [TimeInterval]) -> Int? {
                var best: Int?
                for (index, candidate) in times.enumerated() {
                    if let current = best,
                       abs(times[current] - time) <= abs(candidate - time) { continue }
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
                      abs(secondaryTimes[match] - time) < 1.5,
                      secondary[match].text != lines[index].text else { continue }
                lines[index].translation = secondary[match].text
            }
        }

        out.lines = lines.enumerated().map { index, line in
            var line = line
            line.id = index
            return line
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
            guard lineStart.isFinite, lineStart <= 3600 else { continue }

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
                guard start.isFinite, start <= 3600 else { continue }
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
                id: lines.count, time: max(0, lineStart),
                end: max(0, rawEnd.isFinite ? rawEnd : lineStart),
                text: text, words: words))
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
struct LyricsView: View {
    @EnvironmentObject var player: Player
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.colorSchemeContrast) var contrast
    var bottomOverlayHeight: CGFloat = 0
    var onTapBlank: () -> Void = {}
    var onSeek: () -> Void = {}
    var onControlsVisibility: (Bool) -> Void = { _ in }

    @State private var browsing = false
    @State private var resumeTask: Task<Void, Never>?
    @State private var seekTarget: Int?
    @State private var shareText: String?
    @State private var longPressAt: Date?
    @State private var lastDragHeight: CGFloat?
    @State private var downwardDistance: CGFloat = 0
    @State private var controlsShown = true

    private let anchor = UnitPoint(x: 0.5, y: 0.36)

    private var activeIndex: Int? { player.activeLyricIndex }

    private func primaryFontSize(width: CGFloat) -> CGFloat {
        min(48, max(36, 36 + (width - 600) * 0.035))
    }

    var body: some View {
        GeometryReader { viewport in
            let fontSize = primaryFontSize(width: viewport.size.width)
            ScrollViewReader { proxy in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 25 * fontSize / 36) {
                        Color.clear.frame(height: viewport.size.height * anchor.y)
                        ForEach(Array(player.lyrics.lines.enumerated()), id: \.element.id) { index, line in
                            if let interlude = player.lyrics.interludeBefore(lineAt: index) {
                                LyricInterludeRow(interlude: interlude)
                            }
                            lyricRow(index: index, line: line, fontSize: fontSize)
                                .id(line.id)
                        }
                        Color.clear.frame(height: viewport.size.height * (1 - anchor.y))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background {
                        // A background receives only unclaimed taps,
                        // which toggle the controls. Lyric buttons
                        // only seek.
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { onTapBlank() }
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
                .clipped()
                .mask { lyricsViewportMask(height: viewport.size.height) }
                .simultaneousGesture(browseGesture)
                .onAppear {
                    DispatchQueue.main.async {
                        follow(activeIndex, proxy: proxy, animated: false)
                    }
                }
                .onChange(of: activeIndex) { index in
                    if let seekTarget {
                        if index == seekTarget { return }
                        self.seekTarget = nil
                    }
                    guard !browsing else { return }
                    follow(index, proxy: proxy, animated: true)
                }
                .onChange(of: player.current?.id) { _ in
                    browsing = false
                    seekTarget = nil
                    resumeTask?.cancel()
                    DispatchQueue.main.async {
                        follow(activeIndex, proxy: proxy, animated: false)
                    }
                }
                .onDisappear {
                    resumeTask?.cancel()
                    browsing = false
                }
            }
        }
        .sheet(item: Binding(
            get: { shareText.map { ShareItem(text: $0) } },
            set: { shareText = $0?.text })) { item in
            VStack(spacing: 20) {
                Text(item.text)
                    .font(.title3.bold())
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 28)
                ShareLink(item: item.text) {
                    Label("分享这句歌词", systemImage: "square.and.arrow.up")
                        .font(.headline)
                        .padding(.horizontal, 22)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.vertical, 32)
            .presentationDetents([.height(240)])
        }
    }

    private struct ShareItem: Identifiable {
        var text: String
        var id: String { text }
    }

    private func follow(_ index: Int?, proxy: ScrollViewProxy, animated: Bool) {
        guard let index, player.lyrics.lines.indices.contains(index) else {
            if let first = player.lyrics.lines.first {
                proxy.scrollTo(first.id, anchor: anchor)
            }
            return
        }
        // The remaining time on this line caps the scroll so the
        // column settles before the next line lands.
        let next = index + 1
        let remaining = player.lyrics.lines.indices.contains(next)
            ? max(0, player.lyrics.lines[next].time - player.currentLyricTime())
            : nil
        if animated, !reduceMotion, (remaining ?? 1) >= 0.12 {
            let duration = min(0.55, max(0.18, (remaining ?? 0.55) * 0.8))
            withAnimation(.spring(response: duration, dampingFraction: 0.9)) {
                proxy.scrollTo(player.lyrics.lines[index].id, anchor: anchor)
            }
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                proxy.scrollTo(player.lyrics.lines[index].id, anchor: anchor)
            }
        }
    }

    /// Manual browsing holds the follow for 3 s after the drag
    /// ends. Scrolling down through the lyrics folds the controls
    /// away past 200 pt; any scroll back up brings them back.
    private var browseGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                resumeTask?.cancel()
                browsing = true
                if abs(value.translation.height) > abs(value.translation.width),
                   let lastDragHeight {
                    // Finger up scrolls down through the lyrics.
                    let delta = lastDragHeight - value.translation.height
                    if delta < 0 {
                        downwardDistance = 0
                        if !controlsShown {
                            controlsShown = true
                            onControlsVisibility(true)
                        }
                    } else if delta > 0, controlsShown {
                        downwardDistance += delta
                        if downwardDistance >= 200 {
                            downwardDistance = 0
                            controlsShown = false
                            onControlsVisibility(false)
                        }
                    }
                }
                lastDragHeight = value.translation.height
            }
            .onEnded { _ in
                lastDragHeight = nil
                downwardDistance = 0
                resumeTask?.cancel()
                resumeTask = Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    guard !Task.isCancelled else { return }
                    browsing = false
                }
            }
    }

    private func lyricsViewportMask(height: CGFloat) -> some View {
        let bottom = min(1, max(0.12, (height - bottomOverlayHeight) / max(height, 1)))
        return LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: min(0.10, bottom * 0.2)),
            .init(color: .black, location: max(0.10, bottom - 0.10)),
            .init(color: .clear, location: bottom),
            .init(color: .clear, location: 1),
        ], startPoint: .top, endPoint: .bottom)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.34), value: bottom)
    }

    private func lyricRow(index: Int, line: SodaLyricLine, fontSize: CGFloat) -> some View {
        let isActive = index == activeIndex
        let isSeekTarget = seekTarget == index
        let distance = index - (activeIndex ?? 0)
        let opacity: Double = (isActive || isSeekTarget) ? 1
            : (browsing || contrast == .increased) ? 0.72
            : distance < 0 ? 0.30
            : max(0.30, 0.58 - Double(abs(distance)) * 0.055)
        let blur: CGFloat = (isActive || isSeekTarget || browsing || contrast == .increased)
            ? 0 : min(3.5, CGFloat(abs(distance)) * 0.65)
        let annotationSize = UIFont.preferredFont(forTextStyle: .title3).pointSize
        return Button {
            // The release after a long press ends the share
            // gesture; it is not a seek tap.
            if let longPressAt, Date().timeIntervalSince(longPressAt) < 1 { return }
            onSeek()
            browsing = false
            resumeTask?.cancel()
            seekTarget = index
            player.seek(line.time)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 150 : 600))
                if seekTarget == index { seekTarget = nil }
            }
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                LyricMainText(line: line, isActive: isActive, fontSize: fontSize)
                if let translation = line.translation, !translation.isEmpty {
                    Text(translation)
                        .font(.system(size: annotationSize, weight: .bold))
                        .padding(.top, 7)
                        .padding(.bottom, 4)
                        .foregroundStyle(.white.opacity(isActive ? 0.76 : 0.25))
                }
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .opacity(opacity)
            .scaleEffect(isActive || browsing || isSeekTarget ? 1 : 0.98, anchor: .leading)
            .shadow(color: .white.opacity(isActive ? 0.14 : 0), radius: 12)
            .animation(reduceMotion ? nil
                : .interpolatingSpring(mass: 1, stiffness: 100, damping: 18),
                value: opacity)
            .blur(radius: blur)
            .animation(reduceMotion ? nil
                : .timingCurve(0.33, 0, 0.2, 0.1, duration: 0.12), value: blur)
            .contentShape(Rectangle())
        }
        .buttonStyle(LyricPressButtonStyle(isSeekTarget: isSeekTarget))
        .onLongPressGesture {
            longPressAt = Date()
            let song = player.current
            shareText = song.map { "\(line.text)\n——《\($0.name)》\($0.artist)" } ?? line.text
        }
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
        .accessibilityLabel("歌词：\(line.text)")
        .accessibilityHint("点按跳转到这句歌词，长按分享这句歌词")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: browsing)
    }
}

/// The sung line wipes character by character from a dim floor
/// (0.28) to full white on the word timings; every other line is
/// plain text at the same size so wrapping never jumps.
private struct LyricMainText: View {
    @EnvironmentObject var player: Player
    let line: SodaLyricLine
    let isActive: Bool
    let fontSize: CGFloat

    private var size: CGFloat { line.isBackground ? fontSize * 0.72 : fontSize }
    private var wordTimed: Bool { !(line.words?.isEmpty ?? true) }

    var body: some View {
        if isActive, wordTimed, let words = line.words {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                    paused: !player.isPlaying)) { _ in
                wipedText(words: words, at: player.currentLyricTime())
            }
        } else {
            Text(line.text.isEmpty ? "♪" : line.text)
                .font(.system(size: size, weight: .bold))
                // A word-timed line rests at the wipe's dim floor
                // whether or not it is active, so the row does not
                // jump brighter the moment it activates. The row
                // opacity grades inactive lines from there.
                .foregroundStyle(.white.opacity(wordTimed ? 0.28 : 1))
        }
    }

    private func wipedText(words: [SodaLyricWord], at time: TimeInterval) -> Text {
        let alphas = Self.alphas(line: line, words: words, at: time)
        let characters = Array(line.text)
        guard alphas.count == characters.count, !characters.isEmpty else {
            return Text(line.text).font(.system(size: size, weight: .bold))
        }
        var result = Text("")
        for (character, alpha) in zip(characters, alphas) {
            result = result + Text(String(character))
                .font(.system(size: size, weight: .bold))
                .foregroundColor(.white.opacity(alpha))
        }
        return result
    }

    /// One opacity per character: sung characters are bright, the
    /// current one fades in, unsung stay at the dim floor. A
    /// word's time is shared by its letters; punctuation and
    /// spaces light up with the character before them.
    static func alphas(line: SodaLyricLine, words: [SodaLyricWord],
                       at time: TimeInterval) -> [Double] {
        var entries: [(start: TimeInterval, per: TimeInterval)] = []
        for word in words {
            let chars = Array(word.text)
            guard !chars.isEmpty else { continue }
            let letters = chars.indices.filter { chars[$0].isLetter || chars[$0].isNumber }
            let slots = letters.isEmpty ? Array(chars.indices) : letters
            let per = max(word.duration, 0.05) / Double(slots.count)
            var slotOf: [Int: Int] = [:]
            for (slot, index) in slots.enumerated() { slotOf[index] = slot }
            for index in chars.indices {
                if let slot = slotOf[index] {
                    entries.append((word.start + per * Double(slot), per))
                } else if let previous = entries.last {
                    entries.append(previous)
                } else {
                    entries.append((word.start, per))
                }
            }
        }
        let joined = words.map(\.text).joined()
        if joined.count != line.text.count {
            let leading = joined.count - joined.drop(while: \.isWhitespace).count
            entries = Array(entries.dropFirst(leading).prefix(line.text.count))
        }
        return entries.map { entry in
            let fraction = min(max((time - entry.start) / entry.per, 0), 1)
            return 0.28 + 0.72 * fraction
        }
    }
}

/// Pressed / seek-target highlight behind a lyric row.
private struct LyricPressButtonStyle: ButtonStyle {
    let isSeekTarget: Bool
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.white.opacity(configuration.isPressed || isSeekTarget ? 0.12 : 0))
                    .padding(.horizontal, -8)
                    .padding(.vertical, -8)
                    .allowsHitTesting(false)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil
                : .easeOut(duration: configuration.isPressed ? 0.10 : 0.38),
                value: configuration.isPressed)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.28), value: isSeekTarget)
    }
}

/// A prelude/interlude row: three dots that fill as the gap
/// passes, 前奏/间奏, and the gap length ticking down while
/// playback is inside the gap.
private struct LyricInterludeRow: View {
    @EnvironmentObject var player: Player
    let interlude: SodaLyricInterlude

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0)) { _ in
            let now = player.currentLyricTime()
            let isCurrent = now >= interlude.start && now < interlude.end
            let remaining = max(0, interlude.end - now)
            let progress = isCurrent
                ? min(max((now - interlude.start) / interlude.duration, 0), 1) : 0
            HStack(spacing: 8) {
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { dot in
                        Circle()
                            .frame(width: 5, height: 5)
                            .foregroundStyle(.white.opacity(
                                progress > Double(dot) / 3 ? (isCurrent ? 0.9 : 0.5) : 0.3))
                    }
                }
                Text(interlude.isPrelude ? "前奏" : "间奏")
                Text(isCurrent ? "\(Int(ceil(remaining)))s" : "\(Int(interlude.duration))s")
                    .monospacedDigit()
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.white.opacity(isCurrent ? 0.65 : 0.35))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
