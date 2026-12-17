import Foundation

/// 歌单导入（只导入，不导出）。
///
/// 链接导入：粘贴各平台歌单链接，读出原歌单曲目后存成本地歌单。
/// 文本 / 文件导入：读通用文件 / 纯文本 / 粘贴的歌单文本，逐首
/// 在全部平台统一搜索匹配，匹配到的存成本地歌单；没匹配上的
/// 逐首列出来，不静默丢歌。匹配只认歌名与歌手都对得上的结果，
/// 对不上宁可报未匹配，也不塞一首错歌进歌单。
struct TransferPlaylist: Codable, Equatable {
struct Entry: Codable, Equatable {
var name: String
var artists: [String]
var album: String?
var durationMS: Int?
/// 来源平台与原始 id（同平台导入时可直接用，跨平台只作参考）。
var provider: String?
var sourceID: Int?
}

var format: String = "haomusic-playlist"
var version: Int = 1
var name: String
var provider: String?
var exportedAt: Date?
var entries: [Entry]

init(name: String, provider: String?, entries: [Entry], exportedAt: Date? = nil) {
self.name = name
self.provider = provider
self.entries = entries
self.exportedAt = exportedAt
}

init(detail: PlaylistDetail, provider: MusicProvider) {
self.init(
name: detail.name,
provider: provider.rawValue,
entries: detail.tracks.map { track in
Entry(
name: track.name,
artists: track.artists.map(\.name).filter {!$0.isEmpty},
album: track.album.name.isEmpty ? nil : track.album.name,
durationMS: track.durationMS > 0 ? track.durationMS : nil,
provider: provider.rawValue,
sourceID: track.id)
},
exportedAt: Date())
}

/// 通用文件数据（JSON，日期用 ISO8601，人也能直接打开看）。
func jsonData() throws -> Data {
let encoder = JSONEncoder()
encoder.outputFormatting = [.prettyPrinted,.sortedKeys,.withoutEscapingSlashes]
encoder.dateEncodingStrategy = .iso8601
return try encoder.encode(self)
}

/// 纯文本歌单：首行是歌单名（# 开头），其后一行一首。
var textList: String {
var lines = ["# \(name)"]
for entry in entries {
let artists = entry.artists.joined(separator: " / ")
lines.append(artists.isEmpty ? entry.name: "\(entry.name) - \(artists)")
}
return lines.joined(separator: "\n") + "\n"
}

/// 解析导入内容：先按通用 JSON 读，读不了再按纯文本逐行读。
/// 纯文本认「歌名 - 歌手」「歌名 — 歌手」「歌名\t歌手」和
/// 只有歌名的行；# 开头行取作歌单名，空行跳过。
static func parse(_ data: Data, fallbackName: String) throws -> TransferPlaylist {
if let decoded = try? JSONDecoder.withISO8601.decode(TransferPlaylist.self, from: data),
decoded.format == "haomusic-playlist",!decoded.entries.isEmpty {
return decoded
}
guard let text = String(data: data, encoding:.utf8) else {
throw TransferError.unreadable
}
return try parseText(text, fallbackName: fallbackName)
}

static func parseText(_ text: String, fallbackName: String) throws -> TransferPlaylist {
var name = fallbackName
var entries: [Entry] = []
for rawLine in text.split(whereSeparator: \.isNewline) {
let line = rawLine.trimmingCharacters(in:.whitespaces)
if line.isEmpty { continue}
if line.hasPrefix("#") {
let title = line.dropFirst().trimmingCharacters(in:.whitespaces)
if !title.isEmpty { name = title}
continue
}
entries.append(parseLine(line))
}
guard !entries.isEmpty else { throw TransferError.empty}
return TransferPlaylist(name: name, provider: nil, entries: entries)
}

private static func parseLine(_ line: String) -> Entry {
// 去掉行首序号「1. 」「1、」「01 」。
var body = line
if let range = body.range(of: #"^\d{1,4}[\.、\)]\s*"#, options:.regularExpression) {
body = String(body[range.upperBound...])
}
for separator in [" - ", " — ", " – ", "\t", " | "] {
if let range = body.range(of: separator) {
let title = String(body[..<range.lowerBound]).trimmingCharacters(in:.whitespaces)
let artistPart = String(body[range.upperBound...]).trimmingCharacters(in:.whitespaces)
if !title.isEmpty {
let artists = artistPart
.split(whereSeparator: { $0 == "/" || $0 == "、" || $0 == "&" || $0 == ","})
.map { $0.trimmingCharacters(in:.whitespaces)}
.filter {!$0.isEmpty}
return Entry(name: title, artists: artists, album: nil,
durationMS : nil, provider: nil, sourceID: nil)
}
}
}
return Entry(name: body, artists: [], album: nil,
durationMS : nil, provider: nil, sourceID: nil)
}

enum TransferError: LocalizedError {
case unreadable
case empty

var errorDescription: String? {
switch self {
case.unreadable: return String(localized: "文件读不出来，不是通用歌单文件也不是文本歌单")
case.empty: return String(localized: "没有读到任何歌曲")
}
}
}
}

