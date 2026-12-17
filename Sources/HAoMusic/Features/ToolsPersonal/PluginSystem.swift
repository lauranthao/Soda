import Foundation
import JavaScriptCore

/// 插件系统。
///
/// 一个插件是一段 JavaScript，带头部声明：
///   // @name 插件名
///   // @version 1.0
///   // @description 一句话说明
/// 脚本里定义钩子函数，App 在对应时机调用：
///   function onTrackChange(track) { ... }   // 切歌时，track 是歌曲对象
///   function onPlayStateChange(state) { ... } // 播放 / 暂停时
/// 钩子里可用的宿主函数：
///   hao.log(text)        写进插件日志（设置页可看）
///   hao.toast(text)      弹一条提示
///   hao.store.get(key) / hao.store.set(key, value)  插件自己的持久存储
/// 工具插件另带一行头部声明 // @tool <工具名>，指向 App 内置的
/// 原生工具页（歌单去重清理、音质检测、Apple Music 登录），在插件页点「打开工具」
/// 进入。脚本本身仍在沙盒里，拿不到账号与文件。
/// 沙盒说明：JavaScriptCore 本身没有网络、文件与系统接口，
/// 插件只能通过上面三个宿主函数与 App 交互，拿不到账号与
/// 播放地址。脚本出错只记日志并停用该次调用，不影响播放。
struct HAoPlugin: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var version: String
    var summary: String
    var source: String
    var enabled: Bool
    var isBuiltIn: Bool
    /// 工具插件指向的内置工具（PluginTool 原始值），普通脚本为 nil。
    var tool: String? = nil
    /// 插件自己的键值存储（hao.store）。
    var storage: [String: String] = [:]
}

enum PluginManifest {
    /// 解析头部声明；没有 @name 的脚本用文件名当名字。
    static func parse(source: String, fallbackName: String) -> (name: String, version: String, summary: String, tool: String?) {
        var name = fallbackName
        var version = "1.0"
        var summary = ""
        var tool: String?
        for line in source.split(whereSeparator: \.isNewline).prefix(30) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("//") else { continue }
            let body = trimmed.dropFirst(2).trimmingCharacters(in: .whitespaces)
            if body.hasPrefix("@name ") {
                name = String(body.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            } else if body.hasPrefix("@version ") {
                version = String(body.dropFirst(9)).trimmingCharacters(in: .whitespaces)
            } else if body.hasPrefix("@description ") {
                summary = String(body.dropFirst(13)).trimmingCharacters(in: .whitespaces)
            } else if body.hasPrefix("@tool ") {
                tool = String(body.dropFirst(6)).trimmingCharacters(in: .whitespaces)
            }
        }
        return (name.isEmpty ? fallbackName : name, version, summary, tool)
    }
}

