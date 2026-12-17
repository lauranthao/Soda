import AppIntents
import Network
import SwiftUI
import UIKit
import WidgetKit

/// 桌面 / 锁屏小组件：当前歌曲 + 播放控制。
///
/// 数据经 App Group 共享区从 App 读（group.com.haostudio.music），
/// 快照带 240px 封面：封面做满幅染色背景（模糊 + 暗化），
/// 前景玻璃卡放封面、歌名歌手与控制。签名剥掉 App Group
/// 权益时读不到数据 —— 显示品牌占位，点按仍打开播放页。
/// 按钮把指令写进共享区，App 回前台执行；这条通道同样
/// 依赖 App Group，设置页已如实说明。
struct NowPlayingWidgetEntry: TimelineEntry {
    let date: Date
    let title: String?
    let artist: String?
    let album: String?
    let isPlaying: Bool
    let artwork: UIImage?
    var lyricLine: String? = nil
    var nextLyric: String? = nil
    var progress: Double? = nil
    var duration: Double? = nil
    var quality: String? = nil
    var platform: String? = nil
}

struct NowPlayingWidgetProvider: TimelineProvider {
    private static let appGroupID = "group.com.haostudio.music"
    private static let snapshotKey = "widget.nowPlaying.v2"

    private struct Snapshot: Codable {
        var title: String
        var artist: String
        var album: String
        var isPlaying: Bool
        var artwork: Data?
        var lyricLine: String?
        var nextLyric: String?
        var progress: Double?
        var duration: Double?
        var quality: String?
        var platform: String?
        var updatedAt: Date
        var cues: [Cue]?

        struct Cue: Codable {
            var line: String
            var next: String?
            var fireAt: Date
            var progress: Double
        }
    }

