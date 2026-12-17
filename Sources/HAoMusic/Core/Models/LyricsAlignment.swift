import Foundation

/// Automatic lyric alignment, pure logic only: the duration gate with
/// linear time scaling, the multi-source vote, and the vocal-onset
/// offset estimate. Fetching, playback state and caching live in the
/// player; everything here is a function of its inputs so it can be
/// tested without a network, a file, or a player.
///
/// Why this exists: the audio that actually plays is not always the
/// catalog recording the lyrics were timed against. A third-party
/// source can serve a different master (a longer intro, a live take,
/// a sped-up edit), and then every timestamp is wrong by a growing
/// amount. The fixed advance the player used to add could not fix
/// that; measuring the real audio and aligning to it can.

/// Where one candidate's lyrics came from. The raw value is the log /
/// cache-key spelling.
enum LyricSourceKind: String {
    case ttml
    case netease
    case qq
    case kugou
    case platform
    case cache

    /// Source quality, the last term of the vote: word-timed database
    /// lyrics first, then the big catalogs, then a same-song match
    /// from a smaller catalog, then whatever was cached last time.
    var quality: Double {
        switch self {
        case .ttml: return 3
        case .netease: return 2
        case .qq: return 1.5
        case .platform: return 1.5
        case .kugou: return 1
        case .cache: return 0.5
        }
    }
}

/// One source's lyrics for the playing song, with everything the vote
/// needs: how long the recording these timestamps belong to is
/// (`nominalDuration` — the matched song's catalog duration, or the
/// playing track's own for its own platform / TTML / cache), whether
/// the word timings are measured rather than spread, and the raw
/// response when there is one worth caching.
struct LyricCandidate {
    var source: LyricSourceKind
    var lyrics: ParsedLyrics
    var nominalDuration: TimeInterval
    var hasWordTiming: Bool
    var response: LyricResponse? = nil
}

enum LyricsAlignment {
    /// At or under this duration difference the timestamps stand.
    static let normalTolerance: TimeInterval = 1
    /// Between the two tolerances the timestamps are scaled; beyond
    /// this the lyrics belong to a different recording and the vote
    /// must prefer another source.
    static let mismatchTolerance: TimeInterval = 8

    enum DurationGate: Equatable {
        /// Actual and nominal agree; timestamps stand.
        case normal
        /// Same recording, different length (intro trim, speed):
        /// multiply every timestamp by the factor.
        case scaled(factor: Double)
        /// A different recording; only used when nothing fits.
        case mismatched
    }

    /// The gate for one candidate against the audio's real duration.
    /// An unknown duration on either side is `normal`: no measurement,
    /// no correction, never a guessed one.
    static func gate(actualDuration: TimeInterval,
                     nominalDuration: TimeInterval) -> DurationGate {
        guard actualDuration > 0, nominalDuration > 0 else { return .normal }
        let difference = abs(actualDuration - nominalDuration)
        if difference <= normalTolerance { return .normal }
        if difference <= mismatchTolerance {
            return .scaled(factor: actualDuration / nominalDuration)
        }
        return .mismatched
    }

    /// Every timestamp multiplied by `factor`: line start and end, and
    /// each word's start and duration, so the karaoke wipe scales with
    /// the lines instead of drifting inside them.
    static func scaled(_ lyrics: ParsedLyrics, by factor: Double) -> ParsedLyrics {
        // Anchor at the first sung line, not at zero: a duration
        // difference is usually a longer/shorter intro or outro, not
        // a speed change, and scaling from zero moved the first line
        // by the full intro difference and drifted from there. The
        // onset offset then aligns the anchor itself.
        let anchor = firstSungLine(in: lyrics)?.time ?? 0
        return scaled(lyrics, by: factor, anchor: anchor)
    }

