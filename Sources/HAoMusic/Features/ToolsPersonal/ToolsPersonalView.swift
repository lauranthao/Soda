import SwiftUI
import UniformTypeIdentifiers

/// 工具与个性化（设置目录新页）：歌单导入导出、插件、
/// 播放器皮肤、音乐触感、Siri 与小组件、iCloud 状态。
struct ToolsPersonalView: View {
    @EnvironmentObject private var settings: SettingsManager
    @ObservedObject private var sync = SyncService.shared

    var body: some View {
        Form {
            Section {
                NavigationLink {
                    PlaylistTransferView()
                } label: {
                    Label("歌单导入导出", systemImage: "arrow.left.arrow.right")
                }
                NavigationLink {
                    PluginSettingsView()
                } label: {
                    Label("插件", systemImage: "puzzlepiece.extension")
                }
                NavigationLink {
                    PlaylistDedupeView()
                } label: {
                    Label("歌单去重清理", systemImage: "doc.on.doc")
                }
                NavigationLink {
                    AudioQualityCheckView()
                } label: {
                    Label("音质检测", systemImage: "waveform.badge.magnifyingglass")
                }
            } header: {
                Text("工具")
            } footer: {
                Text("歌单可在五个平台之间搬家；插件用 JavaScript 写，切歌时自动运行，拿不到账号与播放地址。")
            }
            .settingsGlassRow()

            #if os(iOS)
            Section {
                Picker("播放器皮肤", selection: $settings.nowPlayingMode) {
                    Text("声光").tag(NowPlayingMode.soundLight)
                    Text("黑胶").tag(NowPlayingMode.vinyl)
                    Text("信笺").tag(NowPlayingMode.letter)
                    Divider()
                    Text(NowPlayingMode.immersive.displayName).tag(NowPlayingMode.immersive)
                    Text(NowPlayingMode.classic.displayName).tag(NowPlayingMode.classic)
                    Text(NowPlayingMode.apple.displayName).tag(NowPlayingMode.apple)
                    Text(NowPlayingMode.minimal.displayName).tag(NowPlayingMode.minimal)
                }
            } header: {
                Text("个性化")
            } footer: {
                Text("声光：封面光晕与同心光环；黑胶：转盘唱片；信笺：纸面横线与邮票。歌单文件夹与置顶在音乐库歌单列表长按，歌曲五星评分在播放页菜单。")
            }
            .settingsGlassRow()

            Section {
                Toggle("音乐触感", isOn: $settings.musicHapticsEnabled)
                if settings.musicHapticsEnabled {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("震动强度")
                        Slider(value: $settings.musicHapticsIntensity, in: 0.2...1.0, step: 0.1) { editing in
                            if !editing { settings.flushDeferredSettingsWrites() }
                        }
                    }
                }
            } header: {
                Text("触感")
            } footer: {
                Text("跟着歌曲的真实节拍点轻震。需要这首歌已有节拍分析（下载或缓存完整后自动分析）；没有分析的歌不震，不猜节拍。")
            }
            .settingsGlassRow()

            Section {
                Label("对 Siri 说「用 HAo Music 播放周杰伦」点歌", systemImage: "waveform.badge.mic")
                Label("快捷指令里可添加播放、暂停、下一首", systemImage: "bolt")
                Label("桌面与锁屏可添加 HAo Music 小组件", systemImage: "rectangle.3.group")
            } header: {
                Text("Siri 与小组件")
            } footer: {
                Text("小组件显示当前歌曲；点小组件打开播放页。播放控制按钮需要系统授权的共享通道，自签包可能只显示歌曲信息，按钮不生效时请用锁屏与灵动岛控制。")
            }
            .settingsGlassRow()
            #endif

            Section {
                LabeledContent("同步文件夹", value: sync.connected
                               ? String(localized: "已连接")
                               : sync.enabled
                                   ? String(localized: "已开启，未连接")
                                   : String(localized: "未开启"))
                LabeledContent("系统 iCloud 容器", value: ICloudStatus.containerAvailable
                               ? String(localized: "可用")
                               : String(localized: "不可用"))
            } header: {
                Text("iCloud 同步")
            } footer: {
                Text(ICloudStatus.explanation)
            }
            .settingsGlassRow()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .sheetWallpaperBackground()
        .tint(Theme.accentText)
        .navigationTitle("工具与个性化")
    }
}

/// iCloud 真实状态：系统容器要 iCloud 权益（entitlement）才拿得到。
/// 自签包没有这个权益时 url(forUbiquityContainerIdentifier:) 返回
/// nil —— 这里如实显示，不假装已同步。现有同步走用户自选的
/// iCloud Drive 文件夹（设置 → 通用 → 同步），那条路自签可用。
enum ICloudStatus {
    static var containerAvailable: Bool {
        FileManager.default.url(forUbiquityContainerIdentifier: nil) != nil
    }

