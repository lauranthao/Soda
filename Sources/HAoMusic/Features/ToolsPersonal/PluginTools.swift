import AVFoundation
import Accelerate
import SwiftUI
import UniformTypeIdentifiers

/// 内置工具插件的原生实现：歌单去重清理与音质检测。
/// 插件脚本（.js）用头部声明 // @tool 指向这里的工具，
/// 在插件页点「打开工具」进入；脚本本身仍走沙盒钩子，
/// 拿不到账号与文件，真正干活的是下面这份原生代码。

enum PluginTool: String {
case playlistDedupe = "playlist-dedupe"
case audioQuality = "audio-quality"
case appleMusic = "apple-music"
}

// MARK: - 歌单去重：重复判定（纯逻辑，可测）

struct DuplicateGroup: Identifiable {
struct Entry: Identifiable {
/// 在歌单里的位置（0 起），删除时按位置认。
let index: Int
let track: Track
var id: Int { index}
}

let key: String
let title: String
let artist: String
let entries: [Entry]
/// 组内是不是同一首歌被重复添加（同 id）。
let sameTrackID: Bool
var id: String { key}
}

enum PlaylistDuplicateFinder {
/// 归一化歌名：小写、去掉括号里的版本标注（Live/伴奏/Remix 等
/// 都在括号里）、去掉 feat. 之后的部分、只留文字与数字。
/// 这样「晴天」与「晴天 (Live)」会落进同一组，由主人勾选删哪首。
nonisolated static func normalizedTitle(_ name: String) -> String {
var text = name.lowercased()
for pair: (String, String) in [("(", ")"), ("（", "）"), ("[", "]")] {
while let open = text.range(of: pair.0),
let close = text.range(of: pair.1, range: open.upperBound..<text.endIndex) {
text.removeSubrange(open.lowerBound..<close.upperBound)
}
}
for marker in [" feat.", " feat ", " featuring ", " ft.", " ft "] {
if let range = text.range(of: marker) {
text = String(text[..<range.lowerBound])
}
}
return text.unicodeScalars
.filter { CharacterSet.alphanumerics.contains($0)}
.map(String.init)
.joined()
}

nonisolated static func normalizedArtist(_ track: Track) -> String {
track.artists
.map { normalizedTitle($0.name)}
.filter {!$0.isEmpty}
.sorted()
.joined(separator: "|")
}

/// 找出重复组：同名（归一化）+ 同歌手出现两次以上。
/// 同 id 重复添加也算一组。结果按组内第一首的位置排序。
nonisolated static func groups(in tracks: [Track]) -> [DuplicateGroup] {
var byKey: [String: [DuplicateGroup.Entry]] = [:]
var order: [String] = []
for (index, track) in tracks.enumerated() {
let title = normalizedTitle(track.name)
guard !title.isEmpty else { continue }
let key = title + "#" + normalizedArtist(track)
if byKey[key] == nil { order.append(key)}
byKey[key, default: []].append(.init(index: index, track: track))
}
return order.compactMap { key in
guard let entries = byKey[key], entries.count > 1,
let first = entries.first else { return nil }
let ids = Set(entries.map(\.track.id))
return DuplicateGroup(
key: key,
title: first.track.name,
artist: first.track.artistNames,
entries: entries,
sameTrackID: ids.count == 1)
}
}
}

// MARK: - 音质检测：频谱截止分析（纯判定可测）

enum AudioQualityVerdict: Equatable {
/// 本身就是有损格式（MP3/AAC 等），谈不上无损。
case lossyFormat
/// 无损格式但频谱在低处就截止，像有损转的。
case likelyFakeLossless
/// 截止偏低，存疑：可能是有损转码，也可能原录音高频就少。
case suspicious
/// 没看到有损截止的迹象。
case noCutoffSeen
/// 分析不了（文件读不出等），如实说。
case unknown

var label: String {
switch self {
case .lossyFormat: return String(localized: "有损格式")
case .likelyFakeLossless: return String(localized: "疑似假无损")
case .suspicious: return String(localized: "存疑")
case .noCutoffSeen: return String(localized: "未见有损截止")
case .unknown: return String(localized: "无法判定")
}
}
}

