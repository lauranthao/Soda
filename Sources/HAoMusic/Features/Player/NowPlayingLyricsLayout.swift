import SwiftUI
import Combine

/// Whether the lyric column holding a row is actually on screen.
/// Columns stay pre-mounted behind the artwork (and beside the
/// comments page) so opening them never stalls on first layout;
/// while this reads false the column's per-frame work — the karaoke
/// wipe, the word-timed timeline, the interlude countdown, follow
/// scrolling — stands down instead of running unseen. Defaults to
/// true: only the pre-mounted sites opt out.
private struct NowPlayingLyricsPresentedKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var nowPlayingLyricsPresented: Bool {
        get { self[NowPlayingLyricsPresentedKey.self] }
        set { self[NowPlayingLyricsPresentedKey.self] = newValue }
    }
}

/// Phase 3 (0.2.0): the distance-graded lyric rows + the two iOS lyric
/// columns — moved verbatim out of `NowPlayingView.swift`. No behavior
/// change: the columns still read the shared `lyricsCursor` and the
/// parent-owned recenter nonce.

/// Blur gate for the lyric lists: every blurred row is its own offscreen
/// pass, and re-rendering them each frame through a transition stutters the
/// motion even with an idle main thread. Rows render sharp while the player
/// is zooming in or out, while the full-screen lyrics page is staging in or
/// out, or while the window is hidden; the blur eases back once the motion
/// settles (~0.7s, the zoom presentation's length).
@MainActor
final class LyricBlurGate: ObservableObject {
    static let shared = LyricBlurGate()
    @Published private(set) var suppressed = false

    private var transitioning = false
    private var windowActive = true
    private var settle: Task<Void, Never>?

    /// Call when a transition starts: player open/close, full-screen
    /// lyrics in/out. Blur stays off until the motion settles.
    func beginTransition() {
        transitioning = true
        refresh()
        settle?.cancel()
        settle = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 700_000_000)
            guard !Task.isCancelled, let self else { return }
            self.transitioning = false
            self.refresh()
        }
    }

    /// Call when the window's visibility changes.
    func setWindowActive(_ active: Bool) {
        windowActive = active
        refresh()
    }

    private func refresh() {
        let next = transitioning || !windowActive
        if next != suppressed { suppressed = next }
    }
}

/// The distance-graded lyric treatment, shared by every lyrics list: blur
/// and opacity are graded by the row's distance from the sung line, so far
/// lines dissolve instead of cutting off. Pure functions, so the desktop
/// panel can use the same curve with its own colours.
enum LyricRowTreatment {
    /// Only the nearest two rows blur; opacity reaches its limit six
    /// rows out.
    static let maxDistance = 6

    static func clampedDistance(_ distance: Int?) -> Int? {
        distance.map { min(max($0, -maxDistance), maxDistance) }
    }

    /// `min(2.4, min(|distance|, 3) * 0.8)` capped by the two-row rule
    /// below: the sung line is sharp, two rows out the blur is 1.6.
    /// Zero while browsing, under Reduce Motion or increased contrast,
    /// while the gate is suppressing, or while no line is active (e.g.
    /// across a track change). The opacity curve below is unchanged.
    /// `appleMusicStyle` — the Apple Music motion profile
    /// (nonFocused 3, max 4): 1 row out blurs 3, 2+ rows blur 4. Only the
    /// Apple Music lyric style takes it; classic and the rest keep HAo's
    /// curve above.
    ///
    /// Only the nearest two rows blur: every blurred row is its own
    /// offscreen pass, so blurring six rows out meant ~12 passes at once.
    /// Rows 3+ keep the opacity fade, which already reads as distance.
    static func blur(
        distance: Int?, isBrowsing: Bool, reduceMotion: Bool,
        increasedContrast: Bool, gateSuppressed: Bool,
        appleMusicStyle: Bool = false
    ) -> CGFloat {
        guard let distance, distance != 0, abs(distance) <= 2, !isBrowsing, !reduceMotion,
              !increasedContrast, !gateSuppressed else { return 0 }
        if appleMusicStyle {
            return abs(distance) == 1 ? 3 : 4
        }
        return min(2.4, CGFloat(min(abs(distance), 3)) * 0.8)
    }

    /// The sung line is 1; already-sung lines sit at 0.30; upcoming lines
    /// fade from 0.58 by 0.055 a row, floored at 0.30; browsing (or
    /// increased contrast) holds every line at 0.72. No active line yet —
    /// e.g. across a track change — reads as browsing.
    /// `appleMusicStyle` — the Apple Music lyric opacity with
    /// the default dimAmount 1.0, symmetric by row distance: 1 row 0.56,
    /// 2 rows 0.34, then 0.34 − 0.07 a row, floored at 0.12. Far lines
    /// dissolve much further than HAo's 0.30 floor. Only the Apple Music
    /// lyric style takes it; the profile's 0.35 / 0.175 text opacities
    /// belong to its focus-progress renderer, which HAo does not have,
    /// so the non-profile distance curve is the honest mapping.
    static func opacity(
        distance: Int?, isActive: Bool, isBrowsing: Bool, increasedContrast: Bool,
        appleMusicStyle: Bool = false
    ) -> Double {
        if isActive { return 1 }
        if isBrowsing || increasedContrast { return 0.72 }
        guard let distance else { return 0.72 }
        if appleMusicStyle {
            switch abs(distance) {
            case 1: return 0.56
            case 2: return 0.34
            default: return max(0.12, 0.34 - Double(abs(distance) - 2) * 0.07)
            }
        }
        return distance < 0 ? 0.30 : max(0.30, 0.58 - Double(abs(distance)) * 0.055)
    }

    /// Non-active rows rest at 0.98; the sung line (and every row while
    /// browsing) stays full size.
    static func scale(isActive: Bool, isBrowsing: Bool) -> CGFloat {
        (isActive || isBrowsing) ? 1 : 0.98
    }
}

/// One lyric row for every player lyrics list, with the distance-graded
/// treatment above. Equatable, so a line change re-renders only the rows
/// whose own visual inputs changed — never the whole column. The seek
/// closure is deliberately left out of the equality check.
struct DistanceLyricRow: View, Equatable {
    let line: LyricLine
    let isActive: Bool
    /// Signed rows from the active line (negative = already sung); nil
    /// while no line is active, e.g. across a track change.
    let distance: Int?
    let isBrowsing: Bool
    let mainActiveSize: CGFloat
    let mainInactiveSize: CGFloat
    let mainActiveWeight: Font.Weight
    let mainInactiveWeight: Font.Weight
    let subActiveSize: CGFloat
    let subInactiveSize: CGFloat
    let translationActiveSize: CGFloat
    let translationInactiveSize: CGFloat
    let rowSpacing: CGFloat
    let centered: Bool
    /// Inner padding of the row itself (the minimal mode's 12pt/4pt).
    var horizontalPadding: CGFloat = 0
    var verticalPadding: CGFloat = 0
    let seek: () -> Void