    static var explanation: String {
        if containerAvailable {
            return String(localized: "系统 iCloud 容器可用。播放接续与设置同步在「通用 → 同步」里开关。")
        }
        return String(localized: "当前安装包没有 iCloud 权益，系统容器不可用（自签包的限制，签名时保留 iCloud 权益即可恢复）。同步改走你自选的 iCloud Drive 文件夹：在「通用 → 同步」开启后选一个 iCloud Drive 里的文件夹，效果一样。")
    }
}

/// 插件管理：启停、导入脚本、看日志、删自装插件。
struct PluginSettingsView: View {
    @ObservedObject private var store = PluginStore.shared
    @StateObject private var filePicker = FilePicker()
    @State private var importError: String?
    @State private var showPasteSheet = false
    @State private var pastedSource = ""

    var body: some View {
        Form {
            Section {
                ForEach(store.plugins) { plugin in
                    VStack(alignment: .leading, spacing: 4) {
                        Toggle(isOn: Binding(
                            get: { plugin.enabled },
                            set: { store.setEnabled($0, for: plugin.id) }
                        )) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(plugin.name) · v\(plugin.version)")
                                    .font(Theme.Typography.body.weight(.semibold))
                                if !plugin.summary.isEmpty {
                                    Text(plugin.summary)
                                        .font(Theme.Typography.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        if let tool = plugin.tool.flatMap(PluginTool.init(rawValue:)) {
                            NavigationLink {
                                if tool == .playlistDedupe {
                                    PlaylistDedupeView()
                                } else if tool == .appleMusic {
                                    AppleMusicLoginView()
                                } else {
                                    AudioQualityCheckView()
                                }
                            } label: {
                                Label("打开工具", systemImage: "wrench.and.screwdriver")
                            }
                            .font(Theme.Typography.caption)
                        }
                        if !plugin.isBuiltIn {
                            Button("删除插件", role: .destructive) {
                                store.remove(id: plugin.id)
                            }
                            .font(Theme.Typography.caption)
                        }
                    }
                }
            } header: {
                Text("已安装插件")
            } footer: {
                Text("内置插件可停用不可删除。歌单去重清理、音质检测与 Apple Music 登录是工具插件，点「打开工具」使用。插件在切歌与播放状态变化时运行，出错只记日志，不影响播放。")
            }
            .settingsGlassRow()

            Section {
                Button {
                    pickPluginFile()
                } label: {
                    Label("从文件导入插件（.js）", systemImage: "square.and.arrow.down")
                }
                Button {
                    showPasteSheet = true
                } label: {
                    Label("粘贴脚本导入", systemImage: "doc.on.clipboard")
                }
                if let importError {
                    Text(importError)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(Theme.destructiveText)
                }
            } header: {
                Text("导入插件")
            } footer: {
                Text("脚本头部用 // @name、// @version、// @description 声明；定义 onTrackChange(track) 或 onPlayStateChange(state) 钩子；可用 hao.log / hao.toast / hao.store。沙盒里没有网络与文件接口。")
            }
            .settingsGlassRow()

            Section {
                if store.logs.isEmpty {
                    Text("暂无日志。启用一个插件后切歌，这里会记录它的输出。")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(store.logs.enumerated()), id: \.offset) { _, log in
                        Text(log)
                            .font(Theme.Typography.caption)
                            .textSelection(.enabled)
                    }
                    Button("清空日志", role: .destructive) {
                        store.clearLogs()
                    }
                }
            } header: {
                Text("插件日志")
            }
            .settingsGlassRow()
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .sheetWallpaperBackground()
        .tint(Theme.accentText)
        .navigationTitle("插件")
        .filePickerHost(filePicker)
        .sheet(isPresented: $showPasteSheet) {
            pasteSheet
        }
    }

    private var pasteSheet: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                Text("粘贴插件脚本（JavaScript）")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: $pastedSource)
                    .font(.system(.body, design: .monospaced))
                    .frame(maxHeight: .infinity)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            }
            .padding(Theme.Layout.contentInset)
            .navigationTitle("导入插件")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { showPasteSheet = false }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("安装") {
                        install(source: pastedSource, fallbackName: "粘贴的插件")
                        if importError == nil {
                            pastedSource = ""
                            showPasteSheet = false
                        }
                    }
                    .disabled(pastedSource.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 520, minHeight: 480)
        #endif
    }

    private func pickPluginFile() {
        filePicker.present(contentTypes: [.javaScript, .plainText, .text], asCopy: true) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let source = try String(contentsOf: url, encoding: .utf8)
                    install(source: source, fallbackName: url.deletingPathExtension().lastPathComponent)
                } catch {
                    importError = error.localizedDescription
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
    }

    private func install(source: String, fallbackName: String) {
        do {
            let plugin = try store.install(source: source, fallbackName: fallbackName)
            importError = nil
            ToastCenter.shared.show(String(localized: "插件「\(plugin.name)」已安装并启用"))
        } catch {
            importError = error.localizedDescription
        }
    }
}
