import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


struct SodaUpdate {
    let versionLabel: String
    let notes: String?
    let downloadURL: URL
    let releaseURL: URL
}

enum SodaUpdateChecker {
    static let websiteURL = URL(string: "https://lauranthao.github.io/Soda/")!
    static let repositoryURL = URL(string: "https://github.com/lauranthao/Soda")!
    private static let latestReleaseURL =
        URL(string: "https://api.github.com/repos/lauranthao/Soda/releases?per_page=10")!

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.1"
    }
    static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: URL
            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }
        let tagName: String
        let draft: Bool?
        let prerelease: Bool?
        let name: String?
        let body: String?
        let htmlURL: URL
        let assets: [Asset]
        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case draft, prerelease
            case name, body, assets
            case htmlURL = "html_url"
        }
    }

    enum CheckError: LocalizedError {
        case noRelease
        case badResponse
        var errorDescription: String? {
            switch self {
            case .noRelease: return "还没有发布过发行版。"
            case .badResponse: return "更新服务暂时没响应，稍后再试。"
            }
        }
    }

    /// Returns the newer release, or nil when already up to date.
    static func check() async throws -> SodaUpdate? {
        // Never serve a cached answer: a stale "latest" from before a
        // release was published reads as already up to date.
        var request = URLRequest(
            url: latestReleaseURL,
            cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
            timeoutInterval: 15)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Soda/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            if http.statusCode == 404 { throw CheckError.noRelease }
            throw CheckError.badResponse
        }
        let releases = try JSONDecoder().decode([Release].self, from: data)
        // Pick the highest version/build among published releases
        // instead of trusting list order or a single latest pointer.
        let published = releases.filter { $0.draft != true && $0.prerelease != true }
        guard let release = published.max(by: {
            rank(tag: $0.tagName).lexicographicallyPrecedes(rank(tag: $1.tagName))
        })
        else { throw CheckError.noRelease }
        guard isNewer(tag: release.tagName) else { return nil }
        let package = release.assets.first { $0.name.lowercased().hasSuffix(".ipa") }
        let notes = release.body.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return SodaUpdate(
            versionLabel: release.name?.isEmpty == false ? release.name! : release.tagName,
            notes: notes?.isEmpty == true ? nil : notes,
            downloadURL: package?.browserDownloadURL ?? release.htmlURL,
            releaseURL: release.htmlURL)
    }

    private static func rank(tag: String) -> [Int] {
        let lowered = tag.lowercased()
        let core = versionCore(in: lowered) ?? [0, 0, 0]
        let build = firstNumber(in: lowered, pattern: #"build[-_ ]?(\d+)"#) ?? 0
        return core + [build]
    }

    private static func isNewer(tag: String) -> Bool {
        let lowered = tag.lowercased()
        let releaseBuild = firstNumber(in: lowered, pattern: #"build[-_ ]?(\d+)"#)
        let currentBuildNumber = Int(currentBuild) ?? 0
        if let core = versionCore(in: lowered) {
            let current = versionCore(in: currentVersion) ?? [0, 0, 0]
            if core != current { return core.lexicographicallyPrecedes(current) == false }
            // Same version: only a higher build number is an update.
            guard let releaseBuild else { return false }
            return releaseBuild > currentBuildNumber
        }
        if let releaseBuild { return releaseBuild > currentBuildNumber }
        // Unrecognised tag shape: surface it rather than hide a release.
        return lowered != "v\(currentVersion)" && lowered != currentVersion
    }

    private static func versionCore(in text: String) -> [Int]? {
        guard let match = firstMatch(in: text, pattern: #"(\d+)\.(\d+)(?:\.(\d+))?"#) else {
            return nil
        }
        var parts = [match[1], match[2]].compactMap { $0.flatMap(Int.init) }
        parts.append(match.count > 3 ? (match[3].flatMap(Int.init) ?? 0) : 0)
        return parts
    }

    private static func firstNumber(in text: String, pattern: String) -> Int? {
        firstMatch(in: text, pattern: pattern)?[1].flatMap(Int.init)
    }

    private static func firstMatch(in text: String, pattern: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        return (0..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            guard range.location != NSNotFound,
                  let swiftRange = Range(range, in: text) else { return nil }
            return String(text[swiftRange])
        }
    }
}

struct SettingsView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    var fixtureAppearanceOnly = false
    @EnvironmentObject var player: Player
    @Environment(\.openURL) private var openURL
    @State private var message: String?
    @State private var checkingUpdate = false
    @State private var availableUpdate: SodaUpdate?
    @State private var updatingSource = false
    @State private var checkingLines = false
    @State private var updateTask: Task<Void, Never>?
    @State private var sourceTask: Task<Void, Never>?
    @State private var lineTask: Task<Void, Never>?
    @State private var lineResults: [NativeLine: NativeLineProbeResult] = [:]
    @State private var lastSourceUpdate: Date? = NativeSourceProvider.lastConfigurationUpdate
    @State private var sourceConfig: NativeSourceConfig = .current
    @State private var expandedSections: Set<String>
    init(fixtureAppearanceOnly: Bool = false) {
        self.fixtureAppearanceOnly = fixtureAppearanceOnly
        _expandedSections = State(initialValue: fixtureAppearanceOnly
            ? ["外观"] : ["音质", "播放", "外观"])
    }
    @State private var showCarMode = false
    @State private var exportURL: URL?
    @State private var showExportShare = false
    @AppStorage("showTranslation") private var showTranslation = true
    @AppStorage("showRomaji") private var showRomaji = true
    @AppStorage("offlineMode") private var offlineMode = false
    @AppStorage("soda.weeklyReport") private var weeklyReport = false
    @ObservedObject private var themeStore = ThemeStore.shared
    @ObservedObject private var scriptStore = LXScriptStore.shared
    @AppStorage("soda.lyricFontScale") private var lyricFontScale = 1.0
    @AppStorage("soda.playerStyle") private var playerStyleRaw = PlayerStyle.classic.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func sectionBinding(_ name: String) -> Binding<Bool> {
        Binding(get: { expandedSections.contains(name) },
                set: { if $0 { expandedSections.insert(name) } else { expandedSections.remove(name) } })
    }
    private func sectionLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(sodaOnAccent)
                .frame(width: 28, height: 28)
                .background(LinearGradient(colors: [sodaColor, sodaMuted],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(title).font(.headline)
        }
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                SodaPageHeader(title: "设置",
                               subtitle: "音质、播放、外观和数据都在这里。")
                    .padding(.horizontal, SodaLayout.inset)
                    .padding(.top, SodaSpacing.sm)
                    .padding(.bottom, SodaSpacing.md)
                Form {
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("音质")) {
                    Picker("播放音质", selection: Binding(
                        get: { player.quality },
                        set: { player.setQuality($0) })) {
                        ForEach(Quality.allCases) { q in Text(q.name).tag(q) }
                    }
                    Picker("下载音质", selection: $player.downloadQuality) {
                        ForEach(Quality.allCases) { q in Text(q.name).tag(q) }
                    }
                    Text("这首歌拿不到所选音质时自动降到能播的档，不会把低档冒充高档。")
                        .font(.caption).foregroundStyle(sodaPalette.secondary)
                    } label: {
                        sectionLabel("音质", "waveform")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("播放")) {
                    Toggle("AutoMix 交叉淡化", isOn: $player.autoMix)
                    Toggle("动态封面（播放页 + 锁屏）", isOn: $player.dynamicCover)
                    Toggle("锁屏显示歌词", isOn: $player.lockLyrics)
                    Toggle("音量均衡", isOn: $player.loudnessNormalize)
                    Toggle("智能音频引擎", isOn: $player.smartAudio)
                    Text("播不了时自动换线路、降音质继续播；卡顿时更快恢复；会记住哪条线路最近更稳。所选音质仍是上限，不会冒充高档。")
                        .font(.caption).foregroundStyle(sodaPalette.secondary)
                    Toggle("歌词翻译", isOn: $showTranslation)
                    Toggle("歌词罗马音", isOn: $showRomaji)
                    Stepper(value: Binding(
                        get: { player.lyricOffset },
                        set: { player.setLyricOffset($0) }),
                            in: -5...5, step: 0.5) {
                        HStack {
                            Text("歌词偏移")
                            Spacer()
                            Text(player.lyricOffset == 0
                                 ? "无偏移"
                                 : String(format: "%+.1f 秒",
                                          player.lyricOffset))
                                .foregroundStyle(sodaPalette.secondary)
                                .monospacedDigit()
                        }
                    }
                    Text("歌词对不上时微调：正数让歌词提前，负数让歌词延后，每步 0.5 秒。")
                        .font(.caption).foregroundStyle(sodaPalette.secondary)
                    Menu {
                        if player.sleepEndsAt != nil {
                            TimelineView(.periodic(from: Date(), by: 1)) { context in
                                Text("剩余 \(player.sleepRemainingText(at: context.date) ?? "0:00")")
                            }
                            Button("再延 10 分钟") { player.extendSleep() }
                            Divider()
                        }
                        ForEach([5, 15, 30, 45, 60, 90], id: \.self) { minutes in
                            Button("\(minutes) 分钟") {
                                player.setSleep(minutes: minutes)
                            }
                        }
                        Button("播完这首停") { player.setSleepAfterCurrent() }
                        if player.sleepLabel != nil {
                            Button("取消定时", role: .destructive) { player.clearSleep() }
                        }
                    } label: {
                        HStack {
                            Text("睡眠定时").foregroundStyle(sodaPalette.text)
                            Spacer()
                            if player.sleepEndsAt != nil {
                                TimelineView(.periodic(from: Date(), by: 1)) { context in
                                    Text("剩余 \(player.sleepRemainingText(at: context.date) ?? "0:00")")
                                        .foregroundStyle(sodaPalette.secondary)
                                        .monospacedDigit()
                                }
                            } else {
                                Text(player.sleepLabel ?? "关").foregroundStyle(sodaPalette.secondary)
                            }
                        }
                    }
                    } label: {
                        sectionLabel("播放", "play.circle.fill")
                    }
                }
                .themeCardRow()
                Section {
                    NavigationLink {
                        SodaScriptPage()
                    } label: {
                        HStack {
                            sectionLabel("解析脚本", "curlybraces")
                            Spacer()
                            Text(scriptStore.entries.isEmpty
                                 ? "未导入"
                                 : "已导入 \(scriptStore.entries.count) 份")
                                .foregroundStyle(sodaPalette.secondary)
                        }
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("外观")) {
                    if !fixtureAppearanceOnly {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("播放器样式").font(.body)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                            ForEach(PlayerStyle.allCases) { style in
                                Button { withAnimation(.easeInOut(duration: 0.3)) { playerStyleRaw = style.rawValue } } label: {
                                    VStack(spacing: 6) {
                                        PlayerStylePreview(style: style)
                                        Text(style.name).font(.caption.weight(playerStyleRaw == style.rawValue ? .bold : .regular)).lineLimit(1)
                                    }.frame(maxWidth: .infinity).padding(.vertical, 8)
                                    .background(playerStyleRaw == style.rawValue ? SodaThemeTokens.accentSoft.opacity(0.7) : sodaPalette.text.opacity(0.04), in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous).strokeBorder(playerStyleRaw == style.rawValue ? sodaColor : sodaPalette.text.opacity(0.08), lineWidth: playerStyleRaw == style.rawValue ? 1.5 : 0.5))
                                }.buttonStyle(SodaPressButtonStyle()).accessibilityLabel("播放器样式 \(style.name)").accessibilityAddTraits(playerStyleRaw == style.rawValue ? [.isSelected] : [])
                            }
                        }
                    }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("主题").font(.body)
                        Picker("外观模式", selection: Binding(
                            get: { themeStore.appearance },
                            set: { themeStore.setAppearance($0) })) {
                            Text("跟随系统").tag(ThemeStore.systemSelection)
                            Text("浅色").tag("light")
                            Text("深色").tag("dark")
                        }
                        .pickerStyle(.segmented)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 10)], spacing: 10) {
                            ForEach(SodaThemes.all) { theme in
                                ThemePreviewCell(
                                    name: theme.name,
                                    palette: theme.palette(
                                        isDark: themeStore.effectiveIsDark),
                                    selected: themeStore.selection
                                        == theme.id) {
                                    themeStore.select(theme)
                                }
                            }
                            ThemePreviewCell(
                                name: "自定义",
                                palette: SodaThemes.custom(
                                    accentHex: themeStore.customAccentHex,
                                    backgroundHex: themeStore
                                        .customBackgroundHex),
                                selected: themeStore.selection
                                    == ThemeStore.customSelection) {
                                themeStore.selection
                                    = ThemeStore.customSelection
                            }
                        }
                        ColorPicker("自定义强调色", selection: Binding(
                            get: { themeStore.customAccentColor },
                            set: { themeStore.setCustomAccent($0) }),
                            supportsOpacity: false)
                        ColorPicker("自定义背景色", selection: Binding(
                            get: { themeStore.customBackgroundColor },
                            set: { themeStore.setCustomBackground($0) }),
                            supportsOpacity: false)
                        Text("每个主题都有浅色和深色两套；跟随系统时随设备明暗切换，也可以固定浅色或深色。自定义颜色选好立刻生效。")
                            .font(.caption).foregroundStyle(sodaPalette.secondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("歌词字号")
                            Spacer()
                            Text("\(Int(lyricFontScale * 100))%")
                                .foregroundStyle(sodaPalette.secondary).monospacedDigit()
                        }
                        Slider(value: $lyricFontScale, in: 0.8...1.6, step: 0.05) {
                            Text("歌词字号")
                        } minimumValueLabel: {
                            Text("小").font(.caption).foregroundStyle(sodaPalette.secondary)
                        } maximumValueLabel: {
                            Text("大").font(.caption).foregroundStyle(sodaPalette.secondary)
                        }
                        Text("歌词预览这一行")
                            .font(.system(size: 20 * lyricFontScale, weight: .bold))
                            .lineLimit(1)
                    }
                    } label: {
                        sectionLabel("外观", "paintpalette.fill")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("音效")) {
                    if let custom = player.eqCustomName {
                        HStack {
                            Text("均衡器")
                            Spacer()
                            Text("自定义 · \(custom)")
                                .foregroundStyle(sodaPalette.secondary)
                        }
                    }
                    Picker("均衡器", selection: $player.eqPreset) {
                        ForEach(EQPreset.allCases) { preset in Text(preset.name).tag(preset) }
                    }
                    NavigationLink {
                        SodaAudioLabView()
                    } label: {
                        Label("音频实验室", systemImage: "waveform.path.ecg")
                    }
                    Text("均衡器预设、自定义频段和当前播放的音频信息在音频实验室里。")
                        .font(.caption).foregroundStyle(sodaPalette.secondary)
                    } label: {
                        sectionLabel("音效", "slider.horizontal.3")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("解析服务")) {
                    Button {
                        updateSource()
                    } label: {
                        HStack {
                            Text(updatingSource ? "更新中…" : "更新线路配置")
                            Spacer()
                            if updatingSource { ProgressView() }
                        }
                    }.disabled(updatingSource)
                    SodaSettingsRow(title: "配置版本",
                                    value: "v\(sourceConfig.version)")
                    SodaSettingsRow(title: "同歌匹配容差",
                                    value: "\(sourceConfig.matchTier1Seconds) 秒 / \(sourceConfig.matchTier2Seconds) 秒")
                    SodaSettingsRow(title: "备用线路启动上限",
                                    value: "\(sourceConfig.hedgeFastMS)/\(sourceConfig.hedgeNormalMS)ms")
                    Text("一条线路迟迟没响应时，最迟等这么久就并行试备用线路，只会提前、不会延后。")
                        .font(.caption).foregroundStyle(sodaPalette.secondary)
                    SodaSettingsRow(title: "下一首预解析",
                                    value: "提前 \(sourceConfig.preresolveLeadSeconds) 秒")
                    if let lastSourceUpdate {
                        HStack {
                            Text("上次更新").foregroundStyle(sodaPalette.secondary)
                            Spacer()
                            Text(lastSourceUpdate.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(sodaPalette.secondary)
                        }
                    }
                    SodaSettingsRow(title: "配置校验",
                                    value: NativeSourceProvider.lastConfigurationValidation == nil
                                        ? "内置配置" : "已通过签名校验")
                    Button(role: .destructive) {
                        sourceConfig = NativeSourceConfig.resetToDefaults()
                        message = "已恢复内置线路配置 v\(sourceConfig.version)，点更新线路配置可重新拉取。"
                    } label: {
                        Text("恢复内置线路配置")
                    }
                    Button {
                        checkLines()
                    } label: {
                        HStack {
                            Text(checkingLines ? "检测中…" : "检测线路")
                            Spacer()
                            if checkingLines { ProgressView() }
                        }
                    }.disabled(checkingLines)
                    Text("检测的是固定测试歌能不能拿到播放地址和耗时，不代表每首歌都能播；不通时下面写明原因。")
                        .font(.caption).foregroundStyle(sodaPalette.secondary)
                    ForEach(NativeLine.allCases) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(line.displayName)
                                Spacer()
                                if let result = lineResults[line] {
                                    Text(result.isReachable ? "测试歌通 \(result.milliseconds)ms" : "测试歌不通 \(result.milliseconds)ms")
                                        .foregroundStyle(result.isReachable ? sodaPalette.success : sodaAccentText)
                                } else {
                                    Text(checkingLines ? "检测中" : "未检测")
                                        .foregroundStyle(sodaPalette.secondary)
                                }
                            }
                            if let result = lineResults[line], !result.isReachable {
                                Text(result.displayReason)
                                    .font(.caption).foregroundStyle(sodaPalette.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    } label: {
                        sectionLabel("解析服务", "antenna.radiowaves.left.and.right")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("通用")) {
                    NavigationLink {
                        StorageSpaceView()
                    } label: {
                        Label("存储空间", systemImage: "internaldrive")
                    }
                    Button { showCarMode = true } label: {
                        Label("车载模式", systemImage: "car.fill")
                    }
                    Toggle("离线模式", isOn: $offlineMode)
                    Toggle("听歌周报推送（每周一）", isOn: $weeklyReport)
                        .onChange(of: weeklyReport) { on in
                            if on { Library.shared.scheduleWeeklyReport() }
                            else { Library.shared.cancelWeeklyReport() }
                        }
                    Button { exportBackup() } label: {
                        Label("导出歌单数据", systemImage: "square.and.arrow.up")
                    }
                    NavigationLink {
                        SodaBackupView()
                    } label: {
                        Label("导入歌单数据", systemImage: "square.and.arrow.down")
                    }
                    Text("导出包含我喜欢、本地歌单、最近播放、听歌记录和收藏的歌手专辑，存成文件换手机也不丢。导入先预览校验，再合并去重，不覆盖现有数据。")
                        .font(.caption).foregroundStyle(sodaPalette.secondary)
                    } label: {
                        sectionLabel("通用", "gearshape.fill")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("帮助与隐私")) {
                    Text("导入歌单：在资料库点导入，粘贴歌单链接即可，导入的歌会合并进本机歌单。")
                        .font(.subheadline).foregroundStyle(sodaPalette.secondary)
                    Text("备份：在通用里导出歌单数据，换手机或重装前先导出，导入时合并去重，不覆盖现有数据。")
                        .font(.subheadline).foregroundStyle(sodaPalette.secondary)
                    Text("离线播放：先把歌曲下载到本机，再打开通用里的离线模式，已下载的歌断网也能播。")
                        .font(.subheadline).foregroundStyle(sodaPalette.secondary)
                    Text("收藏、歌单、最近播放和听歌记录都存在本机，不用注册账号。搜索和播放时只向解析服务发送歌曲名、歌手名等找歌必需的信息。")
                        .font(.subheadline).foregroundStyle(sodaPalette.secondary)
                    Text("权限只在用到时才问：通知用来发听歌周报（在通用里开关）；相册只用来把你生成的听歌报告图片存进去；文件只用来导入你选的本地音频和备份；剪贴板只在打开应用时看一眼有没有 Soda 分享口令，有才打开对应歌曲。")
                        .font(.subheadline).foregroundStyle(sodaPalette.secondary)
                    NavigationLink {
                        DiagnosticsView()
                    } label: {
                        Label("反馈与诊断", systemImage: "stethoscope")
                            .frame(minHeight: SodaLayout.touchTarget)
                    }
                    } label: {
                        sectionLabel("帮助与隐私", "questionmark.circle.fill")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("关于")) {
                    SodaSettingsRow(title: "Soda",
                                    value: "\(SodaUpdateChecker.currentVersion) (\(SodaUpdateChecker.currentBuild))")
                    SodaSettingsRow(title: "发行人", value: "HAo Studio")
                    Link(destination: SodaUpdateChecker.websiteURL) {
                        HStack {
                            Text("官网"); Spacer()
                            Text("lauranthao.github.io/Soda")
                                .font(.subheadline).foregroundStyle(sodaPalette.secondary)
                                .lineLimit(1)
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(sodaPalette.secondary)
                        }
                    }
                    .foregroundStyle(sodaPalette.text)
                    Link(destination: SodaUpdateChecker.repositoryURL) {
                        HStack {
                            Text("GitHub"); Spacer()
                            Text("github.com/lauranthao/Soda")
                                .font(.subheadline).foregroundStyle(sodaPalette.secondary)
                                .lineLimit(1)
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(sodaPalette.secondary)
                        }
                    }
                    .foregroundStyle(sodaPalette.text)
                    Button {
                        checkForUpdate()
                    } label: {
                        HStack {
                            Label("检查更新", systemImage: "arrow.down.circle")
                            Spacer()
                            if checkingUpdate { ProgressView() }
                        }
                    }.disabled(checkingUpdate)
                    if let availableUpdate {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("新版本 \(availableUpdate.versionLabel)")
                                .font(.headline)
                            if let notes = availableUpdate.notes, !notes.isEmpty {
                                Text(notes)
                                    .font(.caption).foregroundStyle(sodaPalette.secondary)
                                    .lineLimit(6)
                            }
                            HStack(spacing: SodaSpacing.md) {
                                SodaButton(title: "下载更新",
                                           icon: "arrow.down.to.line",
                                           kind: .primary) {
                                    openURL(availableUpdate.downloadURL)
                                }
                                SodaButton(title: "查看发行页",
                                           kind: .secondary) {
                                    openURL(availableUpdate.releaseURL)
                                }
                            }
                            Text("下载后用 TrollStore 或自签工具安装，覆盖旧版即可，歌单和喜欢不会丢。")
                                .font(.caption).foregroundStyle(sodaPalette.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    Text("无登录，歌单和喜欢都存在本机。")
                        .font(.caption).foregroundStyle(sodaPalette.secondary)
                    NavigationLink {
                        SodaLicenseView()
                    } label: {
                        Label("开源许可", systemImage: "doc.text")
                    }
                    } label: {
                        sectionLabel("关于", "info.circle.fill")
                    }
                }
                .themeCardRow()
                Section {
                    Color.clear
                        .frame(height: SodaLayout.bottomClearance)
                        .listRowSeparator(.hidden)
                }
                .listRowBackground(Color.clear)
                }
            }
            .themeBackground()
            .floatingDetailBar(isDark: sodaPalette.isDark)
            .onDisappear {
                updateTask?.cancel()
                updateTask = nil
                sourceTask?.cancel()
                sourceTask = nil
                lineTask?.cancel()
                lineTask = nil
                checkingUpdate = false
                updatingSource = false
                checkingLines = false
            }
            .tint(sodaMuted)
            .animation(SodaMotion.animation(reduceMotion: reduceMotion, kind: .standard), value: expandedSections)
            .sheet(isPresented: $showExportShare) {
                VStack(spacing: 18) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 40)).foregroundStyle(sodaColor)
                    Text("歌单备份已生成").font(.headline)
                    Text(exportURL?.lastPathComponent ?? "")
                        .font(.caption).foregroundStyle(sodaPalette.secondary)
                    if let exportURL {
                        ShareLink(item: exportURL,
                                  preview: SharePreview("Soda 歌单备份")) {
                            Label("保存或分享备份文件", systemImage: "square.and.arrow.up")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity).frame(height: 50)
                                .foregroundStyle(sodaOnAccent)
                                .background(sodaGradient, in: Capsule())
                        }
                        .buttonStyle(SodaPressButtonStyle())
                    }
                    SodaButton(title: "关闭", kind: .ghost, expands: false) {
                        showExportShare = false
                    }
                }
                .padding(24)
                .sodaBottomSheet(.compact)
            }
            .fullScreenCover(isPresented: $showCarMode) {
                CarModeView().environmentObject(player).environmentObject(Library.shared)
            }
            .floatingDetailBar(isDark: sodaPalette.isDark)
            .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("好") { message = nil }
            } message: { Text(message ?? "") }
        }
    }
    private func exportBackup() {
        do {
            exportURL = try Library.shared.exportBackupFile()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "soda.lastBackupExport")
            showExportShare = true
        } catch {
            message = sodaHumanMessage(error, fallback: "导出失败，检查存储空间后重试。")
        }
    }
    private func checkForUpdate() {
        checkingUpdate = true
        updateTask?.cancel()
        updateTask = Task {
            do {
                if let update = try await SodaUpdateChecker.check() {
                    guard !Task.isCancelled else { return }
                    availableUpdate = update
                } else {
                    guard !Task.isCancelled else { return }
                    availableUpdate = nil
                    message = "已是最新版（\(SodaUpdateChecker.currentVersion) build \(SodaUpdateChecker.currentBuild)）。"
                }
            } catch {
                guard !Task.isCancelled else { return }
                message = sodaHumanMessage(error, fallback: "检查更新失败，检查网络后重试。")
            }
            guard !Task.isCancelled else { return }
            checkingUpdate = false
            updateTask = nil
        }
    }
    private func updateSource() {
        updatingSource = true
        sourceTask?.cancel()
        sourceTask = Task {
            do {
                let update = try await NativeSourceProvider.refreshConfiguration()
                guard !Task.isCancelled else { return }
                lastSourceUpdate = update.updatedAt
                sourceConfig = update.config
                message = "线路配置已更新（v\(update.config.version)，共 \(update.lines.count) 条线路）。"
                updatingSource = false
                sourceTask = nil
                checkLines()
                return
            } catch {
                guard !Task.isCancelled else { return }
                message = sodaHumanMessage(error, fallback: "更新失败，检查网络后重试。")
            }
            guard !Task.isCancelled else { return }
            updatingSource = false
            sourceTask = nil
        }
    }
    private func checkLines() {
        checkingLines = true
        lineResults = [:]
        lineTask?.cancel()
        lineTask = Task {
            await withTaskGroup(of: NativeLineProbeResult.self) { group in
                for line in NativeLine.allCases {
                    group.addTask { await NativeSourceProvider.probe(line: line) }
                }
                for await result in group {
                    guard !Task.isCancelled else {
                        group.cancelAll()
                        return
                    }
                    lineResults[result.line] = result
                }
            }
            guard !Task.isCancelled else { return }
            checkingLines = false
            lineTask = nil
        }
    }
}

