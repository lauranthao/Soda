import SwiftUI

/// The settings directory (catalog home, chen 2026-12-06):
/// the settings home is a directory — an account section on top, then
/// one grouped card per route group, each row a link to its sub-page —
/// instead of the one long Form it used to be. The rows that lived in
/// that Form all moved into the sub-pages below, verbatim; nothing was
/// added and nothing was removed.
///
/// Own data and search matching (titles, subtitles and keywords are
/// HAo's own; the grouping follows the catalog routes). Search
/// matches whole words against title + subtitle + keywords, like
/// the catalog filter.
enum SettingsCatalog {
    /// Groups with their items filtered to the query; an empty query
    /// returns every group. Platform-gated rows (iOS-only) are already
    /// dropped by `groups`.
    ///
    /// The home body asks for this (and `matchesAccount`) on every
    /// render — twice for the groups alone — so the directory is
    /// built once (`groups` is a stored constant, each item's
    /// search text is precomputed at build) and the last filter
    /// result is cached by query: re-renders with an unchanged
    /// query return the cached groups instead of re-filtering.
    @MainActor private static var filterCache: (query: String, groups: [SettingsCatalogGroup])?

    @MainActor
    static func filteredGroups(matching query: String) -> [SettingsCatalogGroup] {
        if let filterCache, filterCache.query == query { return filterCache.groups }
        let words = searchWords(query)
        let result: [SettingsCatalogGroup]
        if words.isEmpty {
            result = groups
        } else {
            result = groups.compactMap { group in
                let items = group.items.filter { $0.matches(words) }
                guard !items.isEmpty else { return nil }
                return SettingsCatalogGroup(title: group.title, items: items)
            }
        }
        filterCache = (query, result)
        return result
    }

    /// Whether the account section stays visible for this query: always
    /// on an empty query; otherwise only when the query names accounts
    /// ("账号", "登录", "平台" ...).
    static func matchesAccount(_ query: String) -> Bool {
        let words = searchWords(query)
        guard !words.isEmpty else { return true }
        return words.allSatisfy { accountHaystack.contains($0) }
    }

    static let accountKeywords = ["账号", "登录", "平台", "account", "login"]
    private static let accountHaystack =
        accountKeywords.joined(separator: " ").lowercased()

