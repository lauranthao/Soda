import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Design tokens: color, radius, spacing, layout metrics.
enum Theme {
    /// The default accent red (#EC4949), tuned slightly warmer for macOS.
    static let defaultAccentHex = "EC4949"
    static let defaultAccent = Color(red: 0.925, green: 0.286, blue: 0.286) // #EC4949
    /// Deep end of the default accent gradient (#C92929).
    static let defaultAccentDeep = Color(red: 0.788, green: 0.161, blue: 0.161) // #C92929
    /// Light end of the default accent gradient (#F75959).
    static let defaultAccentLight = Color(red: 0.973, green: 0.357, blue: 0.357) // #F75959

    /// The app's accent color (chen 2026-12-02: customizable in
    /// 设置 → 外观 → 强调色). Reads the stored custom color; without one
    /// it is the default red. Every call site reads it live, so picking a
    /// color re-tints the app at once: the settings object re-renders the
    /// root when the stored color changes. Reads UserDefaults through
    /// `storedCustomAccentHex`, not the @MainActor singleton — a nonisolated
    /// static cannot touch MainActor-isolated state (primary #74).
    static var accent: Color { resolveAccent(customHex: SettingsManager.storedCustomAccentHex) }

    /// Pure resolver so tests can cover it without the settings singleton.
    /// A stored custom colour is clamped on the way out (no purple,
    /// no near-white / near-black / grey — see
    /// `Color.clampedAccentComponents`), so a pick stored before the
    /// clamp existed cannot wash out or purple the chrome either.
    static func resolveAccent(customHex: String?) -> Color {
        guard let hex = customHex,
              let rgb = Color.rgbComponents(ofHex: hex) else { return defaultAccent }
        let c = Color.clampedAccentComponents(red: rgb.r, green: rgb.g, blue: rgb.b)
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    /// The clamped accent as sRGB components, for payloads that
    /// cannot carry a `Color` (the Live Activity tint).
    static var accentComponents: (red: Double, green: Double, blue: Double) {
        let rgb = Color.rgbComponents(ofHex: effectiveAccentHex)
            ?? (r: 0.925, g: 0.286, b: 0.286)
        return (rgb.r, rgb.g, rgb.b)
    }

    /// Glyph colour on an accent fill (gradient capsules, selected
    /// chips, badges): black on a bright custom accent, white on
    /// the default red and every preset, derived from the
    /// clamped accent itself (see `Color.onColorComponents`).
    static var onAccent: Color {
        let rgb = Color.rgbComponents(ofHex: effectiveAccentHex)
            ?? (r: 0.925, g: 0.286, b: 0.286)
        let c = Color.onColorComponents(red: rgb.r, green: rgb.g, blue: rgb.b)
        return Color(red: c.r, green: c.g, blue: c.b)
    }

    /// Deep end of the accent. The fixed deep red for the default accent
    /// (unchanged look); a derived darkening for a custom accent.
    static var accentDeep: Color {
        SettingsManager.hasStoredCustomAccent ? accent.darker(by: 0.15) : defaultAccentDeep
    }

    /// Text-safe accent: the color for accent *text and icons* — every
    /// accent-coloured glyph. The raw accent
    /// fails WCAG AA on light backgrounds (default red #EC4949 vs white is
    /// 3.74:1; green preset 2.28:1), so this token darkens the accent on
    /// light schemes and keeps it (lightening only when needed) on dark
    /// schemes. It resolves per trait collection, so pages that force dark
    /// (the now-playing page: `.preferredColorScheme(.dark)`) and pages
    /// that follow the artwork scheme get the dark variant automatically;
    /// everywhere else it follows the system scheme. Dark-mode values are
    /// identical to the raw accent for all 5 presets + default red (all
    /// already >= 5.6:1 vs black), so dark mode looks unchanged. The
    /// derivation lives in `Color.textSafeComponents(for:darkBackground:)`
    /// (DesignSystem/AccentColor.swift): internal target 5.6:1 vs pure
    /// white/black, so real surfaces (grouped #F2F2F7 / #1C1C1E, 12%
    /// accent washes) still clear 4.5:1. Fills, strokes and white-on-accent
    /// buttons keep using `Theme.accent` — this token is only for glyphs.
    static var accentText: Color { textColor(baseHex: effectiveAccentHex) }

    /// Text-safe destructive red: the same derivation as `accentText` but
    /// always from the default red — destructive actions never follow the
    /// custom accent (see `Theme.destructive`).
    static var destructiveText: Color { textColor(baseHex: defaultAccentHex) }

    /// The effective accent as a hex string: the stored custom hex when it
    /// parses, else the default red.
    private static var effectiveAccentHex: String {
        if let hex = SettingsManager.storedCustomAccentHex,
           let clamped = Color.clampedAccentHex(for: hex) {
            return clamped
        }
        return defaultAccentHex
    }

    /// Builds a scheme-aware Color from the light/dark text-safe variants
    /// of a base hex, resolving per trait collection on each platform.
    private static func textColor(baseHex: String) -> Color {
        let light = Color.textSafeComponents(for: baseHex, darkBackground: false)
        let dark = Color.textSafeComponents(for: baseHex, darkBackground: true)
        #if os(macOS)
        return Color(NSColor(name: nil) { appearance in
            let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
        })
        #else
        return Color(UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red: rgb.r, green: rgb.g, blue: rgb.b, alpha: 1)
        })
        #endif
    }

    /// Semantic green for success states (fills and status dots).
    static let success = Color.green

    /// Semantic orange for warning states (fills and status dots).
    static let warning = Color.orange

    /// Text-safe success green, derived exactly like
    /// `destructiveText`: raw system green fails AA as text on a
    /// light surface, so glyphs and labels read this token while
    /// dots and fills keep `success`.
    static var successText: Color { textColor(baseHex: "34C759") }

    /// Text-safe warning orange; see `successText`.
    static var warningText: Color { textColor(baseHex: "FF9500") }

    /// Semantic red for errors and destructive actions. The app red
    /// (Theme.defaultAccent #EC4949), NOT system .red — and NOT the custom
    /// accent: deleting something must stay red whatever the accent is.
    static let destructive = defaultAccent

    /// Card fill / stroke washes, from the two primary opacities the
    /// app already used everywhere: `wash` (0.06) is the resting
    /// card/chip/hover fill, `hairline` (0.08) is the 0.5pt stroke
    /// strength (and the stronger fill where a surface sits on
    /// another wash). Both ride `.primary`, so they follow light /
    /// dark and every theme without a hardcoded colour. The three
    /// quaternary fills are the same idea one hierarchy step down:
    /// `mutedFill` (0.4) for a quiet card background,
    /// `placeholderFill` (0.5) for artwork/skeleton placeholders,
    /// `controlFill` (0.6) for small circular icon controls.
    enum Surface {
        static let wash = Color.primary.opacity(0.06)
        static let hairline = Color.primary.opacity(0.08)
        /// Stronger stroke for surfaces on artwork/scrims (0.12).
        static let hairlineStrong = Color.primary.opacity(0.12)
        static let mutedFill = AnyShapeStyle(.quaternary.opacity(0.4))
        static let placeholderFill = AnyShapeStyle(.quaternary.opacity(0.5))
        static let controlFill = AnyShapeStyle(.quaternary.opacity(0.6))
        /// Dark scrim capsule behind white glyphs/text on artwork
        /// (platform corner mark, play-count badge): black at 0.45,
        /// the one value both badges already used.
        static let scrim = Color.black.opacity(0.45)
        /// Resting fill of a grouped card on the page background:
        /// a whisper above `wash`, so the card reads as a surface
        /// in light mode too (the old white-at-0.075 fill vanished
        /// on white). Rides `.primary`, so every theme and both
        /// schemes follow without a hardcoded colour.
        static let cardFill = Color.primary.opacity(0.045)
        /// Top-edge highlight of a glass surface: white fading out
        /// over the first third, the light catching the rim. Used
        /// as a gradient stroke, never as a fill.
        static var glassRim: LinearGradient {
            LinearGradient(
                colors: [Color.white.opacity(0.38), Color.white.opacity(0.06),
                         Color.primary.opacity(0.05)],
                startPoint: .top, endPoint: .bottom)
        }
        /// Accent wash behind the currently playing row: a soft
        /// leading-to-trailing falloff instead of a flat block.
        static var currentRowWash: LinearGradient {
            LinearGradient(
                colors: [Theme.accent.opacity(0.11), Theme.accent.opacity(0.035)],
                startPoint: .leading, endPoint: .trailing)
        }
        /// Settings grouped-card face, round 2 leg 4: the same
        /// top-light falloff as `glassRim`, as a fill over the
        /// material in `settingsGlassRow()` — a grouped Form section
        /// reads as one frosted card instead of rows floating on
        /// the wallpaper. Rides `.primary`/white, so every theme
        /// and both schemes follow.
        static var settingsGlassFill: LinearGradient {
            LinearGradient(
                colors: [Color.white.opacity(0.10), Color.primary.opacity(0.035),
                         Color.primary.opacity(0.015)],
                startPoint: .top, endPoint: .bottom)
        }
        /// Glass disc face on a dark (artwork) surface: white
        /// falling off top-to-bottom, the player round buttons'
        /// resting fill (selected keeps `OnDarkSelection.fill`).
        static var onDarkGlassFill: LinearGradient {
            LinearGradient(
                colors: [Color.white.opacity(0.16), Color.white.opacity(0.07)],
                startPoint: .top, endPoint: .bottom)
        }
    }

    /// White text on dark artwork/scrim surfaces, in four tiers.
    /// Call sites used to pick from twenty-odd white opacities
    /// (0.3...0.95) for the same four roles; each tier keeps the
    /// dominant value of its cluster: `primary` 0.9 (titles),
    /// `secondary` 0.8 (artist / metadata lines), `tertiary` 0.6
    /// (captions, inactive lyric lines), `quaternary` 0.45
    /// (placeholders, timestamps). `faint` 0.32 is the floor for
    /// decorative glyphs that must stay behind the text.
    enum OnDark {
        static let primary = Color.white.opacity(0.9)
        static let secondary = Color.white.opacity(0.8)
        static let tertiary = Color.white.opacity(0.6)
        static let quaternary = Color.white.opacity(0.45)
        static let faint = Color.white.opacity(0.32)
    }

    /// The one selected state on a dark (artwork) surface: a white
    /// capsule at 0.85 with near-black glyphs. The player used to
    /// spell this three ways — 0.85 (page selector / utility
    /// capsules), 0.7 (queue mode buttons) and 0.16-0.25 (panel
    /// buttons, comment switches, liked roam) — so the same
    /// "selected" read at three strengths on one page. `restingFill`
    /// / `trackFill` are the unselected capsule and the segmented
    /// track behind a selected capsule; `stroke` is their hairline.
    enum OnDarkSelection {
        static let fill = Color.white.opacity(0.85)
        static let foreground = Color.black.opacity(0.8)
        static let restingFill = Color.white.opacity(0.1)
        static let trackFill = Color.white.opacity(0.1)
        static let stroke = Color.white.opacity(0.14)
    }

    /// Accent gradient for prominent buttons. Exact default colors while
    /// no custom accent is set; derived ends for a custom accent.
    static var accentGradient: LinearGradient {
        LinearGradient(
            colors: [
                SettingsManager.hasStoredCustomAccent
                    ? accent.lighter(by: 0.08) : defaultAccentLight,
                accentDeep,
            ],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
    }

    /// One-tap accent presets for 设置 → 外观 → 强调色. No purple.
    static let accentPresets: [(name: String, hex: String)] = [
        ("默认红", defaultAccentHex),
        ("橙", "F97316"),
        ("绿", "22C55E"),
        ("蓝", "0EA5E9"),
        ("粉", "EC4899"),
    ]

    /// Corner scale, round 2: every tier one step rounder, in line
    /// with the concentric corners of the current system chrome —
    /// a 160pt cover at 8pt read as a hard rectangle next to the
    /// floating glass bars. `standard` (rows, fields) stays 8pt:
    /// dense lists keep their tighter rhythm.
    enum Radius {
        static let badge: CGFloat = 5
        static let small: CGFloat = 6
        static let standard: CGFloat = 8
        static let medium: CGFloat = 10
        static let large: CGFloat = 14
        /// Wide-header artwork (detail headers); cover cards use
        /// `cover` (10) and player artwork stays `large` (14).
        static let detail: CGFloat = 18
        static let panel: CGFloat = 24
        /// Sheet corner, round 2 leg 4: one radius for every
        /// sheet (comments, queue, pickers) — a step rounder
        /// than `panel`, concentric with the floating bars.
        static let sheet: CGFloat = 28
        /// The one cover-artwork radius for cards and rows: 10pt
        /// (= `medium`). Every card/row cover reads this token.
        /// Hero artwork (detail headers, FM, the player) keeps
        /// `detail`/`large` — that is the wide-header tier, not
        /// the cover-card tier.
        static let cover: CGFloat = medium
    }

    /// Shared spacing rhythm. Safe-area clearance and
    /// optical corrections live with their owning component rather than
    /// being rounded to this scale.
    enum Spacing {
        static let micro: CGFloat = 2
        static let tight: CGFloat = 4
        static let small: CGFloat = 8
        static let control: CGFloat = 12
        static let component: CGFloat = 16
        static let group: CGFloat = 24
        static let section: CGFloat = 20
    }

    /// Type roles. iOS follows Dynamic Type; desktop
    /// keeps a denser reading rhythm.
    enum Typography {
        #if os(iOS)
        static let pageTitle: Font = .largeTitle.bold()
        static let sectionTitle: Font = .title2.bold()
        static let detailTitle: Font = .title2.bold()
        /// Detail-header hero title (22pt): playlist / album / artist
        /// headers only. `detailTitle` stays 22pt — it is shared with
        /// the 我的 profile nickname and the FM song title, which must
        /// not grow with the header. Never `.largeTitle` (34pt): it
        /// would collide with the navigation large title.
        static let detailHeroTitle: Font = .title2.bold()
        static let cardTitle: Font = .headline
        static let body: Font = .body
        /// Track/song titles in rows, queue and player lists: 17pt
        /// semibold on iOS (chen 2026-12-01: 歌名 17 半粗). Was
        /// `.medium` — the token lagged the decision; the 14 call
        /// sites are all track names (one reuse: the commenter name
        /// in SongCommentsView, which reads fine semibold too).
        static let trackTitle: Font = .body.weight(.semibold)
        /// Artist name under a circular ArtistCard: 15pt medium.
        /// Deliberately not `secondary` (15pt regular) — the name
        /// carries more weight than the artist line under a song.
        static let artistName: Font = .system(size: 15, weight: .medium)
        static let secondary: Font = .subheadline
        static let caption: Font = .footnote
        static let badge: Font = .caption2.weight(.medium)
        #else
        static let pageTitle: Font = .system(size: 28, weight: .bold)
        static let sectionTitle: Font = .system(size: 22, weight: .bold)
        static let detailTitle: Font = .system(size: 22, weight: .bold)
        /// Detail-header hero title, 22pt — see the iOS branch note:
        /// headers only, `detailTitle` stays 22pt.
        static let detailHeroTitle: Font = .system(size: 22, weight: .bold)
        static let cardTitle: Font = .system(size: 15, weight: .semibold)
        static let body: Font = .system(size: 13)
        /// Track/song titles: semibold on macOS too — same role as the
        /// iOS branch (chen 2026-12-01: 歌名半粗); only the size is
        /// denser (13pt vs 17pt).
        static let trackTitle: Font = .system(size: 13, weight: .semibold)
        /// Artist name under a circular ArtistCard: 15pt medium
        /// (same value as iOS — the card is platform-independent).
        static let artistName: Font = .system(size: 15, weight: .medium)
        static let secondary: Font = .system(size: 12)
        static let caption: Font = .system(size: 11)
        static let badge: Font = .system(size: 10, weight: .medium)
        #endif

        /// Now-playing song title, every mode (immersive / classic /
        /// vinyl / minimal / apple / landscape): title3 semibold.
        /// Modes used to mix title3 bold, title3 semibold and the
        /// 17pt track title for the same line.
        static let playerTitle: Font = .title3.weight(.semibold)
        /// Now-playing artist line under the title, every mode:
        /// subheadline medium. Apple mode used title3 here, minimal
        /// the plain secondary tier.
        static let playerArtist: Font = .subheadline.weight(.medium)
        /// Small overline above a hero title (chart name, report
        /// period): caption semibold, tracked out at the call site.
        static let eyebrow: Font = .caption.weight(.semibold)
        /// Centred empty/error title: one tier above the card
        /// title, so the state reads as a page moment, not a row.
        static let emptyTitle: Font = .title3.weight(.semibold)
        /// Big tabular figures (report totals, counts): rounded
        /// digits at title size, monospaced so columns align.
        static let heroNumber: Font = .system(.title, design: .rounded).weight(.bold).monospacedDigit()
        /// Inline figures (durations, play counts, like counts):
        /// tabular digits so values never jitter as they change.
        static let numericBadge: Font = badge.weight(.semibold).monospacedDigit()
        /// Chart rank numerals: rounded design, tabular, one tier.
        static let rankNumber: Font = .system(.body, design: .rounded).weight(.semibold).monospacedDigit()

        /// Lyric main line (standing scale): 28 semibold while sung, 22
        /// regular otherwise. One source of truth for the three full-size
        /// lyric lists (classic, immersive, landscape karaoke); the
        /// minimal column uses its own smaller scale (20/17) by design.
        static let lyricMainActiveSize: CGFloat = 28
        static let lyricMainActiveWeight: Font.Weight = .semibold
        static let lyricMainInactiveSize: CGFloat = 22
        static let lyricMainInactiveWeight: Font.Weight = .regular
    }

    /// Shadow scale. `card` is the one card shadow: every card,
    /// banner and shelf surface that used to spell out its own
    /// black-opacity/radius/y combination now reads this level.
    /// `elevated` is the denser shadow from PlayOverlayButton;
    /// `text` / `textStrong` are the legibility shadows under white
    /// text on artwork (feature cards, desktop lyrics).
    enum Shadow {
        struct Level {
            let color: Color
            let radius: CGFloat
            let x: CGFloat
            let y: CGFloat
        }
        static let card = Level(color: .black.opacity(0.14), radius: 18, x: 0, y: 8)
        static let elevated = Level(color: .black.opacity(0.34), radius: 10, x: 0, y: 4)
        /// Floating chrome shadow (mini player bar, tab bar): deeper
        /// than `card`, so the floating chrome lifts off the page.
        static let floating = Level(color: .black.opacity(0.18), radius: 24, x: 0, y: 10)
        /// Accent glow under the gradient play capsule (DetailPlayButton
        /// and the compact full-width play button): accent at 0.3,
        /// radius 14, y 6 — the values both call sites actually used
        /// (the token used to say 6/2 while both sites overrode it).
        static var accent: Level {
            Level(color: Theme.accent.opacity(0.3), radius: 14, x: 0, y: 6)
        }
        /// The same glow in a cover colour, for a button filled
        /// with that colour: the halo matches the fill instead of
        /// staying accent-red under a differently coloured capsule.
        static func glow(_ color: Color) -> Level {
            Level(color: color.opacity(0.3), radius: 14, x: 0, y: 6)
        }
        /// Text legibility shadow on artwork: black at 0.4, radius 2,
        /// y 1 (feature-card titles, daily-songs header).
        static let text = Level(color: .black.opacity(0.4), radius: 2, x: 0, y: 1)
        /// Stronger text shadow for text over arbitrary backgrounds
        /// (desktop lyrics): black at 0.5, radius 3, y 1.
        static let textStrong = Level(color: .black.opacity(0.5), radius: 3, x: 0, y: 1)
        /// Cover-card shadow: tighter than `card` so a shelf of
        /// covers lifts as one plane instead of 12 separate blobs.
        static let cover = Level(color: .black.opacity(0.16), radius: 12, x: 0, y: 6)
        /// Shadow under the wide detail header's artwork (DetailWideHeader):
        /// black at 0.26, radius 28, y 16 (round 2 softened it).
        static let heroCover = Level(color: .black.opacity(0.26), radius: 28, x: 0, y: 16)
    }

    enum Layout {
        static let contentInset: CGFloat = 24
        /// Bottom padding of a browsing page's scroll content:
        /// `contentInset` minus one `Spacing.small` step (16pt).
        /// Pages used to spell `contentInset - 8` at every call site.
        static var pageBottomPadding: CGFloat { contentInset - Spacing.small }
        /// Width of the leading/trailing spacer inside a chip shelf
        /// whose stack spacing is `Spacing.small`, so the first chip
        /// lands on `contentInset`.
        static var shelfEdgeSpacer: CGFloat { contentInset - Spacing.small }
        /// Minimum touch target (iOS HIG): small icon buttons and
        /// chips expand their hit area to this without growing the
        /// visible glyph or capsule. See `View.minTouchTarget()`.
        static let minTouchTarget: CGFloat = 44
        /// Height of the small capsule buttons in list headers
        /// (导入 / 最近播放 / 下载任务 / 播放全部 …): one height
        /// whether the capsule is quiet or accent-filled, so a row
        /// of them never steps. The labels are caption tier; the
        /// height is stated, not derived from vertical padding
        /// (which used to mix 6 and 8 on the same page).
        static let capsuleButtonHeight: CGFloat = 32
        /// Cover size in a track row (TrackRow): local rows align
        /// to it instead of their old 44pt tile.
        static let trackArtworkSize: CGFloat = 52
        /// Cover size in a queue row, every queue presentation
        /// (in-player, sheet, mac panel): the in-player row's 48pt.
        static let queueArtworkSize: CGFloat = 48
        /// Artist shelf row when the card carries a subtitle line
        /// under the name (aggregate library): the plain artist
        /// reserve plus the caption line and its gap.
        static var artistShelfWithSubtitleHeight: CGFloat {
            artistShelfHeight + Spacing.group
        }

        /// Now-playing horizontal rhythm, shared by every mode:
        /// one content inset, one round-button diameter, one plain
        /// action slot. Modes differ in layout only — the title /
        /// artist / favourite / more sizes come from here and
        /// `Typography.playerTitle` / `playerArtist`.
        enum Player {
            static var horizontalInset: CGFloat { Theme.Layout.contentInset }
            /// Diameter of a filled round button on the player
            /// (favourite / more / collapse / page selector).
            static let roundButtonSize: CGFloat = 40
            static let roundGlyphSize: CGFloat = 17
            /// Slot of a plain (no disc) player action — apple and
            /// minimal modes draw favourite / more without a disc,
            /// in the same 44pt slot at the same glyph size.
            static let actionSize: CGFloat = 44
            static let actionGlyphSize: CGFloat = 20
        }
        /// Horizontal padding inside a track row (TrackRow). Row-based
        /// shelves (charts, song columns) inset their scroll track by
        /// `trackListInset`, so the row artwork lands on `contentInset` —
        /// the same line as the section titles and the cover cards —
        /// instead of 10pt to its right.
        static let trackRowHorizontalInset: CGFloat = 10
        static var trackListInset: CGFloat { contentInset - trackRowHorizontalInset }
        /// Vertical breathing room inside a shelf's scroll view, so hover
        /// shadows and press scale never clip (see SectionShelfScroll).
        static let shelfVerticalBreathing: CGFloat = 10
        static let cardSize: CGFloat = 160
        /// One width for every horizontal song-list column (home, discovery,
        /// aggregate home): 86% of the available width with a 240pt floor,
        /// so the next column always peeks in. HAo's own value — the
        /// formula used to be inlined at three call sites.
        static func songShelfColumnWidth(availableWidth: CGFloat) -> CGFloat {
            max(240, (availableWidth - contentInset * 2) * 0.86)
        }
        static func fittedShelfCardSize(availableWidth: CGFloat, leadingInset: CGFloat, spacing: CGFloat = 16) -> CGFloat {
            let usableWidth = availableWidth - leadingInset - spacing
            // A zero-width proposal while the split view is resizing still needs one 1pt card.
            let visibleCount = max(1, Int(ceil((usableWidth + spacing) / (cardSize + spacing))))
            return max(1, (usableWidth - CGFloat(visibleCount - 1) * spacing) / CGFloat(visibleCount))
        }
        #if os(iOS)
        /// Row height for a shelf of cover cards: artwork, one line of title
        /// and one of subtitle. Shelf titles are single-line on iOS
        /// (`shelfTitleLineLimit`), so the row carries no slack below them.
        static let coverShelfHeight: CGFloat = 222
        /// Height of the text under a cover card: 10pt gap + headline title
        /// line (~22pt) + 10pt gap + subheadline subtitle line (~20pt).
        /// Mirrors CoverCardBody's VStack (round 2 widened both gaps
        /// from 8 to 10). Re-derived in Phase 2a when the card
        /// title/subtitle moved onto Typography.cardTitle/.secondary
        /// (was 46 for 13pt/11pt text). Shelves whose cards use a fitted size
        /// (smaller than `cardSize`) must size their rows from
        /// `size + coverCardTextHeight`, not from `coverShelfHeight` —
        /// otherwise the shelf reserves ~110pt of empty space on a phone
        /// (chen 2026-11-27: 新碟上架 below its cards was all blank).
        static let coverCardTextHeight: CGFloat = 62
        /// Row height for a shelf of artist cards: circular artwork, one name.
        static let artistShelfHeight: CGFloat = 160
        static let shelfTitleLineLimit = 1
        /// Top inset of a browsing page; the large navigation title already
        /// separates it from the status bar.
        static let pageTopPadding: CGFloat = 4
        #else
        /// Row height for a shelf of cover cards: artwork, then up to two lines
        /// of title and one of subtitle.
        static let coverShelfHeight: CGFloat = 230
        /// Height of the text under a cover card on macOS: 10pt gap +
        /// two title lines (~19pt each at 15pt semibold) + 10pt gap +
        /// one subtitle line (~14pt at 11pt). Derived from the shelf
        /// reserve, not guessed: `coverShelfHeight` (230) − `cardSize`
        /// (160) = 70 for this same stack — the two-row 新碟上架 shelf
        /// sizes itself from this token, so it must match the single-row
        /// reserve on the same platform.
        static let coverCardTextHeight: CGFloat = 70
        /// Row height for a shelf of artist cards: circular artwork, one name.
        static let artistShelfHeight: CGFloat = 196
        static let shelfTitleLineLimit = 2
        static let pageTopPadding: CGFloat = contentInset - Spacing.small
        #endif
        /// Row height for a shelf of large (160pt) artist cards, as on
        /// home / aggregate home: 160pt artwork + 10pt gap + one name
        /// line = 190pt on iOS. `artistShelfHeight` (160pt iOS) fits
        /// only the 128pt cells Search / artist detail use — reserving
        /// it for 160pt cards overflowed the row by 30pt. macOS keeps
        /// its 196pt reserve.
        #if os(iOS)
        static let largeArtistShelfHeight: CGFloat = 190
        #else
        static var largeArtistShelfHeight: CGFloat { artistShelfHeight }
        #endif
        /// Qishui listening-scene tile, the whole tile including its
        /// 12pt inner padding: 120x88 on the Qishui home and in the
        /// aggregate home's scene shelf alike. (Both used to frame the
        /// content at 120x88 and then add the padding outside it, so
        /// the tile actually rendered 144x112.)
        static let sceneTileWidth: CGFloat = 120
        static let sceneTileHeight: CGFloat = 88
        static let sidebarWidth: CGFloat = 220
        static let playerBarHeight: CGFloat = 56
        /// Gap between the floating player bar and the window's bottom edge.
        /// Must match the bar's own `.padding(.bottom,)` in PlayerBar.
        static let playerBarBottomMargin: CGFloat = 16
        /// Bottom inset pages need so scrolled content clears the floating bar.
        static var playerChromeClearance: CGFloat { playerBarHeight + playerBarBottomMargin }
        /// Extra breathing margin for scrollable content clearing chrome.
        static let scrollBreathingMargin: CGFloat = 8
        /// Padding around centred empty/error states (ErrorStateView,
        /// LibrarySectionView empty top). Phase 2a token, value 40.
        static let emptyStateInset: CGFloat = 40
        /// Icon size of the centred empty/error states (ErrorStateView,
        /// EmptyStateView): 40pt. One token so the two never drift.
        static let emptyStateIconSize: CGFloat = 40
        /// Vertical padding of the centred empty states (Explore /
        /// aggregate home / podcast home): 56pt. One token so the eight
        /// call sites never drift (2026-12-06 visual leg).
        static let emptyStateVerticalPadding: CGFloat = 56
        /// Diameter of the shared 56pt account avatar (HomeGreetingHeader,
        /// AccountAvatarImage, PageTitleHeader). Distinct from
        /// `playerBarHeight` (also 56) — that is the player bar, not
        /// an avatar; the two must never be merged into one constant.
        static let avatarSize: CGFloat = 56
        /// Diameter of the profile avatar (2026-12-06 visual leg): the
        /// 我的 account card, the Settings account rows, and the 个人主页
        /// hero all use 72pt — the profile page used to use 96pt, the only
        /// outlier. Distinct from the 56pt title-row avatar above.
        static let profileAvatarSize: CGFloat = 72

        /// Vertical gap between the sections of a browsing page, and between a
        /// section header and its cards. iOS 32pt; macOS 36pt —
        /// round 2 opened the rhythm one step so sections breathe
        /// instead of stacking.
        #if os(iOS)
        static let sectionSpacing: CGFloat = 32
        static let sectionHeaderSpacing: CGFloat = 12
        #else
        static let sectionSpacing: CGFloat = 36
        static let sectionHeaderSpacing: CGFloat = 14
        #endif

        #if os(iOS)
        enum FloatingChrome {
            /// Total height of GlassTabBar: 56pt content + 2 * 4pt inset.
            static let tabBarHeight: CGFloat = 64
            /// Size of the tab bar's filled icons (2026-12-06 visual leg):
            /// 23pt semibold, sharing one colour with the 10pt label.
            static let tabBarIconSize: CGFloat = 23
            /// Total height of legacy mini player bar: 44pt button + 2 * 4pt vertical padding.
            static let miniPlayerHeight: CGFloat = 52
            /// Spacing between mini player and tab bar in customTabInterface.
            static let barSpacing: CGFloat = 8
            /// Bottom padding under the tab bar.
            static let bottomMargin: CGFloat = 6
            /// Breathing margin ensuring content clears above the floating bars.
            static let extraPadding: CGFloat = 12

            /// Clearance needed when only the tab bar is visible.
            static var tabBarClearance: CGFloat {
                tabBarHeight + bottomMargin + extraPadding
            }

            /// Clearance needed when both mini player and tab bar are visible.
            static var fullChromeClearance: CGFloat {
                miniPlayerHeight + barSpacing + tabBarHeight + bottomMargin + extraPadding
            }
        }
        #endif
        static let minWindowWidth: CGFloat = 1020
        static let minWindowHeight: CGFloat = 640
        static let defaultWindowWidth: CGFloat = 1200
        static let defaultWindowHeight: CGFloat = 780
    }
}

