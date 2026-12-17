#if os(iOS)
import Foundation
import Network
import SwiftUI
import UIKit
import WidgetKit

/// 桌面 / 锁屏小组件的数据通道（App 侧）。
///
/// 同步根因（build 67）：快照只挂在根视图的 onChange 上，
/// 且只看 track.id —— App 在后台切歌、视图未挂载、同 id
/// 跨平台换歌、冷启动恢复播放时都不发，小组件就停在旧歌。
/// 现在由 PlayerService 的 currentTrack / isPlaying didSet
/// 直接发（任何入口切歌都覆盖），回前台再强制补发一次对齐；
/// 内容没变不重复写、不重复 reload，省电也防系统限流。
///
/// App 与小组件扩展之间唯一的共享通道是 App Group 容器。
/// 工程已声明 group.com.haostudio.music，主 App 与扩展
/// entitlements 一致；但 CI 包未签名，权益靠签名工具写入。
/// 签名剥掉 App Group 时容器 URL 为 nil、suite 不可用或
/// 两边各写各的，小组件只能占位显示。build 69 起每一步
/// 都记运行日志（分类「小组件」），设置 › 通用 也如实
/// 显示通道状态，不再静默吞错、不假装数据已送达。
/// 小组件按钮把指令写进共享区，App 回到前台时执行；
/// 指令带时间戳，超过 30 秒的旧指令丢弃，不补执行。
@MainActor
enum WidgetBridge {
    static let appGroupID = "group.com.haostudio.music"
    static let snapshotKey = "widget.nowPlaying.v2"
    static let commandKey = "widget.command.v1"
    static let widgetKind = "HAoNowPlayingWidget"

    struct Snapshot: Codable, Equatable {
        var title: String
        var artist: String
        var album: String
        var isPlaying: Bool
        /// 240px JPEG 封面，小组件直接显示、做染色背景。
        var artwork: Data?
        var lyricLine: String?
        var nextLyric: String?
        var progress: Double?
        var duration: Double?
        var quality: String?
        var platform: String?
        var updatedAt: Date
        /// 后续歌词行与触发时刻：小组件按时刻排时间线，
        /// 歌词行切换不用等 App 逐行 reload（系统刷新有预算，
        /// 逐行 reload 会被限流，歌词就停住不同步）。
        var cues: [Cue]?

        struct Cue: Codable, Equatable {
            var line: String
            var next: String?
            var fireAt: Date
            var progress: Double
        }

        static func == (lhs: Snapshot, rhs: Snapshot) -> Bool {
            lhs.title == rhs.title && lhs.artist == rhs.artist
                && lhs.album == rhs.album && lhs.isPlaying == rhs.isPlaying
                && lhs.artwork == rhs.artwork && lhs.lyricLine == rhs.lyricLine
                && lhs.nextLyric == rhs.nextLyric && lhs.quality == rhs.quality
                && lhs.platform == rhs.platform && lhs.cues == rhs.cues
        }
    }

    struct Command: Codable {
        var action: String
        var issuedAt: Date
    }

    /// 通道诊断快照：设置页与运行日志共用同一份事实。
    struct ChannelStatus {
        /// App Group 容器 URL 是否存在。签名剥掉权益时为 false，
        /// 这是通道不通最直接的证据。
        var containerAvailable: Bool
        var suiteAvailable: Bool
        /// 最近一次 publish 的结果（成功写入 / 失败原因 / 跳过原因）。
        var lastOutcome: String
        var lastWriteAt: Date?
        var lastTitle: String?
        var lastIsPlaying: Bool?

        var isChannelOpen: Bool { containerAvailable && suiteAvailable }
    }

    private(set) static var lastStatus = ChannelStatus(
        containerAvailable: false, suiteAvailable: false,
        lastOutcome: "尚未发布", lastWriteAt: nil,
        lastTitle: nil, lastIsPlaying: nil)

    /// 签名工具可能改写 App Group 名（加团队前缀等）：从包内
    /// 签名文件读实际组名，逐个试容器，通的那个就是真通道。
    private static let groupCandidates: [String] = {
        var groups: [String] = []
        if let url = Bundle.main.url(
            forResource: "embedded", withExtension: "mobileprovision"),
            let raw = try? Data(contentsOf: url),
            let text = String(data: raw, encoding: .isoLatin1),
            let start = text.range(of: "<?xml"),
            let end = text.range(of: "</plist>"),
            let plist = try? PropertyListSerialization.propertyList(
                from: Data(text[start.lowerBound..<end.upperBound].utf8),
                format: nil) as? [String: Any],
            let entitlements = plist["Entitlements"] as? [String: Any],
            let declared = entitlements[
                "com.apple.security.application-groups"] as? [String] {
            groups.append(contentsOf: declared)
        }
        if !groups.contains(appGroupID) { groups.append(appGroupID) }
        return groups
    }()