    @EnvironmentObject private var settings: SettingsManager
    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @ObservedObject private var blurGate = LyricBlurGate.shared
    /// Lyric share: a long press on a line opens the share card; a
    /// tap still seeks. The sheet is driven by one value carrying
    /// the track, line and cover together (`.sheet(item:)`), so its
    /// content is built only from that value — a separately-set
    /// track could lag behind the line on the first gesture and
    /// present a blank white sheet.
    @State private var shareTarget: ShareTarget?

    /// The track, line and cover for one share-sheet opening, in a
    /// single value so the sheet can never open with a stale or
    /// missing piece.
    private struct ShareTarget: Identifiable {
        let track: Track
        let line: LyricLine
        let artwork: PlatformImage?
        var id: String { "\(track.id)-\(line.id)-\(line.time)" }
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.line == rhs.line && lhs.isActive == rhs.isActive
            && lhs.visualDistance == rhs.visualDistance && lhs.isBrowsing == rhs.isBrowsing
            && lhs.mainActiveSize == rhs.mainActiveSize && lhs.mainInactiveSize == rhs.mainInactiveSize
            && lhs.mainActiveWeight == rhs.mainActiveWeight && lhs.mainInactiveWeight == rhs.mainInactiveWeight
            && lhs.subActiveSize == rhs.subActiveSize && lhs.subInactiveSize == rhs.subInactiveSize
            && lhs.translationActiveSize == rhs.translationActiveSize
            && lhs.translationInactiveSize == rhs.translationInactiveSize
            && lhs.rowSpacing == rhs.rowSpacing && lhs.centered == rhs.centered
            && lhs.horizontalPadding == rhs.horizontalPadding
            && lhs.verticalPadding == rhs.verticalPadding
    }

    private nonisolated var visualDistance: Int? {
        LyricRowTreatment.clampedDistance(distance)
    }

    private var rowBlur: CGFloat {
        LyricRowTreatment.blur(
            distance: visualDistance, isBrowsing: isBrowsing, reduceMotion: reduceMotion,
            increasedContrast: contrast == .increased, gateSuppressed: blurGate.suppressed,
            appleMusicStyle: settings.lyricStyle == .appleMusic
        )
    }

    private var rowOpacity: Double {
        LyricRowTreatment.opacity(
            distance: visualDistance, isActive: isActive, isBrowsing: isBrowsing,
            increasedContrast: contrast == .increased,
            appleMusicStyle: settings.lyricStyle == .appleMusic
        )
    }

    /// Apple Music-style motion (beaut 1 + opt 2): rows cascade in
    /// sequence — the delay grows with the distance from the sung line,
    /// so neighbours follow one after another instead of all at once.
    /// Other styles keep the plain spring.
    private var opacityAnimation: Animation? {
        guard !reduceMotion else { return nil }
        let delay = settings.lyricStyle == .appleMusic
            ? AppAnimation.stagger(for: abs(visualDistance ?? 0)) : 0
        return opacitySpring.delay(delay)
    }

    /// The active line's glow: stronger under the Apple Music-style motion.
    private var glowOpacity: Double { settings.lyricStyle == .appleMusic ? 0.22 : 0.18 }
    private var glowRadius: CGFloat { settings.lyricStyle == .appleMusic ? 16 : 14 }

    /// EVA layout (beaut 4): short lines sit indented, long lines full
    /// width, so the column staggers like EVA's long/short phrasing.
    /// Left-aligned lists only — centred rows keep their symmetry.
    private var evaIndent: CGFloat {
        (settings.lyricStyle == .eva && !centered && line.text.count < 8)
            ? Theme.Spacing.group : 0
    }

    /// The opacity spring. The interpolating spring needs iOS 17 / macOS 14;
    /// older systems fall back to the app spring.
    private var opacitySpring: Animation {
        if #available(iOS 17, macOS 14, *) {
            return .interpolatingSpring(mass: 1, stiffness: 100, damping: 18)
        }
        return AppAnimation.spring
    }

    var body: some View {
        // No Button here: a tap seeks, a long press shares the line.
        // A Button would fire its action on release after a long press
        // too, seeking away just as the share sheet opens.
        VStack(alignment: centered ? .center : .leading, spacing: rowSpacing) {
            if settings.lyricsAnnotation == .romaji, let romaji = line.romaji {
                Text(romaji)
                    .font(.system(size: isActive ? subActiveSize : subInactiveSize, weight: .medium))
                    .lineSpacing(2)
                    .foregroundStyle(isActive ? Theme.OnDark.secondary : Theme.OnDark.quaternary)
            }
            LyricMainText(
                line: line, isActive: isActive,
                size: isActive ? mainActiveSize : mainInactiveSize,
                weight: isActive ? mainActiveWeight : mainInactiveWeight,
                verbatim: settings.verbatimLyrics,
                // The row opacity below is the only dimming: the main
                // text renders at full strength and the curve dims it.
                inactiveOpacity: 1,
                alignment: centered ? .center : .left
            )
            if settings.showLyricsTranslation, let translation = line.displayTranslation {
                Text(translation)
                    .font(.system(size: isActive ? translationActiveSize : translationInactiveSize, weight: .medium))
                    .lineSpacing(2)
                    .foregroundStyle(isActive ? Theme.OnDark.secondary : Theme.OnDark.quaternary)
            }
        }
        .multilineTextAlignment(centered ? .center : .leading)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
        .padding(.leading, evaIndent)
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        .contentShape(Rectangle())
        .opacity(rowOpacity)
        .scaleEffect(LyricRowTreatment.scale(isActive: isActive, isBrowsing: isBrowsing),
                     anchor: centered ? .center : .leading)
        // A transparent shadow still costs an offscreen pass per visible
        // row, so the glow is only on the sung line.
        .shadow(color: .white.opacity(isActive ? glowOpacity : 0), radius: isActive ? glowRadius : 0)
        .animation(opacityAnimation, value: rowOpacity)
        .blur(radius: rowBlur)
        // Drop blur instantly when a transition starts; ease it back
        // afterwards.
        .animation(reduceMotion || blurGate.suppressed ? nil : .timingCurve(0.33, 0, 0.2, 0.1, duration: 0.12), value: rowBlur)
        // A row tap seeks AND must not also fire the parent's blank-tap
        // (which would close the lyrics page / flip the controls on the
        // same tap): a high-priority tap wins over the ancestor's tap,
        // so the two never both run.
        .highPriorityGesture(TapGesture().onEnded(seek))
        .onLongPressGesture {
            guard let track = player.currentTrack else { return }
            let artwork = LyricShareSheet.cachedArtwork(for: track)
            // Warm the picture on this gesture, same as the share
            // button: the sheet's share/save buttons only appear
            // once the picture exists.
            LyricShareCardCache.shared.warm(track: track, line: line, artwork: artwork)
            shareTarget = ShareTarget(track: track, line: line, artwork: artwork)
        }
        .sheet(item: $shareTarget) { target in
            LyricShareSheet(track: target.track, line: target.line, initialArtwork: target.artwork)
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(Text("歌词：\(line.displayText)"))
        .accessibilityHint("点按跳转到这句歌词，长按分享这句歌词")
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: isBrowsing)
    }
}