/// Motion tokens, round 2: `quick` for feedback, `press` for
/// fingertip scale, `spring` for movement, `fade` for cross-fades.
/// Nothing bounces; everything settles.
enum AppAnimation {
    static let quick = Animation.easeOut(duration: 0.18)
    /// Movement spring: slower and better damped than round 1
    /// (0.35/0.7 bounced); 0.42/0.82 settles like system chrome.
    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)
    /// Press feedback: fast in, no overshoot.
    static let press = Animation.spring(response: 0.28, dampingFraction: 0.72)
    /// Cross-fades (artwork swaps, state changes).
    static let fade = Animation.easeInOut(duration: 0.25)

    static let staggerDelay = 0.035
    static let maxStaggerDelay = 0.4

    static func stagger(for index: Int) -> Double {
        min(Double(index) * staggerDelay, maxStaggerDelay)
    }
}

extension View {
    /// Applies one `Theme.Shadow.Level` — the short spelling of the
    /// four-argument `.shadow(color:radius:x:y:)` every card used to
    /// repeat inline.
    func themeShadow(_ level: Theme.Shadow.Level) -> some View {
        shadow(color: level.color, radius: level.radius, x: level.x, y: level.y)
    }

    /// Expands the hit area to the 44pt minimum touch target without
    /// changing the visible size: apply AFTER the background/capsule
    /// so only the frame and content shape grow. iOS only — macOS
    /// pointer targets keep their dense layout.
    @ViewBuilder
    func minTouchTarget() -> some View {
        #if os(iOS)
        frame(minWidth: Theme.Layout.minTouchTarget,
              minHeight: Theme.Layout.minTouchTarget)
            .contentShape(Rectangle())
        #else
        self
        #endif
    }