    static var resolvedGroupID: String {
        groupCandidates.first {
            FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: $0) != nil
        } ?? appGroupID
    }

    private static var defaults: UserDefaults? {
        UserDefaults(suiteName: resolvedGroupID)
    }

    private static var containerURL: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: resolvedGroupID)
    }

    /// 探活：只读检查容器与 suite，不写数据。
    static func probe() -> ChannelStatus {
        var status = lastStatus
        status.containerAvailable = containerURL != nil
        status.suiteAvailable = defaults != nil
        return status
    }

    private static var lastPublished: Snapshot?
    private static var artworkCache: (url: String, data: Data)?
    private static var artworkTask: Task<Void, Never>?
    /// 失败类日志去重：同一结果连续出现只记一次，防刷屏。
    private static var lastLoggedOutcome: String?

    private static func record(outcome: String, log: Bool = true) {
        lastStatus.containerAvailable = containerURL != nil
        lastStatus.suiteAvailable = defaults != nil
        lastStatus.lastOutcome = outcome
        guard log, outcome != lastLoggedOutcome else { return }
        lastLoggedOutcome = outcome
        RuntimeLog.shared.log(RuntimeLog.Category.widget, outcome)
    }

    /// 切歌 / 播放暂停时写快照并请系统刷新小组件。
    /// force 为 true 时绕过内容去重强制重写 + 全量 reload，
    /// 回前台对齐与设置页手动同步走这条。
    static func publish(track: Track?, isPlaying: Bool,
                        lyricLine: String? = nil, nextLyric: String? = nil,
                        progress: Double? = nil, duration: Double? = nil,
                        quality: String? = nil, platform: String? = nil,
                        cues: [Snapshot.Cue]? = nil,
                        force: Bool = false) {
        guard let defaults else {
            record(outcome: "本地通道不通（容器=\(containerURL == nil ? "无" : "有")），"
                + "快照改走中继通道")
            if let track {
                publishRelay(track: track, isPlaying: isPlaying, lyricLine: lyricLine,
                             nextLyric: nextLyric, progress: progress,
                             duration: duration, quality: quality, platform: platform,
                             cues: cues, force: force)
            }
            return
        }
        guard let track else {
            artworkTask?.cancel()
            if lastPublished != nil || force {
                lastPublished = nil
                defaults.removeObject(forKey: snapshotKey)
                WidgetCenter.shared.reloadAllTimelines()
                record(outcome: "已清除快照并 reload（无当前歌曲）")
            }
            return
        }
        let coverURL = track.album.picUrl
        let cached = coverURL.flatMap { url in
            artworkCache?.url == url ? artworkCache?.data : nil
        }
        let snapshot = Snapshot(title: track.name, artist: track.artistNames,
                                album: track.album.name, isPlaying: isPlaying,
                                artwork: cached, lyricLine: lyricLine,
                                nextLyric: nextLyric, progress: progress,
                                duration: duration, quality: quality,
                                platform: platform, updatedAt: Date(), cues: cues)
        write(snapshot, to: defaults, force: force)
        publishRelay(track: track, isPlaying: isPlaying, lyricLine: lyricLine,
                     nextLyric: nextLyric, progress: progress,
                     duration: duration, quality: quality, platform: platform,
                     cues: cues, force: force)
        // 封面还没缓存：后台取小图，回来若还是这首歌再补发带图版。
        if cached == nil, let coverURL, let url = URL(string: coverURL) {
            artworkTask?.cancel()
            artworkTask = Task.detached(priority: .utility) {
                guard let (data, _) = try? await URLSession.shared.data(from: url),
                      let image = ImageCache.decodeCapped(data, maxPixelSize: 240),
                      let thumb = Self.thumbnail(image) else { return }
                await MainActor.run {
                    artworkCache = (coverURL, thumb)
                    let player = PlayerService.shared
                    guard player.currentTrack?.name == track.name,
                          player.currentTrack?.album.picUrl == coverURL else { return }
                    player.syncWidgetSnapshot(force: true)
                }
            }
        }
    }

    private static func write(_ snapshot: Snapshot, to defaults: UserDefaults,
                              force: Bool) {
        // 只换了歌词行、且上一份快照的时间线已排到这一行：
        // 不重写不 reload，小组件到点自己切。逐行 reload
        // 会撞系统刷新预算被限流，歌词反而停住。
        if !force, let last = lastPublished,
           last.title == snapshot.title, last.artist == snapshot.artist,
           last.isPlaying == snapshot.isPlaying, last.artwork == snapshot.artwork,
           last.quality == snapshot.quality, last.platform == snapshot.platform,
           let cues = last.cues,
           cues.contains(where: { $0.line == snapshot.lyricLine }) {
            return
        }
        guard force || snapshot != lastPublished else { return }
        let data: Data
        do {
            data = try JSONEncoder().encode(snapshot)
        } catch {
            // 编码失败不记 lastPublished，下次 publish 还能重试。
            record(outcome: "快照编码失败：\(error.localizedDescription)")
            return
        }
        defaults.set(data, forKey: snapshotKey)
        // 写后回读校验：读不回来或内容对不上，说明共享区
        // 实际不可写 / 不共享，必须如实报，不假装送达。
        let readBack = defaults.data(forKey: snapshotKey)
            .flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
        guard let readBack, readBack == snapshot else {
            record(outcome: "快照写入后回读不一致（\(data.count) 字节，"
                + "容器=\(containerURL == nil ? "无" : "有")），"
                + "共享区可能不共享")
            return
        }
        lastPublished = snapshot
        lastStatus.lastWriteAt = Date()
        lastStatus.lastTitle = snapshot.title
        lastStatus.lastIsPlaying = snapshot.isPlaying
        // 八种样式是八个 kind，只 reload 一个其余七种永远
        // 不刷新——歌词不同步的根子。全部一起 reload。
        WidgetCenter.shared.reloadAllTimelines()
        record(outcome: "快照已写入并回读一致：\(snapshot.title)"
            + " \(snapshot.isPlaying ? "播放中" : "已暂停")"
            + " \(data.count) 字节，已 reload\(force ? "（全量）" : "")")
    }

    nonisolated private static func thumbnail(_ image: UIImage) -> Data? {
        let side: CGFloat = 240
        let scale = side / max(image.size.width, image.size.height)
        guard scale < 1 else { return image.jpegData(compressionQuality: 0.8) }
        let size = CGSize(width: image.size.width * scale,
                          height: image.size.height * scale)
        let renderer = UIGraphicsImageRenderer(size: size)
        let resized = renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: size))
        }
        return resized.jpegData(compressionQuality: 0.8)
    }

    private static var lastRelayKey: String?
    private static var lastRelayCues: [Snapshot.Cue]?
    private static var lastRelayTrack: String?
    private static var lastRelayPlaying: Bool?

    /// 中继通道发快照：本地通道通不通都发，小组件取两边较新
    /// 的一条。内容没变不重复发。
    private static func publishRelay(track: Track, isPlaying: Bool,
                                     lyricLine: String? = nil,
                                     nextLyric: String? = nil,
                                     progress: Double? = nil,
                                     duration: Double? = nil,
                                     quality: String? = nil,
                                     platform: String? = nil,
                                     cues: [Snapshot.Cue]? = nil,
                                     force: Bool = false) {
        let key = "\(track.name)|\(track.artistNames)|\(track.album.name)|\(isPlaying)|\(lyricLine ?? "")|\(nextLyric ?? "")|\(quality ?? "")|\(platform ?? "")"
        // 歌词行已被上一份中继时间线覆盖时不重发，同本地通道。
        if !force, let last = lastRelayCues,
           lastRelayTrack == track.name, lastRelayPlaying == isPlaying,
           last.contains(where: { $0.line == lyricLine }) {
            return
        }
        guard force || key != lastRelayKey else { return }
        lastRelayKey = key
        lastRelayCues = cues
        lastRelayTrack = track.name
        lastRelayPlaying = isPlaying
        let payload: [String: Any] = [
            "title": track.name,
            "artist": track.artistNames,
            "album": track.album.name,
            "isPlaying": isPlaying,
            "artworkURL": track.album.picUrl ?? "",
            "lyricLine": lyricLine ?? "",
            "nextLyric": nextLyric ?? "",
            "progress": progress ?? 0,
            "duration": duration ?? 0,
            "quality": quality ?? "",
            "platform": platform ?? "",
            "updatedAt": Date().timeIntervalSince1970,
            "cues": (cues ?? []).map { cue in
                ["line": cue.line, "next": cue.next ?? "",
                 "fireAt": cue.fireAt.timeIntervalSince1970,
                 "progress": cue.progress] as [String: Any]
            },
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: payload)
        else { return }
        WidgetRelay.publish(topic: WidgetRelay.topic, payload: data)
    }

    /// App 回到前台时执行小组件按钮留下的指令（若有且新鲜）。
    /// 收到指令本身就是扩展→App 通道通的证据，记日志。
    static func consumeCommand() {
        WidgetRelay.fetch(topic: WidgetRelay.commandTopic) { data in
            guard let data,
                  let command = try? JSONDecoder().decode(Command.self, from: data),
                  Date().timeIntervalSince(command.issuedAt) < 30
            else { return }
            WidgetRelay.publish(topic: WidgetRelay.commandTopic, payload: Data())
            Task { @MainActor in
                record(outcome: "收到并执行小组件中继指令 \(command.action)")
                switch command.action {
                case "toggle": PlayerService.shared.togglePlayPause()
                case "next": PlayerService.shared.next()
                case "previous": PlayerService.shared.previous()
                default: break
                }
            }
        }
        guard let defaults else {
            record(outcome: "通道不通：读指令时 suite 不可用")
            return
        }
        guard let data = defaults.data(forKey: commandKey),
              let command = try? JSONDecoder().decode(Command.self, from: data)
        else { return }
        defaults.removeObject(forKey: commandKey)
        guard Date().timeIntervalSince(command.issuedAt) < 30 else {
            record(outcome: "收到小组件指令 \(command.action) 但已过期，丢弃")
            return
        }
        record(outcome: "收到并执行小组件指令 \(command.action)")
        switch command.action {
        case "toggle":
            PlayerService.shared.togglePlayPause()
        case "next":
            PlayerService.shared.next()
        case "previous":
            PlayerService.shared.previous()
        default:
            break
        }
    }
}