/// The main lyric line. Renders karaoke-style per-character highlighting from
/// verbatim (`yrc`) timings, driven live by the player, when the line is active
/// and verbatim data exists; otherwise a plain line.
///
/// Whether the line carries furigana is `LyricText`'s decision; the wipe is
/// handed down as per-character opacity so it reads the same either way.
struct LyricMainText: View {
    let line: LyricLine
    let isActive: Bool
    let size: CGFloat
    let weight: Font.Weight
    let verbatim: Bool
    var inactiveOpacity: Double = 0.45
    var alignment: NSTextAlignment = .left

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var settings: SettingsManager
    @ObservedObject private var windowVisibility = MainWindowVisibility.shared
    @Environment(\.nowPlayingLyricsPresented) private var isPresented

    /// The wipe advances only while the column is on screen: a
    /// pre-mounted column behind the artwork must not run its
    /// display link (or word timeline) for nobody.
    private var wipePlaying: Bool {
        player.isPlaying && windowVisibility.isVisible && isPresented
    }

    /// Whether this line carries per-word timings: it is the line the
    /// karaoke overlay draws while it is sung, so its resting form must
    /// already be laid out — and lit — the same way.
    private var wordTimed: Bool {
        verbatim && !(line.words?.isEmpty ?? true)
    }

    /// The TextPV template the settings pick: all
    /// three are original designs.
    private var textPVTemplate: WordTimedLyricLine.Template {
        switch settings.textPVTemplate {
        case 1: return .stamp
        case 2: return .handwriting
        default: return .neon
        }
    }

    var body: some View {
        if settings.lyricStyle == .textPV, isActive, verbatim, let words = line.words, !words.isEmpty {
            // TextPV (beaut 2): the active line renders through the
            // word-timed host with the chosen original template.
            WordTimedLyricLine(
                line: line,
                words: words,
                size: size,
                weight: weight,
                alignment: alignment,
                playing: wipePlaying,
                template: textPVTemplate
            )
        } else if settings.lyricRenderer == .melismaStyle, isActive, verbatim, let words = line.words, !words.isEmpty {
            // Melisma-style backend (opt 7): word-level SwiftUI rendering —
            // readable while paused, the sung word lifts.
            WordTimedLyricLine(
                line: line,
                words: words,
                size: size,
                weight: weight,
                alignment: alignment,
                playing: wipePlaying,
                template: .melisma
            )
        } else if isActive, verbatim, let words = line.words, !words.isEmpty {
            // The sung line wipes on the native host (display link,
            // per-word): the SwiftUI TextRenderer karaoke was cut —
            // its API surface (TextProxy, customAttribute,
            // flattenedRuns) kept failing the build against the real
            // SDK, three rounds running. The wipe still runs; it just
            // lights word by word instead of character by character.
            KaraokeLyricLine(
                line: line,
                words: words,
                size: size,
                weight: weight,
                alignment: alignment,
                playing: wipePlaying
            )
        } else {
            LyricText(
                line: line, size: size, weight: weight,
                // A word-timed line keeps one resting brightness whether or
                // not it is active: the karaoke wipe lights its letters
                // from the same dim floor (0.28 in `alphas(for:at:)`), so
                // the row must not jump brighter the moment it activates.
                // Only a line that never wipes goes fully bright when active.
                color: .white.opacity(isActive && !wordTimed ? 1 : (wordTimed ? min(inactiveOpacity, 0.28) : inactiveOpacity)),
                alignment: alignment,
                coreTextLayout: wordTimed
            )
        }
    }

    /// One opacity per character of `line.text`: sung characters are bright,
    /// the current one fades in, unsung stay dim. A word's time is shared by
    /// its letters; punctuation and spaces take none and light up with the
    /// character before them (or the first one, when they open the line).
    /// `unsung` is the dim floor: 0.28 for the native host, 0.34 for the
    /// SwiftUI renderer (round 3).
    ///
    /// One-shot form for callers without a frame loop. Anything that
    /// evaluates per frame holds a `LyricWipeTable` instead: building
    /// the character/slot mapping is the expensive half, and it only
    /// depends on the line, never on the time.
    static func alphas(for line: LyricLine, words: [LyricWord], at time: TimeInterval, unsung: Double = 0.28) -> [Double] {
        LyricWipeTable(line: line, words: words).alphas(at: time, unsung: unsung)
    }
}

/// The wipe's per-character timing, resolved once per line.
///
/// `alphas(for:at:)` used to re-derive this on every frame: split
/// every word into characters, filter the letter slots, build a
/// dictionary of lit slots, join the words back together to check
/// the length — several allocations per display frame, twice a
/// frame in the karaoke host (once to ask whether the wipe moved,
/// once to draw). The table keeps, per output character, either its
/// own ramp (start + per-character duration) or the index of the
/// character it lights with; evaluating a frame is then one pass of
/// arithmetic into a reused buffer, with no allocation at all.
/// Reused per-frame opacity buffer for `LyricWipeTable` callers
/// that evaluate inside a SwiftUI body, where the buffer cannot be
/// a mutated value property.
final class LyricWipeBuffer {
    var alphas: [Double] = []
}

struct LyricWipeTable {
    private enum Entry {
        /// Ramps from the dim floor over `per` seconds from `start`.
        case ramp(start: TimeInterval, per: TimeInterval)
    }

    private let entries: [Entry]
    /// Output length after the joined-vs-line length reconciliation.
    var count: Int { entries.count }

    init(line: LyricLine, words: [LyricWord]) {
        var entries: [Entry] = []
        for word in words {
            let chars = Array(word.text)
            guard !chars.isEmpty else { continue }
            let letters = chars.indices.filter { chars[$0].isLetter || chars[$0].isNumber }
            let slots = letters.isEmpty ? Array(chars.indices) : letters
            // A token the service timed at nothing still ramps, over 50 ms.
            let per = max(word.duration, 0.05) / Double(slots.count)
            var slotOf: [Int: Int] = [:]
            for (slot, index) in slots.enumerated() { slotOf[index] = slot }
            for index in chars.indices {
                if let slot = slotOf[index] {
                    entries.append(.ramp(start: word.start + per * Double(slot), per: per))
                } else if let previous = entries.last {
                    // Resolved at build time: the previous entry is
                    // already a ramp, so this character simply
                    // shares it.
                    entries.append(previous)
                } else {
                    // Opens the line: lights with the first slot.
                    entries.append(.ramp(start: word.start, per: per))
                }
            }
        }
        // The words' text joined is the line's text; should they ever
        // differ, keep one opacity per character of the line: drop
        // the joined text's leading whitespace, then truncate.
        let joined = words.map(\.text).joined()
        if joined.count != line.text.count {
            let leading = joined.count - joined.drop(while: \.isWhitespace).count
            entries = Array(entries.dropFirst(leading).prefix(line.text.count))
        }
        self.entries = entries
    }