    private static func searchWords(_ query: String) -> [String] {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    /// All groups, with iOS-only rows dropped on macOS (their pages
    /// have no macOS content — an empty sub-page would be a dead end).
    /// Built once: the directory never changes at runtime, and
    /// rebuilding every item (with its keyword arrays) per render
    /// was pure waste on the settings home.
    static let groups: [SettingsCatalogGroup] = allGroups.map { group in
        SettingsCatalogGroup(
            title: group.title,
            items: group.items.filter { item in
                #if os(macOS)
                return !item.iosOnly
                #else
                return true
                #endif
            })
    }
    .filter { !$0.items.isEmpty }

    /// The full directory. Subtitles name what each page holds, so the
    /// home reads as a table of contents; keywords are the setting
    /// names inside, so search finds a row by its content.
    private static var allGroups: [SettingsCatalogGroup] {
        // The tab-layout row is iOS-only, and #if cannot appear inside
        // an array literal, so the 界面 items are assembled first.
        var interfaceItems: [SettingsCatalogItem] = [
            SettingsCatalogItem(
                route: .general, icon: "gearshape", title: "通用",
                subtitle: "主题、强调色、壁纸、同步",
                keywords: ["主题", "强调色", "图标", "壁纸", "环境色", "同步", "菜单栏", "快捷键"]),
        ]
        #if os(iOS)
        interfaceItems.insert(
            SettingsCatalogItem(
                route: .customizeHome, icon: "rectangle.3.group", title: "标签栏",
                subtitle: "自定义首页、标签栏、音乐库",
                keywords: ["自定义首页", "标签栏", "音乐库", "推荐栏目"]),
            at: 0)
        #endif
        return [
            SettingsCatalogGroup(title: "播放器", items: [
                SettingsCatalogItem(
                    route: .playback, icon: "waveform", title: "播放",
                    subtitle: "音质、音效、播放行为",
                    keywords: ["音质", "音效", "常亮", "摇一摇", "优选", "续播", "码率", "自动续播", "实测码率"]),
                SettingsCatalogItem(
                    route: .playerAppearance, icon: "paintbrush", title: "播放器外观",
                    subtitle: "播放页模式、可视化、背景画质",
                    keywords: ["播放页模式", "横屏", "可视化", "背景画质", "封面", "专辑"]),
                SettingsCatalogItem(
                    route: .lyrics, icon: "quote.bubble", title: "歌词",
                    subtitle: "翻译、逐字、风格、提前量",
                    keywords: ["翻译", "逐字", "读音", "风格", "渲染", "提前量", "AirPlay", "评论", "文字 PV"]),
            ]),
            SettingsCatalogGroup(title: "系统歌词", items: [
                SettingsCatalogItem(
                    route: .systemPlayback, icon: "lock.display", title: "系统播放",
                    subtitle: "锁屏与灵动岛、通知歌词",
                    keywords: ["锁屏", "灵动岛", "通知", "桌面歌词"]),
                SettingsCatalogItem(
                    route: .floatingLyrics, icon: "pip", title: "悬浮歌词",
                    subtitle: "画中画悬浮歌词",
                    keywords: ["悬浮", "画中画"],
                    iosOnly: true),
            ]),
            SettingsCatalogGroup(title: "内容与存储", items: [
                SettingsCatalogItem(
                    route: .contentFeatures, icon: "switch.2", title: "功能开关",
                    subtitle: "与其他应用同时播放",
                    keywords: ["同时播放", "混音", "后台"],
                    iosOnly: true),
                SettingsCatalogItem(
                    route: .musicSources, icon: "puzzlepiece.extension", title: "音乐来源",
                    subtitle: "灰色歌曲解锁、更新音源",
                    keywords: ["解锁", "音源", "更新音源", "内置音源"]),
                SettingsCatalogItem(
                    route: .content, icon: "rectangle.stack", title: "内容",
                    subtitle: "智能歌单排序",
                    keywords: ["智能歌单", "排序"]),
                SettingsCatalogItem(
                    route: .blockedContent, icon: "hand.thumbsdown", title: "不感兴趣与屏蔽",
                    subtitle: "屏蔽的歌手、不感兴趣的歌曲",
                    keywords: ["不感兴趣", "屏蔽", "歌手", "黑名单", "减少推荐"]),
                SettingsCatalogItem(
                    route: .toolsPersonal, icon: "wrench.and.screwdriver", title: "工具与个性化",
                    subtitle: "歌单导入导出、插件、皮肤、触感",
                    keywords: ["导入", "导出", "插件", "皮肤", "声光", "黑胶", "信笺", "触感", "震动", "Siri", "小组件", "评分", "文件夹", "置顶", "海报"]),
                SettingsCatalogItem(
                    route: .storageSettings, icon: "internaldrive", title: "存储",
                    subtitle: "存储空间、自动缓存",
                    keywords: ["存储空间", "缓存", "下载"]),
            ]),
            SettingsCatalogGroup(title: "界面", items: interfaceItems),
            SettingsCatalogGroup(title: "关于", items: [
                SettingsCatalogItem(
                    route: .about, icon: "info.circle", title: "关于",
                    subtitle: "版本、更新、开源许可",
                    keywords: ["版本", "更新", "许可", "免责声明", "官网"]),
            ]),
        ]
    }
}

struct SettingsCatalogGroup: Identifiable {
    let title: String
    let items: [SettingsCatalogItem]

    var id: String { title }
}

struct SettingsCatalogItem: Identifiable {
    let route: SettingsView.SettingsPage
    let icon: String
    let title: String
    let subtitle: String
    let keywords: [String]
    /// Hidden on macOS: the page has no macOS content, so the row
    /// would open an empty page (a dead end).
    var iosOnly = false
    /// Title + subtitle + keywords, joined and lowercased once at
    /// build time instead of on every search keystroke.
    let haystack: String

    init(route: SettingsView.SettingsPage, icon: String, title: String,
         subtitle: String, keywords: [String], iosOnly: Bool = false) {
        self.route = route
        self.icon = icon
        self.title = title
        self.subtitle = subtitle
        self.keywords = keywords
        self.iosOnly = iosOnly
        self.haystack = ([title, subtitle] + keywords)
            .joined(separator: " ").lowercased()
    }