struct EmptyState: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String; let icon: String; var detail: String? = nil
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 38, weight: .semibold)).foregroundStyle(sodaOnAccent)
                .frame(width: 88, height: 88)
                .background(sodaGradient, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.30), lineWidth: 0.5))
                .shadow(color: sodaColor.opacity(0.32), radius: 16, y: 8)
            Text(title).font(.title3.weight(.bold)).tracking(-0.3)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(sodaPalette.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 32)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


struct PlayerStylePreview: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let style: PlayerStyle
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(previewColors.0)
            VStack(spacing: 4) {
                switch style {
                case .classic: RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.9)).frame(width: 34, height: 34)
                case .fullscreen: Image(systemName: "music.note").font(.title3).foregroundStyle(.white)
                case .poster: Text("SODA").font(.caption2.weight(.bold)).tracking(2).foregroundStyle(.white)
                case .turntable, .vinyl: Circle().fill(.black).frame(width: 36, height: 36).overlay(Circle().fill(sodaColor).frame(width: 12, height: 12))
                case .glass: RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.35)).frame(width: 40, height: 30).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.6), lineWidth: 0.5))
                }
                Capsule().fill(.white.opacity(0.85)).frame(width: 30, height: 3)
                Capsule().fill(.white.opacity(0.45)).frame(width: 22, height: 3)
            }
        }.frame(height: 64).accessibilityHidden(true)
    }
    private var previewColors: (Color, Color) {
        switch style {
        case .classic: return (sodaDeep, sodaColor); case .fullscreen: return (.black, .gray)
        case .poster: return (Color(red: 0.12, green: 0.12, blue: 0.18), .black)
        case .turntable: return (Color(red: 0.55, green: 0.38, blue: 0.22), .brown)
        case .glass: return (Color(red: 0.35, green: 0.55, blue: 0.75), .blue)
        case .vinyl: return (Color(red: 0.92, green: 0.88, blue: 0.78), .white)
        }
    }
}