    func placeholder(in context: Context) -> NowPlayingWidgetEntry {
        NowPlayingWidgetEntry(date: Date(), title: "HAo Music", artist: nil,
                              album: nil, isPlaying: false, artwork: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (NowPlayingWidgetEntry) -> Void) {
        completion(currentEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NowPlayingWidgetEntry>) -> Void) {
        // App 切歌 / 播放暂停时主动 reloadTimelines；
        // 这里给一个 15 分钟的兜底刷新。本地共享区与中继通道
        // 两边都读，取较新的一条（自签剥权益时本地读不到）。
        let next = Date().addingTimeInterval(15 * 60)
        let local = localSnapshot()
        WidgetRelay.fetch(topic: WidgetRelay.topic) { data in
            let relay = data.flatMap { try? JSONDecoder().decode(RelaySnapshot.self, from: $0) }
            let useRelay: Bool
            if let relay, relay.title.isEmpty == false {
                useRelay = local == nil
                    || relay.updatedAt > local!.updatedAt.timeIntervalSince1970
            } else {
                useRelay = false
            }
            if useRelay, let relay {
                Self.artwork(urlString: relay.artworkURL) { image in
                    let base = NowPlayingWidgetEntry(
                        date: Date(), title: relay.title, artist: relay.artist,
                        album: relay.album, isPlaying: relay.isPlaying,
                        artwork: image,
                        lyricLine: relay.lyricLine?.isEmpty == false ? relay.lyricLine : nil,
                        nextLyric: relay.nextLyric?.isEmpty == false ? relay.nextLyric : nil,
                        progress: relay.progress, duration: relay.duration,
                        quality: relay.quality?.isEmpty == false ? relay.quality : nil,
                        platform: relay.platform?.isEmpty == false ? relay.platform : nil)
                    let cues = (relay.cues ?? []).map {
                        (line: $0.line, next: $0.next,
                         fireAt: Date(timeIntervalSince1970: $0.fireAt),
                         progress: $0.progress)
                    }
                    completion(Self.timeline(base: base, cues: cues, fallback: next))
                }
            } else {
                let cues = (local?.cues ?? []).map {
                    (line: $0.line, next: $0.next, fireAt: $0.fireAt,
                     progress: $0.progress)
                }
                completion(Self.timeline(base: Self.entry(from: local),
                                         cues: cues, fallback: next))
            }
        }
    }

    private struct RelaySnapshot: Codable {
        var title: String
        var artist: String
        var album: String
        var isPlaying: Bool
        var artworkURL: String
        var lyricLine: String?
        var nextLyric: String?
        var progress: Double?
        var duration: Double?
        var quality: String?
        var platform: String?
        var updatedAt: Double
        var cues: [Cue]?

        struct Cue: Codable {
            var line: String
            var next: String?
            var fireAt: Double
            var progress: Double
        }
    }

    /// 按歌词触发时刻排多条 entry：到点系统自动切行，
    /// 不等 App reload。暂停或无时间线时单条 + 兜底刷新。
    private static func timeline(
        base: NowPlayingWidgetEntry,
        cues: [(line: String, next: String?, fireAt: Date, progress: Double)],
        fallback: Date
    ) -> Timeline<NowPlayingWidgetEntry> {
        guard base.isPlaying, !cues.isEmpty else {
            return Timeline(entries: [base], policy: .after(fallback))
        }
        let now = Date()
        var entries = [base]
        for cue in cues where cue.fireAt > now.addingTimeInterval(0.5) {
            let entry = NowPlayingWidgetEntry(
                date: cue.fireAt, title: base.title, artist: base.artist,
                album: base.album, isPlaying: true, artwork: base.artwork,
                lyricLine: cue.line.isEmpty ? nil : cue.line,
                nextLyric: cue.next?.isEmpty == false ? cue.next : nil,
                progress: cue.progress, duration: base.duration,
                quality: base.quality, platform: base.platform)
            entries.append(entry)
        }
        let reloadAt = entries.last?.date.addingTimeInterval(30) ?? fallback
        return Timeline(entries: entries,
                        policy: .after(min(reloadAt, fallback)))
    }

    private static func entry(from snapshot: Snapshot?) -> NowPlayingWidgetEntry {
        guard let snapshot else {
            return NowPlayingWidgetEntry(date: Date(), title: nil, artist: nil,
                                         album: nil, isPlaying: false, artwork: nil)
        }
        return NowPlayingWidgetEntry(
            date: Date(), title: snapshot.title, artist: snapshot.artist,
            album: snapshot.album, isPlaying: snapshot.isPlaying,
            artwork: snapshot.artwork.flatMap(UIImage.init(data:)),
            lyricLine: snapshot.lyricLine, nextLyric: snapshot.nextLyric,
            progress: snapshot.progress, duration: snapshot.duration,
            quality: snapshot.quality, platform: snapshot.platform)
    }

    private static func artwork(urlString: String,
                                completion: @escaping (UIImage?) -> Void) {
        guard let url = URL(string: urlString), url.scheme == "https" else {
            completion(nil)
            return
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 5
        URLSession.shared.dataTask(with: request) { data, _, _ in
            guard let data, let image = UIImage(data: data) else {
                completion(nil)
                return
            }
            let side: CGFloat = 360
            let scale = side / max(image.size.width, image.size.height)
            guard scale < 1 else { completion(image); return }
            let size = CGSize(width: image.size.width * scale,
                              height: image.size.height * scale)
            let resized = UIGraphicsImageRenderer(size: size).image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
            completion(resized)
        }.resume()
    }

    private func currentEntry() -> NowPlayingWidgetEntry {
        Self.entry(from: localSnapshot())
    }

    /// 签名工具可能改写 App Group 名：从包内签名文件读实际
    /// 组名逐个试，读到快照的那个就是真通道。
    private func localSnapshot() -> Snapshot? {
        for group in Self.groupCandidates {
            guard let defaults = UserDefaults(suiteName: group),
                  let data = defaults.data(forKey: Self.snapshotKey),
                  let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data)
            else { continue }
            return snapshot
        }
        return nil
    }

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
}

/// 小组件按钮指令。AudioPlaybackIntent 由系统在主 App 进程
/// 后台执行（不打开界面），同名类型在主 App 里真正控制
/// 播放器；扩展里的 perform 不会被调用，只作类型声明。
/// 旧做法是普通 AppIntent 写共享区/中继、等 App 回前台
/// 再执行：自签剥掉 App Group 时写不进，中继又是发完即走
/// 的异步发送，进程被回收就丢 —— 按钮等于摆设。
struct TogglePlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放或暂停"
    static let description = IntentDescription("播放或暂停 HAo Music 当前歌曲")
    func perform() async throws -> some IntentResult { .result() }
}