/// 内置插件：装好就能用，也当作写插件的样例。
enum BuiltInPlugins {
    static let all: [HAoPlugin] = [
        HAoPlugin(
            id: "builtin.play-counter",
            name: "听歌计数",
            version: "1.0",
            summary: "数一数插件启用后听了多少首歌，写进插件日志",
            source: """
            // @name 听歌计数
            // @version 1.0
            // @description 数一数插件启用后听了多少首歌，写进插件日志
            function onTrackChange(track) {
              var count = parseInt(hao.store.get("count") || "0", 10) + 1;
              hao.store.set("count", String(count));
              hao.log("第 " + count + " 首：" + track.name + " - " + track.artists);
            }
            """,
            enabled: false,
            isBuiltIn: true),
        HAoPlugin(
            id: "builtin.milestone-toast",
            name: "整十首提醒",
            version: "1.0",
            summary: "每听满 10 首弹一条提示",
            source: """
            // @name 整十首提醒
            // @version 1.0
            // @description 每听满 10 首弹一条提示
            function onTrackChange(track) {
              var count = parseInt(hao.store.get("count") || "0", 10) + 1;
              hao.store.set("count", String(count));
              if (count % 10 === 0) {
                hao.toast("已经听了 " + count + " 首歌");
              }
            }
            """,
            enabled: false,
            isBuiltIn: true),
        HAoPlugin(
            id: "builtin.night-owl",
            name: "夜猫子提醒",
            version: "1.0",
            summary: "23 点后切歌时提醒早点休息（每小时最多一次）",
            source: """
            // @name 夜猫子提醒
            // @version 1.0
            // @description 23 点后切歌时提醒早点休息
            function onTrackChange(track) {
              var now = new Date();
              var hour = now.getHours();
              if (hour >= 23 || hour < 5) {
                var stamp = now.getFullYear() + "-" + now.getMonth() + "-" + now.getDate() + "-" + hour;
                if (hao.store.get("lastWarned") !== stamp) {
                  hao.store.set("lastWarned", stamp);
                  hao.toast("夜深了，听完这首早点休息");
                }
              }
            }
            """,
            enabled: false,
            isBuiltIn: true),
        HAoPlugin(
            id: "builtin.playlist-dedupe",
            name: "歌单去重清理",
            version: "1.0",
            summary: "扫描歌单里的重复歌曲，勾选后一键清理",
            source: BuiltInPluginScripts.playlistDedupe,
            enabled: false,
            isBuiltIn: true,
            tool: PluginTool.playlistDedupe.rawValue),
        HAoPlugin(
            id: "builtin.audio-quality",
            name: "音质检测",
            version: "1.0",
            summary: "频谱截止分析，识别假无损",
            source: BuiltInPluginScripts.audioQuality,
            enabled: false,
            isBuiltIn: true,
            tool: PluginTool.audioQuality.rawValue),
        HAoPlugin(
            id: "builtin.apple-music",
            name: "Apple Music 登录",
            version: "1.0",
            summary: "系统授权登录，同步资料库歌单与收藏",
            source: BuiltInPluginScripts.appleMusic,
            enabled: false,
            isBuiltIn: true,
            tool: PluginTool.appleMusic.rawValue),
    ]
}

/// 内置工具插件的脚本原文，与发给用户的 .js 插件文件一字不差：
/// 导入文件装的就是同一个插件，头部 @tool 指向内置工具页。
enum BuiltInPluginScripts {
    static let playlistDedupe = """
    // @name 歌单去重清理
    // @version 1.0
    // @description 扫描歌单里的重复歌曲，勾选后一键清理
    // @tool playlist-dedupe
    // 用法：导入后在「设置 → 工具与个性化 → 插件」里点这个插件的
    // 「打开工具」，选一个歌单扫描，同名同歌手的重复歌曲会分组
    // 列出来，默认每组保留第一首，勾哪首删哪首。自己建的歌单
    // 和本地歌单可删；收藏的别人的歌单只能看不能删。
    function onTrackChange(track) {
      if (!hao.store.get("welcomed")) {
        hao.store.set("welcomed", "1");
        hao.log("歌单去重清理已就绪，在插件页点「打开工具」扫描歌单");
      }
    }
    """

    static let audioQuality = """
    // @name 音质检测
    // @version 1.0
    // @description 频谱截止分析，识别假无损
    // @tool audio-quality
    // 用法：导入后在「设置 → 工具与个性化 → 插件」里点这个插件的
    // 「打开工具」，可检测已下载、本地文件，或选一个音频文件。
    // 看频谱截止：有损转无损的文件高频会在 16kHz 附近陡然截止。
    // 频谱只能提示不能百分百证明，结果如实标。
    function onTrackChange(track) {
      if (!hao.store.get("welcomed")) {
        hao.store.set("welcomed", "1");
        hao.log("音质检测已就绪，在插件页点「打开工具」开始检测");
      }
    }
    """

    static let appleMusic = """
    // @name Apple Music 登录
    // @version 1.0
    // @description 系统授权登录 Apple Music，同步资料库歌单与收藏
    // @tool apple-music
    // 用法：导入后在「设置 → 工具与个性化 → 插件」里点这个插件的
    // 「打开工具」，点「使用 Apple Music 登录」走系统授权窗，
    // 登录后点同步，资料库歌单和已添加歌曲会逐首在网易匹配，
    // 存成本地歌单播放。资料库读取需要 MusicKit 权益，自签包
    // 剥掉权益时授权会失败，页面会如实显示。
    function onTrackChange(track) {
      if (!hao.store.get("welcomed")) {
        hao.store.set("welcomed", "1");
        hao.log("Apple Music 登录已就绪，在插件页点「打开工具」登录同步");
      }
    }
    """
}


@MainActor
final class PluginStore: ObservableObject {
    static let shared = PluginStore()

