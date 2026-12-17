import Network
import SwiftUI

enum AudioQuality: String, CaseIterable, Identifiable {
    case standard
    case higher
    case exhigh
    case lossless
    case hires

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return String(localized: "标准")
        case .higher: return String(localized: "较高")
        case .exhigh: return String(localized: "极高")
        case .lossless: return String(localized: "无损")
        case .hires: return "Hi-Res"
        }
    }

    var badge: String {
        switch self {
        case .standard: return String(localized: "标准")
        case .higher: return String(localized: "较高")
        case .exhigh: return String(localized: "极高")
        case .lossless: return String(localized: "无损")
        case .hires: return String(localized: "高解析")
        }
    }

    /// The tier's position in the quality order, standard first. The
    /// source pickers rank measured tiers by this, never by a label.
    var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}

extension AudioQuality: Comparable {
    static func < (lhs: AudioQuality, rhs: AudioQuality) -> Bool { lhs.rank < rhs.rank }
}

enum DownloadQuality: String, CaseIterable, Identifiable {
    case followPlayback
    case standard
    case higher
    case exhigh
    case lossless
    case hires

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .followPlayback: return String(localized: "跟随播放音质")
        case .standard: return AudioQuality.standard.displayName
        case .higher: return AudioQuality.higher.displayName
        case .exhigh: return AudioQuality.exhigh.displayName
        case .lossless: return AudioQuality.lossless.displayName
        case .hires: return AudioQuality.hires.displayName
        }
    }

    /// The fixed tier this case downloads at, or nil when the download
    /// follows the playback quality. The download ceiling is Hi-Res;
    /// every playback tier up to it can be picked as a fixed choice.
    var fixedQuality: AudioQuality? {
        switch self {
        case .followPlayback: return nil
        case .standard: return .standard
        case .higher: return .higher
        case .exhigh: return .exhigh
        case .lossless: return .lossless
        case .hires: return .hires
        }
    }

    /// The tiers a one-off download choice can pick: every case except
    /// "follow playback", which is a setting, not a tier to download at.
    static var fixedChoices: [DownloadQuality] { allCases.filter { $0 != .followPlayback } }
}

enum AppAppearance: String, CaseIterable, Identifiable {
    case auto, light, dark

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return String(localized: "跟随系统")
        case .light: return String(localized: "浅色")
        case .dark: return String(localized: "深色")
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .auto: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// What to show above Japanese lyrics.
enum LyricsAnnotation: String, CaseIterable, Identifiable {
    case off
    case romaji
    case furigana

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return String(localized: "关闭")
        case .romaji: return String(localized: "罗马音")
        case .furigana: return String(localized: "汉字读音")
        }
    }
}

/// Simplified/traditional conversion for lyric text, like the
/// big platforms' built-in toggle. Display only; the cached
/// lyrics keep their original script.
enum LyricScript: String, CaseIterable, Identifiable {
    case original
    case simplified
    case traditional

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .original: return String(localized: "原文")
        case .simplified: return String(localized: "简体")
        case .traditional: return String(localized: "繁體")
        }
    }

    var next: LyricScript {
        switch self {
        case .original: return .simplified
        case .simplified: return .traditional
        case .traditional: return .original
        }
    }
}

extension LyricLine {
    /// The line as every output shows it — player page, island,
    /// lock screen, notification, floating window, desktop box,
    /// share card. Conversion lives here, at the output layer, so
    /// no surface can show the original script while another shows
    /// the converted one. The stored line keeps its own script.
    @MainActor var displayText: String {
        text.lyricConverted(to: SettingsManager.shared.lyricScript)
    }

    /// The translation under the same rule as `displayText`.
    @MainActor var displayTranslation: String? {
        translation?.lyricConverted(to: SettingsManager.shared.lyricScript)
    }
}

extension LyricWord {
    /// One word as the word-level renderers show it, under the
    /// same output rule as `LyricLine.displayText`.
    @MainActor var displayText: String {
        text.lyricConverted(to: SettingsManager.shared.lyricScript)
    }
}

extension String {
    /// This lyric text in the chosen script. Character count is
    /// preserved by the system transform, so word timings and
    /// karaoke alphas stay aligned.
    func lyricConverted(to script: LyricScript) -> String {
        switch script {
        case .original: return self
        case .simplified:
            return applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? self
        case .traditional:
            return applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? self
        }
    }
}

/// Lyric presentation style (batch leg A, 2026-12-06). All five are our
/// own implementations: the TextPV templates are original designs; the
/// Apple Music motion is our own spring/stagger curve.
enum LyricStyle: String, CaseIterable, Identifiable {
    /// The distance-graded list as shipped.
    case classic
    /// Staggered rows + glow (Apple Music-style motion).
    case appleMusic
    /// Big per-character typeset lyrics (own templates).
    case textPV
    /// Staggered long/short-line layout (EVA-style).
    case eva
    /// Full-screen oversized lyrics (skyline-style).
    case skyline

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .classic: return String(localized: "经典")
        case .appleMusic: return String(localized: "动效歌词")
        case .textPV: return String(localized: "文字 PV")
        case .eva: return String(localized: "EVA 排版")
        case .skyline: return String(localized: "天际大字")
        }
    }
}

/// Lyric rendering backend (batch leg A opt 7). `native` is the display-link
/// karaoke wipe as shipped; `melismaStyle` is our in-house word-level
/// renderer with word-level behaviours (word highlight, readable while
/// paused, tap-to-jump with row follow). No
/// external package is vendored — the project has no SPM setup, so the
/// backend is built in rather than fetched at build time.
enum LyricRenderer: String, CaseIterable, Identifiable {
    case native
    case melismaStyle

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .native: return String(localized: "原生")
        case .melismaStyle: return String(localized: "逐字渲染")
        }
    }
}

/// Player backdrop render quality (batch leg A opt 1). `auto` follows the
/// device state: low-power mode or a serious/critical thermal state drops
/// the render to `low` until conditions ease.
enum BackdropQuality: String, CaseIterable, Identifiable {
    case auto
    case high
    case standard
    case low

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return String(localized: "自动")
        case .high: return String(localized: "高")
        case .standard: return String(localized: "标准")
        case .low: return String(localized: "低")
        }
    }
}

public enum NowPlayingMode: String, CaseIterable, Identifiable {
    case vinyl
    case classic
    case immersive
    case apple
    case minimal
    /// 播放器皮肤：声光（封面光晕 + 同心光环）与信笺（纸面横线 + 邮票），
    /// 布局沿用沉浸模式，只换背景皮肤层，歌词逐帧渲染不动。
    case soundLight
    case letter

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .vinyl: return String(localized: "黑胶模式")
        case .classic: return String(localized: "经典模式")
        case .immersive: return String(localized: "沉浸模式")
        case .apple: return String(localized: "苹果模式")
        case .minimal: return String(localized: "简洁模式")
        case .soundLight: return String(localized: "声光模式")
        case .letter: return String(localized: "信笺模式")
        }
    }
}

/// Layout used by the full-width now-playing page — iPhone landscape and
/// iPad — where `NowPlayingMode`'s compact layouts no longer apply. Kept
/// separate so a phone in portrait can stay on 黑胶 while landscape opens on
/// a lyrics-first page.
public enum LandscapeNowPlayingStyle: String, CaseIterable, Identifiable {
    /// Artwork and transport on the left, lyrics on the right (the original
    /// full-width page).
    case classic
    /// Lyrics fill the page, with a small header and a floating transport
    /// capsule at the bottom.
    case immersive

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .classic: return String(localized: "经典双栏")
        case .immersive: return String(localized: "沉浸歌词")
        }
    }
}