/// One theme in the appearance grid: page colour, card strip and
/// accent dot, with the name under it and a ring when selected.
struct ThemePreviewCell: View {
    let name: String
    let palette: SodaPalette
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.background)
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(palette.text.opacity(0.75))
                            .frame(width: 26, height: 5)
                        Capsule().fill(palette.card)
                            .overlay(Capsule().strokeBorder(
                                palette.separator, lineWidth: 0.5))
                            .frame(width: 40, height: 12)
                    }
                    .padding(8)
                    Circle().fill(palette.accent)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(
                            palette.background, lineWidth: 2))
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: .bottomTrailing)
                        .padding(6)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body.weight(.bold))
                            .foregroundStyle(palette.accent)
                            .background(Circle().fill(palette.background))
                            .frame(maxWidth: .infinity,
                                   maxHeight: .infinity,
                                   alignment: .topTrailing)
                            .padding(5)
                    }
                }
                .frame(height: 56)
                .overlay(RoundedRectangle(cornerRadius: 12,
                                          style: .continuous)
                    .strokeBorder(selected ? palette.accent
                                  : palette.text.opacity(0.10),
                                  lineWidth: selected ? 2 : 0.5))
                Text(name)
                    .font(.caption.weight(selected ? .bold : .regular))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(SodaPressButtonStyle())
        .accessibilityLabel("主题 \(name)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}

/// Open-source licence page. Soda itself ships under
/// AGPL-3.0; the full licence texts live in the project
/// repository, linked here rather than retyped in the app
/// where they could drift from the shipped copies.
struct SodaLicenseView: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @Environment(\.openURL) private var openURL
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xl) {
                PageTitleHeader(title: "开源许可")
                Text("Soda 以 GNU Affero 通用公共许可证第 3 版（AGPL-3.0）发布。你可以自由使用、研究和分享本应用；分发修改版时需要按许可证公开对应源码。")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                Text("iOS 版未包含第三方开源组件，只使用系统框架。项目源码附带 NOTICE 与许可文本（AGPL-3.0、GPL-3.0、LGPL-3.0），完整文本以仓库中的文件为准。")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                SodaButton(title: "查看项目源码与许可文本",
                           icon: "arrow.up.right", kind: .secondary) {
                    openURL(SodaUpdateChecker.repositoryURL)
                }
                Color.clear.frame(height: SodaLayout.bottomClearance)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .floatingDetailBar(isDark: sodaPalette.isDark)
    }
}