private extension JSONDecoder {
static var withISO8601: JSONDecoder {
let decoder = JSONDecoder()
decoder.dateDecodingStrategy = .iso8601
return decoder
}
}

/// 导入匹配：歌名与歌手归一化后打分。歌名全等是底线，
/// 歌手对得上加分，时长接近再加分；低于门槛不算匹配。
enum TransferMatcher {
/// 归一化：小写、去空白与标点、去掉括号里的版本注记
/// （Live / 伴奏 / Remix 等注记不该让同一首歌对不上，
/// 但注记本身在打分时单独扣分，见 score）。
static func normalized(_ text: String) -> String {
var result = text.lowercased()
for pair in [("（", "("), ("）", ")"), ("", ")")] {
result = result.replacingOccurrences(of: pair.0, with: pair.1)
}
while let open = result.firstIndex(of: "("),
let close = result[open...].firstIndex(of: ")") {
result.removeSubrange(open...close)
}
let kept = result.unicodeScalars.filter {
CharacterSet.alphanumerics.contains($0)
|| (0x4E00...0x9FFF).contains($0.value)
|| (0x3040...0x30FF).contains($0.value)
|| (0xAC00...0xD7AF).contains($0.value)
}
return String(String.UnicodeScalarView(kept))
}

private static let versionMarks = ["live", "伴奏", "remix", "dj", "翻唱", "cover", "纯音乐", "instrumental"]

private static func hasVersionMark(_ name: String) -> Bool {
let lowered = name.lowercased()
return versionMarks.contains { lowered.contains($0)}
}

/// 0 分 = 对不上。歌名归一化全等 60，互相包含 40；
/// 任一歌手归一化对上 +30；时长差 3 秒内 +10、10 秒内 +5；
/// 版本注记一边有一边没有 -25（伴奏版不该顶替原唱）。
static func score(entry: TransferPlaylist.Entry, candidate: Track) -> Int {
let wantTitle = normalized(entry.name)
let gotTitle = normalized(candidate.name)
guard !wantTitle.isEmpty,!gotTitle.isEmpty else { return 0}
var score: Int
if wantTitle == gotTitle {
score = 60
} else if wantTitle.contains(gotTitle) || gotTitle.contains(wantTitle) {
score = 40
} else {
return 0
}
if !entry.artists.isEmpty {
let wantArtists = Set(entry.artists.map(normalized).filter {!$0.isEmpty})
let gotArtists = Set(candidate.artists.map { normalized($0.name)}.filter {!$0.isEmpty})
if !wantArtists.intersection(gotArtists).isEmpty {
score += 30
} else if wantArtists.contains(where: { want in
gotArtists.contains { $0.contains(want) || want.contains($0)}
}) {
score += 15
} else {
// 歌手完全对不上：同名不同歌的概率太高，不认。
return 0
}
}
if let wantMS = entry.durationMS, candidate.durationMS > 0 {
let diff = abs(wantMS - candidate.durationMS)
if diff <= 3_000 { score += 10}
else if diff <= 10_000 { score += 5}
}
if hasVersionMark(entry.name) != hasVersionMark(candidate.name) {
score -= 25
}
return score
}

/// 匹配门槛：歌名全等且歌手对上（90）稳过；只有歌名
/// （无歌手信息）全等 60 也过；包含关系必须有歌手佐证。
static let threshold = 60

static func bestMatch(entry: TransferPlaylist.Entry, candidates: [Track]) -> Track? {
candidates
.map { (track: $0, score: score(entry: entry, candidate: $0))}
.filter { $0.score >= threshold}
.max { $0.score < $1.score}?
.track
}
}