    /// Fills `buffer` (resized to `count`) with this frame's
    /// opacities. The buffer is the caller's to reuse frame to frame.
    func alphas(at time: TimeInterval, unsung: Double = 0.28, into buffer: inout [Double]) {
        if buffer.count != entries.count {
            buffer = [Double](repeating: unsung, count: entries.count)
        }
        for (index, entry) in entries.enumerated() {
            switch entry {
            case .ramp(let start, let per):
                let frac = min(max((time - start) / per, 0), 1)
                buffer[index] = unsung + (1 - unsung) * frac
            }
        }
    }

    func alphas(at time: TimeInterval, unsung: Double = 0.28) -> [Double] {
        var buffer: [Double] = []
        alphas(at: time, unsung: unsung, into: &buffer)
        return buffer
    }
}

/// A prelude/interlude row inside a lyric list:
/// three dots that fill as the gap passes + 前奏/间奏 + the gap length,
/// ticking down once a second while playback is inside the gap. Outside
/// the gap it reads as a quiet marker of the pause to come.
struct LyricInterludeRow: View {
    let interlude: LyricInterlude
    /// The lyric column's alignment: leading for the reading lists, center
    /// for the landscape karaoke column.
    var centered: Bool = false

    @EnvironmentObject private var player: PlayerService
    @Environment(\.nowPlayingLyricsPresented) private var isPresented

    var body: some View {
        // Pre-mounted behind the artwork, the countdown would tick
        // once a second for nobody; the static row is the same
        // marker the gap shows outside its window.
        if isPresented {
            TimelineView(.periodic(from: .now, by: 1.0)) { _ in
                row
            }
        } else {
            row
        }
    }

    private var row: some View {
        let now = player.lyricPlaybackTime
        let isCurrent = now >= interlude.start && now < interlude.end
        let remaining = max(0, interlude.end - now)
        // Dots fill left to right as the gap passes.
        let progress = isCurrent
            ? min(max((now - interlude.start) / interlude.duration, 0), 1) : 0
        return HStack(spacing: Theme.Spacing.tight) {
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
        .font(Theme.Typography.caption.weight(.medium))
        .foregroundStyle(isCurrent ? Theme.OnDark.secondary : Theme.OnDark.quaternary)
        .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
    }
}

/// Three synced lyric lines (previous / current / next) filling the gap
/// between the track meta and the transport controls on compact layouts.
/// Tapping opens the full lyrics page.
struct MiniLyricsView: View {
    let onOpen: () -> Void

    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var lyricsCursor = PlayerService.shared.lyricsCursor

    private var lines: (previous: LyricLine?, current: LyricLine?, next: LyricLine?) {
        guard let lyrics = player.lyrics, !lyrics.isEmpty else { return (nil, nil, nil) }
        guard let index = lyricsCursor.activeIndex else {
            return (nil, nil, lyrics.lines.first)
        }
        let all = lyrics.lines
        // The cursor can outlive the lyrics: a track change swaps the
        // lines under it, and the stale index then traps here.
        guard all.indices.contains(index) else { return (nil, nil, all.first) }
        return (
            index > 0 ? all[index - 1] : nil,
            all[index],
            index + 1 < all.count ? all[index + 1] : nil
        )
    }

    var body: some View {
        let (previous, current, next) = lines
        Group {
            if current != nil || next != nil {
                VStack(spacing: 14) {
                    line(previous, emphasized: false)
                    line(current, emphasized: true)
                    line(next, emphasized: false)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpen)
                .animation(AppAnimation.spring, value: current?.id)
            } else {
                Color.clear
            }
        }
    }

    @ViewBuilder
    private func line(_ line: LyricLine?, emphasized: Bool) -> some View {
        // No .id / transition here: the three slots are fixed, and giving
        // each slot a new identity per line made the old and new text
        // crossfade on top of each other (ghosting on every line change).
        Text(line?.text.isEmpty == false ? line!.text : " ")
            .font(emphasized ? .system(size: 17, weight: .semibold) : .system(size: 14, weight: .regular))
            .tracking(emphasized ? -0.2 : 0)
            .foregroundStyle(emphasized ? .white : Theme.OnDark.tertiary)
            .shadow(color: .white.opacity(emphasized ? 0.18 : 0), radius: emphasized ? 12 : 0)
            .lineLimit(1)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Theme.Spacing.group)
    }
}