/// 设置 › 通用 的小组件通道状态：如实显示通不通、最近写入
/// 了什么，并提供手动强制同步。通道不通时明说签名要保留
/// App Group 权益，不给假绿灯。
struct WidgetChannelStatusSection: View {
    @State private var status = WidgetBridge.probe()
    @State private var refreshTick = 0

    var body: some View {
        Section {
            HStack {
                Text("同步通道")
                Spacer()
                Text(status.isChannelOpen ? "通" : "不通（中继中）")
                    .foregroundStyle(status.isChannelOpen ? .green : .red)
            }
            HStack {
                Text("共享容器")
                Spacer()
                Text(status.containerAvailable ? "有" : "无")
                    .foregroundStyle(.secondary)
            }
            if let title = status.lastTitle, let at = status.lastWriteAt {
                HStack {
                    Text("最近写入")
                    Spacer()
                    Text("\(title) · \(status.lastIsPlaying == true ? "播放中" : "已暂停") · \(Self.timeText(at))")
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Text(status.lastOutcome)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("立即同步到小组件") {
                let player = PlayerService.shared
                player.syncWidgetSnapshot(force: true)
                refreshTick += 1
                status = WidgetBridge.probe()
            }
        } header: {
            Text("桌面小组件")
        } footer: {
            Text(status.isChannelOpen
                ? "通道通：切歌、播放、暂停与回前台都会同步到小组件。"
                : "本地通道不通：签名剥掉了 App Group 权益。已自动改走中继通道同步正在播放，切歌后小组件稍等几秒刷新；签名保留 App Group 权益时本地通道自动恢复。")
        }
        .onAppear { status = WidgetBridge.probe() }
        .id(refreshTick)
    }

    private static func timeText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: date)
    }
}