/// 导入执行结果：存好的本地歌单、匹配上的首数、没匹配上的条目。
struct TransferImportResult {
    /// 存好的本地歌单 id；一首没匹配上时为 nil（没有建歌单）。
    let localPlaylistID: UUID?
    let playlistName: String
    let matched: Int
    let unmatched: [TransferPlaylist.Entry]
    let total: Int
}

/// 导入引擎：结果一律存成本地歌单（DiscoverSocialStore 的
/// generatedPlaylists），不往任何平台建歌单、无需登录。
/// 文本 / 文件逐首在全部平台统一搜索匹配（串行走，平台风控
/// 对并发敏感），进度逐首回报；中途取消就停，不存半成品。
@MainActor
enum PlaylistTransferEngine {
    /// 文本 / 文件导入：逐首统一搜索，匹配到的存本地歌单。
    static func importToLocal(
        _ transfer: TransferPlaylist,
        onProgress: @escaping @MainActor (Int, Int, String) -> Void
    ) async throws -> TransferImportResult {
        var matched: [Track] = []
        var unmatched: [TransferPlaylist.Entry] = []
        for (index, entry) in transfer.entries.enumerated() {
            try Task.checkCancellation()
            onProgress(index, transfer.entries.count, entry.name)
            if let track = try await unifiedMatch(entry: entry) {
                matched.append(track)
            } else {
                unmatched.append(entry)
            }
        }
        onProgress(transfer.entries.count, transfer.entries.count, "")
        guard !matched.isEmpty else {
            // 一首没匹配上：不建空歌单，但把未匹配清单带回去列出来。
            return TransferImportResult(
                localPlaylistID: nil,
                playlistName: transfer.name,
                matched: 0,
                unmatched: unmatched,
                total: transfer.entries.count)
        }
        let saved = DiscoverSocialStore.shared.saveGenerated(
            name: transfer.name, prompt: "文本导入", tracks: matched)
        return TransferImportResult(
            localPlaylistID: saved.id,
            playlistName: saved.name,
            matched: matched.count,
            unmatched: unmatched,
            total: transfer.entries.count)
    }

    /// 链接导入：读原平台歌单详情，整单存成本地歌单。
    /// 读不到曲目就报错，绝不存一个空的假歌单。
    static func importLink(_ link: PlaylistLinkParser.Parsed) async throws -> TransferImportResult {
        let provider = link.provider
        let summary = try await MusicProviderContext.scope(provider) {
            try PlatformMusicAPI.shared.playlist(link.item)
        }
        let detailID = provider == .netease ? link.item.id : summary.id
        let detail = try await MusicProviderContext.scope(provider) {
            try await MusicAPI.playlistDetail(id: detailID).playlist
        }
        try Task.checkCancellation()
        guard !detail.tracks.isEmpty else {
            throw TransferImportError.emptyPlaylist(provider)
        }
        let name = detail.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let saved = DiscoverSocialStore.shared.saveGenerated(
            name: name.isEmpty ? "导入的歌单" : name,
            prompt: "链接导入 · \(provider.name)",
            tracks: detail.tracks)
        return TransferImportResult(
            localPlaylistID: saved.id,
            playlistName: saved.name,
            matched: detail.tracks.count,
            unmatched: [],
            total: detail.tracks.count)
    }