/// UIKit document picker for script files. SwiftUI fileImporter can leave
/// script files unselectable on newer iOS; the UIKit picker with asCopy
/// and multiple selection lets any file be picked and read afterwards.
@MainActor
final class SodaScriptPicker: ObservableObject {
    private var delegate: Delegate?
    func present(_ completion: @escaping @MainActor ([URL]) -> Void) {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [.item, .data, .javaScript, .plainText],
            asCopy: true)
        picker.allowsMultipleSelection = true
        let delegate = Delegate { [weak self] urls in
            self?.delegate = nil
            guard let urls, !urls.isEmpty else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                completion(urls)
            }
        }
        self.delegate = delegate
        picker.delegate = delegate
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var top = (scene?.windows.first(where: \.isKeyWindow) ?? scene?.windows.first)?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        top?.present(picker, animated: true)
    }
    private final class Delegate: NSObject, UIDocumentPickerDelegate {
        let onFinish: @MainActor ([URL]?) -> Void
        init(onFinish: @escaping @MainActor ([URL]?) -> Void) { self.onFinish = onFinish }
        func documentPicker(_ controller: UIDocumentPickerViewController,
                            didPickDocumentsAt urls: [URL]) {
            MainActor.assumeIsolated { onFinish(urls) }
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            MainActor.assumeIsolated { onFinish(nil) }
        }
    }
}

