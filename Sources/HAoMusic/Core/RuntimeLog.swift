import Foundation
#if os(iOS)
import UIKit
#endif

/// In-app runtime log for device diagnostics: a bounded ring buffer
/// covering launch, account, playback and sources, downloads, sync,
/// plus heat / battery / jank clues. Viewable, filterable and
/// exportable from Settings so it can ride along with a bug report.
///
/// Privacy rule: never records cookies, login tokens, passwords,
/// search terms or full URLs. Every message passes `sanitize`, which
/// strips links and credential-looking key=value pairs even if a
/// caller passes one by mistake.
@MainActor
final class RuntimeLog: ObservableObject {
    static let shared = RuntimeLog()

    enum Category {
        static let launch = "启动"
        static let account = "账号"
        static let playback = "播放"
        static let source = "音源"
        static let download = "下载"
        static let sync = "同步"
        static let widget = "小组件"
        static let performance = "性能"
        static let all = [launch, account, playback, source, download, sync, widget, performance]
    }

    struct Entry: Identifiable {
        let id = UUID()
        let time: Date
        let category: String
        let message: String
    }

    @Published private(set) var entries: [Entry] = []
    private let capacity = 1000
    private var monitoringStarted = false
    private var lastJankLog = Date.distantPast
    private var observers: [NSObjectProtocol] = []

    func log(_ category: String, _ message: String) {
        entries.append(Entry(time: Date(), category: category,
                             message: Self.sanitize(message)))
        if entries.count > capacity {
            entries.removeFirst(entries.count - capacity)
        }
    }

    func clear() { entries.removeAll() }

    func filtered(_ category: String?) -> [Entry] {
        guard let category, category != "全部" else { return entries }
        return entries.filter { $0.category == category }
    }

    /// Plain-text export for the chosen category (nil = everything),
    /// with a header so a report reader knows the build and scope.
    func exportText(category: String? = nil) -> String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let stamp = DateFormatter()
        stamp.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let time = DateFormatter()
        time.dateFormat = "HH:mm:ss"
        var lines = [
            "HAo Music 运行日志 \(version) build \(build)",
            "导出时间 \(stamp.string(from: Date())) · 分类 \(category ?? "全部")",
            "不含 Cookie、登录令牌与搜索词",
            "---",
        ]
        lines += filtered(category).map {
            "\(time.string(from: $0.time)) [\($0.category)] \($0.message)"
        }
        return lines.joined(separator: "\n")
    }

    /// Writes the export to a temporary .log file for sharing.
    func writeExportFile(category: String? = nil) throws -> URL {
        let name = "HAoMusic-运行日志-\(category ?? "全部").log"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try exportText(category: category).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Precompiled once: sanitize runs on every log line, launch
    /// included, and recompiling both patterns per line was waste.
    private nonisolated static let sanitizeRules: [(NSRegularExpression, String)] = [
        (try! NSRegularExpression(pattern: #"https?://\S+"#), "[链接]"),
        (try! NSRegularExpression(
            pattern: #"(?i)(cookie|token|password|passwd|secret|authorization|music_u|musickey|sessionid)\s*[:=]\s*\S+"#),
         "$1=[已隐藏]"),
    ]

    /// Strips links and credential-looking values from a message.
    nonisolated static func sanitize(_ message: String) -> String {
        var text = message
        for (pattern, replacement) in sanitizeRules {
            text = pattern.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text),
                withTemplate: replacement)
        }
        return text
    }

    // MARK: - Heat / battery / jank clues

    /// Starts thermal, battery and main-thread stall monitoring.
    /// Safe to call more than once; only the first call installs.
    func startMonitoring() {
        guard !monitoringStarted else { return }
        monitoringStarted = true
        log(Category.launch, "性能监测开启 发热=\(Self.thermalName(ProcessInfo.processInfo.thermalState))")
        let center = NotificationCenter.default
        observers.append(center.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.log(Category.performance,
                          "发热状态变化 \(Self.thermalName(ProcessInfo.processInfo.thermalState))")
            }
        })
        observers.append(center.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                let on = ProcessInfo.processInfo.isLowPowerModeEnabled
                self?.log(Category.performance, "低电量模式 \(on ? "开" : "关")")
            }
        })
        #if os(iOS)
        UIDevice.current.isBatteryMonitoringEnabled = true
        log(Category.performance, "电量 \(Self.batterySummary())")
        for name in [UIDevice.batteryLevelDidChangeNotification,
                     UIDevice.batteryStateDidChangeNotification] {
            observers.append(center.addObserver(
                forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.log(Category.performance, "电量变化 \(Self.batterySummary())")
                }
            })
        }
        #endif
        startStallWatchdog()
    }

    nonisolated static func thermalName(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "正常"
        case .fair: return "微热"
        case .serious: return "发热"
        case .critical: return "严重发热"
        @unknown default: return "未知"
        }
    }

    #if os(iOS)
    private static func batterySummary() -> String {
        let device = UIDevice.current
        let level = device.batteryLevel < 0 ? "未知" : "\(Int(device.batteryLevel * 100))%"
        let state: String
        switch device.batteryState {
        case .charging: state = "充电中"
        case .full: state = "已充满"
        case .unplugged: state = "未充电"
        default: state = "未知"
        }
        return "\(level) \(state)"
    }
    #endif

    /// Pings the main actor once a second from a background task; a
    /// ping that lands late means the main thread was stalled, which
    /// is the jank clue a report needs. Throttled so one long stall
    /// does not flood the ring.
    private func startStallWatchdog() {
        Task { [weak self] in
            while !Task.isCancelled {
                let start = Date()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                // Resuming late on the main actor means it was stalled.
                let delay = Date().timeIntervalSince(start) - 1
                if delay > 0.3 { self?.noteStall(seconds: delay) }
            }
        }
    }

    private func noteStall(seconds: TimeInterval) {
        guard Date().timeIntervalSince(lastJankLog) > 10 else { return }
        lastJankLog = Date()
        log(Category.performance,
            "主线程卡顿约 \(Int(seconds * 1000))ms 发热=\(Self.thermalName(ProcessInfo.processInfo.thermalState))")
    }
}
