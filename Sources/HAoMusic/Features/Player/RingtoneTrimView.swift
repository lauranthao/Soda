#if os(iOS)
import AVFoundation
import SwiftUI

/// Ringtone trim ranges, as pure values: a clip is 5–40 seconds
/// (the system ringtone ceiling), always inside the song.
enum RingtoneTrim {
    static let lengthRange: ClosedRange<Double> = 5...40

    static func clamped(start: Double, length: Double,
                        duration: Double) -> (start: Double, length: Double) {
        let safeDuration = duration.isFinite ? max(duration, 0) : 0
        let safeLength = min(
            max(length.isFinite ? length : lengthRange.lowerBound,
                lengthRange.lowerBound),
            min(lengthRange.upperBound, max(safeDuration, lengthRange.lowerBound)))
        let maxStart = max(safeDuration - safeLength, 0)
        let safeStart = min(max(start.isFinite ? start : 0, 0), maxStart)
        return (safeStart, safeLength)
    }
}

/// 截取铃声： pick a start and a length from the song's local file,
/// preview the clip, and export it as an `.m4r` into
/// Documents/Ringtones (visible in the Files app) with a share
/// sheet. iOS gives no app a way to set the system ringtone
/// directly, so the sheet says plainly that the file goes through
/// GarageBand or a computer — it never pretends the ringtone is
/// already set.
///
/// The source must be a complete local file (a download, or a stream
/// the cache has fully committed): trimming a stream would mean
/// downloading the song again behind the listener's back, so a song
/// with no local file asks for a download first.
struct RingtoneTrimView: View {
    let track: Track