struct AudioQualityReport: Identifiable {
let id = UUID()
var name: String
var formatLabel: String
var sampleRate: Double
var bitDepth: Int
var channels: Int
var bitrateKbps: Double
var duration: TimeInterval
/// 频谱能量截止频率（Hz），分析不出时 nil。
var cutoffHz: Double?
var verdict: AudioQualityVerdict
var detail: String
}

enum AudioQualityAnalyzer {
/// 判定规则（只看证据，不下死结论）：
/// - 有损格式直接标有损；
/// - 无损格式截止 < 16kHz：疑似有损转码（128k MP3 截止约 16k，
/// 更低码率更低）；
/// - 16–19kHz：存疑（320k MP3 截止约 20k，老录音也可能高频少）；
/// - ≥19kHz 或贴近奈奎斯特：未见截止迹象。
/// 采样率 ≥88.2k 却截止在 20k 以下，另注疑似升采样。
nonisolated static func classify(
isLosslessFormat: Bool?, cutoffHz: Double?, sampleRate: Double
) -> (verdict: AudioQualityVerdict, detail: String) {
guard let isLosslessFormat else {
return (.unknown, String(localized: "认不出这个文件的编码格式，无法判定。"))
}
let cutoffText = cutoffHz.map { String(format: "%.1f kHz", $0 / 1000)}
if !isLosslessFormat {
var text = String(localized: "文件本身是有损编码，不是无损。")
if let cutoffText {
text += String(localized: "频谱截止约 \(cutoffText)。")
}
return (.lossyFormat, text)
}
guard let cutoffHz else {
return (.unknown, String(localized: "读不出足够的声音数据做频谱分析，无法判定。"))
}
let upsampled = sampleRate >= 88_200 && cutoffHz < 20_000
let upsampleNote = upsampled
? String(localized: "采样率 \(Int(sampleRate / 1000))k 却没有 20kHz 以上内容，疑似升采样。")
: ""
if cutoffHz < 16_000 {
return (.likelyFakeLossless,
String(localized: "无损格式但频谱约 \(cutoffText ?? "") 就截止了，像有损文件转的。") + upsampleNote)
}
if cutoffHz < 19_000 {
return (.suspicious,
String(localized: "频谱截止约 \(cutoffText ?? "")，偏低：可能是有损转码，也可能原录音高频就少，不能断定。") + upsampleNote)
}
return (.noCutoffSeen,
String(localized: "频谱延伸到约 \(cutoffText ?? "")，没看到有损截止的迹象。") + upsampleNote)
}

nonisolated static func formatInfo(formatID: AudioFormatID) -> (label: String, lossless: Bool?) {
switch formatID {
case kAudioFormatFLAC: return ("FLAC", true)
case kAudioFormatAppleLossless: return ("ALAC", true)
case kAudioFormatLinearPCM: return ("PCM/WAV", true)
case kAudioFormatMPEGLayer3: return ("MP3", false)
case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2:
return ("AAC", false)
case kAudioFormatOpus: return ("Opus", false)
case kAudioFormatAMR: return ("AMR", false)
default: return (String(localized: "未知格式"), nil)
}
}

/// 读文件三段（25%/50%/75% 处各约 5 秒）做 FFT 平均频谱，
/// 找能量截止频率。后台执行，不卡界面。
static func analyze(url: URL, name: String) async throws -> AudioQualityReport {
try await Task.detached(priority:.userInitiated) {
try analyzeSync(url: url, name: name)
}.value
}

private nonisolated static func analyzeSync(url: URL, name: String) throws -> AudioQualityReport {
let file = try AVAudioFile(forReading: url)
let format = file.processingFormat
let sampleRate = format.sampleRate
let stream = file.fileFormat.streamDescription.pointee
let info = formatInfo(formatID: stream.mFormatID)
let totalFrames = file.length
let duration = sampleRate > 0 ? Double(totalFrames) / sampleRate: 0
let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?
.doubleValue ?? 0
let bitrate = duration > 0 ? fileSize * 8 / duration / 1000: 0

let cutoff = spectralCutoff(file: file, sampleRate: sampleRate)
let judged = classify(isLosslessFormat: info.lossless,
cutoffHz: cutoff, sampleRate: sampleRate)
return AudioQualityReport(
name: name,
formatLabel: info.label,
sampleRate: sampleRate,
bitDepth: Int(stream.mBitsPerChannel),
channels: Int(stream.mChannelsPerFrame),
bitrateKbps: bitrate,
duration: duration,
cutoffHz: cutoff,
verdict: judged.verdict,
detail: judged.detail)
}

/// 平均幅度谱里，相对 1–8kHz 参考电平 -50dB 以上的最高频率。
/// 有损转码的截止是陡的：截止以上几乎没有能量，这个阈值
/// 能把截止点找出来；真录音的高频再弱也通常在 -50dB 之上。
private nonisolated static func spectralCutoff(file: AVAudioFile, sampleRate: Double) -> Double? {
let fftSize = 8192
let log2n = vDSP_Length(13)
guard sampleRate > 0, let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))
else { return nil }
defer { vDSP_destroy_fftsetup(setup)}