struct NextTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "下一首"
    static let description = IntentDescription("切到 HAo Music 的下一首歌")
    func perform() async throws -> some IntentResult { .result() }
}

struct PreviousTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "上一首"
    static let description = IntentDescription("切到 HAo Music 的上一首歌")
    func perform() async throws -> some IntentResult { .result() }
}

struct HAoNowPlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HAoNowPlayingWidget", provider: NowPlayingWidgetProvider()) { entry in
            NowPlayingWidgetView(entry: entry)
                .widgetURL(URL(string: "haomusic://nowplaying"))
        }
        .configurationDisplayName("正在播放 · 歌词")
        .description("封面、歌词与播放控制，点按打开播放页")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge,
                            .accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

enum NowPlayingWidgetStyle {
    case lyrics, cover, minimal, vinyl, glass, bigLyric, progress, lockLyric
}

struct HAoCoverWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HAoCoverWidget", provider: NowPlayingWidgetProvider()) { entry in
            NowPlayingWidgetView(entry: entry, style: .cover)
                .widgetURL(URL(string: "haomusic://nowplaying"))
        }
        .configurationDisplayName("正在播放 · 封面大图")
        .description("封面满幅，歌名与播放控制")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct HAoMinimalWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HAoMinimalWidget", provider: NowPlayingWidgetProvider()) { entry in
            NowPlayingWidgetView(entry: entry, style: .minimal)
                .widgetURL(URL(string: "haomusic://nowplaying"))
        }
        .configurationDisplayName("正在播放 · 极简")
        .description("纯文字与歌词，干净克制")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct HAoVinylWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HAoVinylWidget", provider: NowPlayingWidgetProvider()) { entry in
            NowPlayingWidgetView(entry: entry, style: .vinyl)
                .widgetURL(URL(string: "haomusic://nowplaying"))
        }
        .configurationDisplayName("正在播放 · 唱片")
        .description("圆形唱片封面与歌词")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}


struct HAoGlassWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HAoGlassWidget", provider: NowPlayingWidgetProvider()) { entry in
            NowPlayingWidgetView(entry: entry, style: .glass)
                .widgetURL(URL(string: "haomusic://nowplaying"))
        }
        .configurationDisplayName("正在播放 · 毛玻璃")
        .description("封面模糊背景与玻璃卡片")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct HAoBigLyricWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HAoBigLyricWidget", provider: NowPlayingWidgetProvider()) { entry in
            NowPlayingWidgetView(entry: entry, style: .bigLyric)
                .widgetURL(URL(string: "haomusic://nowplaying"))
        }
        .configurationDisplayName("正在播放 · 歌词大字")
        .description("大号歌词占满，歌名小字")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct HAoProgressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HAoProgressWidget", provider: NowPlayingWidgetProvider()) { entry in
            NowPlayingWidgetView(entry: entry, style: .progress)
                .widgetURL(URL(string: "haomusic://nowplaying"))
        }
        .configurationDisplayName("正在播放 · 进度")
        .description("封面、进度条、剩余时间与音质")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
        .contentMarginsDisabled()
    }
}