    @Environment(\.dismiss) private var dismiss
    @State private var sourceURL: URL?
    @State private var duration: Double = 0
    @State private var start: Double = 0
    @State private var length: Double = 30
    @State private var isLoading = true
    @State private var isExporting = false
    @State private var exportedURL: URL?
    @State private var failureMessage: String?
    @State private var previewPlayer: AVAudioPlayer?
    @State private var previewTask: Task<Void, Never>?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: Theme.Spacing.control) {
                        CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(128))
                            .frame(width: 52, height: 52)
                            .clipShape(RoundedRectangle(
                                cornerRadius: Theme.Radius.large, style: .continuous))
                        VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                            Text(track.name)
                                .font(Theme.Typography.trackTitle)
                                .lineLimit(1)
                            Text(track.artistNames)
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
                .settingsGlassRow()

                if isLoading {
                    Section {
                        HStack(spacing: Theme.Spacing.small) {
                            ProgressView().controlSize(.small)
                            Text("正在找这首歌的本地文件…")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .settingsGlassRow()
                } else if sourceURL == nil {
                    Section {
                        Label("这首歌还没有下载到本地，先下载再截取铃声。",
                              systemImage: "arrow.down.circle")
                            .font(Theme.Typography.secondary)
                    }
                    .settingsGlassRow()
                } else {
                    Section {
                        trimSlider(
                            title: "开始",
                            value: $start,
                            range: 0...max(duration - length, 0.1),
                            label: Formatters.duration(start))
                        trimSlider(
                            title: "长度",
                            value: $length,
                            range: RingtoneTrim.lengthRange,
                            label: String(localized: "\(Int(length.rounded())) 秒"))
                        HStack(spacing: Theme.Spacing.control) {
                            Button {
                                preview()
                            } label: {
                                Label(previewPlayer?.isPlaying == true ? "停止试听" : "试听",
                                      systemImage: previewPlayer?.isPlaying == true
                                          ? "stop.fill" : "play.fill")
                            }
                            Spacer()
                            Text("\(Formatters.duration(start)) – \(Formatters.duration(start + length))")
                                .font(Theme.Typography.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .tint(Color.primary)
                    } header: {
                        Text("截取范围")
                    } footer: {
                        Text("铃声最长 40 秒。导出后存到文件 App 的「铃声」文件夹；iOS 不能直接设置铃声，需要用 GarageBand 或电脑把文件导入为铃声。")
                    }
                    .settingsGlassRow()

                    Section {
                        if let exportedURL {
                            ShareLink(item: exportedURL) {
                                Label("分享铃声文件", systemImage: "square.and.arrow.up")
                            }
                            .tint(Color.primary)
                            Text("已保存：文件 App → \(exportedURL.lastPathComponent)")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Button {
                                Task { await export() }
                            } label: {
                                if isExporting {
                                    HStack(spacing: Theme.Spacing.small) {
                                        ProgressView().controlSize(.small)
                                        Text("正在导出…")
                                    }
                                } else {
                                    Label("导出铃声", systemImage: "bell.fill")
                                }
                            }
                            .tint(Color.primary)
                            .disabled(isExporting)
                            .accessibilityIdentifier("ringtoneExport")
                        }
                        if let failureMessage {
                            Label(failureMessage, systemImage: "exclamationmark.triangle.fill")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(Theme.destructiveText)
                        }
                    }
                    .settingsGlassRow()
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("截取铃声")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .tint(Color.primary)
                }
            }
        }
        .sheetWallpaperBackground()
        .sheetChrome()
        .task { await loadSource() }
        .onDisappear {
            previewTask?.cancel()
            previewPlayer?.stop()
        }
        .onChange(of: length) { _ in clampRange() }
        .onChange(of: start) { _ in clampRange() }
    }

    private func trimSlider(title: LocalizedStringKey, value: Binding<Double>,
                            range: ClosedRange<Double>, label: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
            HStack {
                Text(title)
                    .font(Theme.Typography.trackTitle)
                Spacer()
                Text(label)
                    .font(Theme.Typography.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: value, in: range)
                .tint(Theme.accentText)
        }
        .padding(.vertical, Theme.Spacing.micro)
    }

    private func clampRange() {
        let clamped = RingtoneTrim.clamped(start: start, length: length, duration: duration)
        if clamped.start != start { start = clamped.start }
        if clamped.length != length { length = clamped.length }
    }

    private func loadSource() async {
        defer { isLoading = false }
        if let source = try? await OfflineStore.shared.exportSource(
            accountScope: DownloadManager.scope, trackID: track.id) {
            sourceURL = source.url
        } else if let entry = try? await AudioCache.shared.fallbackEntry(
            for: track.id, allowsUnblock: true) {
            sourceURL = entry.fileURL
        }
        guard let sourceURL else { return }
        let asset = AVURLAsset(url: sourceURL)
        if let loaded = try? await asset.load(.duration), loaded.seconds.isFinite,
           loaded.seconds > 0 {
            duration = loaded.seconds
        } else {
            duration = track.duration
        }
        // Start at the chorus-ish middle rather than the intro when
        // the song is long enough to have one.
        start = duration > 90 ? 45 : 0
        clampRange()
    }

    private func preview() {
        if previewPlayer?.isPlaying == true {
            previewTask?.cancel()
            previewPlayer?.stop()
            previewPlayer = nil
            return
        }
        guard let sourceURL else { return }
        do {
            let player = try AVAudioPlayer(contentsOf: sourceURL)
            player.currentTime = start
            player.prepareToPlay()
            player.play()
            previewPlayer = player
            let clipLength = length
            previewTask?.cancel()
            previewTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(clipLength))
                guard !Task.isCancelled else { return }
                previewPlayer?.stop()
                previewPlayer = nil
            }
        } catch {
            failureMessage = String(localized: "试听失败：\(error.localizedDescription)")
        }
    }

    private func export() async {
        guard let sourceURL, !isExporting else { return }
        isExporting = true
        failureMessage = nil
        defer { isExporting = false }
        previewTask?.cancel()
        previewPlayer?.stop()
        previewPlayer = nil

        let folder = HAoPaths.documents
            .appendingPathComponent("铃声", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: folder, withIntermediateDirectories: true)
            let existing = Set(
                (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            let name = TrackFileNaming.uniqueFileName(
                TrackFileNaming.fileName(for: track, pathExtension: "m4r"),
                existing: existing)
            let destination = folder.appendingPathComponent(name)

            let asset = AVURLAsset(url: sourceURL)
            guard let session = AVAssetExportSession(
                asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                failureMessage = String(localized: "这个文件格式无法导出为铃声")
                return
            }
            session.outputURL = destination
            session.outputFileType = .m4a
            session.timeRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                duration: CMTime(seconds: length, preferredTimescale: 600))
            await withCheckedContinuation { continuation in
                session.exportAsynchronously {
                    continuation.resume()
                }
            }
            if session.status == .completed {
                exportedURL = destination
            } else {
                try? FileManager.default.removeItem(at: destination)
                failureMessage = String(localized: "导出失败：\(session.error?.localizedDescription ?? String(localized: "未知错误"))")
            }
        } catch {
            failureMessage = String(localized: "导出失败：\(error.localizedDescription)")
        }
    }
}
#endif
