import Foundation

/// 歌单跨平台导入导出。
///
/// 导出：把一个歌单写成 HAo 通用歌单文件（JSON，带平台与原始 id）
/// 或纯文本歌单（一行一首「歌名 - 歌手」），经系统分享发出去。
/// 导入：读通用文件 / 纯文本 / 粘贴的歌单文本，在目标平台逐首
/// 搜索匹配，建一个新歌单把匹配到的歌加进去；没匹配上的逐首
/// 列出来，不静默丢歌。匹配只认歌名与歌手都对得上的结果，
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

/// 导入执行结果：建好的歌单、匹配上的首数、没匹配上的条目。
struct TransferImportResult {
let playlistID: Int
let playlistName: String
let provider: MusicProvider
let matched: Int
let unmatched: [TransferPlaylist.Entry]
let total: Int
}

/// 跨平台导入引擎：在目标平台的作用域里逐首搜索匹配，
/// 再建歌单分批加歌。搜索串行走（平台风控对并发敏感），
/// 进度逐首回报；中途取消就停，已建的歌单保留并如实回报。
@MainActor
enum PlaylistTransferEngine {
static func importPlaylist(
_ transfer: TransferPlaylist,
into provider: MusicProvider,
onProgress: @escaping @MainActor (Int, Int, String) -> Void
) async throws -> TransferImportResult {
try await MusicProviderContext.scope(provider) {
var matchedIDs: [Int] = []
var unmatched: [TransferPlaylist.Entry] = []
for (index, entry) in transfer.entries.enumerated() {
try Task.checkCancellation()
onProgress(index, transfer.entries.count, entry.name)
// 同平台且带原始 id：直接用，不搜索。
if entry.provider == provider.rawValue, let sourceID = entry.sourceID, sourceID != 0 {
matchedIDs.append(sourceID)
continue
}
let keywords = ([entry.name] + entry.artists).joined(separator: " ")
let result = try await MusicAPI.search(keywords, type:.songs, limit: 10)
if let match = TransferMatcher.bestMatch(entry: entry, candidates: result.songs ?? []) {
matchedIDs.append(match.id)
} else {
unmatched.append(entry)
}
}
onProgress(transfer.entries.count, transfer.entries.count, "")
guard let playlistID = try await MusicAPI.createPlaylist(name: transfer.name, isPrivate: false) else {
throw TransferImportError.createFailed(provider)
}
// 分批加歌：一批 100 首，单批失败整批报错，不假装成功。
var cursor = 0
while cursor < matchedIDs.count {
let batch = Array(matchedIDs[cursor..<min(cursor + 100, matchedIDs.count)])
try await MusicAPI.playlistTracks(op: "add", playlistID: playlistID, trackIDs: batch)
cursor += batch.count
}
return TransferImportResult(
playlistID: playlistID,
playlistName: transfer.name,
provider: provider,
matched: matchedIDs.count,
unmatched: unmatched,
total: transfer.entries.count)
}
}

/// 导出一个歌单：拉详情（含全部曲目）组装通用文件。
static func exportPlaylist(id: Int, provider: MusicProvider) async throws -> TransferPlaylist {
try await MusicProviderContext.scope(provider) {
let detail = try await MusicAPI.playlistDetail(id: id).playlist
return TransferPlaylist(detail: detail, provider: provider)
}
}

enum TransferImportError: LocalizedError {
case createFailed(MusicProvider)

var errorDescription: String? {
switch self {
case.createFailed(let provider):
return String(localized: "\(provider.name)没有返回新歌单，请确认已登录该平台后重试")
}
}
}
}