    /// Same 44pt hit area for a button whose layout slot cannot
    /// grow (a 24pt row action between the title and the duration):
    /// pad out to the target, take the content shape there, then
    /// pad back so the layout size is unchanged. `current` is the
    /// button's visible square size.
    @ViewBuilder
    func expandedHitArea(current: CGFloat) -> some View {
        #if os(iOS)
        let inset = max(0, (Theme.Layout.minTouchTarget - current) / 2)
        padding(inset)
            .contentShape(Rectangle())
            .padding(-inset)
        #else
        self
        #endif
    }

    /// `scrollClipDisabled` is iOS 17 / macOS 14; older systems clip normally.
    @ViewBuilder
    func compatScrollClipDisabled() -> some View {
        if #available(iOS 17.0, macOS 14.0, *) { scrollClipDisabled() } else { self }
    }

    /// Hides the toolbar background; `toolbarBackgroundVisibility` is
    /// macOS 15+/iOS 18+, so iOS 17 falls back to `toolbarBackground`.
    @ViewBuilder
    func compatHiddenToolbarBackground() -> some View {
        #if os(macOS)
        toolbarBackgroundVisibility(.hidden, for: .automatic)
        #else
        if #available(iOS 18.0, *) {
            toolbarBackgroundVisibility(.hidden, for: .automatic)
        } else {
            toolbarBackground(.hidden, for: .navigationBar)
        }
        #endif
    }

    /// Glass background with a graceful material fallback on macOS 15.
    @ViewBuilder
    func compatGlass(interactive: Bool = false, in shape: some Shape) -> some View {
        #if os(macOS)
        if #available(macOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Theme.Surface.hairline, lineWidth: 0.5))
        }
        #elseif os(iOS)
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? .regular.interactive() : .regular, in: shape)
        } else {
            self.background(.ultraThinMaterial, in: shape)
                .overlay(shape.stroke(Theme.Surface.hairline, lineWidth: 0.5))
        }
        #else
        self.background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(Theme.Surface.hairline, lineWidth: 0.5))
        #endif
    }

    /// The one cover-artwork treatment: continuous clip, a top
    /// rim of light and the cover shadow. Every card/row cover
    /// used to spell clip + stroke + shadow inline and the three
    /// drifted; callers keep their frame and overlays (badges sit
    /// above this, outside the clip).
    func haoCoverTreatment(cornerRadius: CGFloat = Theme.Radius.cover) -> some View {
        clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
            )
            .themeShadow(Theme.Shadow.cover)
    }

    /// Settings grouped-card glass, round 2 leg 4: frosted
    /// material under the top-light fill, as the row background
    /// of a grouped Form section. The Form clips the section's
    /// outer corners, so the rows together read as one glass
    /// card over the wallpaper instead of transparent rows.
    /// Sections that carry their own cards (account banners)
    /// keep a clear row background — glass under a card would
    /// double the surface.
    func settingsGlassRow() -> some View {
        listRowBackground(
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                Rectangle().fill(Theme.Surface.settingsGlassFill)
            }
        )
    }
}

/// Graded haptics, one entry point for the whole app. Levels:
/// track change = light tap, favorite = medium, long-press menu =
/// medium, scrub tick = selection click, success = notification.
/// Reduce Motion silences every level; the system haptics setting
/// is honored by the generators themselves. No-op off iOS.
enum Haptics {
    static func trackChange() { impact(medium: false) }
    static func favorite() { impact(medium: true) }
    static func longPressMenu() { impact(medium: true) }
    static func selection() {
        #if os(iOS)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
    }
    static func success() {
        #if os(iOS)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif
    }
    private static func impact(medium: Bool) {
        #if os(iOS)
        guard !UIAccessibility.isReduceMotionEnabled else { return }
        UIImpactFeedbackGenerator(style: medium ? .medium : .light).impactOccurred()
        #endif
    }
}

extension View {
    /// Medium tap when a long press lands, matching the moment a
    /// context menu opens. Simultaneous, so the menu gesture and
    /// scrolling keep working exactly as before.
    func longPressMenuHaptic() -> some View {
        simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5)
                .onEnded { _ in Haptics.longPressMenu() }
        )
    }
}
