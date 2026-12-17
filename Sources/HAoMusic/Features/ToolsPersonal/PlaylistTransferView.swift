import SwiftUI
import UniformTypeIdentifiers

/// 歌单导入导出页（设置 → 工具与个性化）。
/// 导出：选当前平台的一个歌单，生成通用文件或文本歌单分享出去。
/// 导入：选文件或粘贴文本，选目标平台，逐首匹配建新歌单；
/// 没匹配上的歌逐首列出，可以拷贝出来手动找。
struct PlaylistTransferView: View {
    @EnvironmentObject private var account: AccountStore
    @StateObject private var filePicker = FilePicker()

    @State private var exportTarget: PlaylistSummary?
    @State private var exportFile: ExportFile?
    @State private var exportError: String?
    @State private var isExporting = false

    @State private var pastedText = ""
    @State private var pendingImport: TransferPlaylist?
    @State private var importProvider: MusicProvider = MusicProviderContext.shared.current
    @State private var importProgress: (done: Int, total: Int, current: String)?
    @State private var importResult: TransferImportResult?
    @State private var importError: String?
    @State private var importTask: Task<Void, Never>?

    private var myPlaylists: [PlaylistSummary] {
        account.createdPlaylists + account.subscribedPlaylists
    }

    var body: some View {
        Form {
            exportSection
            importSection
            if let importResult {
                resultSection(importResult)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .sheetWallpaperBackground()
        .tint(Theme.accentText)
        .navigationTitle("歌单导入导出")
        .filePickerHost(filePicker)
        .sheet(item: $exportFile) { file in
            ShareSheetView(items: [file.url])
        }
        .onDisappear { importTask?.cancel() }
    }

    // MARK: - 导出

    private var exportSection: some View {
        Section {
            if myPlaylists.isEmpty {
                Text("当前平台还没有歌单。登录并刷新音乐库后，这里会列出你的歌单。")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(myPlaylists) { playlist in
                    Menu {
                        Button {
                            export(playlist, asText: false)
                        } label: {
                            Label("通用歌单文件（JSON）", systemImage: "doc.badge.gearshape")
                        }
                        Button {
                            export(playlist, asText: true)
                        } label: {
                            Label("文本歌单（歌名 - 歌手）", systemImage: "doc.plaintext")
                        }
                    } label: {
                        HStack(spacing: Theme.Spacing.small) {
                            CachedAsyncImage(url: playlist.coverURL?.resizedImageURL(80), animated: false)
                                .frame(width: 44, height: 44)
                                .haoCoverTreatment()
                            VStack(alignment: .leading, spacing: 1) {
                                Text(playlist.name)
                                    .font(Theme.Typography.trackTitle)
                                    .lineLimit(1)
                                Text("\(playlist.trackCount) 首 · \(MusicProviderContext.shared.current.shortName)")
                                    .font(Theme.Typography.secondary)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if isExporting, exportTarget?.id == playlist.id {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "square.and.arrow.up")
                                    .foregroundStyle(Theme.accentText)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .disabled(isExporting)
                }
            }
            if let exportError {
                Text(exportError)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.destructiveText)
            }
        } header: {
            Text("导出歌单")
        } footer: {
            Text("通用文件带平台与原始编号，同平台导入可直接还原；文本歌单任何播放器都能读。")
        }
        .settingsGlassRow()
    }

    private func export(_ playlist: PlaylistSummary, asText: Bool) {
        exportTarget = playlist
        exportError = nil
        isExporting = true
        let provider = MusicProviderContext.shared.current
        Task {
            do {
                let transfer = try await PlaylistTransferEngine.exportPlaylist(id: playlist.id, provider: provider)
                let safeName = transfer.name
                    .components(separatedBy: CharacterSet(charactersIn: "/\\:*?\"<>|"))
                    .joined(separator: "-")
                let fileName = asText ? "\(safeName).txt" : "\(safeName).haomusic.json"
                let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
                if asText {
                    try transfer.textList.write(to: url, atomically: true, encoding: .utf8)
                } else {
                    try transfer.jsonData().write(to: url, options: .atomic)
                }
                exportFile = ExportFile(url: url)
            } catch {
                exportError = error.localizedDescription
            }
            isExporting = false
            exportTarget = nil
        }
    }

    // MARK: - 导入

    private var importSection: some View {
        Section {
            Picker("导入到", selection: $importProvider) {
                ForEach(MusicProvider.allCases) { provider in
                    Text(provider.name).tag(provider)
                }
            }
            Button {
                pickImportFile()
            } label: {
                Label("选择歌单文件导入", systemImage: "square.and.arrow.down")
            }
            .disabled(importProgress != nil)

            TextEditor(text: $pastedText)
                .frame(minHeight: 96)
                .font(Theme.Typography.body)
                .overlay(alignment: .topLeading) {
                    if pastedText.isEmpty {
                        Text("粘贴各平台歌单链接，或文本歌单一行一首")
                            .font(Theme.Typography.body)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 4)
                            .allowsHitTesting(false)
                    }
                }
            Button {
                Task { await parsePasted() }
            } label: {
                Label("一键导入链接或解析歌单", systemImage: "link")
            }
            .disabled(pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || importProgress != nil)

            if let pendingImport {
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    Text("「\(pendingImport.name)」共 \(pendingImport.entries.count) 首，将导入到\(importProvider.name)并新建歌单。")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                    if let importProgress {
                        ProgressView(
                            value: Double(importProgress.done),
                            total: Double(max(importProgress.total, 1)))
                        Text(importProgress.current.isEmpty
                             ? "正在建歌单…"
                             : "匹配中 \(importProgress.done + 1)/\(importProgress.total)：\(importProgress.current)")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Button("取消导入", role: .destructive) {
                            importTask?.cancel()
                        }
                    } else {
                        Button {
                            startImport(pendingImport)
                        } label: {
                            Label("开始导入", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
            }
            if let importError {
                Text(importError)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(Theme.destructiveText)
            }
        } header: {
            Text("导入歌单")
        } footer: {
            Text("逐首在目标平台搜索，歌名与歌手都对得上才加入；对不上的会列出来，不会塞错歌。无需登录。")
        }
        .settingsGlassRow()
    }


    private func parsePasted() async {
        let text = pastedText
        let providers: [(String, MusicProvider)] = [("163.com", .netease), ("y.qq.com", .qq), ("kugou.com", .kugou), ("qishui", .qishui), ("bodian", .bodian), ("kuwo", .bodian)]
        if let hit = providers.first(where: { text.contains($0.0) }),
           let idText = text.split(whereSeparator: { !$0.isNumber }).last(where: { $0.count >= 5 }),
           let rawID = Int(idText) {
            do {
                var item = ProviderPlaylist(id: rawID, name: "导入的歌单", coverURL: nil, source: ProviderSongSource(rawValue: hit.1.rawValue) ?? .netease)
                if hit.1 == .kugou { item.kugouGlobalCollectionID = String(rawID) }
                let summary = try await MusicProviderContext.scope(hit.1) { try PlatformMusicAPI.shared.playlist(item) }
                let detail = try await MusicProviderContext.scope(hit.1) { try await MusicAPI.playlistDetail(id: hit.1 == .netease ? rawID : summary.id) }
                pendingImport = TransferPlaylist(detail: detail, provider: hit.1)
                importError = nil
                return
            } catch {
                importError = error.localizedDescription
                return
            }
        }
        do {
            pendingImport = try TransferPlaylist.parseText(text, fallbackName: "导入的歌单")
            importError = nil
        } catch { importError = error.localizedDescription }
    }

    private func pickImportFile() {
        filePicker.present(contentTypes: [.json, .plainText, .text], asCopy: true) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let data = try Data(contentsOf: url)
                    let fallback = url.deletingPathExtension().lastPathComponent
                    pendingImport = try TransferPlaylist.parse(data, fallbackName: fallback)
                    importError = nil
                } catch {
                    importError = error.localizedDescription
                }
            case .failure(let error):
                importError = error.localizedDescription
            }
        }
    }

    private func startImport(_ transfer: TransferPlaylist) {
        importError = nil
        importResult = nil
        importProgress = (0, transfer.entries.count, "")
        let provider = importProvider
        importTask = Task {
            do {
                let result = try await PlaylistTransferEngine.importPlaylist(
                    transfer, into: provider
                ) { done, total, current in
                    importProgress = (done, total, current)
                }
                importResult = result
                pendingImport = nil
                pastedText = ""
            } catch is CancellationError {
                importError = String(localized: "导入已取消。已匹配的歌没有建歌单，可以重新开始。")
            } catch {
                importError = error.localizedDescription
            }
            importProgress = nil
            importTask = nil
        }
    }

    // MARK: - 结果

    private func resultSection(_ result: TransferImportResult) -> some View {
        Section {
            Label(
                "已在\(result.provider.name)建好歌单「\(result.playlistName)」：\(result.matched)/\(result.total) 首匹配成功",
                systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.accentText)
            if !result.unmatched.isEmpty {
                Text("没匹配上的 \(result.unmatched.count) 首（目标平台搜不到或歌手对不上）：")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                ForEach(Array(result.unmatched.enumerated()), id: \.offset) { _, entry in
                    Text(entry.artists.isEmpty
                         ? entry.name
                         : "\(entry.name) - \(entry.artists.joined(separator: " / "))")
                        .font(Theme.Typography.caption)
                        .lineLimit(1)
                }
                Button {
                    let text = result.unmatched
                        .map { $0.artists.isEmpty ? $0.name : "\($0.name) - \($0.artists.joined(separator: " / "))" }
                        .joined(separator: "\n")
                    Platform.copyToPasteboard(string: text)
                    ToastCenter.shared.show(String(localized: "未匹配清单已拷贝"))
                } label: {
                    Label("拷贝未匹配清单", systemImage: "doc.on.doc")
                }
            }
        } header: {
            Text("导入结果")
        }
        .settingsGlassRow()
    }

    private struct ExportFile: Identifiable {
        let url: URL
        var id: String { url.path }
    }
}

/// 系统分享面板（iOS）；macOS 用分享服务选择器。
struct ShareSheetView: View {
    let items: [Any]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        #if os(iOS)
        ActivityViewController(items: items)
            .ignoresSafeArea()
        #else
        VStack(spacing: Theme.Spacing.component) {
            Text("分享文件")
                .font(Theme.Typography.cardTitle)
            Button("打开分享菜单") {
                guard let view = NSApp.keyWindow?.contentView else { return }
                NSSharingServicePicker(items: items).show(
                    relativeTo: view.bounds, of: view, preferredEdge: .minY)
            }
            .buttonStyle(.borderedProminent)
            Button("关闭") { dismiss() }
        }
        .padding(Theme.Spacing.section)
        .frame(minWidth: 320, minHeight: 200)
        #endif
    }
}

#if os(iOS)
private struct ActivityViewController: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