    static func scaled(_ lyrics: ParsedLyrics, by factor: Double,
                       anchor: TimeInterval) -> ParsedLyrics {
        guard factor > 0, factor != 1 else { return lyrics }
        func map(_ time: TimeInterval) -> TimeInterval {
            max(0, anchor + (time - anchor) * factor)
        }
        var out = lyrics
        out.lines = lyrics.lines.map { line in
            LyricLine(
                id: line.id,
                time: map(line.time),
                end: map(line.end),
                text: line.text,
                translation: line.translation,
                romaji: line.romaji,
                furigana: line.furigana,
                words: line.words?.map {
                    LyricWord(text: $0.text, start: map($0.start),
                              duration: $0.duration * factor)
                },
                isBackground: line.isBackground)
        }
        return out
    }

    /// The vote score for one candidate against the reference duration
    /// (the audio's real duration once known, the catalog duration
    /// before that). Duration fit dominates: each second of misfit
    /// costs more than measured word timing earns within about a
    /// second and a half, and a mismatched recording (past the gate)
    /// loses to any candidate that fits, word-timed or not. Source
    /// quality only breaks near-ties.
    static func score(_ candidate: LyricCandidate,
                      referenceDuration: TimeInterval) -> Double {
        var score = candidate.source.quality
        if candidate.hasWordTiming { score += 6 }
        guard referenceDuration > 0, candidate.nominalDuration > 0 else {
            // Unknown nominal duration is no evidence of fit; it must
            // not outscore a candidate known to fit.
            return score - 2
        }
        let misfit = abs(candidate.nominalDuration - referenceDuration)
        score -= min(misfit, mismatchTolerance) * 4
        if misfit > mismatchTolerance { score -= 100 }
        return score
    }

    /// The winning candidate, or nil when there is nothing to vote on.
    /// Empty lyrics never win over real ones; an instrumental marker
    /// (no lines, `isInstrumental`) still counts as an answer.
    static func best(of candidates: [LyricCandidate],
                     referenceDuration: TimeInterval) -> LyricCandidate? {
        candidates
            .filter { !$0.lyrics.lines.isEmpty || $0.lyrics.isInstrumental }
            .max {
                score($0, referenceDuration: referenceDuration)
                    < score($1, referenceDuration: referenceDuration)
            }
    }

    /// The first line that is actually sung: credit lines and
    /// near-empty lines sit at the top of many lyric sheets and are
    /// not where the vocal starts.
    static func firstSungLine(in lyrics: ParsedLyrics) -> LyricLine? {
        lyrics.lines.first {
            $0.text.count >= 2 && !ChorusDetector.isCreditLine($0.text)
        }
    }

    /// Same-song test for a search result from another catalog:
    /// normalized title equal and at least one of the playing track's
    /// artists named in the result's artist text. Duration is
    /// deliberately not part of the test — a different-length version
    /// of the same song is exactly what the vote needs to see, and
    /// the gate judges its fit against the real audio.
    static func titleArtistMatches(trackName: String, trackArtists: [String],
                                   candidateName: String,
                                   candidateArtistsText: String) -> Bool {
        guard LyricsFallbackMatcher.normalize(candidateName)
                == LyricsFallbackMatcher.normalize(trackName) else { return false }
        let candidateArtists = LyricsFallbackMatcher.normalize(candidateArtistsText)
        return trackArtists.contains { artist in
            let normalized = LyricsFallbackMatcher.normalize(artist)
            return !normalized.isEmpty && candidateArtists.contains(normalized)
        }
    }

    // MARK: - Vocal onset