// MARK: - 解析脚本独立页
struct SodaScriptPage: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @ObservedObject private var scriptStore = LXScriptStore.shared
    @State private var scriptLink = ""
    @State private var scriptPaste = ""
    @State private var importingScript = false
    @StateObject private var scriptPicker = SodaScriptPicker()
    @State private var pendingScript:
        (text: String, name: String, clearPaste: Bool)?
    @State private var duplicateScriptName: String?
    /// Duplicates found during a serial batch import,
    /// decided one at a time after the batch finishes.
    @State private var pendingDuplicates:
        [(text: String, name: String, dupName: String,
          clearPaste: Bool)] = []
    @State private var pendingSummary: String?
    @State private var message: String?
    @State private var speedResults: [String: String] = [:]
    @State private var speedMS: [String: Int] = [:]
    @State private var speedDigests: [String: String] = [:]
    @State private var speedGenerations: [String: Int] = [:]
    @State private var testingIDs: Set<String> = []
    @State private var showsLinkPrompt = false
    @State private var showsPaste = false
    @State private var pendingDeletion: LXScriptEntry?
    @AppStorage("soda.scriptSortBySpeed") private var sortBySpeed = false
    private var shownEntries: [LXScriptEntry] {
        if sortBySpeed {
            return scriptStore.entries.sorted {
                (speedMS[$0.id] ?? Int.max) < (speedMS[$1.id] ?? Int.max)
            }
        }
        // Enabled first, disabled after, order kept automatically.
        return scriptStore.entries.filter(\.enabled)
            + scriptStore.entries.filter { !$0.enabled }
    }
    var body: some View {
        Form {
            Section {
                ForEach(shownEntries) { entry in row(entry) }
                .onDelete { offsets in
                    // Swipe delete asks first, same as the
                    // long-press menu; it must not delete
                    // on the swipe alone.
                    if let first = offsets.first {
                        let entry = shownEntries[first]
                        DispatchQueue.main.asyncAfter(
                            deadline: .now() + 0.35) {
                            pendingDeletion = entry
                        }
                    }
                }
                if scriptStore.entries.isEmpty {
                    Text("还没有导入脚本。")
                        .font(.caption).foregroundStyle(sodaPalette.secondary)
                }
                if scriptStore.entries.contains(where: \.enabled) {
                    Button {
                        Task { await testAllSpeed() }
                    } label: {
                        actionLabel(testingIDs.isEmpty ? "检测延迟" : "正在检测延迟…",
                                    systemImage: "speedometer")
                    }
                    .disabled(!testingIDs.isEmpty)
                }
                Button {
                    scriptPicker.present { urls in importScriptFiles(urls) }
                } label: {
                    actionLabel("本地导入", systemImage: "doc.badge.plus")
                }
                .disabled(importingScript)
                Button {
                    showsLinkPrompt = true
                } label: {
                    actionLabel("在线导入", systemImage: "link.badge.plus")
                }
                .disabled(importingScript)
                Button {
                    withAnimation { showsPaste.toggle() }
                } label: {
                    actionLabel("粘贴导入", systemImage: "doc.on.clipboard")
                }
                .disabled(importingScript)
                if showsPaste {
                    TextEditor(text: $scriptPaste)
                        .frame(minHeight: 88)
                        .overlay(alignment: .topLeading) {
                            if scriptPaste.isEmpty {
                                Text("粘贴脚本内容")
                                    .foregroundStyle(sodaPalette.secondary)
                                    .padding(.top, 8).padding(.leading, 5)
                                    .allowsHitTesting(false)
                            }
                        }
                    Button(importingScript ? "导入中…" : "导入粘贴内容") {
                        // Cleared only on success: a failed
                        // or duplicate paste stays put so it
                        // can be fixed or decided on.
                        runImport(text: scriptPaste, name: "粘贴导入",
                                  clearPaste: true) {
                            scriptPaste = ""
                            showsPaste = false
                        }
                    }
                    .disabled(importingScript || scriptPaste
                        .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .frame(minHeight: 44)
                }
                if scriptStore.entries.count > 1 {
                    Toggle("按速度排序", isOn: $sortBySpeed)
                        .frame(minHeight: 44)
                }
                if importingScript { ProgressView("正在导入脚本…") }
            } header: {
                Text(scriptStore.entries.isEmpty
                     ? "解析脚本"
                     : "解析脚本（\(scriptStore.entries.count) 份）")
            } footer: {
                Text("导入你自己的解析脚本后，播放时原线路先行，已启用脚本随后兜底，备用线路最后，第一个能播的直接放。应用不内置脚本，也不会自动下载更新。长按一份脚本可以测速或删除。")
            }
            .themeCardRow()
        }
        .themeBackground()
        .navigationTitle("解析脚本")
        .onChange(of: scriptStore.entries) { _ in
            pruneSpeedState()
        }
        .alert("在线导入", isPresented: $showsLinkPrompt) {
            TextField("https://", text: $scriptLink)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button("导入") { importScriptLink() }
            Button("取消", role: .cancel) {}
        }
        .alert("删除脚本？", isPresented: Binding(
            get: { pendingDeletion != nil },
            set: { if !$0 { pendingDeletion = nil } }),
               presenting: pendingDeletion) { entry in
            Button("删除", role: .destructive) {
                clearSpeed(entry.id)
                scriptStore.delete(entry)
            }
            Button("取消", role: .cancel) {}
        } message: { entry in
            Text("将删除「\(entry.name)」，之后需要重新导入才能使用。")
        }
        .confirmationDialog(
            duplicateScriptName.map { "已经有一份叫「\($0)」的脚本" } ?? "",
            isPresented: Binding(
                get: { duplicateScriptName != nil },
                set: { if !$0 { duplicateScriptName = nil } }),
            titleVisibility: .visible) {
            Button("覆盖当前") { resolveDuplicate(.replace) }
            Button("保留为副本") { resolveDuplicate(.copy) }
            Button("取消", role: .cancel) {
                resolveDuplicate(.cancel)
            }
        }
        .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("好") { message = nil }
        } message: { Text(message ?? "") }
    }
    private func actionLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
    @ViewBuilder
    private func row(_ entry: LXScriptEntry) -> some View {
        Toggle(isOn: Binding(
            get: { entry.enabled },
            set: { enabled in
                if !enabled { clearSpeed(entry.id) }
                withAnimation { scriptStore.setEnabled(entry, enabled) }
            })) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(dotColor(entry))
                        .frame(width: 8, height: 8)
                    Text(entry.name).lineLimit(1)
                    latency(entry)
                }
                if let detail = detail(entry) {
                    Text(detail).font(.caption)
                        .foregroundStyle(sodaPalette.secondary).lineLimit(1)
                }
                Text(statusText(entry))
                    .font(.caption)
                    .foregroundStyle(sodaPalette.secondary).lineLimit(1)
            }
        }
        .contextMenu {
            if entry.enabled {
                Button {
                    Task { await testSpeed(entry) }
                } label: {
                    Label("检测延迟", systemImage: "speedometer")
                }
                .disabled(testingIDs.contains(entry.id))
            }
            Divider()
            Button(role: .destructive) { pendingDeletion = entry } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }
    /// Undeclared and not-ready scripts say so plainly
    /// instead of hiding behind a plain enabled label.
    private func statusText(_ entry: LXScriptEntry) -> String {
        if entry.sources.isEmpty {
            return entry.enabled
                ? "未声明线路 · 已手动启用，播放时会再试"
                : "未声明线路 · 未启用"
        }
        if entry.handlerReady == false {
            return entry.enabled
                ? "已声明但未就绪 · 已手动启用，播放时会再试"
                : "已声明但未就绪 · 未启用"
        }
        return [entry.enabled ? "已启用" : "已停用",
                entry.qualitySummary].joined(separator: " · ")
    }
    private func dotColor(_ entry: LXScriptEntry) -> Color {
        if entry.sources.isEmpty || entry.handlerReady == false {
            return .orange
        }
        return entry.enabled ? .green : .gray
    }
    @ViewBuilder
    private func latency(_ entry: LXScriptEntry) -> some View {
        if testingIDs.contains(entry.id) {
            ProgressView().controlSize(.mini)
        } else if let ms = speedMS[entry.id] {
            Text(verbatim: "\(ms) ms")
                .font(.caption.monospacedDigit())
                .foregroundStyle(ms < 1000 ? .green : (ms < 3000 ? .orange : .red))
                .fixedSize()
        } else if speedResults[entry.id]?.hasPrefix("正忙") == true {
            Text("正忙").font(.caption).foregroundStyle(.orange).fixedSize()
        } else if speedResults[entry.id]?.hasPrefix("失败") == true {
            Text("检测失败").font(.caption).foregroundStyle(.red).fixedSize()
        }
    }
    private func detail(_ entry: LXScriptEntry) -> String? {
        let version = entry.version.trimmingCharacters(in: .whitespaces)
        let versionText = version.isEmpty ? nil
            : (version.first.map { $0 == "v" || $0 == "V" } == true
               ? version : "v\(version)")
        let parts = [versionText, entry.author.isEmpty ? nil : entry.author]
            .compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
    private func clearSpeed(_ id: String) {
        speedGenerations[id] = (speedGenerations[id] ?? 0) + 1
        speedMS[id] = nil
        speedResults[id] = nil
        speedDigests[id] = nil
    }
    /// Drop speed results whose script was deleted or
    /// replaced, and invalidate any test still running
    /// for them so its result cannot land on the new
    /// script.
    private func pruneSpeedState() {
        for (id, digest) in speedDigests {
            let current = scriptStore.entries.first {
                $0.id == id && $0.digest == digest
            }
            if current == nil { clearSpeed(id) }
        }
    }
    /// Serial across scripts: parallel tests contend for
    /// the network and skew each other's latency, and a
    /// test must never interleave with playback on the
    /// same script (tryOnly reports busy instead).
    private func testAllSpeed() async {
        guard testingIDs.isEmpty else { return }
        for entry in scriptStore.entries where entry.enabled {
            await testSpeed(entry)
        }
    }
    private func testSpeed(_ entry: LXScriptEntry) async {
        guard !testingIDs.contains(entry.id),
              let current = scriptStore.entries.first(where: {
                  $0.id == entry.id && $0.digest == entry.digest
                      && $0.enabled
              }) else { return }
        let generation = (speedGenerations[entry.id] ?? 0) + 1
        speedGenerations[entry.id] = generation
        speedDigests[entry.id] = current.digest
        testingIDs.insert(entry.id)
        speedResults[entry.id] = "测速中…"
        speedMS[entry.id] = nil
        func stillCurrent() -> Bool {
            speedGenerations[entry.id] == generation
                && scriptStore.entries.contains {
                    $0.id == entry.id
                        && $0.digest == current.digest
                        && $0.enabled
                }
        }
        let target = LXScriptRuntime.speedTest(entry: current)
        let started = Date()
        do {
            let answer = try await LXScriptResolver
                .runtime(for: current)
                .musicURL(song: target.song, token: target.token,
                          tryOnly: true)
            // Validate the result itself, not just that
            // the call returned: the address must be a
            // public https URL at or below the tier asked.
            let order = LXScriptRuntime.qualityOrder
            guard let answerRank = order.firstIndex(
                    of: answer.quality),
                  let targetRank = order.firstIndex(
                    of: target.token),
                  answerRank <= targetRank,
                  LXScriptFiles.publicHTTPS(
                    answer.url.absoluteString) != nil else {
                throw LXScriptError.badAddress
            }
            if stillCurrent() {
                let ms = Int(Date().timeIntervalSince(started) * 1000)
                speedMS[entry.id] = ms
                speedResults[entry.id] = "可用 · \(ms) 毫秒"
            }
        } catch LXScriptError.busy {
            if stillCurrent() {
                speedMS[entry.id] = nil
                speedResults[entry.id] = "正忙 · 稍后再测"
            }
        } catch {
            if stillCurrent() {
                let ms = Int(Date().timeIntervalSince(started) * 1000)
                speedMS[entry.id] = nil
                speedResults[entry.id] = "失败 · \(ms) 毫秒"
            }
        }
        testingIDs.remove(entry.id)
    }
    private enum ImportOutcome {
        case imported(LXScriptEntry)
        case duplicate
        case failed
    }
    private func importMessage(_ entry: LXScriptEntry) -> String {
        if entry.sources.isEmpty {
            return "已导入「\(entry.name)」，但它未声明线路，未启用。可在列表里手动启用再试。"
        }
        if entry.handlerReady == false {
            return "已导入「\(entry.name)」，但它已声明却未就绪，未启用。可在列表里手动启用再试。"
        }
        if !entry.enabled {
            return "已导入「\(entry.name)」，保持停用。"
        }
        return "已导入「\(entry.name)」，播放时按顺序试。"
    }
    /// One import at a time. Callers serialise batches
    /// by awaiting each file; duplicates queue up for a
    /// decision instead of racing dialogs.
    private func importOne(text: String, name: String,
                           replaceID: String? = nil,
                           forceName: Bool = false,
                           clearPaste: Bool = false,
                           quiet: Bool = false) async
        -> ImportOutcome {
        do {
            let entry = try await scriptStore.importScript(
                text: text, fallbackName: name,
                replaceID: replaceID, forceName: forceName)
            if !quiet { message = importMessage(entry) }
            return .imported(entry)
        } catch LXScriptError.duplicate(let dupName) {
            pendingDuplicates.append(
                (text: text, name: name, dupName: dupName,
                 clearPaste: clearPaste))
            return .duplicate
        } catch {
            if !quiet {
                message = sodaHumanMessage(
                    error, fallback: "导入失败，换一份脚本再试。")
            }
            return .failed
        }
    }
    private func runImport(text: String, name: String,
                           replaceID: String? = nil,
                           forceName: Bool = false,
                           clearPaste: Bool = false,
                           onSuccess: (() -> Void)? = nil) {
        guard !importingScript else {
            message = "正在导入，稍等一下。"
            return
        }
        importingScript = true
        Task {
            let outcome = await importOne(
                text: text, name: name, replaceID: replaceID,
                forceName: forceName, clearPaste: clearPaste)
            if case .imported = outcome { onSuccess?() }
            importingScript = false
            presentNextDuplicate()
        }
    }
    private func presentNextDuplicate() {
        guard duplicateScriptName == nil else { return }
        if pendingDuplicates.isEmpty {
            if let pendingSummary {
                message = pendingSummary
                self.pendingSummary = nil
            }
            return
        }
        let next = pendingDuplicates.removeFirst()
        pendingScript = (text: next.text, name: next.name,
                         clearPaste: next.clearPaste)
        duplicateScriptName = next.dupName
    }
    private enum DuplicateAction { case replace, copy, cancel }
    private func resolveDuplicate(_ action: DuplicateAction) {
        guard let pending = pendingScript,
              let dupName = duplicateScriptName else {
            pendingScript = nil
            duplicateScriptName = nil
            presentNextDuplicate()
            return
        }
        pendingScript = nil
        duplicateScriptName = nil
        let clearPaste: (() -> Void)? = pending.clearPaste
            ? { scriptPaste = ""; showsPaste = false } : nil
        switch action {
        case .cancel:
            // Paste text stays: cancelling the decision
            // must not lose what was pasted. Delayed so
            // the next dialog or summary is not swallowed
            // by this dialog's dismissal.
            DispatchQueue.main.asyncAfter(
                deadline: .now() + 0.35) {
                presentNextDuplicate()
            }
        case .replace:
            let existingID = scriptStore.entries.first(
                where: { $0.name == dupName })?.id
            runImport(text: pending.text, name: pending.name,
                      replaceID: existingID,
                      clearPaste: pending.clearPaste,
                      onSuccess: clearPaste)
        case .copy:
            runImport(text: pending.text + "\n",
                      name: pending.name + " 副本",
                      forceName: true,
                      clearPaste: pending.clearPaste,
                      onSuccess: clearPaste)
        }
    }
    /// Multi-select imports run strictly one file at a
    /// time: each script is probed and written before
    /// the next starts, so duplicate checks, dialogs and
    /// the importing flag cannot race each other.
    private func importScriptFiles(_ urls: [URL]) {
        guard !urls.isEmpty, !importingScript else { return }
        importingScript = true
        Task {
            var imported: [LXScriptEntry] = []
            var failed: [String] = []
            var duplicated = 0
            for url in urls {
                let name = url.deletingPathExtension()
                    .lastPathComponent
                let scoped = url
                    .startAccessingSecurityScopedResource()
                let size = (try? FileManager.default
                    .attributesOfItem(atPath: url.path))?[.size]
                    as? Int
                let data = size.map { $0 <= 4_000_000 } == false
                    ? nil
                    : try? LXScriptFiles.readCoordinatedData(url)
                if scoped {
                    url.stopAccessingSecurityScopedResource()
                }
                guard let data,
                      let text = LXScriptFiles.decodeText(data)
                else {
                    failed.append(name)
                    continue
                }
                let outcome = await importOne(
                    text: text, name: name, quiet: true)
                switch outcome {
                case .imported(let entry): imported.append(entry)
                case .duplicate: duplicated += 1
                case .failed: failed.append(name)
                }
            }
            importingScript = false
            var parts: [String] = []
            if imported.count == 1, failed.isEmpty,
               duplicated == 0, let only = imported.first {
                parts.append(importMessage(only))
            } else {
                if !imported.isEmpty {
                    parts.append("已导入 \(imported.count) 份脚本。")
                    let unready = imported.filter {
                        $0.sources.isEmpty
                            || $0.handlerReady == false
                    }.count
                    if unready > 0 {
                        parts.append(
                            "其中 \(unready) 份未声明或未就绪，未启用。")
                    }
                }
                if duplicated > 0 {
                    parts.append(
                        "\(duplicated) 份与已有脚本重名，逐个确认。")
                }
                if !failed.isEmpty {
                    parts.append(
                        "没导入成功：\(failed.joined(separator: "、"))。")
                }
            }
            if pendingDuplicates.isEmpty {
                if !parts.isEmpty {
                    message = parts.joined()
                }
            } else {
                pendingSummary = parts.isEmpty
                    ? nil : parts.joined()
            }
            presentNextDuplicate()
        }
    }
    private func importScriptLink() {
        guard !importingScript else { return }
        importingScript = true
        Task {
            do {
                let entry = try await scriptStore.importLink(scriptLink)
                scriptLink = ""
                message = importMessage(entry)
            } catch LXScriptError.duplicate(let name) {
                message = "已经有一份叫「\(name)」的脚本了，先删掉旧的再导入。"
            } catch {
                // Link stays in the field for a retry.
                message = sodaHumanMessage(
                    error, fallback: "导入失败，检查链接后重试。")
            }
            importingScript = false
        }
    }
}