    /// 一首歌在全部平台统一搜索：五家串行搜、候选一起打分，
    /// 同分时先搜到的平台优先（网易 → QQ → 酷狗 → 汽水 → 波点）。
    /// 单家失败不拖垮整首；五家全失败才把错误抛出去，
    /// 不把网络故障冒充成「没匹配上」。
    private static func unifiedMatch(entry: TransferPlaylist.Entry) async throws -> Track? {
        let keywords = ([entry.name] + entry.artists).joined(separator: " ")
        var best: (track: Track, score: Int)?
        var failureCount = 0
        var lastError: Error?
        for provider in MusicProvider.allCases {
            try Task.checkCancellation()
            do {
                let result = try await PlatformMusicAPI.shared.search(
                    provider: provider, keyword: keywords, type: .songs, limit: 10, offset: 0)
                for candidate in result.songs ?? [] {
                    let score = TransferMatcher.score(entry: entry, candidate: candidate)
                    if score >= TransferMatcher.threshold, score > (best?.score ?? 0) {
                        best = (candidate, score)
                    }
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failureCount += 1
                lastError = error
            }
        }
        if best == nil, failureCount == MusicProvider.allCases.count, let lastError {
            throw lastError
        }
        return best?.track
    }

    enum TransferImportError: LocalizedError {
        case emptyPlaylist(MusicProvider)

        var errorDescription: String? {
            switch self {
            case .emptyPlaylist(let provider):
                return String(localized: "\(provider.name)这个歌单没有读到歌曲，未建歌单")
            }
        }
    }
}

// MARK: - 歌单链接解析

/// 粘贴的分享文本 → 平台 + 可读详情的 ProviderPlaylist。
/// 按域名认平台（酷我不是波点，不做映射）；编号优先取 query
/// 参数 id / playlistId / global_collection_id，其次 playlist_id /
/// disstid，再其次路径里歌单段后面的编号。单曲 / 专辑 / 歌手
/// 链接明确拒绝；短链里没有编号也明确报错，不生成假歌单。
enum PlaylistLinkParser {
    struct Parsed {
        let provider: MusicProvider
        let item: ProviderPlaylist
    }

    enum LinkError: LocalizedError {
        case notALink
        case unsupportedHost(String)
        case missingID(MusicProvider)
        case notPlaylist(String)

        var errorDescription: String? {
            switch self {
            case .notALink:
                return String(localized: "没有识别到歌单链接")
            case .unsupportedHost(let host):
                return String(localized: "暂不支持这个链接（\(host)），只支持网易云、QQ、酷狗、汽水、波点的歌单链接")
            case .missingID(let provider):
                return String(localized: "\(provider.name)链接里没有歌单编号（短链无法直接导入），请在浏览器打开后复制完整链接再粘贴")
            case .notPlaylist(let kind):
                return String(localized: "这是\(kind)链接，不是歌单链接，未导入")
            }
        }
    }

    /// 文本里有没有看起来像链接的东西（决定走链接导入还是文本导入）。
    static func containsLink(_ text: String) -> Bool {
        extractURLText(from: text) != nil
    }

    static func parse(_ text: String) throws -> Parsed {
        guard let urlText = extractURLText(from: text),
              let components = URLComponents(string: urlText),
              let host = components.host?.lowercased(), !host.isEmpty else {
            throw LinkError.notALink
        }
        guard let provider = provider(forHost: host) else {
            throw LinkError.unsupportedHost(host)
        }

        // query 参数（fragment 里也可能藏着，如网易旧版 #/playlist?id=…）。
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value, !value.isEmpty, query[item.name] == nil {
                query[item.name] = value
            }
        }
        if let fragment = components.fragment, fragment.contains("=") {
            let fragmentQuery = fragment.split(separator: "?", maxSplits: 1).last.map(String.init) ?? fragment
            for pair in fragmentQuery.split(separator: "&") {
                let parts = pair.split(separator: "=", maxSplits: 1)
                if parts.count == 2 {
                    let key = String(parts[0])
                    let value = String(parts[1]).removingPercentEncoding ?? String(parts[1])
                    if !value.isEmpty, query[key] == nil { query[key] = value }
                }
            }
        }
        let path = (components.path + "/" + (components.fragment ?? "")).lowercased()
        let segments = path.split(separator: "/").map { segment -> String in
            var value = String(segment)
            // fragment 里的 #/song?id=…：段尾带着 query，先剥掉再判定。
            if let question = value.firstIndex(of: "?") { value = String(value[..<question]) }
            if let dot = value.lastIndex(of: ".") { value = String(value[..<dot]) }
            return value
        }

        // 明确的歌单编号参数在场时，它说了算（酷狗分享链接路径里
        // 可能带 song 字样，但 global_collection_id 才是歌单身份）。
        let explicitID = query["playlistId"] ?? query["global_collection_id"]
            ?? query["playlist_id"] ?? query["disstid"]
        if explicitID == nil {
            if let kind = nonPlaylistKind(provider: provider, segments: segments, query: query) {
                throw LinkError.notPlaylist(kind)
            }
        }