@MainActor
final class SettingsManager: ObservableObject {
    static let shared = SettingsManager()

    /// Slider-backed values waiting to reach UserDefaults, by key.
    ///
    /// A slider step used to write UserDefaults synchronously —
    /// a disk-backed plist write per step of a drag, on the main
    /// thread, while the page was also re-rendering. The value
    /// itself still publishes live (wallpaper blur and floating
    /// opacity preview as you drag); only the write waits: it
    /// lands when the drag ends (`flushDeferredSettingsWrites`
    /// from the slider's onEditingChanged) or after 0.8 s of
    /// quiet, whichever comes first. Each entry reads the live
    /// property at flush time, so the last value always wins.
    private var deferredWrites: [String: () -> Void] = [:]
    private var deferredWriteTask: Task<Void, Never>?

    private func deferWrite(key: String, write: @escaping () -> Void) {
        deferredWrites[key] = write
        deferredWriteTask?.cancel()
        deferredWriteTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard let self, !Task.isCancelled else { return }
            flushDeferredSettingsWrites()
        }
    }

    /// Writes every deferred slider value now. Called when a
    /// slider drag ends.
    func flushDeferredSettingsWrites() {
        deferredWriteTask?.cancel()
        deferredWriteTask = nil
        let writes = deferredWrites
        deferredWrites.removeAll()
        for write in writes.values { write() }
    }

    /// Internal rather than private: `AudioCache` reads its own limit straight
    /// from `UserDefaults` before any settings object exists, and must spell
    /// the key the same way.
    enum Keys {
        static let quality = "settings.audioQuality"
        static let wifiQuality = "settings.wifiQuality"
        static let cellularQuality = "settings.cellularQuality"
        static let downloadQuality = "settings.downloadQuality"
        static let appearance = "settings.appearance"
        static let nowPlayingMode = "settings.nowPlayingMode"
        static let rememberedNowPlayingPage = "settings.rememberedNowPlayingPage"
        static let landscapeNowPlayingStyle = "settings.landscapeNowPlayingStyle"
        static let visualizerEnabled = "settings.visualizerEnabled"
        static let visualizerMode = "settings.visualizerMode"
        static let visualizerPosition = "settings.visualizerPosition"
        static let smartPlaylistSort = "settings.smartPlaylistSort"
        static let openAlbumOnArtworkClick = "settings.openAlbumOnArtworkClick"
        static let swipeToComments = "settings.swipeToComments"
        static let showTranslation = "settings.showLyricsTranslation"
        static let showRomaji = "settings.showLyricsRomaji"  // migrated to `annotation`
        static let annotation = "settings.lyricsAnnotation"
        static let lyricScript = "settings.lyricScript"
        static let verbatimLyrics = "settings.verbatimLyrics"
        // Batch leg A (2026-12-06): lyric offset/style/renderer, backdrop
        // quality, auto-cache threshold, similar autoplay, Live Activity /
        // floating / notification lyrics, AirPlay latency compensation,
        // measured-bitrate quality, onboarding seen flag.
        static let lyricOffsetMs = "settings.lyricOffsetMs"
        static let lyricStyle = "settings.lyricStyle"
        static let lyricsFontScale = "settings.lyricsFontScale"
        static let textPVTemplate = "settings.textPVTemplate"
        static let lyricRenderer = "settings.lyricRenderer"
        static let backdropQuality = "settings.backdropQuality"
        static let autoCachePlayThreshold = "settings.autoCachePlayThreshold"
        static let similarAutoplay = "settings.similarAutoplay"
        static let smartShuffle = "settings.smartShuffleEnabled"
        static let albumGapless = "settings.albumGaplessEnabled"
        static let liveActivityLyrics = "settings.liveActivityLyrics"
        static let floatingLyrics = "settings.floatingLyrics"
        static let floatingLyricsOpacity = "settings.floatingLyricsOpacity"
        static let sleepTimerFadeOut = "settings.sleepTimerFadeOut"
        static let notificationLyrics = "settings.notificationLyrics"
        static let airPlayLyricLatency = "settings.airPlayLyricLatency"
        static let smartQualityMeasured = "settings.smartQualityMeasured"
        static let hasSeenOnboarding = "settings.hasSeenOnboarding"
        static let fmMode = "settings.fmMode"
        static let unblock = "settings.enableUnblock"
        static let autoCheckUpdates = "settings.autoCheckUpdates"
        static let desktopLyrics = "settings.showDesktopLyrics"
        static let automix = "settings.automixEnabled"
        #if os(macOS)
        static let menuBarPlayer = "settings.showMenuBarPlayer"
        static let automixTransitions = "settings.automixTransitions"
        static let automixOrder = "settings.automixOrder"
        static let automixStems = "settings.automixStems"
        static let loudnessCompensation = "settings.loudnessCompensation"
        static let audioCacheLimit = "settings.audioCacheLimit"
        static let outputDevice = "settings.outputDeviceUID"
        #endif
        static let desktopLyricsCentered = "settings.desktopLyricsCentered"
        static let mainWindowAmbientBackground = "settings.showMainWindowAmbientBackground"
        static let mainWindowAmbientBackgroundIntensity = "settings.mainWindowAmbientBackgroundIntensity"
        static let wallpaperEnabled = "settings.wallpaperEnabled"
        static let wallpaperCurrent = "settings.wallpaperCurrent"
        static let wallpaperBlur = "settings.wallpaperBlur"
        static let customAccentColor = "settings.customAccentColor"
        static let enableAudioCache = "settings.enableAudioCache"
        static let audioCacheSizeMB = "settings.audioCacheSizeMB"
        static let audioCacheAutomatic = "settings.audioCacheAutomatic"
        static let imageCacheSizeMB = "settings.imageCacheSizeMB"
        #if os(iOS)
        static let soundEffectPreset = "settings.soundEffectPreset"
        static let customEqualizerGains = "settings.customEqualizerGains"
        static let spatialEffect = "settings.spatialEffect"
        static let reverbScene = "settings.reverbScene"
        static let accompanimentEnabled = "settings.accompanimentEnabled"
        static let vocalLevel = "settings.vocalLevel"
        static let aiTuningEnabled = "settings.aiTuningEnabled"
        static let replayGainEnabled = "settings.replayGainEnabled"
        static let dynamicsMode = "settings.dynamicsMode"
        static let mixWithOtherApps = "settings.mixWithOtherApps"
        static let keepNowPlayingAwake = "settings.keepNowPlayingAwake"
        static let motionCoverEnabled = "settings.motionCoverEnabled"
        static let lockScreenMotionCoverEnabled = "settings.lockScreenMotionCoverEnabled"
        static let shakeToRotate = "settings.shakeToRotate"
        static let musicHapticsEnabled = "settings.musicHapticsEnabled"
        static let musicHapticsIntensity = "settings.musicHapticsIntensity"
        #endif
    }

    @Published var audioQuality: AudioQuality {
        didSet { UserDefaults.standard.set(audioQuality.rawValue, forKey: Keys.quality) }
    }

    /// Per-network expected quality: nil follows `audioQuality`.
    @Published var wifiQuality: AudioQuality? {
        didSet { UserDefaults.standard.set(wifiQuality?.rawValue, forKey: Keys.wifiQuality) }
    }
    @Published var cellularQuality: AudioQuality? {
        didSet { UserDefaults.standard.set(cellularQuality?.rawValue, forKey: Keys.cellularQuality) }
    }

    private lazy var pathMonitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: DispatchQueue(label: "quality.path"))
        return monitor
    }()

    /// The tier playback actually requests on the current network:
    /// cellular (expensive path) uses its own tier when set, Wi-Fi
    /// likewise; unset tiers follow the main quality. Takes effect
    /// from the next resolve, never mid-song.
    var effectiveQuality: AudioQuality {
        if pathMonitor.currentPath.isExpensive {
            return cellularQuality ?? audioQuality
        }
        return wifiQuality ?? audioQuality
    }

    /// Which tier a download asks for. `followPlayback` tracks the
    /// playback quality, capped at Hi-Res (the download ceiling — a
    /// Master tier is never offered for downloads).
    @Published var downloadQuality: DownloadQuality {
        didSet { UserDefaults.standard.set(downloadQuality.rawValue, forKey: Keys.downloadQuality) }
    }

    /// The tier a plain download tap (or a bulk download) actually
    /// requests: the fixed choice, or the playback quality capped at
    /// Hi-Res when following. The cap is explicit even though the
    /// playback quality tops out at Hi-Res today, so a future tier
    /// above it cannot leak into downloads.
    var preferredDownloadQuality: AudioQuality {
        guard let fixed = downloadQuality.fixedQuality else {
            let rank = AudioQuality.allCases.map(\.rawValue)
            guard let playback = rank.firstIndex(of: audioQuality.rawValue),
                  let ceiling = rank.firstIndex(of: AudioQuality.hires.rawValue) else { return audioQuality }
            return AudioQuality(rawValue: rank[min(playback, ceiling)]) ?? audioQuality
        }
        return fixed
    }

    static let audioCacheSizeRangeMB = 100...10_000
    static let audioCacheSizeStepMB = 100

    /// Use locally stored audio files before resolving a remote source and
    /// retain completed remote playback for future requests.
    @Published var enableAudioCache: Bool {
        didSet { UserDefaults.standard.set(enableAudioCache, forKey: Keys.enableAudioCache) }
    }

    /// Size the song cache from the device's free space instead of
    /// `audioCacheSizeMB`; see `AutomaticCacheLimit`.
    @Published var audioCacheAutomatic: Bool {
        didSet { UserDefaults.standard.set(audioCacheAutomatic, forKey: Keys.audioCacheAutomatic) }
    }

    static func normalizedAudioCacheSizeMB(_ value: Int) -> Int {
        let boundedValue = min(
            max(value, audioCacheSizeRangeMB.lowerBound),
            audioCacheSizeRangeMB.upperBound
        )
        let distanceFromLowerBound = boundedValue - audioCacheSizeRangeMB.lowerBound
        return audioCacheSizeRangeMB.lowerBound
            + Int((Double(distanceFromLowerBound) / Double(audioCacheSizeStepMB)).rounded())
                * audioCacheSizeStepMB
    }

    @Published var audioCacheSizeMB: Int {
        didSet {
            let normalizedValue = Self.normalizedAudioCacheSizeMB(audioCacheSizeMB)
            guard normalizedValue == audioCacheSizeMB else {
                audioCacheSizeMB = normalizedValue
                return
            }
            UserDefaults.standard.set(audioCacheSizeMB, forKey: Keys.audioCacheSizeMB)
        }
    }

    static let imageCacheSizeRangeMB = 100...5_000
    static let imageCacheSizeStepMB = 100

    static func normalizedImageCacheSizeMB(_ value: Int) -> Int {
        let boundedValue = min(
            max(value, imageCacheSizeRangeMB.lowerBound),
            imageCacheSizeRangeMB.upperBound
        )
        let distanceFromLowerBound = boundedValue - imageCacheSizeRangeMB.lowerBound
        return imageCacheSizeRangeMB.lowerBound
            + Int((Double(distanceFromLowerBound) / Double(imageCacheSizeStepMB)).rounded())
                * imageCacheSizeStepMB
    }

    /// Disk cap for the cover/image cache, in megabytes. Same shape as
    /// the song cache limit: the stored value is the limit the cache is
    /// held to, applied on launch and whenever it changes.
    @Published var imageCacheSizeMB: Int {
        didSet {
            let normalizedValue = Self.normalizedImageCacheSizeMB(imageCacheSizeMB)
            guard normalizedValue == imageCacheSizeMB else {
                imageCacheSizeMB = normalizedValue
                return
            }
            UserDefaults.standard.set(imageCacheSizeMB, forKey: Keys.imageCacheSizeMB)
        }
    }

    @Published var appearance: AppAppearance {
        didSet { UserDefaults.standard.set(appearance.rawValue, forKey: Keys.appearance) }
    }

    /// Custom accent color as a "RRGGBB" hex string, or nil for the default
    /// red (chen 2026-12-02: 设置 → 外观 → 强调色). Changing it re-tints
    /// the whole app at once — Theme.accent reads it live, and this object
    /// re-renders the root when it changes.
    @Published var customAccentHex: String? {
        didSet {
            if let customAccentHex {
                UserDefaults.standard.set(customAccentHex, forKey: Keys.customAccentColor)
            } else {
                UserDefaults.standard.removeObject(forKey: Keys.customAccentColor)
            }
        }
    }

    /// Whether a custom accent is stored. Theme.accentDeep / accentGradient
    /// keep their exact default values while this is false.
    var hasCustomAccent: Bool { customAccentHex != nil }

    /// The stored custom accent hex, readable from nonisolated contexts:
    /// Theme's static accessors cannot touch this @MainActor class's
    /// instance state (Bitrise primary #74: "main actor-isolated property
    /// can't be used from a nonisolated context"). UserDefaults is
    /// thread-safe, and the @Published property above is the reactive copy
    /// — both read the same key, so they never disagree.
    nonisolated static var storedCustomAccentHex: String? {
        UserDefaults.standard.string(forKey: Keys.customAccentColor)
    }

    /// Nonisolated mirror of `hasCustomAccent`, for Theme's static accessors.
    nonisolated static var hasStoredCustomAccent: Bool { storedCustomAccentHex != nil }

    /// The resolved accent color: the custom one, or the default red.
    var accentColor: Color { Theme.resolveAccent(customHex: customAccentHex) }

    @Published var nowPlayingMode: NowPlayingMode {
        didSet { UserDefaults.standard.set(nowPlayingMode.rawValue, forKey: Keys.nowPlayingMode) }
    }

    /// The paged player (2026-12-06): the last now-playing page
    /// (artwork / lyrics / queue), restored when the player reopens.
    @Published var rememberedNowPlayingPage: NowPlayingPage {
        didSet { UserDefaults.standard.set(rememberedNowPlayingPage.rawValue, forKey: Keys.rememberedNowPlayingPage) }
    }

    @Published var landscapeNowPlayingStyle: LandscapeNowPlayingStyle {
        didSet {
            UserDefaults.standard.set(
                landscapeNowPlayingStyle.rawValue, forKey: Keys.landscapeNowPlayingStyle
            )
        }
    }

    /// Audio visualizer in the player. On by default so the feature is
    /// visible; turning it off removes the strip entirely (no gap, no tick,
    /// no CPU). Phase 4 (0.2.0).
    @Published var visualizerEnabled: Bool {
        didSet { UserDefaults.standard.set(visualizerEnabled, forKey: Keys.visualizerEnabled) }
    }

    @Published var visualizerMode: VisualizerMode {
        didSet { UserDefaults.standard.set(visualizerMode.rawValue, forKey: Keys.visualizerMode) }
    }

    /// Where the visualizer strip sits in the player (Phase 7, 0.2.0).
    /// `.belowTitle` is the Phase 4 placement; `.bottom` moves it to the
    /// foot of the player column, below the transport.
    @Published var visualizerPosition: VisualizerPosition {
        didSet { UserDefaults.standard.set(visualizerPosition.rawValue, forKey: Keys.visualizerPosition) }
    }

    /// Order of the smart-playlist list (Phase 7, 0.2.0). `.created` is
    /// the save order — the Phase 5 behaviour, and the default.
    @Published var smartPlaylistSort: SmartPlaylistSortOrder {
        didSet { UserDefaults.standard.set(smartPlaylistSort.rawValue, forKey: Keys.smartPlaylistSort) }
    }

    @Published var openAlbumOnArtworkClick: Bool {
        didSet { UserDefaults.standard.set(openAlbumOnArtworkClick, forKey: Keys.openAlbumOnArtworkClick) }
    }

    /// On iPhone, swipe left from the now-playing lyrics to the song's
    /// comments. Off keeps the lyrics alone; 查看评论 in the menu still
    /// opens them (#225).
    @Published var swipeToComments: Bool {
        didSet { UserDefaults.standard.set(swipeToComments, forKey: Keys.swipeToComments) }
    }

    @Published var showLyricsTranslation: Bool {
        didSet { UserDefaults.standard.set(showLyricsTranslation, forKey: Keys.showTranslation) }
    }

    /// Lyrics font size multiplier (Kumone v0.4.0 lyricsFontScale).
    /// Applied to the NowPlaying lyric rows, the desktop lyrics window
    /// and the floating lyrics frame. The island and lock screen keep
    /// the system sizes — they are system-constrained surfaces, not
    /// lyric pages.
    @Published var lyricsFontScale: Double {
        didSet {
            // Same rule as floatingLyricsOpacity: only an
            // out-of-range value is assigned back, so a slider step
            // inside the range never re-publishes from the observer.
            let clamped = Self.clampedLyricsFontScale(lyricsFontScale)
            if clamped != lyricsFontScale { lyricsFontScale = clamped }
            deferWrite(key: Keys.lyricsFontScale) { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(lyricsFontScale, forKey: Keys.lyricsFontScale)
            }
        }
    }

    /// Check for updates on launch. When off, no update sheet appears
    /// automatically; the user can still check manually (#42).
    @Published var autoCheckUpdates: Bool {
        didSet {
            UserDefaults.standard.set(autoCheckUpdates, forKey: Keys.autoCheckUpdates)
            #if os(macOS)
            UpdaterManager.shared.setAutomaticChecks(autoCheckUpdates)
            #endif
        }
    }

    /// Reading shown for Japanese lyrics: a romaji line above, furigana over
    /// the kanji, or nothing.
    @Published var lyricsAnnotation: LyricsAnnotation {
        didSet { UserDefaults.standard.set(lyricsAnnotation.rawValue, forKey: Keys.annotation) }
    }

    /// Karaoke-style word-by-word highlighting: the service's own timing when the
    /// song has verbatim (yrc) lyrics, else the line's time spread across its
    /// characters.
    @Published var verbatimLyrics: Bool {
        didSet { UserDefaults.standard.set(verbatimLyrics, forKey: Keys.verbatimLyrics) }
    }

    // MARK: - Batch leg A (2026-12-06)

    /// Lyric calibration in milliseconds (item 14): positive shows the
    /// lyrics sooner (for lyrics that lag behind the audio), negative
    /// later (for slow Bluetooth/AirPlay output, where the audio is heard
    /// late and the lyrics must wait for it). Range -1000...1000,
    /// step 50. Applied to the lyric cursor and the karaoke wipe, never
    /// to the audio itself.
    static let lyricOffsetRangeMs = -1000...1000
    static let lyricOffsetStepMs = 50
    /// Lyrics font size multiplier range (Kumone v0.4.0 lyricsFontScale).
    /// `nonisolated` so unit tests can call the clamp from a synchronous
    /// nonisolated context (same pattern as defaultAudioCacheLimit).
    nonisolated static let lyricsFontScaleRange: ClosedRange<Double> = 0.8...1.6
    nonisolated static let lyricsFontScaleStep: Double = 0.1
    nonisolated static let lyricsFontScaleDefault: Double = 1.0

    /// Pure clamp helper: no shared state, safe to call from anywhere.
    nonisolated static func clampedLyricsFontScale(_ value: Double) -> Double {
        min(lyricsFontScaleRange.upperBound, max(lyricsFontScaleRange.lowerBound, value))
    }
    @Published var lyricScript: LyricScript {
        didSet { UserDefaults.standard.set(lyricScript.rawValue, forKey: Keys.lyricScript) }
    }
    @Published var lyricOffsetMs: Int {
        didSet { UserDefaults.standard.set(lyricOffsetMs, forKey: Keys.lyricOffsetMs) }
    }

    /// Lyric presentation style (beaut 1/2/3/4): classic, Apple Music-style
    /// motion, TextPV, EVA layout, or skyline oversized text.
    @Published var lyricStyle: LyricStyle {
        didSet { UserDefaults.standard.set(lyricStyle.rawValue, forKey: Keys.lyricStyle) }
    }

    /// TextPV template (beaut 2): 0 neon, 1 stamp, 2 handwriting. All three
    /// are original designs.
    static let textPVTemplateNames = ["霓虹", "印章", "手写"]
    @Published var textPVTemplate: Int {
        didSet { UserDefaults.standard.set(textPVTemplate, forKey: Keys.textPVTemplate) }
    }

    /// Lyric rendering backend (opt 7): the native display-link wipe, or
    /// the in-house word-level renderer (Melisma-style behaviours).
    @Published var lyricRenderer: LyricRenderer {
        didSet { UserDefaults.standard.set(lyricRenderer.rawValue, forKey: Keys.lyricRenderer) }
    }

    /// Player backdrop render quality (opt 1). `auto` drops to low on
    /// low-power mode or a serious/critical thermal state.
    @Published var backdropQuality: BackdropQuality {
        didSet { UserDefaults.standard.set(backdropQuality.rawValue, forKey: Keys.backdropQuality) }
    }

    /// Auto-cache rule (opt 5): a track played this many times is cached
    /// for offline listening (Wi-Fi only, never a download). 0 disables it.
    @Published var autoCachePlayThreshold: Int {
        didSet { UserDefaults.standard.set(autoCachePlayThreshold, forKey: Keys.autoCachePlayThreshold) }
    }

    /// Play similar songs when the queue runs out (item 13). Off by
    /// default, and never while 心动模式 is on (see `similarAutoplayAllowed`).
    @Published var similarAutoplay: Bool {
        didSet { UserDefaults.standard.set(similarAutoplay, forKey: Keys.similarAutoplay) }
    }

    /// Smart shuffle: while shuffle is on, one similar song is
    /// inserted after every few queue songs and the queue grows as
    /// it plays. Off by default; plain shuffle is unchanged while
    /// this is off, and this alone (shuffle off) does nothing.
    @Published var smartShuffleEnabled: Bool {
        didSet { UserDefaults.standard.set(smartShuffleEnabled, forKey: Keys.smartShuffle) }
    }

    /// Same-album gapless: adjacent tracks of one album in listed
    /// order hand over with no resolve gap. On by default — it only
    /// removes a gap the album was recorded without. AutoMix, when
    /// on, owns the seam instead (see `AlbumGaplessPlanner`).
    @Published var albumGaplessEnabled: Bool {
        didSet { UserDefaults.standard.set(albumGaplessEnabled, forKey: Keys.albumGapless) }
    }

    /// Live Activity / Dynamic Island lyrics (item 5). iOS 16.2+ only;
    /// the start/update path is version-gated, so the switch is inert
    /// on 16.0.
    @Published var liveActivityLyrics: Bool {
        didSet { UserDefaults.standard.set(liveActivityLyrics, forKey: Keys.liveActivityLyrics) }
    }

    /// Floating (picture-in-picture) lyrics window (item 6). iOS only.
    @Published var floatingLyrics: Bool {
        didSet { UserDefaults.standard.set(floatingLyrics, forKey: Keys.floatingLyrics) }
    }

    /// Floating-lyrics opacity (0.3...1.0, 1 = fully opaque). The
    /// picture-in-picture frame is a video surface, so the opacity
    /// is applied to the frame content itself (title, cover, lyric
    /// lines dim against the black window) — the one form of
    /// transparency the PiP window actually shows. Read live by
    /// the frame renderer, so the slider takes effect on the next
    /// rendered frame.
    @Published var floatingLyricsOpacity: Double {
        didSet {
            // Assign back only when clamping actually changes the
            // value: an unconditional self-assignment re-publishes
            // from inside the observer on every slider step, while
            // SwiftUI is still applying the binding write.
            let clamped = Self.clampedFloatingLyricsOpacity(floatingLyricsOpacity)
            if clamped != floatingLyricsOpacity { floatingLyricsOpacity = clamped }
            deferWrite(key: Keys.floatingLyricsOpacity) { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(floatingLyricsOpacity, forKey: Keys.floatingLyricsOpacity)
            }
        }
    }

    nonisolated static let floatingLyricsOpacityRange: ClosedRange<Double> = 0.3...1.0
    nonisolated static let floatingLyricsOpacityDefault: Double = 1.0

    nonisolated static func clampedFloatingLyricsOpacity(_ value: Double) -> Double {
        min(floatingLyricsOpacityRange.upperBound,
            max(floatingLyricsOpacityRange.lowerBound, value))
    }

    /// Sleep timer fade-out: when the timer fires, the volume
    /// eases down over a few seconds before playback stops,
    /// instead of cutting off mid-note. On by default; the fade
    /// only touches the player's own level, never the system
    /// volume, and the level is restored after the stop.
    @Published var sleepTimerFadeOut: Bool {
        didSet { UserDefaults.standard.set(sleepTimerFadeOut, forKey: Keys.sleepTimerFadeOut) }
    }

    /// Current lyric line as a notification while playing in the
    /// background (item 7).
    @Published var notificationLyrics: Bool {
        didSet { UserDefaults.standard.set(notificationLyrics, forKey: Keys.notificationLyrics) }
    }

    /// Shift the lyrics by the system's reported AirPlay output latency
    /// (opt 3). On by default; only applies while the route is AirPlay.
    @Published var airPlayLyricLatency: Bool {
        didSet { UserDefaults.standard.set(airPlayLyricLatency, forKey: Keys.airPlayLyricLatency) }
    }

    /// Prefer the measured bitrate over the server's tier label when
    /// choosing quality (opt 6). On by default: a measured value is
    /// ground truth, a label is a claim.
    @Published var smartQualityMeasured: Bool {
        didSet { UserDefaults.standard.set(smartQualityMeasured, forKey: Keys.smartQualityMeasured) }
    }

    /// First-launch onboarding has been shown (item 19).
    @Published var hasSeenOnboarding: Bool {
        didSet { UserDefaults.standard.set(hasSeenOnboarding, forKey: Keys.hasSeenOnboarding) }
    }

    /// Resolve gray tracks from third-party sources (unblock-style).
    @Published var enableUnblock: Bool {
        didSet { UserDefaults.standard.set(enableUnblock, forKey: Keys.unblock) }
    }

    /// Gray tracks resolve through the built-in source whenever the
    /// unlock switch is on — no imported script is needed any more.
    var canResolveUnblockedTracks: Bool {
        enableUnblock
    }

    /// Floating desktop lyrics window (LyricsX-style).
    @Published var showDesktopLyrics: Bool {
        didSet { UserDefaults.standard.set(showDesktopLyrics, forKey: Keys.desktopLyrics) }
    }
    /// The AutoMix master switch, on both platforms. Off means no per-track
    /// analysis at all, and every sub-setting below is inert. Opt-in:
    /// AutoMix costs CPU (analysis) and sometimes network, so it does not
    /// turn itself on.
    @Published var automixEnabled: Bool {
        didSet { UserDefaults.standard.set(automixEnabled, forKey: Keys.automix) }
    }
    #if os(macOS)

    /// Beat-matched / crossfaded hand-overs between queue tracks. Off still
    /// gives gapless playback, and off is *only* a statement about the seam:
    /// analysis still runs when another sub-setting below wants it.
    @Published var automixTransitionsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(automixTransitionsEnabled,
                                      forKey: Keys.automixTransitions)
        }
    }

    /// The `.autoMix` queue order — reorder the queue by how well the seams
    /// come out. It scores candidates, which means downloading tracks the
    /// listener has not asked for yet, so it is off by default even under an
    /// AutoMix that is on.
    @Published var automixOrderEnabled: Bool {
        didSet { UserDefaults.standard.set(automixOrderEnabled, forKey: Keys.automixOrder) }
    }

    /// Let a hand-over separate stems on the GPU. Real money in heat and
    /// battery, and it needs a model on disk, so it is opt-in on top of
    /// opt-in; without it every gesture plays its whole-mix form.
    @Published var automixStemsEnabled: Bool {
        didSet { UserDefaults.standard.set(automixStemsEnabled, forKey: Keys.automixStems) }
    }

    /// Even out mastering loudness differences between songs, so the next
    /// track does not arrive several dB louder. Needs AutoMix's per-track
    /// analysis, so it is inert while AutoMix is off.
    @Published var loudnessCompensationEnabled: Bool {
        didSet {
            UserDefaults.standard.set(loudnessCompensationEnabled,
                                      forKey: Keys.loudnessCompensation)
        }
    }

    /// Audio cache LRU limit in bytes; 0 = unlimited. AudioCache reads the
    /// same defaults key at startup and receives changes from here.
    @Published var audioCacheLimit: Int64 {
        didSet {
            UserDefaults.standard.set(audioCacheLimit, forKey: Keys.audioCacheLimit)
            Task { await EngineAudioCache.shared.setLimitBytes(audioCacheLimit) }
        }
    }

    /// CoreAudio UID of the chosen output device; "" follows the system
    /// default. UID rather than the numeric AudioDeviceID, which is not
    /// stable across launches. Written by `AudioOutputController`.
    @Published var outputDeviceUID: String {
        didSet { UserDefaults.standard.set(outputDeviceUID, forKey: Keys.outputDevice) }
    }
    #endif

    /// Lock the desktop-lyrics capsule to the horizontal centre of the screen
    /// instead of the free-drag position (#48).
    @Published var desktopLyricsCentered: Bool {
        didSet { UserDefaults.standard.set(desktopLyricsCentered, forKey: Keys.desktopLyricsCentered) }
    }

    static let mainWindowAmbientBackgroundIntensityRange = 0.5...1.5

    #if os(macOS)
    /// Default song-cache ceiling, shared with `AudioCache` so the two cannot
    /// disagree about what "unset" means.
    nonisolated static let defaultAudioCacheLimit: Int64 = 2_147_483_648  // 2 GB
    #endif

    /// Artwork-tinted overlay on the main app interface.
    @Published var showMainWindowAmbientBackground: Bool {
        didSet {
            UserDefaults.standard.set(
                showMainWindowAmbientBackground,
                forKey: Keys.mainWindowAmbientBackground
            )
        }
    }

    /// Multiplier applied to the main interface's artwork tint.
    @Published var mainWindowAmbientBackgroundIntensity: Double {
        didSet {
            UserDefaults.standard.set(
                mainWindowAmbientBackgroundIntensity,
                forKey: Keys.mainWindowAmbientBackgroundIntensity
            )
        }
    }

    /// User-chosen app background photo. The file lives under
    /// `Documents/wallpapers/` (see `WallpaperStore`); only its relative
    /// name is stored here, so a container move never orphans it.
    @Published var wallpaperEnabled: Bool {
        didSet { UserDefaults.standard.set(wallpaperEnabled, forKey: Keys.wallpaperEnabled) }
    }

    /// Relative name (`wallpapers/<uuid>.<ext>`) of the current wallpaper,
    /// or "" when none was ever picked.
    @Published var wallpaperCurrent: String {
        didSet { UserDefaults.standard.set(wallpaperCurrent, forKey: Keys.wallpaperCurrent) }
    }

    nonisolated static let wallpaperBlurRange: ClosedRange<Double> = 0...30
    /// Default blur radius: 0 keeps existing wallpapers looking exactly as
    /// they did before the setting existed — a photo that was sharp stays
    /// sharp on upgrade (coordinator decision 2026-12-05; the brief's draft
    /// default of 12 would have blurred every existing wallpaper at once).
    /// The slider is there for users who want blur; 0 turns it off.
    nonisolated static let defaultWallpaperBlur: Double = 0

    /// Blur radius applied to the wallpaper photo (0…30).
    @Published var wallpaperBlur: Double {
        didSet {
            guard wallpaperBlur != oldValue else { return }
            deferWrite(key: Keys.wallpaperBlur) { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(wallpaperBlur, forKey: Keys.wallpaperBlur)
            }
        }
    }

    #if os(iOS)
    /// Play alongside other apps' audio instead of taking over the output.
    /// Off keeps the long-form session: this app owns playback, and the lock
    /// screen, Control Center and CarPlay show the song.
    @Published var mixWithOtherApps: Bool {
        didSet { UserDefaults.standard.set(mixWithOtherApps, forKey: Keys.mixWithOtherApps) }
    }

    /// Keep the screen awake while the now-playing page is open.
    @Published var keepNowPlayingAwake: Bool {
        didSet { UserDefaults.standard.set(keepNowPlayingAwake, forKey: Keys.keepNowPlayingAwake) }
    }

    /// Shake to rotate (Phase 10, N12): shaking the phone toggles
    /// portrait / landscape, even with the orientation lock on. Off by
    /// default — enabling it takes over the shake gesture, so the system
    /// shake-to-undo stops working while it is on.
    @Published var shakeToRotate: Bool {
        didSet { UserDefaults.standard.set(shakeToRotate, forKey: Keys.shakeToRotate) }
    }

    /// 音乐触感：跟着真实节拍点轻震（默认关）。强度 0.2…1.0。
    @Published var musicHapticsEnabled: Bool {
        didSet { UserDefaults.standard.set(musicHapticsEnabled, forKey: Keys.musicHapticsEnabled) }
    }
    @Published var musicHapticsIntensity: Double {
        didSet {
            deferWrite(key: Keys.musicHapticsIntensity) { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(musicHapticsIntensity, forKey: Keys.musicHapticsIntensity)
            }
        }
    }

    @Published var soundEffectPreset: SoundEffectPreset {
        didSet {
            UserDefaults.standard.set(soundEffectPreset.rawValue, forKey: Keys.soundEffectPreset)
            publishSoundEffectParameters()
        }
    }

    /// Spatial effect (single choice): off / widener / 3D / 8D /
    /// crossfeed. Published to the tap on every change; the tap
    /// itself does not run the effect yet — the DSP stages land
    /// one at a time after this wiring.
    @Published var spatialEffect: SpatialEffect {
        didSet {
            UserDefaults.standard.set(spatialEffect.rawValue, forKey: Keys.spatialEffect)
            publishEffectsParameters()
        }
    }

    /// Reverb scene (single choice): off / hall / theater / ktv /
    /// bathroom. Stacks with spatial, accompaniment and dynamics.
    @Published var reverbScene: ReverbScene {
        didSet {
            UserDefaults.standard.set(reverbScene.rawValue, forKey: Keys.reverbScene)
            publishEffectsParameters()
        }
    }

    /// Lead-vocal level for sing-along: 1 = original vocal,
    /// 0 = accompaniment only. Stacks with every other effect.
    @Published var vocalLevel: Float {
        didSet {
            let clamped = vocalLevel.isFinite ? min(max(vocalLevel, 0), 1) : 1
            if clamped != vocalLevel { vocalLevel = clamped }
            // Continuous slider: the effect publishes live, the
            // disk write waits for the drag to end.
            deferWrite(key: Keys.vocalLevel) { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(Double(vocalLevel), forKey: Keys.vocalLevel)
            }
            publishEffectsParameters()
        }
    }

    /// Whether the accompaniment cut is engaged at all.
    var accompanimentEnabled: Bool { vocalLevel < 0.999 }

    /// AI tuning: pick the EQ preset from each track's own analysis
    /// as it starts. Off keeps the listener's chosen preset. The
    /// chosen preset is never overwritten — turning this off hands
    /// the sound straight back.
    @Published var aiTuningEnabled: Bool {
        didSet {
            UserDefaults.standard.set(aiTuningEnabled, forKey: Keys.aiTuningEnabled)
            PerTrackTuningStore.shared.refreshForCurrentTrack()
        }
    }

    /// Loudness normalization: trim each track toward the reference
    /// loudness from its measured master (ReplayGain-style), so
    /// consecutive songs arrive at one level.
    @Published var replayGainEnabled: Bool {
        didSet {
            UserDefaults.standard.set(replayGainEnabled, forKey: Keys.replayGainEnabled)
            PerTrackTuningStore.shared.refreshForCurrentTrack()
        }
    }

    /// Dynamics (single slot): off / leveling / night compression.
    @Published var dynamicsMode: DynamicsMode {
        didSet {
            UserDefaults.standard.set(dynamicsMode.rawValue, forKey: Keys.dynamicsMode)
            publishEffectsParameters()
        }
    }

    @Published private(set) var customEqualizerGains: [Float] {
        didSet {
            let normalized = EqualizerConfiguration(gains: customEqualizerGains).gains
            guard normalized == customEqualizerGains else {
                customEqualizerGains = normalized
                return
            }
            deferWrite(key: Keys.customEqualizerGains) { [weak self] in
                guard let self else { return }
                UserDefaults.standard.set(
                    EqualizerConfiguration(gains: customEqualizerGains).gains.map(Double.init),
                    forKey: Keys.customEqualizerGains)
            }
            if soundEffectPreset == .custom { publishSoundEffectParameters() }
        }
    }

    var customEqualizerConfiguration: EqualizerConfiguration {
        EqualizerConfiguration(gains: customEqualizerGains)
    }

    var isCustomEqualizerEnabled: Bool {
        soundEffectPreset == .custom
    }

    func selectSoundEffect(_ preset: SoundEffectPreset) {
        soundEffectPreset = preset
    }

    func selectSpatialEffect(_ effect: SpatialEffect) {
        spatialEffect = effect
    }

    func selectReverbScene(_ scene: ReverbScene) {
        reverbScene = scene
    }

    func setAccompanimentEnabled(_ isEnabled: Bool) {
        vocalLevel = isEnabled ? 0.3 : 1
    }

    func setVocalLevel(_ level: Float) {
        vocalLevel = level
    }

    func selectDynamicsMode(_ mode: DynamicsMode) {
        dynamicsMode = mode
    }

    func setCustomEqualizerEnabled(_ isEnabled: Bool) {
        if isEnabled {
            soundEffectPreset = .custom
        } else if soundEffectPreset == .custom {
            soundEffectPreset = .original
        }
    }

    func updateCustomEqualizerGain(at index: Int, to value: Float) {
        guard customEqualizerGains.indices.contains(index) else { return }
        var gains = customEqualizerGains
        gains[index] = min(
            max(value, EqualizerConfiguration.gainRange.lowerBound),
            EqualizerConfiguration.gainRange.upperBound)
        customEqualizerGains = gains
        if soundEffectPreset != .custom { soundEffectPreset = .custom }
    }

    func resetCustomEqualizer() {
        customEqualizerGains = EqualizerConfiguration.flat.gains
        if soundEffectPreset != .custom { soundEffectPreset = .custom }
    }

    /// The preset actually sounding: the track's own AI pick while
    /// AI tuning is on and an analysis exists, else the listener's.
    var effectiveSoundEffectPreset: SoundEffectPreset {
        if aiTuningEnabled, let picked = PerTrackTuningStore.shared.aiPreset {
            return picked
        }
        return soundEffectPreset
    }

    /// Republish after the per-track tuning lands or the track
    /// changes under it.
    func refreshSoundEffectParameters() {
        publishSoundEffectParameters()
    }

    private func publishSoundEffectParameters() {
        SoundEffectParameterStore.publish(SoundEffectParameters(
            preset: effectiveSoundEffectPreset,
            custom: customEqualizerConfiguration,
            replayGainDB: replayGainEnabled
                ? PerTrackTuningStore.shared.replayGainDB : 0))
    }

    private func publishEffectsParameters() {
        EffectsParameterStore.publish(EffectsParameters(
            spatial: spatialEffect,
            reverb: reverbScene,
            vocalLevel: vocalLevel,
            dynamics: dynamicsMode))
    }
    #endif

    private init() {
        let defaults = UserDefaults.standard
        audioQuality = defaults.string(forKey: Keys.quality).flatMap(AudioQuality.init) ?? .exhigh
        wifiQuality = defaults.string(forKey: Keys.wifiQuality).flatMap(AudioQuality.init)
        if defaults.object(forKey: "settings.lyricOffsetByTrack") != nil {
            defaults.removeObject(forKey: "settings.lyricOffsetByTrack")
        }
        cellularQuality = defaults.string(forKey: Keys.cellularQuality).flatMap(AudioQuality.init)
        downloadQuality = defaults.string(forKey: Keys.downloadQuality).flatMap(DownloadQuality.init) ?? .followPlayback
        enableAudioCache = defaults.object(forKey: Keys.enableAudioCache) as? Bool ?? true
        // A size somebody chose stays chosen; the untouched default becomes automatic.
        audioCacheAutomatic = defaults.object(forKey: Keys.audioCacheAutomatic) as? Bool
            ?? (defaults.object(forKey: Keys.audioCacheSizeMB) as? Int).map { $0 == AudioCache.defaultMaximumSizeMB } ?? true
        let storedAudioCacheSizeMB = defaults.object(forKey: Keys.audioCacheSizeMB) as? Int
            ?? AudioCache.defaultMaximumSizeMB
        let normalizedAudioCacheSizeMB = Self.normalizedAudioCacheSizeMB(storedAudioCacheSizeMB)
        audioCacheSizeMB = normalizedAudioCacheSizeMB
        if storedAudioCacheSizeMB != normalizedAudioCacheSizeMB {
            defaults.set(normalizedAudioCacheSizeMB, forKey: Keys.audioCacheSizeMB)
        }
        let storedImageCacheSizeMB = defaults.object(forKey: Keys.imageCacheSizeMB) as? Int
            ?? Int(ImageCache.defaultMaximumDiskBytes / 1_000_000)
        let normalizedImageCacheSizeMB = Self.normalizedImageCacheSizeMB(storedImageCacheSizeMB)
        imageCacheSizeMB = normalizedImageCacheSizeMB
        if storedImageCacheSizeMB != normalizedImageCacheSizeMB {
            defaults.set(normalizedImageCacheSizeMB, forKey: Keys.imageCacheSizeMB)
        }
        appearance = defaults.string(forKey: Keys.appearance).flatMap(AppAppearance.init) ?? .auto
        customAccentHex = defaults.string(forKey: Keys.customAccentColor)
        nowPlayingMode = defaults.string(forKey: Keys.nowPlayingMode).flatMap(NowPlayingMode.init) ?? .immersive
        rememberedNowPlayingPage = defaults.string(forKey: Keys.rememberedNowPlayingPage).flatMap(NowPlayingPage.init) ?? .artwork
        landscapeNowPlayingStyle = defaults.string(forKey: Keys.landscapeNowPlayingStyle)
            .flatMap(LandscapeNowPlayingStyle.init) ?? .classic
        visualizerEnabled = defaults.object(forKey: Keys.visualizerEnabled) as? Bool ?? true
        visualizerMode = defaults.string(forKey: Keys.visualizerMode)
            .flatMap(VisualizerMode.init) ?? .spectrum
        visualizerPosition = defaults.string(forKey: Keys.visualizerPosition)
            .flatMap(VisualizerPosition.init) ?? .belowTitle
        smartPlaylistSort = defaults.string(forKey: Keys.smartPlaylistSort)
            .flatMap(SmartPlaylistSortOrder.init) ?? .created
        openAlbumOnArtworkClick = defaults.object(forKey: Keys.openAlbumOnArtworkClick) as? Bool ?? true
        swipeToComments = defaults.object(forKey: Keys.swipeToComments) as? Bool ?? true
        showLyricsTranslation = defaults.object(forKey: Keys.showTranslation) as? Bool ?? true
        // Carry over the old on/off romaji toggle for anyone who had it on.
        lyricsAnnotation = defaults.string(forKey: Keys.annotation).flatMap(LyricsAnnotation.init)
            ?? (defaults.bool(forKey: Keys.showRomaji) ? .romaji : .off)
        verbatimLyrics = defaults.object(forKey: Keys.verbatimLyrics) as? Bool ?? true
        lyricScript = defaults.string(forKey: Keys.lyricScript).flatMap(LyricScript.init) ?? .original
        // Batch leg A (2026-12-06).
        let storedLyricOffsetMs = defaults.object(forKey: Keys.lyricOffsetMs) as? Int ?? 0
        lyricOffsetMs = min(max(storedLyricOffsetMs, Self.lyricOffsetRangeMs.lowerBound),
                            Self.lyricOffsetRangeMs.upperBound)
        lyricsFontScale = Self.clampedLyricsFontScale(
            defaults.object(forKey: Keys.lyricsFontScale) as? Double ?? Self.lyricsFontScaleDefault)
        lyricStyle = defaults.string(forKey: Keys.lyricStyle).flatMap(LyricStyle.init) ?? .classic
        let storedTextPVTemplate = defaults.object(forKey: Keys.textPVTemplate) as? Int ?? 0
        textPVTemplate = min(max(storedTextPVTemplate, 0), Self.textPVTemplateNames.count - 1)
        lyricRenderer = defaults.string(forKey: Keys.lyricRenderer).flatMap(LyricRenderer.init) ?? .native
        backdropQuality = defaults.string(forKey: Keys.backdropQuality).flatMap(BackdropQuality.init) ?? .auto
        autoCachePlayThreshold = defaults.object(forKey: Keys.autoCachePlayThreshold) as? Int ?? 3
        similarAutoplay = defaults.object(forKey: Keys.similarAutoplay) as? Bool ?? false
        smartShuffleEnabled = defaults.object(forKey: Keys.smartShuffle) as? Bool ?? false
        albumGaplessEnabled = defaults.object(forKey: Keys.albumGapless) as? Bool ?? true
        // 锁屏/灵动岛歌词默认开（2026-12-06，chen 实测不显示：默认关等于功能不存在，
        // 开关藏在设置里他不会去找；显式关过的用户仍保持关）。
        liveActivityLyrics = defaults.object(forKey: Keys.liveActivityLyrics) as? Bool ?? true
        floatingLyrics = defaults.object(forKey: Keys.floatingLyrics) as? Bool ?? false
        floatingLyricsOpacity = Self.clampedFloatingLyricsOpacity(
            defaults.object(forKey: Keys.floatingLyricsOpacity) as? Double
                ?? Self.floatingLyricsOpacityDefault)
        sleepTimerFadeOut = defaults.object(forKey: Keys.sleepTimerFadeOut) as? Bool ?? true
        notificationLyrics = defaults.object(forKey: Keys.notificationLyrics) as? Bool ?? false
        airPlayLyricLatency = defaults.object(forKey: Keys.airPlayLyricLatency) as? Bool ?? true
        smartQualityMeasured = defaults.object(forKey: Keys.smartQualityMeasured) as? Bool ?? true
        hasSeenOnboarding = defaults.object(forKey: Keys.hasSeenOnboarding) as? Bool ?? false
        enableUnblock = defaults.object(forKey: Keys.unblock) as? Bool ?? true
        autoCheckUpdates = defaults.object(forKey: Keys.autoCheckUpdates) as? Bool ?? true
        showDesktopLyrics = defaults.object(forKey: Keys.desktopLyrics) as? Bool ?? false
        automixEnabled = defaults.object(forKey: Keys.automix) as? Bool ?? false
        #if os(macOS)
        automixTransitionsEnabled =
            defaults.object(forKey: Keys.automixTransitions) as? Bool ?? true
        automixOrderEnabled = defaults.object(forKey: Keys.automixOrder) as? Bool ?? false
        automixStemsEnabled = defaults.object(forKey: Keys.automixStems) as? Bool ?? false
        loudnessCompensationEnabled =
            defaults.object(forKey: Keys.loudnessCompensation) as? Bool ?? true
        audioCacheLimit = (defaults.object(forKey: Keys.audioCacheLimit) as? Int64)
            ?? Self.defaultAudioCacheLimit
        outputDeviceUID = defaults.string(forKey: Keys.outputDevice) ?? ""
        #endif
        desktopLyricsCentered = defaults.object(forKey: Keys.desktopLyricsCentered) as? Bool ?? false
        showMainWindowAmbientBackground = defaults.object(
            forKey: Keys.mainWindowAmbientBackground
        ) as? Bool ?? false
        let storedAmbientBackgroundIntensity = defaults.object(
            forKey: Keys.mainWindowAmbientBackgroundIntensity
        ) as? Double ?? 1
        mainWindowAmbientBackgroundIntensity = min(
            max(storedAmbientBackgroundIntensity, Self.mainWindowAmbientBackgroundIntensityRange.lowerBound),
            Self.mainWindowAmbientBackgroundIntensityRange.upperBound
        )
        wallpaperEnabled = defaults.object(forKey: Keys.wallpaperEnabled) as? Bool ?? false
        wallpaperCurrent = defaults.string(forKey: Keys.wallpaperCurrent) ?? ""
        let storedWallpaperBlur = defaults.object(forKey: Keys.wallpaperBlur) as? Double
            ?? Self.defaultWallpaperBlur
        wallpaperBlur = min(
            max(storedWallpaperBlur, Self.wallpaperBlurRange.lowerBound),
            Self.wallpaperBlurRange.upperBound
        )
        #if os(iOS)
        mixWithOtherApps = defaults.bool(forKey: Keys.mixWithOtherApps)
        keepNowPlayingAwake = defaults.bool(forKey: Keys.keepNowPlayingAwake)
        shakeToRotate = defaults.bool(forKey: Keys.shakeToRotate)
        musicHapticsEnabled = defaults.bool(forKey: Keys.musicHapticsEnabled)
        musicHapticsIntensity = min(max(
            defaults.object(forKey: Keys.musicHapticsIntensity) as? Double ?? 0.6, 0.2), 1.0)
        soundEffectPreset = SoundEffectPreferences.preset(
            from: defaults, key: Keys.soundEffectPreset)
        customEqualizerGains = SoundEffectPreferences.customConfiguration(
            from: defaults, key: Keys.customEqualizerGains).gains
        spatialEffect = EffectsPreferences.spatial(from: defaults, key: Keys.spatialEffect)
        reverbScene = EffectsPreferences.reverb(from: defaults, key: Keys.reverbScene)
        vocalLevel = EffectsPreferences.vocalLevel(
            from: defaults, key: Keys.vocalLevel,
            legacyKey: Keys.accompanimentEnabled)
        aiTuningEnabled = defaults.bool(forKey: Keys.aiTuningEnabled)
        replayGainEnabled = defaults.bool(forKey: Keys.replayGainEnabled)
        dynamicsMode = EffectsPreferences.dynamics(from: defaults, key: Keys.dynamicsMode)
        publishSoundEffectParameters()
        publishEffectsParameters()
        #endif
    }
}