let format = file.processingFormat
let channels = Int(format.channelCount)
guard channels > 0 else { return nil }
var window = [Float](repeating: 0, count: fftSize)
vDSP_hann_window(&window, vDSP_Length(fftSize), Int32(vDSP_HANN_NORM))

var spectrum = [Float](repeating: 0, count: fftSize / 2)
var blocks = 0
let segmentFrames = AVAudioFrameCount(sampleRate * 5)
let starts: [AVAudioFramePosition]
if file.length > AVAudioFramePosition(sampleRate * 20) {
starts = [0.25, 0.5, 0.75].map {
AVAudioFramePosition(Double(file.length) * $0)
}
} else {
starts = [0]
}
guard let buffer = AVAudioPCMBuffer(pcmFormat: format,
frameCapacity: segmentFrames) else { return nil }
for start in starts {
file.framePosition = start
guard (try? file.read(into: buffer, frameCount: segmentFrames)) != nil,
buffer.frameLength >= AVAudioFrameCount(fftSize),
let channelData = buffer.floatChannelData else { continue }
let frames = Int(buffer.frameLength)
var offset = 0
while offset + fftSize <= frames {
var mono = [Float](repeating: 0, count: fftSize)
for channel in 0..<channels {
let samples = channelData[channel]
for i in 0..<fftSize { mono[i] += samples[offset + i]}
}
var scale = Float(1) / Float(channels)
vDSP_vsmul(mono, 1, &scale, &mono, 1, vDSP_Length(fftSize))
vDSP_vmul(mono, 1, window, 1, &mono, 1, vDSP_Length(fftSize))
var real = [Float](repeating: 0, count: fftSize / 2)
var imag = [Float](repeating: 0, count: fftSize / 2)
mono.withUnsafeBufferPointer { input in
input.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: fftSize / 2) { complex in
var split = DSPSplitComplex(realp: &real, imagp: &imag)
vDSP_ctoz(complex, 2, &split, 1, vDSP_Length(fftSize / 2))
}
}
var split = DSPSplitComplex(realp: &real, imagp: &imag)
vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
var magnitudes = [Float](repeating: 0, count: fftSize / 2)
vDSP_zvabs(&split, 1, &magnitudes, 1, vDSP_Length(fftSize / 2))
vDSP_vadd(spectrum, 1, magnitudes, 1, &spectrum, 1, vDSP_Length(fftSize / 2))
blocks += 1
offset += fftSize
}
}
guard blocks > 0 else { return nil }
let binHz = sampleRate / Double(fftSize)
// 参考电平：1–8kHz 内的最大平均幅度。
let refLow = max(1, Int(1000 / binHz))
let refHigh = min(spectrum.count - 1, Int(8000 / binHz))
guard refHigh > refLow else { return nil }
let reference = spectrum[refLow...refHigh].max() ?? 0
guard reference > 0 else { return nil }
let threshold = reference * Float(pow(10.0, -50.0 / 20.0))
// 从高往低找：平滑窗 ±8 bin 平均仍高于阈值的最高频率。
var bin = spectrum.count - 9
while bin > Int(4000 / binHz) {
let windowSum = spectrum[(bin - 8)...(bin + 8)].reduce(0, +)
if windowSum / 17 > threshold {
return Double(bin) * binHz
}
bin -= 4
}
return 4000
}
}