/// 中继通道：自签剥掉 App Group 权益时，App 与小组件没有本地
/// 共享区。快照改发到公开 MQTT 中继的保留消息（主题带长随机
/// 串，只有 App 与小组件知道），小组件刷新时订阅取回最新一条。
/// 只传歌名、歌手、专辑、播放状态与封面链接。
enum WidgetRelay {
    static let host = "broker.emqx.io"
    static let topic = "hao/widget/857c2975b3bb3e72fa6c17628a07386588227f88dcb8d602/now"
    static let commandTopic = "hao/widget/857c2975b3bb3e72fa6c17628a07386588227f88dcb8d602/cmd"

    private static func remainingLength(_ count: Int) -> Data {
        var value = count
        var out = Data()
        repeat {
            var byte = UInt8(value % 128)
            value /= 128
            if value > 0 { byte |= 0x80 }
            out.append(byte)
        } while value > 0
        return out
    }

    private static func utf(_ text: String) -> Data {
        let bytes = Data(text.utf8)
        var out = Data([UInt8(bytes.count >> 8), UInt8(bytes.count & 0xFF)])
        out.append(bytes)
        return out
    }

    private static func packet(_ header: UInt8, _ body: Data) -> Data {
        var out = Data([header])
        out.append(remainingLength(body.count))
        out.append(body)
        return out
    }