    var id: SettingsView.SettingsPage { route }

    func matches(_ words: [String]) -> Bool {
        words.allSatisfy { haystack.contains($0) }
    }
}

/// One directory row, round 2 leg 4: the icon sits in a 36pt
/// accent-gradient brick (white glyph, glass rim, accent lift —
/// the same gradient the play capsules use, so a custom accent
/// re-tints every brick at once; no purple is hardcoded), title
/// semibold with tightened tracking + subtitle caption. The
/// chevron comes from the NavigationLink in the Form — do not
/// add another one here.
struct SettingsCatalogRow: View {
    let item: SettingsCatalogItem

    var body: some View {
        HStack(spacing: Theme.Spacing.control) {
            Image(systemName: item.icon)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 36, height: 36)
                .background(
                    Theme.accentGradient,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                )
                .themeShadow(Theme.Shadow.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(Theme.Typography.body.weight(.semibold))
                    .tracking(-0.2)
                    .foregroundStyle(.primary)
                Text(item.subtitle)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }
}

/// A slider/stepper value as a quiet capsule, round 2 leg 4: the
/// number is the row's state, so it sits on a wash capsule with
/// a hairline instead of floating as plain secondary text. One
/// shape for every settings value (lyrics size, floating
/// opacity, ambient intensity, offsets, thresholds).
struct SettingsValueCapsule: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Typography.caption.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Spacing.small)
            .padding(.vertical, Theme.Spacing.tight)
            .background(Theme.Surface.wash, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
            .fixedSize()
    }
}

// MARK: - Sub-pages