#if os(iOS)
struct IOSImmersiveLyricsColumn: View {
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var lyricsCursor = PlayerService.shared.lyricsCursor
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.nowPlayingLyricsPresented) private var isPresented

    /// Full-screen lyrics openings, counted by the parent. The column is
    /// pre-mounted behind the artwork, so its `onAppear` runs at
    /// player-open, not lyrics-open; this is the re-centre signal.
    let recenterNonce: Int
    /// Hand-scrolling the lyrics, signed (down positive); the player
    /// folds its controls away on the way down. Nil where the layout
    /// keeps its controls.
    var onManualScroll: ((CGFloat) -> Void)? = nil

    @State private var activeIndex: Int?
    /// The line the list has already scrolled to; see `NowPlayingView`.
    @State private var followedIndex: Int?
    @State private var isUserScrolling = false
    /// The delayed second re-centre attempt after a lyrics opening;
    /// cancelled when a newer opening (or a track change) supersedes it.
    @State private var recenterTask: Task<Void, Never>?

    var body: some View {
        Group {
            if let lyrics = player.lyrics, !lyrics.isEmpty {
                ScrollViewReader { proxy in
                    // Same inset rule as every other lyrics list: half the
                    // viewport above and below the lines.
                    GeometryReader { geo in
                        ScrollView(showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: settings.lyricStyle == .appleMusic ? 25 : 32) {
                                Color.clear.frame(height: geo.size.height / 2)
                                ForEach(lyrics.lines) { line in
                                    Group {
                                        if let interlude = lyrics.interludeBefore(lineAt: line.id) {
                                            LyricInterludeRow(interlude: interlude)
                                        }
                                        lyricLine(
                                            line,
                                            isActive: line.id == activeIndex,
                                            distance: activeIndex.map { line.id - $0 }
                                        )
                                    }
                                    .id(line.id)
                                }
                                Color.clear.frame(height: geo.size.height / 2)
                            }
                            // 24pt, like the classic list: with the pager's
                            // 32pt inset the lyric text lands on the same
                            // 56pt line in every compact mode.
                            .padding(.horizontal, Theme.Spacing.group)
                        }
                        // Round 3: 28pt top / 56pt bottom fade, computed
                        // from the viewport height (was a 12%/15% mask).
                        .mask(lyricFadeMask(height: geo.size.height))
                    }
                    .accessibilityIdentifier("syncedLyricsScroll")
                    .onChange(of: isPresented) { presented in
                        // Back on screen (artwork toggle, or a swipe
                        // back from the comments page, which carries
                        // no recenter nonce): land on the sung line.
                        if presented { adoptCursor(proxy: proxy) }
                    }
                    .onChange(of: lyricsCursor.activeIndex) { index in
                        guard index != activeIndex else { return }
                        activeIndex = index
                        // Pre-mounted and unseen: track the line, but
                        // do not run follow-scroll animations behind
                        // the artwork; becoming visible re-centres.
                        guard isPresented else { followedIndex = nil; return }
                        guard !isUserScrolling, let index else { return }
                        // Already following this line: restarting the scroll
                        // would yank a scroll already under way back to its
                        // start. A jump of more than one line is a seek or a
                        // line tap — snap straight there instead of animating
                        // across the gap.
                        guard index != followedIndex else { return }
                        let jump = followedIndex.map { abs(index - $0) > 1 } ?? true
                        followedIndex = index
                        if jump {
                            proxy.scrollTo(index, anchor: .center)
                        } else {
                            scrollLyricsTo(proxy, index, reduceMotion: reduceMotion)
                        }
                    }
                    .onAppear {
                        adoptCursor(proxy: proxy)
                    }
                    .onChange(of: recenterNonce) { nonce in
                        guard nonce != 0 else { return }
                        recenterToCursor(proxy: proxy)
                    }
                    .onChange(of: player.currentTrack?.id) { _ in
                        activeIndex = nil
                        followedIndex = nil
                        recenterTask?.cancel()
                    }
                    .lyricsScrollTracking(isUserScrolling: $isUserScrolling, onManualScroll: onManualScroll) {
                        guard let activeIndex else { return }
                        scrollLyricsTo(proxy, activeIndex, reduceMotion: reduceMotion)
                    }
                }
            } else if player.lyrics?.isInstrumental == true {
                VStack(spacing: Theme.Spacing.small) {
                    Image(systemName: "music.quarternote.3")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Theme.OnDark.tertiary)
                    Text("纯音乐，请欣赏")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(Theme.OnDark.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if player.lyrics == nil {
                VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                    SkeletonView().frame(height: 30)
                    SkeletonView().frame(width: 260, height: 30)
                    SkeletonView().frame(width: 180, height: 30)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Spacing.group)
            } else {
                // No lyrics matched this song: say so instead of a
                // blank page (the skeleton above covers loading).
                VStack(spacing: Theme.Spacing.small) {
                    Image(systemName: "music.note")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Theme.OnDark.tertiary)
                    Text("暂无歌词")
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(Theme.OnDark.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// Jump straight to the line the song is on. Used when the view appears,
    /// where waiting for the next line change would leave the lyrics parked at
    /// the top. Scrolling is deferred a turn: the list has not laid out yet
    /// while `onAppear` runs, and `scrollTo` on an unlaid list does nothing.
    private func adoptCursor(proxy: ScrollViewProxy) {
        let index = lyricsCursor.activeIndex
        activeIndex = index
        followedIndex = index
        guard let index else { return }
        DispatchQueue.main.async {
            scrollLyricsTo(proxy, index, reduceMotion: reduceMotion)
        }
    }

    /// Re-centre on the sung line when the full-screen lyrics page opens.
    /// The first attempt runs at once (the list is already laid out — it
    /// was pre-mounted behind the artwork); the second lands ~0.5 s
    /// later, after the staged open motion settles, in case the first
    /// fired before layout settled. Both stand down while the user is
    /// scrolling by hand, so the 3 s hold keeps working untouched.
    private func recenterToCursor(proxy: ScrollViewProxy) {
        guard !isUserScrolling else { return }
        adoptCursor(proxy: proxy)
        recenterTask?.cancel()
        recenterTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            guard !isUserScrolling else { return }
            adoptCursor(proxy: proxy)
        }
    }

    private func lyricLine(_ line: LyricLine, isActive: Bool, distance: Int?) -> some View {
        // Skyline style (beaut 3) scales the lyric sizes up; other styles
        // keep the sizes the column passes in.
        // 动效歌词样式（默认开启）：
        // 动效歌词样式主行 36pt 粗体、唱与未唱同字号（原来 28 半粗 / 22 常规）。
        let isAppleMusicStyle = settings.lyricStyle == .appleMusic
        let sizes = settings.lyricStyle.mainSizes(
            active: isAppleMusicStyle ? 36 : Theme.Typography.lyricMainActiveSize,
            inactive: isAppleMusicStyle ? 36 : Theme.Typography.lyricMainInactiveSize)
        let fontScale = settings.lyricsFontScale
        return DistanceLyricRow(
            line: line, isActive: isActive, distance: distance, isBrowsing: isUserScrolling,
            mainActiveSize: sizes.active * fontScale,
            mainInactiveSize: sizes.inactive * fontScale,
            mainActiveWeight: isAppleMusicStyle ? .bold : Theme.Typography.lyricMainActiveWeight,
            mainInactiveWeight: isAppleMusicStyle ? .bold : Theme.Typography.lyricMainInactiveWeight,
            subActiveSize: 17 * fontScale, subInactiveSize: 15 * fontScale,
            translationActiveSize: 17 * fontScale, translationInactiveSize: 15 * fontScale,
            rowSpacing: Theme.Spacing.tight, centered: false
        ) {
            player.seek(to: line.time)
        }
        .equatable()
    }
}

struct IOSMinimalLyricsColumn: View {
    @Environment(\.nowPlayingLyricsPresented) private var isPresented
    @EnvironmentObject private var player: PlayerService
    // The cursor ticks every 0.2 s with a 0.2 s lead; the published clock
    // only moves ~0.5 s at a time, so deriving the line from the clock
    // lagged the sung line by up to half a second.
    @ObservedObject private var lyricsCursor = PlayerService.shared.lyricsCursor
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Full-screen lyrics openings, counted by the parent. The column is
    /// pre-mounted behind the artwork, so its `onAppear` runs at
    /// player-open, not lyrics-open; this is the re-centre signal.
    let recenterNonce: Int
    /// Hand-scrolling the lyrics, signed (down positive); see the
    /// immersive column.
    var onManualScroll: ((CGFloat) -> Void)? = nil
    let onClose: () -> Void

    @State private var activeIndex: Int?
    /// The line the list has already scrolled to; see `NowPlayingView`.
    @State private var followedIndex: Int?
    @State private var isUserScrolling = false
    /// The delayed second re-centre attempt after a lyrics opening;
    /// cancelled when a newer opening (or a track change) supersedes it.
    @State private var recenterTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let lyrics = player.lyrics, !lyrics.isEmpty {
                    ScrollViewReader { proxy in
                        ScrollView(showsIndicators: false) {
                            LazyVStack(alignment: .leading, spacing: 10) {
                                Color.clear.frame(height: geometry.size.height / 2)
                                ForEach(lyrics.lines) { line in
                                    Group {
                                        if let interlude = lyrics.interludeBefore(lineAt: line.id) {
                                            LyricInterludeRow(interlude: interlude)
                                        }
                                        lyricLine(
                                            line,
                                            isActive: line.id == activeIndex,
                                            distance: activeIndex.map { line.id - $0 }
                                        )
                                    }
                                    .id(line.id)
                                }
                                Color.clear.frame(height: geometry.size.height / 2)
                            }
                            // 12pt here + 12pt on each row = 24pt, like the
                            // classic list: with the pager's 32pt inset the
                            // lyric text lands on the same 56pt line.
                            .padding(.horizontal, 12)
                        }
                        // Round 3: 28pt top / 56pt bottom fade, computed
                        // from the viewport height (was a 12%/15% mask).
                        .mask(lyricFadeMask(height: geometry.size.height))
                        .contentShape(Rectangle())
                        .onTapGesture(perform: closeLyrics)
                        .accessibilityIdentifier("syncedLyricsScroll")
                        .onAppear {
                            adoptCursor(proxy: proxy)
                        }
                        .onChange(of: isPresented) { presented in
                            // Back on screen (artwork toggle, or a swipe
                            // back from the comments page, which carries
                            // no recenter nonce): land on the sung line.
                            if presented { adoptCursor(proxy: proxy) }
                        }
                        .onChange(of: lyricsCursor.activeIndex) { index in
                            guard index != activeIndex else { return }
                            activeIndex = index
                            // Pre-mounted and unseen: track the line, but
                            // do not run follow-scroll animations behind
                            // the artwork; becoming visible re-centres.
                            guard isPresented else { followedIndex = nil; return }
                            guard !isUserScrolling, let index else { return }
                            // Already following this line: restarting the scroll
                            // would yank a scroll already under way back to its
                            // start. A jump of more than one line is a seek or a
                            // line tap — snap straight there instead of animating
                            // across the gap.
                            guard index != followedIndex else { return }
                            let jump = followedIndex.map { abs(index - $0) > 1 } ?? true
                            followedIndex = index
                            if jump {
                                proxy.scrollTo(index, anchor: .center)
                            } else {
                                scrollLyricsTo(proxy, index, reduceMotion: reduceMotion)
                            }
                        }
                        .onChange(of: recenterNonce) { nonce in
                            guard nonce != 0 else { return }
                            recenterToCursor(proxy: proxy)
                        }
                        .onChange(of: player.currentTrack?.id) { _ in
                            activeIndex = nil
                            followedIndex = nil
                            recenterTask?.cancel()
                        }
                        .lyricsScrollTracking(isUserScrolling: $isUserScrolling, onManualScroll: onManualScroll) {
                            guard let activeIndex else { return }
                            scrollLyricsTo(proxy, activeIndex, reduceMotion: reduceMotion)
                        }
                    }
                } else if player.lyrics?.isInstrumental == true {
                    VStack(spacing: Theme.Spacing.small) {
                        Image(systemName: "music.quarternote.3")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(Theme.OnDark.tertiary)
                        Text("纯音乐，请欣赏")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(Theme.OnDark.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: closeLyrics)
                } else if player.lyrics == nil {
                    VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                        SkeletonView().frame(height: 20)
                        SkeletonView().frame(width: 220, height: 20)
                        SkeletonView().frame(width: 160, height: 20)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Spacing.group)
                } else {
                    // No lyrics matched this song: say so instead of a
                    // blank page (the skeleton above covers loading).
                    VStack(spacing: Theme.Spacing.small) {
                        Image(systemName: "music.note")
                            .font(.system(size: 32, weight: .light))
                            .foregroundStyle(Theme.OnDark.tertiary)
                        Text("暂无歌词")
                            .font(Theme.Typography.secondary)
                            .foregroundStyle(Theme.OnDark.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: closeLyrics)
                }
            }
        }
    }

    /// Jump straight to the line the song is on. Used when the view appears,
    /// where waiting for the next line change would leave the lyrics parked at
    /// the top. Scrolling is deferred a turn: the list has not laid out yet
    /// while `onAppear` runs, and `scrollTo` on an unlaid list does nothing.
    private func adoptCursor(proxy: ScrollViewProxy) {
        let index = lyricsCursor.activeIndex
        activeIndex = index
        followedIndex = index
        guard let index else { return }
        Task { @MainActor in
            await Task.yield()
            scrollLyricsTo(proxy, index, reduceMotion: reduceMotion)
        }
    }

    /// Re-centre on the sung line when the full-screen lyrics page opens.
    /// The first attempt runs at once (the list is already laid out — it
    /// was pre-mounted behind the artwork); the second lands ~0.5 s
    /// later, after the staged open motion settles, in case the first
    /// fired before layout settled. Both stand down while the user is
    /// scrolling by hand, so the 3 s hold keeps working untouched.
    private func recenterToCursor(proxy: ScrollViewProxy) {
        guard !isUserScrolling else { return }
        adoptCursor(proxy: proxy)
        recenterTask?.cancel()
        recenterTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            guard !isUserScrolling else { return }
            adoptCursor(proxy: proxy)
        }
    }

    private func closeLyrics() {
        onClose()
    }

    private func lyricLine(
        _ line: LyricLine,
        isActive: Bool,
        distance: Int?
    ) -> some View {
        // Skyline style (beaut 3) scales the lyric sizes up; other styles
        // keep the sizes the column passes in.
        let sizes = settings.lyricStyle.mainSizes(active: 22, inactive: 18)
        let fontScale = settings.lyricsFontScale
        return DistanceLyricRow(
            line: line, isActive: isActive, distance: distance, isBrowsing: isUserScrolling,
            mainActiveSize: sizes.active * fontScale, mainInactiveSize: sizes.inactive * fontScale,
            mainActiveWeight: .semibold, mainInactiveWeight: .medium,
            subActiveSize: 15 * fontScale, subInactiveSize: 13 * fontScale,
            translationActiveSize: 15 * fontScale, translationInactiveSize: 13 * fontScale,
            rowSpacing: Theme.Spacing.tight, centered: false,
            horizontalPadding: Theme.Spacing.control, verticalPadding: Theme.Spacing.tight
        ) {
            player.seek(to: line.time)
        }
        .equatable()
    }
}