struct HAoLockLyricWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "HAoLockLyricWidget", provider: NowPlayingWidgetProvider()) { entry in
            NowPlayingWidgetView(entry: entry, style: .lockLyric)
                .widgetURL(URL(string: "haomusic://nowplaying"))
        }
        .configurationDisplayName("锁屏 · 歌词")
        .description("锁屏显示当前歌词行与播放按钮")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline])
        .contentMarginsDisabled()
    }
}

struct NowPlayingWidgetView: View {
    let entry: NowPlayingWidgetEntry
    var style: NowPlayingWidgetStyle = .lyrics
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if style == .lockLyric {
            lockLyricBody
        } else if style != .lyrics, family == .systemSmall || family == .systemMedium
            || family == .systemLarge {
            styledBody
        } else {
            lyricsBody
        }
    }

    @ViewBuilder
    private var styledBody: some View {
        switch style {
        case .cover:
            VStack(alignment: .leading, spacing: 6) {
                Spacer(minLength: 0)
                eyebrow
                titleText(size: family == .systemSmall ? 15 : 19)
                artistText
                if family != .systemSmall {
                    lyricBlock(currentSize: 13, nextSize: 11)
                } else if let lyric = entry.lyricLine, !lyric.isEmpty {
                    Text(lyric)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    controls
                    badges
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { backdrop }
        case .minimal:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "music.note")
                        .font(.system(size: 11, weight: .bold))
                    Text(entry.isPlaying ? "正在播放" : "已暂停")
                        .font(.system(size: 11, weight: .semibold))
                        .tracking(1.2)
                    Spacer(minLength: 0)
                    badges
                }
                .foregroundStyle(.secondary)
                Text(entry.title ?? "还没在播放")
                    .font(.system(size: family == .systemSmall ? 16 : 20, weight: .bold))
                    .lineLimit(2)
                if let artist = entry.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if let lyric = entry.lyricLine, !lyric.isEmpty {
                    Text(lyric)
                        .font(.system(size: 14, weight: .medium))
                        .lineLimit(2)
                        .padding(.top, 2)
                    if family == .systemLarge, let next = entry.nextLyric,
                       !next.isEmpty {
                        Text(next)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                controls
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(Color(.systemBackground))
        case .vinyl:
            VStack(spacing: 8) {
                vinylDisc(size: family == .systemSmall ? 64 : family == .systemMedium ? 72 : 120)
                titleText(size: family == .systemSmall ? 14 : 17)
                artistText
                if family != .systemSmall {
                    lyricBlock(currentSize: 13, nextSize: 11)
                }
                controls
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { backdrop }
        case .glass:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    cover(size: family == .systemSmall ? 40 : 52, radius: 12)
                    VStack(alignment: .leading, spacing: 1) {
                        titleText(size: family == .systemSmall ? 14 : 16)
                        artistText
                    }
                    Spacer(minLength: 0)
                    playingMark
                }
                if family != .systemSmall {
                    lyricBlock(currentSize: 13, nextSize: 11)
                } else if let lyric = entry.lyricLine, !lyric.isEmpty {
                    Text(lyric)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    controls
                    badges
                }
            }
            .padding(14)
            .background(.white.opacity(0.16),
                        in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(.white.opacity(0.35), lineWidth: 0.5)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { backdrop }
        case .bigLyric:
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    eyebrow
                    Spacer(minLength: 0)
                    badges
                }
                if let lyric = entry.lyricLine, !lyric.isEmpty {
                    Text(lyric)
                        .font(.system(size: family == .systemSmall ? 17 : 28,
                                      weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(family == .systemLarge ? 4 : 3)
                        .shadow(color: .black.opacity(0.3), radius: 5, y: 2)
                    if family != .systemSmall, let next = entry.nextLyric,
                       !next.isEmpty {
                        Text(next)
                            .font(.system(size: 14))
                            .foregroundStyle(.white.opacity(0.65))
                            .lineLimit(1)
                    }
                } else {
                    titleText(size: family == .systemSmall ? 20 : 26)
                    artistText
                }
                Spacer(minLength: 4)
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(entry.title ?? "还没在播放")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.9))
                            .lineLimit(1)
                        if let artist = entry.artist, !artist.isEmpty {
                            Text(artist)
                                .font(.system(size: 11))
                                .foregroundStyle(.white.opacity(0.7))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                    controls
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { backdrop }
        case .progress:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 12) {
                    cover(size: family == .systemSmall ? 40 : 64, radius: 14)
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        eyebrow
                        titleText(size: family == .systemSmall ? 15 : 17)
                        artistText
                        badges
                    }
                    Spacer(minLength: 0)
                }
                if family != .systemSmall {
                    lyricBlock(currentSize: 13, nextSize: 11)
                }
                progressBar
                if family != .systemSmall,
                   let progress = entry.progress, let duration = entry.duration,
                   duration > 0 {
                    Text("还剩 " + Self.timeText(max(duration - progress, 0)))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                }
                HStack {
                    controls
                    Spacer(minLength: 0)
                    playingMark
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { backdrop }
        case .lockLyric:
            lockLyricBody
        case .lyrics:
            lyricsBody
        }
    }


    @ViewBuilder
    private var lockLyricBody: some View {
        switch family {
        case .accessoryInline:
            Label(entry.lyricLine ?? entry.title ?? "HAo Music",
                  systemImage: "music.note")
        case .accessoryCircular:
            if #available(iOS 17.0, *) {
                Button(intent: TogglePlaybackIntent()) { circularBody }
                    .buttonStyle(.plain)
            } else {
                circularBody
            }
        default:
            HStack(spacing: 8) {
                cover(size: 38, radius: 9)
                VStack(alignment: .leading, spacing: 1) {
                    if let lyric = entry.lyricLine, !lyric.isEmpty {
                        Text(lyric)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        Text(entry.title ?? "HAo Music")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(entry.title ?? "HAo Music")
                            .font(.headline)
                            .lineLimit(1)
                        if let artist = entry.artist, !artist.isEmpty {
                            Text(artist)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                Spacer(minLength: 0)
                if #available(iOS 17.0, *) {
                    Button(intent: TogglePlaybackIntent()) {
                        Image(systemName: entry.isPlaying ? "pause.fill" : "play.fill")
                            .font(.body.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Image(systemName: entry.isPlaying ? "pause.fill" : "play.fill")
                        .font(.body.weight(.semibold))
                }
            }
        }
    }

    private func vinylDisc(size: CGFloat) -> some View {
        ZStack {
            Circle().fill(Color.black.opacity(0.85))
            Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1)
                .padding(size * 0.08)
            Circle().strokeBorder(.white.opacity(0.18), lineWidth: 1)
                .padding(size * 0.16)
            if let artwork = entry.artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .frame(width: size * 0.62, height: size * 0.62)
                    .clipShape(Circle())
            } else {
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.3, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Circle().fill(.white)
                .frame(width: size * 0.1, height: size * 0.1)
        }
        .frame(width: size, height: size)
        .shadow(color: .black.opacity(0.4), radius: 10, y: 4)
    }

    @ViewBuilder
    private var lyricsBody: some View {
        switch family {
        case .accessoryInline:
            Label(entry.title ?? "HAo Music", systemImage: "music.note")
        case .accessoryCircular:
            if #available(iOS 17.0, *) {
                Button(intent: TogglePlaybackIntent()) { circularBody }
                    .buttonStyle(.plain)
            } else {
                circularBody
            }
        case .accessoryRectangular:
            HStack(spacing: 8) {
                cover(size: 38, radius: 9)
                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.title ?? "HAo Music")
                        .font(.headline)
                        .lineLimit(1)
                    if let lyric = entry.lyricLine, !lyric.isEmpty {
                        Text(lyric)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let artist = entry.artist, !artist.isEmpty {
                        Text(artist)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if #available(iOS 17.0, *) {
                    Button(intent: TogglePlaybackIntent()) {
                        Image(systemName: entry.isPlaying ? "pause.fill" : "play.fill")
                            .font(.body.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                } else {
                    Image(systemName: entry.isPlaying ? "pause.fill" : "play.fill")
                        .font(.body.weight(.semibold))
                }
            }
        case .systemLarge:
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 14) {
                    cover(size: 84, radius: 16)
                        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                    VStack(alignment: .leading, spacing: 2) {
                        eyebrow
                        titleText(size: 19)
                        artistText
                        badges
                    }
                    Spacer(minLength: 0)
                }
                lyricBlock(currentSize: 17, nextSize: 13)
                progressBar
                HStack {
                    controls
                    Spacer(minLength: 0)
                    playingMark
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { backdrop }
        case .systemMedium:
            HStack(spacing: 14) {
                cover(size: 80, radius: 16)
                    .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
                VStack(alignment: .leading, spacing: 2) {
                    eyebrow
                    titleText(size: 17)
                    artistText
                    lyricBlock(currentSize: 13, nextSize: 11)
                    Spacer(minLength: 4)
                    HStack(spacing: 8) {
                        controls
                        badges
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { backdrop }
        default:
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top) {
                    cover(size: 46, radius: 12)
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                    Spacer(minLength: 0)
                    playingMark
                }
                Spacer(minLength: 8)
                titleText(size: 15)
                artistText
                if let lyric = entry.lyricLine, !lyric.isEmpty {
                    Text(lyric)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                        .padding(.top, 2)
                }
                Spacer(minLength: 8)
                controls
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background { backdrop }
        }
    }

    @ViewBuilder
    private func lyricBlock(currentSize: CGFloat, nextSize: CGFloat) -> some View {
        if let lyric = entry.lyricLine, !lyric.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text(lyric)
                    .font(.system(size: currentSize, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2)
                if let next = entry.nextLyric, !next.isEmpty {
                    Text(next)
                        .font(.system(size: nextSize))
                        .foregroundStyle(.white.opacity(0.65))
                        .lineLimit(1)
                }
            }
            .padding(.top, 4)
        }
    }

    @ViewBuilder
    private var badges: some View {
        let labels = [entry.platform, entry.quality]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        if !labels.isEmpty {
            HStack(spacing: 4) {
                ForEach(labels, id: \.self) { label in
                    Text(label)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(style == .minimal
                            ? Color.primary : Color.white.opacity(0.9))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(style == .minimal
                            ? Color.secondary.opacity(0.15)
                            : Color.white.opacity(0.18), in: Capsule())
                }
            }
            .padding(.top, 3)
        }
    }

    @ViewBuilder
    private var progressBar: some View {
        if let progress = entry.progress, let duration = entry.duration,
           duration > 0 {
            VStack(spacing: 3) {
                if entry.isPlaying {
                    // 系统按时间自动推进，不等刷新。
                    ProgressView(timerInterval: entry.date.addingTimeInterval(-progress)...entry.date.addingTimeInterval(duration - progress),
                        countsDown: false) { EmptyView() }
                        .progressViewStyle(.linear)
                        .tint(.white)
                } else {
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.25))
                            Capsule().fill(.white)
                                .frame(width: geo.size.width
                                    * min(max(progress / duration, 0), 1))
                        }
                    }
                    .frame(height: 4)
                }
                HStack {
                    Text(Self.timeText(progress))
                    Spacer()
                    Text(Self.timeText(duration))
                }
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.7))
            }
        }
    }

    private static func timeText(_ seconds: Double) -> String {
        let total = max(Int(seconds), 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var circularBody: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let artwork = entry.artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .clipShape(Circle())
                    .opacity(0.85)
            }
            Image(systemName: entry.isPlaying ? "pause.fill" : "play.fill")
                .font(.body.weight(.semibold))
                .shadow(color: .black.opacity(0.45), radius: 3)
        }
    }

    // MARK: - Pieces

    /// 封面满幅模糊染色 + 底部暗化，保证白字可读；
    /// 无封面时品牌红粉渐变（与 App 图标同款）。
    private var backdrop: some View {
        ZStack {
            if let artwork = entry.artwork {
                Image(uiImage: artwork)
                    .resizable()
                    .scaledToFill()
                    .blur(radius: 28, opaque: true)
                    .scaleEffect(1.25)
                LinearGradient(colors: [.black.opacity(0.18), .black.opacity(0.52)],
                               startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [Color(red: 0.92, green: 0.22, blue: 0.30),
                                        Color(red: 0.85, green: 0.16, blue: 0.42)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
            }
        }
        .ignoresSafeArea()
    }

    @ViewBuilder
    private func cover(size: CGFloat, radius: CGFloat) -> some View {
        if let artwork = entry.artwork {
            Image(uiImage: artwork)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(.white.opacity(0.22), lineWidth: 0.5)
                }
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.white.opacity(0.16))
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }

    private var eyebrow: some View {
        HStack(spacing: 4) {
            Image(systemName: "music.note")
                .font(.system(size: 9, weight: .bold))
            Text(entry.isPlaying ? "正在播放" : "已暂停")
                .font(.system(size: 10, weight: .semibold))
                .tracking(1.2)
        }
        .foregroundStyle(.white.opacity(0.75))
    }

    private var playingMark: some View {
        Image(systemName: entry.isPlaying ? "waveform" : "pause.fill")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 26, height: 26)
            .background(.white.opacity(0.18), in: Circle())
    }

    private func titleText(size: CGFloat) -> some View {
        Text(entry.title ?? "还没在播放")
            .font(.system(size: size, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .shadow(color: .black.opacity(0.25), radius: 4, y: 1)
    }

    @ViewBuilder
    private var artistText: some View {
        if let artist = entry.artist, !artist.isEmpty {
            Text(artist)
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
        } else if entry.title == nil {
            Text("点按打开 HAo Music")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.78))
                .lineLimit(1)
        }
    }

    @ViewBuilder
    private var controls: some View {
        // 交互式小组件按钮 iOS 17 起；16 上只显示状态图标，
        // 点按小组件打开播放页控制。
        if #available(iOS 17.0, *) {
            HStack(spacing: 10) {
                Button(intent: PreviousTrackIntent()) {
                    controlGlyph(icon: "backward.fill", size: 34)
                }
                .buttonStyle(.plain)
                Button(intent: TogglePlaybackIntent()) {
                    controlGlyph(icon: entry.isPlaying ? "pause.fill" : "play.fill",
                                 size: 40, filled: true)
                }
                .buttonStyle(.plain)
                Button(intent: NextTrackIntent()) {
                    controlGlyph(icon: "forward.fill", size: 34)
                }
                .buttonStyle(.plain)
            }
        } else {
            HStack(spacing: 10) {
                controlGlyph(icon: "backward.fill", size: 34)
                controlGlyph(icon: entry.isPlaying ? "pause.fill" : "play.fill",
                             size: 40, filled: true)
                controlGlyph(icon: "forward.fill", size: 34)
            }
        }
    }

    private func controlGlyph(icon: String, size: CGFloat, filled: Bool = false) -> some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.36, weight: .semibold))
            .foregroundStyle(style == .minimal
                ? (filled ? Color(.systemBackground) : Color.primary)
                : (filled ? Color.black.opacity(0.85) : Color.white))
            .frame(width: size, height: size)
            .background(style == .minimal
                ? (filled ? Color.primary : Color.secondary.opacity(0.15))
                : (filled ? Color.white : Color.white.opacity(0.18)), in: Circle())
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