/// Shared chrome for a catalog sub-page: grouped Form, transparent so
/// the settings sheet's wallpaper shows through (same rule as the
/// home), inline title. Every page below is one of these.
private struct SettingsSubPage<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: () -> Content

    var body: some View {
        Form {
            content()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        // The wallpaper layer lives on the Form itself, not on the
        // navigationDestination Group: a background on the Group does
        // not render behind a pushed Form (the Playback page showed
        // the system background instead of the wallpaper), while the
        // same layer on the page root does — the pattern
        // AudioSourcesPage / SoundEffectsPage already use.
        .sheetWallpaperBackground()
        // Round 2 leg 4: switches, sliders and picker values
        // carry the accent, so the controls read one hierarchy
        // above the labels (destructive rows keep their own red).
        .tint(Theme.accentText)
        .navigationTitle(title)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// 播放：音质、音效与播放行为。Moved verbatim from the old long Form's
/// 播放设置 section (the simultaneous-playback toggle lives under
/// 功能开关 now — background mix lives with the feature switches).
struct SettingsPlaybackPage: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        SettingsSubPage(title: "播放") {
            Section {
                Picker("音质", selection: $settings.audioQuality) {
                    ForEach(AudioQuality.allCases) { quality in
                        Text(quality.displayName).tag(quality)
                    }
                }
                Picker("Wi-Fi 音质", selection: $settings.wifiQuality) {
                    Text("跟随音质").tag(AudioQuality?.none)
                    ForEach(AudioQuality.allCases) { quality in
                        Text(quality.displayName).tag(AudioQuality?.some(quality))
                    }
                }
                Picker("蜂窝音质", selection: $settings.cellularQuality) {
                    Text("跟随音质").tag(AudioQuality?.none)
                    ForEach(AudioQuality.allCases) { quality in
                        Text(quality.displayName).tag(AudioQuality?.some(quality))
                    }
                }
            } footer: {
                Text("无损与 Hi-Res 未开通时自动回落到可用音质")
            }
            .settingsGlassRow()
            #if os(iOS)
            Section {
                NavigationLink(value: SettingsView.SettingsPage.soundEffects) {
                    HStack {
                        Text("音效")
                        Spacer()
                        Text(settings.soundEffectPreset.displayName)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityValue(settings.soundEffectPreset.displayName)
                .accessibilityIdentifier("settingsSoundEffectsButton")
                Toggle("播放页常亮", isOn: $settings.keepNowPlayingAwake)
            }
            .settingsGlassRow()
            Section {
                Toggle("摇一摇切换横竖屏", isOn: $settings.shakeToRotate)
            } footer: {
                Text("开启后系统的摇一摇撤销将不可用")
            }
            .settingsGlassRow()
            // Batch leg A item 13 相似歌曲自动播放：default OFF; never
            // while 心动模式 / 私人漫游 / offline queue — the player
            // enforces that, this is only the switch.
            Section {
                Toggle("播完自动续播相似歌曲", isOn: $settings.similarAutoplay)
            } footer: {
                Text("心动模式、私人漫游、离线队列下不触发")
            }
            .settingsGlassRow()
            // Smart shuffle + same-album gapless. The smart switch
            // also lives on the queue page next to the mode buttons;
            // both switches here are the same settings.
            Section {
                Toggle("智能随机", isOn: $settings.smartShuffleEnabled)
                Toggle("同专辑无缝衔接", isOn: $settings.albumGaplessEnabled)
            } footer: {
                Text("智能随机在随机播放时每 3 首穿插 1 首相似歌曲；无缝衔接只在顺序播放同专辑相邻曲时生效，AutoMix 开启时以 AutoMix 为准")
            }
            .settingsGlassRow()
            // Batch leg A opt 6 智能音质选择：measured bitrate beats
            // the declared tier (see PlayerService.measuredQuality).
            Section {
                Toggle("按实测码率显示音质", isOn: $settings.smartQualityMeasured)
            } footer: {
                Text("按实际码率定档位，不轻信平台标注")
            }
            .settingsGlassRow()
            #endif
            #if os(macOS)
            AutoMixSettingsSection()
            #elseif os(iOS)
            AutoMixSettingsSectionIOS()
            #endif
        }
    }
}

/// 播放器外观：播放页模式、可视化、背景画质。The 播放页 section and
/// the player backdrop-quality picker (formerly in 背景）.
struct SettingsPlayerAppearancePage: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        SettingsSubPage(title: "播放器外观") {
            Section("播放页") {
                #if os(macOS)
                // macOS only renders two now-playing layouts — 黑胶 and the
                // regular page; the iOS 沉浸/简洁 options all fall back to the
                // regular page here, so offering four was misleading (#105).
                // Map any non-vinyl value onto 经典模式 so a stored default (e.g.
                // 沉浸模式) still shows a valid selection.
                Picker("播放页模式", selection: Binding(
                    get: { settings.nowPlayingMode == .vinyl ? .vinyl : .classic },
                    set: { settings.nowPlayingMode = $0 }
                )) {
                    Text(NowPlayingMode.vinyl.displayName).tag(NowPlayingMode.vinyl)
                    Text(NowPlayingMode.classic.displayName).tag(NowPlayingMode.classic)
                }
                #else
                Picker("播放页模式", selection: $settings.nowPlayingMode) {
                    ForEach(NowPlayingMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                Picker("横屏播放页样式", selection: $settings.landscapeNowPlayingStyle) {
                    ForEach(LandscapeNowPlayingStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                #endif
                // Audio visualizer (Phase 4, 0.2.0; regrouped Phase 7).
                Toggle("显示可视化", isOn: $settings.visualizerEnabled)
                Picker("可视化模式", selection: $settings.visualizerMode) {
                    ForEach(VisualizerMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .disabled(!settings.visualizerEnabled)
                Picker("可视化位置", selection: $settings.visualizerPosition) {
                    ForEach(VisualizerPosition.allCases) { position in
                        Text(position.displayName).tag(position)
                    }
                }
                .disabled(!settings.visualizerEnabled)
                Toggle("点击封面打开专辑", isOn: $settings.openAlbumOnArtworkClick)
            }
            .settingsGlassRow()
            Section {
                // Batch leg A opt 1 背景渲染画质：自动档跟随低电量 /
                // 发热状态降档（见 NowPlayingBackdropView）。
                Picker("播放器背景画质", selection: $settings.backdropQuality) {
                    ForEach(BackdropQuality.allCases) { quality in
                        Text(quality.displayName).tag(quality)
                    }
                }
            } header: {
                Text("背景画质")
            } footer: {
                Text("自动：低电量或手机发热时自动降到低画质")
            }
            .settingsGlassRow()
        }
    }
}

/// 歌词：in-app lyric settings. The system-level lyric outputs
/// (lock screen, notifications, desktop, floating window) live under
/// 系统播放 / 悬浮歌词, not here.
struct SettingsLyricsPage: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        SettingsSubPage(title: "歌词") {
            #if os(iOS)
            Section {
                Toggle("左滑歌词查看评论", isOn: $settings.swipeToComments)
            } footer: {
                Text("关闭后仍可在播放页菜单中「查看评论」")
            }
            .settingsGlassRow()
            #endif
            Section {
                Toggle("显示歌词翻译", isOn: $settings.showLyricsTranslation)
                Toggle("逐字歌词（卡拉OK）", isOn: $settings.verbatimLyrics)
                Picker("歌词简繁", selection: $settings.lyricScript) {
                    ForEach(LyricScript.allCases) { script in
                        Text(script.displayName).tag(script)
                    }
                }
                Picker("日文歌词读音", selection: $settings.lyricsAnnotation) {
                    ForEach(LyricsAnnotation.allCases) { annotation in
                        Text(annotation.displayName).tag(annotation)
                    }
                }
                // Batch leg A (2026-12-06): lyric style / renderer / offset.
                Picker("歌词风格", selection: $settings.lyricStyle) {
                    ForEach(LyricStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                if settings.lyricStyle == .textPV {
                    Picker("文字 PV 模板", selection: $settings.textPVTemplate) {
                        ForEach(SettingsManager.textPVTemplateNames.indices, id: \.self) { index in
                            Text(SettingsManager.textPVTemplateNames[index]).tag(index)
                        }
                    }
                }
                Picker("歌词渲染", selection: $settings.lyricRenderer) {
                    ForEach(LyricRenderer.allCases) { renderer in
                        Text(renderer.displayName).tag(renderer)
                    }
                }
                // One line: label, value, stepper.
                HStack(spacing: Theme.Spacing.small) {
                    Text("歌词提前量")
                    Spacer()
                    SettingsValueCapsule(text: lyricOffsetLabel)
                    Stepper("歌词提前量", value: $settings.lyricOffsetMs,
                            in: SettingsManager.lyricOffsetRangeMs,
                            step: SettingsManager.lyricOffsetStepMs)
                        .labelsHidden()
                        .fixedSize()
                }
                // One line: label, slider, value.
                HStack(spacing: Theme.Spacing.small) {
                    Text("歌词字号")
                    Slider(value: $settings.lyricsFontScale,
                           in: SettingsManager.lyricsFontScaleRange,
                           step: SettingsManager.lyricsFontScaleStep) { editing in
                        // The value previews live; the disk write
                        // waits for the finger to lift.
                        if !editing { settings.flushDeferredSettingsWrites() }
                    }
                        .labelsHidden()
                    SettingsValueCapsule(text: lyricsFontScaleLabel)
                }
                #if os(iOS)
                // Batch leg A opt 3 AirPlay 歌词延迟自动对齐。
                Toggle("AirPlay 时按输出延迟对齐歌词", isOn: $settings.airPlayLyricLatency)
                #endif
            } footer: {
                Text("歌词会自动按实际音频对齐；提前量是在自动对齐之上的手动微调：正值歌词更早，负值歌词延后")
            }
            .settingsGlassRow()
        }
    }

    /// Lyric offset label: "自动" at zero (automatic alignment only),
    /// else the manual trim on top of it.
    private var lyricOffsetLabel: String {
        let ms = settings.lyricOffsetMs
        if ms == 0 { return "自动" }
        return ms > 0 ? "提前 \(ms)ms" : "延后 \(-ms)ms"
    }

    /// Lyrics font size label: "1.0×" at the default.
    private var lyricsFontScaleLabel: String {
        String(format: "%.1f×", settings.lyricsFontScale)
    }
}

/// 系统播放：lock screen / Dynamic Island, notification banner, desktop lyrics on macOS.
struct SettingsSystemPlaybackPage: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        SettingsSubPage(title: "系统播放") {
            Section {
                #if os(iOS)
                // Batch leg A item 5 实时活动 / 灵动岛歌词（iOS 16.2+；
                // 16.1 及以下不显示这个开关，不留点了没反应的死控件）。
                if #available(iOS 16.2, *) {
                    Toggle("锁屏与灵动岛显示歌词", isOn: $settings.liveActivityLyrics)
                }
                // Batch leg A item 7 通知歌词：打开时才请求通知权限，
                // 播放本身从不弹窗要权限。
                Toggle("通知栏显示当前歌词", isOn: $settings.notificationLyrics)
                    .onChange(of: settings.notificationLyrics) { newValue in
                        if newValue { LyricsNotificationController.shared.requestAuthorization() }
                    }
                #endif
                #if os(macOS)
                Toggle("桌面歌词", isOn: $settings.showDesktopLyrics)
                if settings.showDesktopLyrics {
                    Toggle("桌面歌词水平居中", isOn: $settings.desktopLyricsCentered)
                }
                #endif
            }
            .settingsGlassRow()
        }
    }
}

/// 悬浮歌词（画中画）：the floating-lyrics switch, iOS only. The
/// switch stays in sync with the real PiP state both ways (see
/// FloatingLyricsController's delegate callbacks).
struct SettingsFloatingLyricsPage: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        SettingsSubPage(title: "悬浮歌词") {
            Section {
                #if os(iOS)
                Toggle("悬浮窗歌词（画中画）", isOn: $settings.floatingLyrics)
                    .onChange(of: settings.floatingLyrics) { newValue in
                        let controller = FloatingLyricsController.shared
                        if newValue, !controller.isActive { controller.toggle() }
                        else if !newValue, controller.isActive { controller.toggle() }
                    }
                // One line: label, slider, value — the same shape as
                // the lyrics font-size slider. Takes effect on the
                // next rendered frame, playing or paused.
                HStack(spacing: Theme.Spacing.small) {
                    Text("透明度")
                    Slider(value: $settings.floatingLyricsOpacity,
                           in: SettingsManager.floatingLyricsOpacityRange,
                           step: 0.05) { editing in
                        if !editing { settings.flushDeferredSettingsWrites() }
                    }
                        .labelsHidden()
                        .onChange(of: settings.floatingLyricsOpacity) { _ in
                            FloatingLyricsController.shared.refreshFrameForOpacityChange()
                        }
                    SettingsValueCapsule(text: "\(Int((settings.floatingLyricsOpacity * 100).rounded()))%")
                }
                #endif
            } footer: {
                Text("需正在播放；透明度调低后，悬浮窗里的封面与歌词会变淡")
            }
            .settingsGlassRow()
        }
    }
}

/// 功能开关：feature switches that are not playback, lyrics or
/// appearance. Today that is background mix (it lives with the
/// feature switches too): playing together with other apps.
struct SettingsContentFeaturesPage: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        SettingsSubPage(title: "功能开关") {
            Section {
                #if os(iOS)
                Toggle("允许与其他应用同时播放", isOn: $settings.mixWithOtherApps)
                #endif
            } footer: {
                Text("锁屏、控制中心与车载将不显示播放的歌曲")
            }
            .settingsGlassRow()
        }
    }
}