/// The lyrics list used by the classic / landscape / regular layouts
/// (`NowPlayingView.lyricsScroll` used to be a method on the player
/// view). It owns the lyric cursor and the follow state, so a line
/// change re-renders only this list — never the player chrome above
/// it. That matters because the "…" menu is anchored to the title
/// row: when the whole player view re-rendered on every line change,
/// the open menu was rebuilt and jumped up and down with the lyrics
/// (2026-12-10, chen's video). The immersive / minimal columns
/// already owned their own cursor; this one just joins them.
struct NowPlayingLyricsScroll: View {
    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var lyricsCursor = PlayerService.shared.lyricsCursor
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.nowPlayingLyricsPresented) private var isPresented

    let horizontalPadding: CGFloat
    /// No default here: a `let` with a default value cannot be assigned
    /// again in `init` ("immutable value may only be initialized once").
    /// The default lives on the init parameter instead.
    let karaoke: Bool
    /// Full-screen lyrics openings, counted by the parent (same signal
    /// the immersive / minimal columns listen for).
    let recenterNonce: Int
    /// Hand-scrolling the lyrics, signed (down positive); see the
    /// immersive column.
    let onManualScroll: ((CGFloat) -> Void)?

    @State private var activeIndex: Int?
    /// The line the list has already scrolled to. A cursor update for the
    /// line already followed must not restart the scroll animation, and a
    /// jump of more than one line is a seek or a line tap — snap straight
    /// there instead of animating across the gap.
    @State private var followedIndex: Int?
    @State private var isUserScrolling = false
    /// The delayed second re-centre attempt after a lyrics opening;
    /// cancelled when a newer opening (or a track change) supersedes it.
    @State private var recenterTask: Task<Void, Never>?
    /// The re-centre the delayed task belongs to: a newer opening bumps
    /// it, and the delayed task stands down instead of scrolling a list
    /// that has since been rebuilt.
    @State private var recenterGeneration = 0
    /// The deferred scroll from `adoptCursor`, so a torn-down list is
    /// never scrolled after the fact.
    @State private var adoptCursorTask: Task<Void, Never>?

    /// Explicit init: the memberwise one is not usable here — the
    /// property-wrapped environment / state properties would force
    /// wrapper-typed parameters into it, and the call sites only pass
    /// the three plain inputs.
    init(horizontalPadding: CGFloat, karaoke: Bool = false, recenterNonce: Int,
         onManualScroll: ((CGFloat) -> Void)? = nil) {
        self.horizontalPadding = horizontalPadding
        self.karaoke = karaoke
        self.recenterNonce = recenterNonce
        self.onManualScroll = onManualScroll
    }

    var body: some View {
        if let lyrics = player.lyrics, !lyrics.isEmpty {
            ScrollViewReader { proxy in
                GeometryReader { geo in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(alignment: karaoke ? .center : .leading,
                                   spacing: karaoke ? 26 : 32) {
                            Color.clear.frame(height: geo.size.height / 2)
                            ForEach(lyrics.lines) { line in
                                Group {
                                    if let interlude = lyrics.interludeBefore(lineAt: line.id) {
                                        LyricInterludeRow(interlude: interlude, centered: karaoke)
                                    }
                                    if karaoke {
                                        karaokeLine(line, isActive: line.id == activeIndex,
                                                    distance: activeIndex.map { line.id - $0 })
                                    } else {
                                        lyricLine(line, isActive: line.id == activeIndex,
                                                  distance: activeIndex.map { line.id - $0 })
                                    }
                                }
                                .id(line.id)
                            }
                            Color.clear.frame(height: geo.size.height / 2)
                        }
                        .padding(.horizontal, horizontalPadding)
                    }
                    // Round 3: the fade is 28pt at the top / 56pt at the
                    // bottom, computed from the viewport height — the old
                    // 12%/15% mask drifted with the screen (~60/75pt on a
                    // tall phone).
                    .mask(lyricFadeMask(height: geo.size.height))
                }
                // Inside the per-track identity so a mid-flick track change
                // tears the tracking down with the list and clears the flag.
                // Round 3: the 3s hold hands back here — when it runs out
                // the list springs back to the sung line, like the
                // immersive/minimal columns (the timer itself lives in
                // `LyricsScrollTracking`, untouched).
                .lyricsScrollTracking(isUserScrolling: $isUserScrolling, onManualScroll: onManualScroll) {
                    guard let activeIndex else { return }
                    scrollLyricsTo(proxy, activeIndex, reduceMotion: reduceMotion)
                }
                // A new track gets a fresh list: reusing the old scroll view
                // crossfaded the outgoing and incoming lines on top of each
                // other for one frame while `lyrics` reloaded.
                .id(player.currentTrack?.id)
                .onChange(of: isPresented) { presented in
                    // Back on screen (artwork toggle, or a swipe
                    // back from the comments page, which carries
                    // no recenter nonce): land on the sung line.
                    if presented { adoptCursor(proxy: proxy) }
                }
                .onChange(of: lyricsCursor.activeIndex) { index in
                    guard index != activeIndex else { return }
                    activeIndex = index
                    // Pre-mounted and unseen: track the line, but
                    // do not run follow-scroll animations behind
                    // the artwork; becoming visible re-centres.
                    guard isPresented else { followedIndex = nil; return }
                    guard !isUserScrolling, let index else { return }
                    // Already following this line: restarting the scroll
                    // would yank a scroll already under way back to its
                    // start. A jump of more than one line is a seek or a
                    // line tap, not the next line — snap straight there
                    // instead of animating across the gap.
                    guard index != followedIndex else { return }
                    let jump = followedIndex.map { abs(index - $0) > 1 } ?? true
                    followedIndex = index
                    if jump {
                        proxy.scrollTo(index, anchor: .center)
                    } else {
                        scrollLyricsTo(proxy, index, reduceMotion: reduceMotion)
                    }
                }
                .onAppear {
                    // The cursor only fires on a line change, which can be many
                    // seconds away — on re-entering the page, adopt where the
                    // song already is instead of waiting for the next line.
                    adoptCursor(proxy: proxy)
                }
                .onDisappear {
                    // A rotation rebuilds this list: a delayed task that
                    // wakes after the teardown must not scroll the old
                    // proxy (or the new list, from a stale generation).
                    recenterTask?.cancel()
                    adoptCursorTask?.cancel()
                }
                #if os(iOS)
                .onChange(of: recenterNonce) { nonce in
                    // The regular right column (macOS, iPad) shares this
                    // list and has no lyrics page to open, so this
                    // trigger is iOS-only.
                    guard nonce != 0 else { return }
                    recenterToCursor(proxy: proxy)
                }
                #endif
                .onChange(of: player.currentTrack?.id) { _ in
                    activeIndex = nil
                    followedIndex = nil
                    isUserScrolling = false
                    recenterTask?.cancel()
                    adoptCursorTask?.cancel()
                }
            }
        } else if player.lyrics?.isInstrumental == true {
            VStack(spacing: Theme.Spacing.small) {
                Image(systemName: "music.quarternote.3")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(Theme.OnDark.tertiary)
                Text("纯音乐，请欣赏")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(Theme.OnDark.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if player.lyrics == nil {
            VStack(alignment: .leading, spacing: Theme.Spacing.control) {
                SkeletonView().frame(height: 30)
                SkeletonView().frame(width: 260, height: 30)
                SkeletonView().frame(width: 180, height: 30)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, horizontalPadding)
        } else {
            // No lyrics matched this song: show nothing.
            EmptyView()
        }
    }

    /// Jump straight to the line the song is on. Used when the view appears,
    /// where waiting for the next line change would leave the lyrics parked at
    /// the top. Scrolling is deferred a turn: the list has not laid out yet
    /// while `onAppear` runs, and `scrollTo` on an unlaid list does nothing.
    private func adoptCursor(proxy: ScrollViewProxy) {
        let index = lyricsCursor.activeIndex
        activeIndex = index
        followedIndex = index
        guard let index else { return }
        // A task, not a fire-and-forget dispatch: it is cancelled with
        // the view (onDisappear) and checked before it touches the
        // proxy, so a torn-down list is never scrolled after the fact.
        adoptCursorTask?.cancel()
        adoptCursorTask = Task { @MainActor in
            guard !Task.isCancelled else { return }
            scrollLyricsTo(proxy, index, reduceMotion: reduceMotion)
        }
    }

    /// Re-centre the lyrics list on the sung line when the full-screen
    /// lyrics page opens. The first attempt runs at once (the list is
    /// already laid out — it was pre-mounted behind the artwork); the
    /// second lands ~0.5 s later, after the staged open motion settles,
    /// in case the first fired before layout settled. Both stand down
    /// while the user is scrolling by hand, so the 3 s hold in
    /// `LyricsScrollTracking` keeps working untouched.
    private func recenterToCursor(proxy: ScrollViewProxy) {
        // Cancel first: a newer opening supersedes the delayed attempt
        // even while the user is scrolling — the early return below
        // used to leave the old task alive to fire into a rebuilt list.
        recenterTask?.cancel()
        guard !isUserScrolling else { return }
        adoptCursor(proxy: proxy)
        recenterGeneration += 1
        let generation = recenterGeneration
        recenterTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            // The second centring only runs while this opening is still
            // the current one: a newer nonce (or a teardown) stands it
            // down instead of scrolling a proxy from another list.
            guard !Task.isCancelled, generation == recenterGeneration else { return }
            guard !isUserScrolling else { return }
            adoptCursor(proxy: proxy)
        }
    }

    private func lyricLine(_ line: LyricLine, isActive: Bool, distance: Int?) -> some View {
        // Skyline style (beaut 3) scales the lyric sizes up; other styles
        // keep the sizes the column passes in.
        let sizes = settings.lyricStyle.mainSizes(
            active: Theme.Typography.lyricMainActiveSize,
            inactive: Theme.Typography.lyricMainInactiveSize)
        let fontScale = settings.lyricsFontScale
        return DistanceLyricRow(
            line: line, isActive: isActive, distance: distance, isBrowsing: isUserScrolling,
            mainActiveSize: sizes.active * fontScale,
            mainInactiveSize: sizes.inactive * fontScale,
            mainActiveWeight: Theme.Typography.lyricMainActiveWeight,
            mainInactiveWeight: Theme.Typography.lyricMainInactiveWeight,
            subActiveSize: 17 * fontScale, subInactiveSize: 15 * fontScale,
            translationActiveSize: 17 * fontScale, translationInactiveSize: 15 * fontScale,
            rowSpacing: Theme.Spacing.tight, centered: false
        ) {
            player.seek(to: line.time)
        }
        .equatable()
    }

    /// Centre-aligned karaoke line for the landscape page. The active line is
    /// large and carries the verbatim wipe like a KTV subtitle; the neighbours
    /// stay smaller and dimmer so the eye follows the sung line.
    private func karaokeLine(_ line: LyricLine, isActive: Bool, distance: Int?) -> some View {
        // Skyline style (beaut 3) scales the lyric sizes up; other styles
        // keep the sizes the column passes in.
        let sizes = settings.lyricStyle.mainSizes(
            active: Theme.Typography.lyricMainActiveSize,
            inactive: Theme.Typography.lyricMainInactiveSize)
        let fontScale = settings.lyricsFontScale
        return DistanceLyricRow(
            line: line, isActive: isActive, distance: distance, isBrowsing: isUserScrolling,
            // All-pages font pass: the active line follows the settled
            // lyric main size, 28 semibold (inactive 22 regular).
            mainActiveSize: sizes.active * fontScale,
            mainInactiveSize: sizes.inactive * fontScale,
            mainActiveWeight: Theme.Typography.lyricMainActiveWeight,
            mainInactiveWeight: Theme.Typography.lyricMainInactiveWeight,
            subActiveSize: 17 * fontScale, subInactiveSize: 15 * fontScale,
            translationActiveSize: 17 * fontScale, translationInactiveSize: 15 * fontScale,
            rowSpacing: Theme.Spacing.small, centered: true
        ) {
            player.seek(to: line.time)
        }
        .equatable()
    }
}

/// Follow-scroll for every lyrics list: animated under the app spring,
/// an instant jump when Reduce Motion is on. One helper so the three
/// columns (classic, immersive, minimal) cannot drift apart.
func scrollLyricsTo(_ proxy: ScrollViewProxy, _ index: Int, reduceMotion: Bool) {
    if reduceMotion {
        proxy.scrollTo(index, anchor: .center)
    } else {
        withAnimation(AppAnimation.spring) {
            proxy.scrollTo(index, anchor: .center)
        }
    }
}

/// Top 28pt / bottom 56pt fade for a lyrics list of the given height.
/// The stops are computed from the height, so the fade stays 28/56pt
/// on every screen instead of drifting with the viewport (the old
/// 12%/15% mask was ~60/75pt on a tall phone).
func lyricFadeMask(height: CGFloat) -> LinearGradient {
    let top = min(28 / max(height, 1), 0.45)
    let bottom = max(1 - 56 / max(height, 1), 0.55)
    return LinearGradient(
        stops: [
            .init(color: .clear, location: 0),
            .init(color: .black, location: top),
            .init(color: .black, location: bottom),
            .init(color: .clear, location: 1),
        ],
        startPoint: .top, endPoint: .bottom
    )
}

#endif