        var rawID = explicitID ?? query["id"]
        if rawID == nil, provider == .kugou {
            // 酷狗 collection_ 全 ID 可能只出现在路径里，原样保留。
            rawID = segments.first { $0.hasPrefix("collection_") || $0.hasPrefix("gcid_") }
        }
        if rawID == nil {
            rawID = pathPlaylistID(segments: segments)
        }
        guard let rawID, !rawID.isEmpty,
              let item = ProviderPlaylist.importedLink(
                source: ProviderSongSource(rawValue: provider.rawValue) ?? .netease,
                rawID: rawID,
                qishuiType: Int(query["playlist_type"] ?? query["type"] ?? "") ?? 0,
                bodianSource: Int(query["source"] ?? query["sourceType"] ?? "") ?? 4)
        else {
            throw LinkError.missingID(provider)
        }
        return Parsed(provider: provider, item: item)
    }

    // MARK: 域名 → 平台

    private static func provider(forHost host: String) -> MusicProvider? {
        func isHost(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        if isHost("music.163.com") || isHost("163cn.tv") { return .netease }
        if isHost("y.qq.com") { return .qq }
        if isHost("kugou.com") { return .kugou }
        if isHost("qishui.com") || isHost("qishui.douyin.com") { return .qishui }
        // 波点只认带 bodian 的域名；酷我（kuwo.*）不是波点，不映射。
        if host.hasPrefix("bodian.") || host.hasPrefix("bodian-") || host.contains(".bodian.") {
            return .bodian
        }
        return nil
    }

    // MARK: 单曲 / 专辑 / 歌手判定

    private static func nonPlaylistKind(provider: MusicProvider, segments: [String],
                                        query: [String: String]) -> String? {
        // 波点的单曲段叫 music；其他平台 music 太泛（域名 / 路径都可能带），不算。
        var songSegments: Set<String> = ["song", "songdetail", "track"]
        if provider == .bodian { songSegments.insert("music") }
        let albumSegments: Set<String> = ["album", "albumdetail"]
        let artistSegments: Set<String> = ["artist", "artistdetail", "singer", "singerdetail"]
        // 路径里先出现歌单段就按歌单算，后面的 song 段不翻案。
        let playlistSegments: Set<String> = ["playlist", "songlist", "taoge", "special", "collection"]
        for segment in segments {
            if playlistSegments.contains(segment) { return nil }
            if songSegments.contains(segment) { return "单曲" }
            if albumSegments.contains(segment) { return "专辑" }
            if artistSegments.contains(segment) { return "歌手" }
        }
        if query["songId"] != nil || query["songid"] != nil || query["trackId"] != nil {
            return "单曲"
        }
        if query["albumId"] != nil || query["albumid"] != nil {
            return "专辑"
        }
        if query["artistId"] != nil || query["artistid"] != nil {
            return "歌手"
        }
        return nil
    }

    /// 路径里歌单段后面紧跟的编号（/playlist/123、/songlist/123.html）。
    private static func pathPlaylistID(segments: [String]) -> String? {
        let playlistSegments: Set<String> = ["playlist", "songlist", "taoge", "special", "collection"]
        for (index, segment) in segments.enumerated() where playlistSegments.contains(segment) {
            if index + 1 < segments.count {
                let candidate = segments[index + 1]
                if candidate.allSatisfy(\.isNumber) || candidate.hasPrefix("collection_") {
                    return candidate
                }
            }
        }
        return nil
    }

    // MARK: 从分享文本里抠链接

    private static func extractURLText(from text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 先找带 scheme 的链接；没有就找裸域名开头的串。
        let patterns = [
            #"https?://[^\s<>\"'，。；、）】]+"#,
            #"(?:[a-z0-9-]+\.)*(?:music\.163\.com|163cn\.tv|y\.qq\.com|kugou\.com|qishui\.com|qishui\.douyin\.com|bodian[.-][a-z0-9.-]+|kuwo\.(?:cn|com))(?:/[^\s<>\"'，。；、）】]*)?"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(
                    in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
                  let range = Range(match.range, in: trimmed) else { continue }
            var urlText = String(trimmed[range])
            while let last = urlText.last, ".,;:!?)]".contains(last) {
                urlText.removeLast()
            }
            if !urlText.lowercased().hasPrefix("http") {
                urlText = "https://" + urlText
            }
            return urlText
        }
        return nil
    }
}