/// 音乐来源：grey-track unlock and the built-in source update page.
struct SettingsMusicSourcesPage: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        SettingsSubPage(title: "音乐来源") {
            Section {
                Toggle("灰色歌曲解锁", isOn: $settings.enableUnblock)
                NavigationLink(value: SettingsView.SettingsPage.audioSources) {
                    HStack {
                        Text("更新音源")
                        Spacer()
                        Text("内置七源")
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settingsAudioSourcesButton")
            } footer: {
                Text("灰色歌曲解锁走内置七源，在手机上直连解析")
            }
            .settingsGlassRow()
        }
    }

}

/// 内容：smart playlists.
struct SettingsContentPage: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        SettingsSubPage(title: "内容") {
            Section {
                Picker("智能歌单排序", selection: $settings.smartPlaylistSort) {
                    ForEach(SmartPlaylistSortOrder.allCases) { order in
                        Text(order.displayName).tag(order)
                    }
                }
            }
            .settingsGlassRow()
        }
    }
}

/// 存储：storage space and the play-count auto-cache.
struct SettingsStoragePage: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        SettingsSubPage(title: "存储") {
            Section {
                NavigationLink(value: SettingsView.SettingsPage.storage) {
                    Label("存储空间", systemImage: "internaldrive")
                }
                // Batch leg A opt 5 按播放次数自动缓存：0 = 关闭。
                // One line: label, value, stepper.
                HStack(spacing: Theme.Spacing.small) {
                    Text("播放几次后自动缓存")
                    Spacer()
                    SettingsValueCapsule(text: autoCacheLabel)
                    Stepper("播放几次后自动缓存", value: $settings.autoCachePlayThreshold, in: 0...10, step: 1)
                        .labelsHidden()
                        .fixedSize()
                }
            } footer: {
                Text("Wi-Fi 下自动下载；0 为关闭。")
            }
            .settingsGlassRow()
        }
    }

    /// Auto-cache threshold label (batch leg A opt 5): "关闭" / "3 次".
    private var autoCacheLabel: String {
        let threshold = settings.autoCachePlayThreshold
        return threshold == 0 ? "关闭" : "\(threshold) 次"
    }
}