// MARK: - 歌单去重清理页

struct PlaylistDedupeView: View {
@ObservedObject private var account = AccountStore.shared
@ObservedObject private var social = DiscoverSocialStore.shared

private enum Source: Equatable {
case platform(Int, deletable: Bool)
case collab(UUID)
case generated(UUID)
}

@State private var source: Source?
@State private var sourceName = ""
@State private var tracks: [Track] = []
@State private var groups: [DuplicateGroup] = []
@State private var selected: Set<Int> = []
@State private var loading = false
@State private var deleting = false
@State private var errorText: String?
@State private var message: String?
@State private var confirmDelete = false

private var deletable: Bool {
switch source {
case .platform(_, let canDelete): return canDelete
case .collab,.generated: return true
case nil: return false
}
}

var body: some View {
Form {
Section {
if account.isLoggedIn {
if let liked = account.likedSongsPlaylist {
playlistRow(name: liked.name, count: liked.trackCount,
rowSource: .platform(liked.id, deletable: true))
}
ForEach(account.createdPlaylists) { playlist in
playlistRow(name: playlist.name, count: playlist.trackCount,
rowSource: .platform(playlist.id, deletable: true))
}
ForEach(account.subscribedPlaylists) { playlist in
playlistRow(name: playlist.name, count: playlist.trackCount,
rowSource: .platform(playlist.id, deletable: false))
}
} else {
Text("当前平台未登录，登录后可扫描平台歌单。")
.font(Theme.Typography.caption)
.foregroundStyle(.secondary)
}
} header: {
Text("\(account.provider.name)歌单")
} footer: {
Text("自己建的歌单可删；收藏的别人的歌单只能扫描，不能删（不是你的歌单，平台不让改）。")
}
.settingsGlassRow()

if !social.collabPlaylists.isEmpty || !social.generatedPlaylists.isEmpty {
Section {
ForEach(social.collabPlaylists) { playlist in
playlistRow(name: playlist.name, count: playlist.tracks.count,
rowSource: .collab(playlist.id))
}
ForEach(social.generatedPlaylists) { playlist in
playlistRow(name: playlist.name, count: playlist.tracks.count,
rowSource: .generated(playlist.id))
}
} header: {
Text("本地歌单")
}
.settingsGlassRow()
}

if loading {
Section {
HStack(spacing: Theme.Spacing.small) {
ProgressView()
Text("正在扫描「\(sourceName)」…")
}
}
.settingsGlassRow()
} else if source != nil {
resultSection
}

if let errorText {
Section {
Text(errorText)
.font(Theme.Typography.caption)
.foregroundStyle(Theme.destructiveText)
}
.settingsGlassRow()
}
if let message {
Section {
Text(message)
.font(Theme.Typography.caption)
.foregroundStyle(.secondary)
}
.settingsGlassRow()
}
}
.formStyle(.grouped)
.scrollContentBackground(.hidden)
.sheetWallpaperBackground()
.tint(Theme.accentText)
.navigationTitle("歌单去重清理")
.confirmationDialog(deleteConfirmTitle, isPresented: $confirmDelete,
titleVisibility:.visible) {
Button("删除选中的 \(selected.count) 首", role: .destructive) {
Task { await deleteSelected()}
}
Button("取消", role: .cancel) {}
}
}

private var deleteConfirmTitle: String {
var title = String(localized: "从「\(sourceName)」删除选中的歌曲？")
// 平台按歌曲 id 删除：同 id 的保留项也会一起被删，如实提醒。
if case .platform = source {
let selectedIDs = Set(selected.compactMap { tracks.indices.contains($0) ? tracks[$0].id: nil})
let keptSameID = tracks.enumerated().contains {
selectedIDs.contains($0.element.id) && !selected.contains($0.offset)
}
if keptSameID {
title += String(localized: "平台按歌曲删除，同一首歌的保留项也会一起删掉。")
}
}
return title
}

@ViewBuilder
private var resultSection: some View {
if groups.isEmpty {
Section {
Label("「\(sourceName)」共 \(tracks.count) 首，没发现重复歌曲。",
systemImage: "checkmark.circle")
.font(Theme.Typography.body)
}
.settingsGlassRow()
} else {
Section {
Text("「\(sourceName)」共 \(tracks.count) 首，发现 \(groups.count) 组重复。默认每组保留第一首、勾选其余，勾哪首删哪首。")
.font(Theme.Typography.caption)
.foregroundStyle(.secondary)
if deletable {
Button(role: .destructive) {
confirmDelete = true
} label: {
Label(deleting ? "删除中…": "删除选中的 \(selected.count) 首",
systemImage: "trash")
}
.disabled(selected.isEmpty || deleting)
} else {
Text("这个歌单不是你建的，只能看不能删。要清理请去原歌单主人那边，或把歌搬到自己的歌单再去重。")
.font(Theme.Typography.caption)
.foregroundStyle(.secondary)
}
} header: {
Text("扫描结果")
}
.settingsGlassRow()

ForEach(groups) { group in
Section {
ForEach(group.entries) { entry in
Button {
toggle(entry.index)
} label: {
HStack(spacing: Theme.Spacing.small) {
Image(systemName: selected.contains(entry.index)
? "checkmark.circle.fill": "circle")
.foregroundStyle(selected.contains(entry.index)
? Theme.accentText:.secondary)
VStack(alignment:.leading, spacing: 1) {
Text(entry.track.name)
.font(Theme.Typography.body)
.foregroundStyle(.primary)
Text(entrySubtitle(entry.track))
.font(Theme.Typography.caption)
.foregroundStyle(.secondary)
}
Spacer()
if entry.index == group.entries.first?.index {
Text("保留")
.font(Theme.Typography.caption)
.foregroundStyle(.secondary)
}
}
}
.disabled(!deletable)
}
} header: {
Text(group.sameTrackID
? "\(group.title) · 同一首重复添加 ×\(group.entries.count)"
: "\(group.title) · \(group.artist) ×\(group.entries.count)")
}
.settingsGlassRow()
}
}
}

private func entrySubtitle(_ track: Track) -> String {
var parts = [track.artistNames]
if !track.album.name.isEmpty { parts.append(track.album.name) }
if track.durationMS > 0 {
let seconds = track.durationMS / 1000
parts.append(String(format: "%d:%02d", seconds / 60, seconds % 60))
}
return parts.filter {!$0.isEmpty}.joined(separator: " · ")
}

private func playlistRow(name: String, count: Int, rowSource: Source) -> some View {
Button {
Task { await scan(source: rowSource, name: name)}
} label: {
HStack {
Text(name)
.foregroundStyle(.primary)
Spacer()
Text("\(count) 首")
.font(Theme.Typography.caption)
.foregroundStyle(.secondary)
if source == rowSource {
Image(systemName: "checkmark")
.foregroundStyle(Theme.accentText)
}
}
}
.disabled(loading || deleting)
}

private func toggle(_ index: Int) {
if selected.contains(index) {
selected.remove(index)
} else {
selected.insert(index)
}
}

private func scan(source newSource: Source, name: String) async {
source = newSource
sourceName = name
errorText = nil
message = nil
loading = true
defer { loading = false}
do {
switch newSource {
case .platform(let id, _):
let detail = try await MusicAPI.playlistDetail(id: id)
tracks = detail.playlist.tracks
case .collab(let id):
tracks = social.collabPlaylists.first { $0.id == id }?.tracks.map(\.track) ?? []
case .generated(let id):
tracks = social.generatedPlaylists.first { $0.id == id }?.tracks ?? []
}
groups = PlaylistDuplicateFinder.groups(in: tracks)
// 默认每组保留第一首，其余勾选待删。
selected = Set(groups.flatMap { $0.entries.dropFirst().map(\.index)})
} catch {
tracks = []
groups = []
selected = []
errorText = String(localized: "扫描失败：\(error.localizedDescription)")
}
}

private func deleteSelected() async {
guard let source,!selected.isEmpty else { return}
deleting = true
defer { deleting = false}
errorText = nil
let count = selected.count
do {
switch source {
case .platform(let id, let canDelete):
guard canDelete else {
errorText = String(localized: "这个歌单不是你建的，平台不让删。")
return
}
let ids = Array(Set(selected.compactMap {
tracks.indices.contains($0) ? tracks[$0].id: nil
}))
let provider = account.provider
try await MusicProviderContext.scope(provider) {
try await MusicAPI.playlistTracks(op: "del", playlistID: id, trackIDs: ids)
}
case .collab(let id):
social.removeFromCollab(id: id, indices: selected)
case .generated(let id):
social.removeFromGenerated(id: id, indices: selected)
}
message = String(localized: "已从「\(sourceName)」删除 \(count) 首，重新扫描中…")
await scan(source: source, name: sourceName)
message = String(localized: "已从「\(sourceName)」删除 \(count) 首。")
} catch {
errorText = String(localized: "删除失败：\(error.localizedDescription)")
}
}
}