    /// The first sustained vocal onset near `expected` (the first sung
    /// line's aligned time), from per-frame vocal scores in 0...1.
    /// Returns the onset time and a 0...1 confidence, or nil when no
    /// frame in the window sings convincingly. The search window is
    /// ±10 s: wide enough for a trimmed or extended intro, narrow
    /// enough that a later verse cannot be mistaken for the first.
    static func vocalOnset(scores: [Float], fps: Double,
                           expected: TimeInterval)
        -> (time: TimeInterval, confidence: Double)? {
        // `Int(fps)` / `Int(expected * fps)` trap on inf, nan and
        // overlong values, so both inputs are bounded before any
        // conversion: a frame rate past 1000 or an expected onset
        // past a day is corrupt input, not a measurement.
        guard fps.isFinite, fps > 1, fps <= 1000,
              expected.isFinite, expected >= 0, expected <= 86_400,
              scores.count > Int(fps) else { return nil }
        let smoothed = smoothed(scores, window: max(1, Int(0.12 * fps)))
        let windowStart = max(0, expected - 10)
        let startIndex = min(smoothed.count - 1, Int(windowStart * fps))
        let endIndex = min(smoothed.count - 1, Int((expected + 10) * fps))
        guard startIndex < endIndex else { return nil }

        let sustainFrames = max(1, Int(0.6 * fps))
        var crossing: Int?
        for index in startIndex...endIndex where smoothed[index] >= 0.38 {
            let sustainEnd = min(smoothed.count, index + sustainFrames)
            guard sustainEnd > index else { break }
            let slice = smoothed[index..<sustainEnd]
            let mean = slice.reduce(Float(0), +) / Float(slice.count)
            let above = slice.filter { $0 >= 0.25 }.count
            if mean >= 0.32, Double(above) >= 0.6 * Double(slice.count) {
                crossing = index
                break
            }
        }
        guard let crossing else { return nil }

        // Walk back to where the voice actually starts rising; the
        // threshold crossing itself lags the onset.
        var onset = crossing
        let backLimit = max(0, crossing - Int(1.5 * fps))
        while onset > backLimit, smoothed[onset - 1] > 0.12 {
            onset -= 1
        }

        let peakEnd = min(smoothed.count, crossing + Int(1.5 * fps))
        let peak = smoothed[crossing..<peakEnd].max() ?? 0
        let sustainEnd = min(smoothed.count, crossing + sustainFrames)
        let sustainMean = smoothed[crossing..<sustainEnd]
            .reduce(Float(0), +) / Float(max(1, sustainEnd - crossing))
        // Contrast against what came before: a voice entering over a
        // quieter intro is a real onset; the same level all along is
        // probably an instrument the score cannot tell from a voice.
        let preEnd = max(0, onset - Int(0.2 * fps))
        let preStart = max(0, preEnd - Int(2 * fps))
        let preMean: Float = preEnd > preStart
            ? smoothed[preStart..<preEnd].reduce(Float(0), +) / Float(preEnd - preStart)
            : 0
        var confidence = 0.45 * Double(peak)
            + 0.35 * Double(sustainMean)
            + 0.2 * min(1, max(0, Double(peak - preMean)) * 1.5)
        // A crossing pinned to the window's edge with the expected
        // line well inside it means the singing (or something that
        // scores like it) started before the window: the onset found
        // is not evidence about the first line.
        if expected - windowStart > 2,
           Double(crossing) / fps < windowStart + 0.3 {
            confidence *= 0.5
        }
        return (time: Double(onset) / fps, confidence: min(1, max(0, confidence)))
    }

    /// The whole-song offset from a detected onset, or nil when it
    /// must not be applied: confidence under the gate, or a shift so
    /// large it is more likely a wrong detection than a wrong lyric
    /// sheet. Positive means the lyrics run ahead of the audio (the
    /// vocal starts before the first line's timestamp).
    static func autoOffset(firstLineTime: TimeInterval,
                           detectedOnset: TimeInterval,
                           confidence: Double) -> TimeInterval? {
        guard confidence.isFinite, confidence >= 0.5,
              firstLineTime.isFinite, detectedOnset.isFinite else { return nil }
        let offset = firstLineTime - detectedOnset
        guard abs(offset) <= 6 else { return nil }
        return abs(offset) < 0.08 ? 0 : offset
    }

    /// Centered moving average; edges shrink the window instead of
    /// padding, so an onset at time zero stays at time zero.
    private static func smoothed(_ scores: [Float], window: Int) -> [Float] {
        guard window > 1, scores.count > window else { return scores }
        let half = window / 2
        var prefix = [Float](repeating: 0, count: scores.count + 1)
        for index in scores.indices {
            prefix[index + 1] = prefix[index] + scores[index]
        }
        return scores.indices.map { index in
            let low = max(0, index - half)
            let high = min(scores.count, index + half + 1)
            return (prefix[high] - prefix[low]) / Float(high - low)
        }
    }
}