    @Published private(set) var plugins: [HAoPlugin] = []
    /// 最近的插件日志（新在前，上限 100 条）。
    @Published private(set) var logs: [String] = []

    private let defaults: UserDefaults
    private static let storageKey = "plugins.installed.v1"
    private var contexts: [String: JSContext] = [:]
    private var lastTrackID: Int?
    private var lastPlaying: Bool?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    // MARK: - 安装与管理

    private func load() {
        var installed: [HAoPlugin] = []
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([HAoPlugin].self, from: data) {
            installed = decoded
        }
        // 内置插件始终在列：已装的保留启用状态与存储，
        // 名字/说明/脚本/工具指向跟随新版，新加的补进来。
        for builtIn in BuiltInPlugins.all {
            if let index = installed.firstIndex(where: { $0.id == builtIn.id }) {
                installed[index].name = builtIn.name
                installed[index].version = builtIn.version
                installed[index].summary = builtIn.summary
                installed[index].source = builtIn.source
                installed[index].tool = builtIn.tool
            } else {
                installed.append(builtIn)
            }
        }
        plugins = installed
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(plugins) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }

    /// 导入一段脚本。先试运行一遍：语法或顶层代码出错就拒绝
    /// 安装并把错误报出来，不装一个一开就崩的插件。
    @discardableResult
    func install(source: String, fallbackName: String) throws -> HAoPlugin {
        let manifest = PluginManifest.parse(source: source, fallbackName: fallbackName)
        let plugin = HAoPlugin(
            id: "user.\(UUID().uuidString)",
            name: manifest.name,
            version: manifest.version,
            summary: manifest.summary,
            source: source,
            enabled: true,
            isBuiltIn: false,
            tool: manifest.tool)
        if let error = Self.validate(source: source) {
            throw PluginError.invalid(error)
        }
        plugins.append(plugin)
        persist()
        appendLog("已安装插件「\(plugin.name)」")
        return plugin
    }

    func setEnabled(_ enabled: Bool, for id: String) {
        guard let index = plugins.firstIndex(where: { $0.id == id }) else { return }
        plugins[index].enabled = enabled
        if !enabled { contexts.removeValue(forKey: id) }
        persist()
    }

    /// 内置插件只能停用，不能删除。
    func remove(id: String) {
        guard let plugin = plugins.first(where: { $0.id == id }), !plugin.isBuiltIn else { return }
        plugins.removeAll { $0.id == id }
        contexts.removeValue(forKey: id)
        persist()
    }

    func clearLogs() { logs = [] }

    // MARK: - 钩子分发

    /// 播放状态入口：由 App 根视图监听 currentTrack / isPlaying
    /// 后转发进来。同歌重复通知不重复触发 onTrackChange。
    func playbackChanged(track: Track?, isPlaying: Bool) {
        if let track, track.id != lastTrackID {
            lastTrackID = track.id
            let payload: [String: Any] = [
                "id": track.id,
                "name": track.name,
                "artists": track.artistNames,
                "album": track.album.name,
                "duration": track.duration,
            ]
            dispatch(hook: "onTrackChange", argument: payload)
        }
        if isPlaying != lastPlaying {
            lastPlaying = isPlaying
            dispatch(hook: "onPlayStateChange",
                     argument: ["isPlaying": isPlaying, "trackID": track?.id ?? 0])
        }
    }

    private func dispatch(hook: String, argument: [String: Any]) {
        // No enabled plugin: nothing to run and nothing to save.
        // Persisting here encoded every script on every track change.
        guard plugins.contains(where: { $0.enabled }) else { return }
        for plugin in plugins where plugin.enabled {
            guard let context = context(for: plugin),
                  let function = context.objectForKeyedSubscript(hook),
                  !function.isUndefined else { continue }
            function.call(withArguments: [argument])
            if let exception = context.exception {
                appendLog("「\(plugin.name)」\(hook) 出错：\(exception.toString() ?? "未知错误")")
                context.exception = nil
            }
        }
    }