// MARK: - 音质检测页

struct AudioQualityCheckView: View {
@ObservedObject private var downloads = DownloadManager.shared
@ObservedObject private var local = LocalMusicStore.shared
@StateObject private var filePicker = FilePicker()
@State private var reports: [String: AudioQualityReport] = [:]
@State private var checking: Set<String> = []
@State private var errors: [String: String] = [:]
@State private var batchRunning = false
@State private var batchTask: Task<Void, Never>?

var body: some View {
Form {
Section {
Button {
pickFile()
} label: {
Label("选一个音频文件检测", systemImage: "doc.badge.magnifyingglass")
}
if batchRunning {
Button(role: .destructive) {
batchTask?.cancel()
} label: {
Label("停止批量检测", systemImage: "stop.circle")
}
} else if !downloadedTracks.isEmpty || !local.entries.isEmpty {
Button {
startBatch()
} label: {
Label("全部检测（下载 + 本地）", systemImage: "waveform.badge.magnifyingglass")
}
}
} header: {
Text("检测")
} footer: {
Text("看频谱截止：有损转无损的文件，高频会在 16kHz 附近陡然截止。频谱只能提示、不能百分百证明，老录音高频少也会偏低，结果如实标。")
}
.settingsGlassRow()

if !downloadedTracks.isEmpty {
Section {
ForEach(downloadedTracks) { item in
qualityRow(key: "dl-\(item.track.id)",
name: item.track.name,
subtitle: item.track.artistNames) {
await checkDownload(item.track)
}
}
} header: {
Text("已下载")
}
.settingsGlassRow()
}

if !local.entries.isEmpty {
Section {
ForEach(local.entries) { entry in
qualityRow(key: "local-\(entry.id)",
name: entry.title,
subtitle: entry.displayArtist) {
await checkLocal(entry)
}
}
} header: {
Text("本地文件")
}
.settingsGlassRow()
}

if downloadedTracks.isEmpty && local.entries.isEmpty {
Section {
Text("还没有下载或本地歌曲。可以先选一个音频文件检测。")
.font(Theme.Typography.caption)
.foregroundStyle(.secondary)
}
.settingsGlassRow()
}
}
.formStyle(.grouped)
.scrollContentBackground(.hidden)
.sheetWallpaperBackground()
.tint(Theme.accentText)
.navigationTitle("音质检测")
.filePickerHost(filePicker)
.onDisappear { batchTask?.cancel()}
}

private var downloadedTracks: [OfflineLibraryTrack] {
downloads.offlineTracks.filter(\.isDownloaded)
}

@ViewBuilder
private func qualityRow(key: String, name: String, subtitle: String,
action: @escaping () async -> Void) -> some View {
VStack(alignment:.leading, spacing: 3) {
HStack(spacing: Theme.Spacing.small) {
VStack(alignment:.leading, spacing: 1) {
Text(name)
.font(Theme.Typography.body)
if !subtitle.isEmpty {
Text(subtitle)
.font(Theme.Typography.caption)
.foregroundStyle(.secondary)
}
}
Spacer()
if checking.contains(key) {
ProgressView()
} else {
Button(reports[key] == nil ? "检测": "重测") {
Task { await action() }
}
.font(Theme.Typography.caption)
}
}
if let report = reports[key] {
reportText(report)
}
if let error = errors[key] {
Text(error)
.font(Theme.Typography.caption)
.foregroundStyle(Theme.destructiveText)
}
}
}

private func reportText(_ report: AudioQualityReport) -> some View {
VStack(alignment:.leading, spacing: 1) {
Text("\(report.verdict.label) · \(report.formatLabel) · \(Int(report.sampleRate / 1000))kHz\(report.bitDepth > 0 ? "/\(report.bitDepth)bit": "") · \(Int(report.bitrateKbps.rounded())) kbps")
.font(Theme.Typography.caption.weight(.semibold))
.foregroundStyle(verdictColor(report.verdict))
Text(report.detail)
.font(Theme.Typography.caption)
.foregroundStyle(.secondary)
}
}

private func verdictColor(_ verdict: AudioQualityVerdict) -> Color {
switch verdict {
case .likelyFakeLossless: return Theme.destructiveText
case .suspicious,.lossyFormat: return.orange
case .noCutoffSeen: return.green
case .unknown: return.secondary
}
}

private func checkDownload(_ track: Track) async {
let key = "dl-\(track.id)"
checking.insert(key)
errors[key] = nil
defer { checking.remove(key)}
do {
guard let source = try await OfflineStore.shared.exportSource(
accountScope: DownloadManager.scope, trackID: track.id) else {
errors[key] = String(localized: "找不到下载文件，可能已被清理。")
return
}
reports[key] = try await AudioQualityAnalyzer.analyze(
url: source.url, name: track.name)
} catch {
errors[key] = String(localized: "检测失败：\(error.localizedDescription)")
}
}

private func checkLocal(_ entry: LocalMusicEntry) async {
let key = "local-\(entry.id)"
checking.insert(key)
errors[key] = nil
defer { checking.remove(key)}
guard let url = local.fileURL(for: entry.id) else {
errors[key] = String(localized: "找不到本地文件。")
return
}
do {
reports[key] = try await AudioQualityAnalyzer.analyze(url: url, name: entry.title)
} catch {
errors[key] = String(localized: "检测失败：\(error.localizedDescription)")
}
}

private func startBatch() {
batchRunning = true
batchTask = Task {
for item in downloadedTracks {
if Task.isCancelled { break}
await checkDownload(item.track)
}
for entry in local.entries {
if Task.isCancelled { break}
await checkLocal(entry)
}
batchRunning = false
}
}

private func pickFile() {
filePicker.present(contentTypes: [.audio], asCopy: true) { result in
switch result {
case .success(let urls):
guard let url = urls.first else { return}
let key = "file-\(url.lastPathComponent)"
checking.insert(key)
Task {
defer { checking.remove(key)}
do {
let report = try await AudioQualityAnalyzer.analyze(
url: url, name: url.deletingPathExtension().lastPathComponent)
reports[key] = report
ToastCenter.shared.show(
String(localized: "\(report.name)：\(report.verdict.label)"))
} catch {
errors[key] = String(localized: "检测失败：\(error.localizedDescription)")
ToastCenter.shared.show(errors[key] ?? "")
}
}
case .failure(let error):
ToastCenter.shared.show(error.localizedDescription)
}
}
}
}