/// 通用：appearance (theme, accent, app icon), background (ambient
/// colour, wallpaper) and iCloud sync — the app-level settings that
/// belong to no player or content page. The macOS menu-bar toggle and
/// shortcuts link live here too.
struct SettingsGeneralPage: View {
    @EnvironmentObject private var settings: SettingsManager
    #if os(macOS)
    @AppStorage(SettingsManager.Keys.menuBarPlayer) private var showMenuBarPlayer = false
    #endif
    #if os(iOS)
    @AppStorage(SettingsManager.Keys.motionCoverEnabled) private var motionCoverEnabled = false
    @AppStorage(SettingsManager.Keys.lockScreenMotionCoverEnabled) private var lockScreenMotionCoverEnabled = true
    #endif

    var body: some View {
        SettingsSubPage(title: "通用") {
            Section("外观") {
                Picker("主题", selection: $settings.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.displayName).tag(appearance)
                    }
                }
                // 强调色 (chen 2026-12-02): the app's accent — play buttons,
                // selected states, highlights, progress. Default red; a custom
                // color re-tints the whole app at once. Destructive actions
                // stay red (Theme.destructive does not follow the accent).
                ColorPicker("强调色", selection: Binding(
                    get: { settings.accentColor },
                    set: { settings.customAccentHex = Color.clampedAccentHex(for: $0.toHexString()) ?? $0.toHexString() }
                ), supportsOpacity: false)
                HStack(spacing: 14) {
                    ForEach(Theme.accentPresets, id: \.hex) { preset in
                        Button {
                            settings.customAccentHex = preset.hex
                        } label: {
                            Circle()
                                .fill(Color(hex: preset.hex) ?? .clear)
                                .frame(width: 28, height: 28)
                                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                                .themeShadow(Theme.Shadow.cover)
                                .overlay(
                                    Circle().stroke(Color.primary, lineWidth: 2)
                                        .opacity(
                                            (settings.customAccentHex?.uppercased() == preset.hex
                                                || (settings.customAccentHex == nil
                                                    && preset.hex == Theme.defaultAccentHex))
                                                ? 1 : 0
                                        )
                                )
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel(preset.name)
                    }
                    if settings.hasCustomAccent {
                        Button("恢复默认") { settings.customAccentHex = nil }
                            .font(Theme.Typography.caption)
                    }
                }
                #if os(iOS)
                // App 图标 (chen 2026-12-04): six presets, A1 primary.
                AppIconPickerSection()
                    .settingsGlassRow()
                #endif
            }
            .settingsGlassRow()

            #if os(iOS)
            Section("背景") {
                NavigationLink(value: SettingsView.SettingsPage.wallpaper) {
                    HStack {
                        Text("壁纸")
                        Spacer()
                        Text(wallpaperSummary)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .settingsGlassRow()
            #endif

            #if os(iOS)
            Section {
                Toggle("动态封面（实验性）", isOn: $motionCoverEnabled)
                Toggle("锁屏动态封面", isOn: $lockScreenMotionCoverEnabled)
            } header: {
                Text("播放页")
            } footer: {
                Text("播放页动态封面所有播放模式都有，点封面进歌词。锁屏动态封面需 iOS 26：锁屏点封面全屏播放匹配到的动态封面；没有匹配时封面本地缓推。")
            }
            .settingsGlassRow()
            #endif

            #if os(iOS)
            WidgetChannelStatusSection()
                .settingsGlassRow()
            #endif

            SyncSettingsSection()

            Section {
                NavigationLink {
                    RuntimeLogView()
                } label: {
                    Label("运行日志", systemImage: "list.bullet.rectangle")
                }
            }
            .settingsGlassRow()

            #if os(macOS)
            Section {
                Toggle("在菜单栏显示", isOn: $showMenuBarPlayer)
                NavigationLink(value: SettingsView.SettingsPage.shortcuts) {
                    Label("快捷键", systemImage: "keyboard")
                }
            }
            .settingsGlassRow()
            #endif
        }
    }

    /// "已开启" / "已关闭" / "未设置" for the wallpaper row.
    private var wallpaperSummary: String {
        if settings.wallpaperEnabled { return "已开启" }
        return settings.wallpaperCurrent.isEmpty ? "未设置" : "已关闭"
    }
}

/// 关于：version, update checks, project links, licenses and the
/// disclaimer. Owns the disclaimer sheet state (it used to live on
/// the settings home).
struct SettingsAboutPage: View {
    @State private var showsDisclaimer = false

    var body: some View {
        SettingsSubPage(title: "关于") {
            AboutSections(
                info: HAoAboutInfo(version: appVersion, build: appBuild ?? "—"),
                showsDisclaimer: $showsDisclaimer
            )
        }
        .sheet(isPresented: $showsDisclaimer) { DisclaimerView().sheetWallpaperBackground() }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    private var appBuild: String? {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String
    }
}


/// 运行日志：diagnostics ring buffer, filter by category, export
/// as text. No sensitive data is recorded.
struct RuntimeLogView: View {
    @ObservedObject private var log = RuntimeLog.shared
    @State private var filter = "全部"
    @State private var exportURL: URL?

    private var categories: [String] { ["全部"] + RuntimeLog.Category.all }
    private var shown: [RuntimeLog.Entry] { log.filtered(filter) }

    var body: some View {
        Form {
            Section {
                Picker("分类", selection: $filter) {
                    ForEach(categories, id: \.self) { Text($0).tag($0) }
                }
                Button("复制日志") {
                    Platform.copyToPasteboard(
                        string: log.exportText(category: filter == "全部" ? nil : filter))
                }
                .disabled(shown.isEmpty)
                if let exportURL {
                    ShareLink(item: exportURL) {
                        Label("导出日志文件", systemImage: "square.and.arrow.up")
                    }
                    .disabled(shown.isEmpty)
                }
                Button("清空日志", role: .destructive) { log.clear() }
                    .disabled(log.entries.isEmpty)
            } footer: {
                Text("记录启动、账号、播放与音源、下载、同步，以及发热、耗电与卡顿线索；不记录 Cookie、登录令牌或搜索词。导出后可随问题反馈提交。")
            }
            .settingsGlassRow()
            Section {
                if shown.isEmpty {
                    EmptyStateView(
                        icon: "list.bullet.rectangle",
                        title: log.entries.isEmpty ? "暂无运行日志" : "这个分类暂无日志",
                        subtitle: log.entries.isEmpty
                            ? "启动、播放、登录等运行记录会出现在这里"
                            : "换一个分类看看"
                    )
                } else {
                    ForEach(shown.reversed()) { entry in
                        VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                            Text(entry.message)
                                .font(Theme.Typography.caption)
                                .textSelection(.enabled)
                            Text("\(entry.category) · \(entry.time.formatted(date: .omitted, time: .standard))")
                                .font(Theme.Typography.badge)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .settingsGlassRow()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .sheetWallpaperBackground()
        .navigationTitle("运行日志")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear { refreshExport() }
        .onChange(of: filter) { _ in refreshExport() }
        .onChange(of: log.entries.count) { _ in refreshExport() }
    }

    private func refreshExport() {
        exportURL = try? log.writeExportFile(category: filter == "全部" ? nil : filter)
    }
}