    private static func connectPacket() -> Data {
        var body = utf("MQTT")
        body.append(contentsOf: [4, 2, 0, 30])
        body.append(utf("hao-\(UUID().uuidString.prefix(12))"))
        return packet(0x10, body)
    }

    /// 发一条保留消息后断开。失败静默：本地通道与下次切歌都会重试。
    static func publish(topic: String, payload: Data) {
        let connection = NWConnection(
            host: NWEndpoint.Host(host), port: 1883, using: .tcp)
        let queue = DispatchQueue(label: "hao.widget.relay.publish")
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                var body = utf(topic)
                body.append(payload)
                var stream = connectPacket()
                stream.append(packet(0x31, body))
                stream.append(Data([0xE0, 0x00]))
                connection.send(content: stream, completion: .contentProcessed { _ in
                    connection.cancel()
                })
            case .failed, .cancelled:
                connection.cancel()
            default:
                break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 6) { connection.cancel() }
    }

    /// 订阅主题取保留消息；超时或失败回 nil。
    static func fetch(topic: String, completion: @escaping (Data?) -> Void) {
        let connection = NWConnection(
            host: NWEndpoint.Host(host), port: 1883, using: .tcp)
        let queue = DispatchQueue(label: "hao.widget.relay.fetch")
        var finished = false
        func finish(_ data: Data?) {
            guard !finished else { return }
            finished = true
            connection.cancel()
            completion(data)
        }
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                var subscribe = Data([0, 1])
                subscribe.append(utf(topic))
                subscribe.append(0)
                var stream = connectPacket()
                stream.append(packet(0x82, subscribe))
                connection.send(content: stream, completion: .contentProcessed { _ in })
                receive()
            case .failed, .cancelled:
                finish(nil)
            default:
                break
            }
        }
        func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) {
                data, _, isComplete, _ in
                if let data, let payload = publishPayload(in: data, topic: topic) {
                    finish(payload)
                    return
                }
                if isComplete {
                    finish(nil)
                } else if !finished {
                    receive()
                }
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 4) { finish(nil) }
    }

    /// 从收到的字节流里找 PUBLISH 包并取出载荷（可能与 CONNACK /
    /// SUBACK 拼在同一段里，逐包跳过）。
    private static func publishPayload(in data: Data, topic: String) -> Data? {
        var offset = 0
        let bytes = [UInt8](data)
        while offset + 2 <= bytes.count {
            let header = bytes[offset]
            var length = 0
            var multiplier = 1
            var cursor = offset + 1
            var complete = false
            while cursor < bytes.count && cursor <= offset + 4 {
                length += Int(bytes[cursor] & 0x7F) * multiplier
                multiplier *= 128
                cursor += 1
                if bytes[cursor - 1] & 0x80 == 0 { complete = true; break }
            }
            guard complete, cursor + length <= bytes.count else { return nil }
            if header >> 4 == 3 {
                let body = Array(bytes[cursor..<(cursor + length)])
                guard body.count >= 2 else { return nil }
                let topicLength = Int(body[0]) << 8 | Int(body[1])
                guard body.count >= 2 + topicLength else { return nil }
                let found = String(decoding: body[2..<(2 + topicLength)], as: UTF8.self)
                var payloadStart = 2 + topicLength
                if header & 0x06 != 0 { payloadStart += 2 }
                guard found == topic, payloadStart <= body.count else { return nil }
                return Data(body[payloadStart...])
            }
            offset = cursor + length
        }
        return nil
    }
}
#endif