    /// 每个启用的插件一个 JSContext，宿主函数在建 context 时注入。
    private func context(for plugin: HAoPlugin) -> JSContext? {
        if let existing = contexts[plugin.id] { return existing }
        guard let context = JSContext() else { return nil }
        context.exceptionHandler = { [weak self] _, exception in
            Task { @MainActor in
                self?.appendLog("「\(plugin.name)」出错：\(exception?.toString() ?? "未知错误")")
            }
        }
        let hao = JSValue(newObjectIn: context)
        let pluginID = plugin.id
        let pluginName = plugin.name
        let logBlock: @convention(block) (String) -> Void = { [weak self] text in
            Task { @MainActor in self?.appendLog("「\(pluginName)」\(text)") }
        }
        let toastBlock: @convention(block) (String) -> Void = { text in
            Task { @MainActor in ToastCenter.shared.show(text) }
        }
        let getBlock: @convention(block) (String) -> String? = { [weak self] key in
            // JS 回调在调用线程同步执行；存储读写走主线程的
            // PluginStore，这里用信号量等主线程回值会死锁
            // （dispatch 本身就在主线程），直接读同一份数据。
            MainActor.assumeIsolated {
                self?.plugins.first(where: { $0.id == pluginID })?.storage[key]
            }
        }
        let setBlock: @convention(block) (String, String) -> Void = { [weak self] key, value in
            MainActor.assumeIsolated {
                guard let self,
                      let index = self.plugins.firstIndex(where: { $0.id == pluginID }) else { return }
                self.plugins[index].storage[key] = value
            }
        }
        hao?.setObject(logBlock, forKeyedSubscript: "log" as NSString)
        hao?.setObject(toastBlock, forKeyedSubscript: "toast" as NSString)
        let store = JSValue(newObjectIn: context)
        store?.setObject(getBlock, forKeyedSubscript: "get" as NSString)
        store?.setObject(setBlock, forKeyedSubscript: "set" as NSString)
        hao?.setObject(store, forKeyedSubscript: "store" as NSString)
        context.setObject(hao, forKeyedSubscript: "hao" as NSString)
        context.evaluateScript(plugin.source)
        if let exception = context.exception {
            appendLog("「\(plugin.name)」加载出错：\(exception.toString() ?? "未知错误")")
            context.exception = nil
            return nil
        }
        contexts[plugin.id] = context
        return context
    }

    /// 试运行：语法错或顶层抛错返回错误描述，干净返回 nil。
    nonisolated static func validate(source: String) -> String? {
        guard let context = JSContext() else { return String(localized: "脚本引擎不可用") }
        var failure: String?
        context.exceptionHandler = { _, exception in
            failure = exception?.toString()
        }
        // 试运行也要有 hao 宿主对象，顶层用到它不该误报。
        let hao = JSValue(newObjectIn: context)
        let noop: @convention(block) (String) -> Void = { _ in }
        hao?.setObject(noop, forKeyedSubscript: "log" as NSString)
        hao?.setObject(noop, forKeyedSubscript: "toast" as NSString)
        let store = JSValue(newObjectIn: context)
        let getNoop: @convention(block) (String) -> String? = { _ in nil }
        let setNoop: @convention(block) (String, String) -> Void = { _, _ in }
        store?.setObject(getNoop, forKeyedSubscript: "get" as NSString)
        store?.setObject(setNoop, forKeyedSubscript: "set" as NSString)
        hao?.setObject(store, forKeyedSubscript: "store" as NSString)
        context.setObject(hao, forKeyedSubscript: "hao" as NSString)
        context.evaluateScript(source)
        if let failure { return failure }
        // 工具插件：@tool 必须指向已知的内置工具，钩子可有可无。
        if let tool = PluginManifest.parse(source: source, fallbackName: "").tool {
            if PluginTool(rawValue: tool) == nil {
                return String(localized: "未知的工具插件：\(tool)")
            }
            return nil
        }
        let hasHook = ["onTrackChange", "onPlayStateChange"].contains {
            !(context.objectForKeyedSubscript($0)?.isUndefined ?? true)
        }
        if !hasHook {
            return String(localized: "脚本里没有 onTrackChange 或 onPlayStateChange 钩子")
        }
        return nil
    }

    private func appendLog(_ text: String) {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        logs.insert("\(formatter.string(from: Date())) \(text)", at: 0)
        if logs.count > 100 { logs.removeLast(logs.count - 100) }
    }

    enum PluginError: LocalizedError {
        case invalid(String)

        var errorDescription: String? {
            switch self {
            case .invalid(let detail):
                return String(localized: "插件脚本有问题：\(detail)")
            }
        }
    }
}
