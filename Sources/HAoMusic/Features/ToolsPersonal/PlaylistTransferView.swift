import SwiftUI
import UniformTypeIdentifiers

/// 导入歌单页（歌单页快捷入口 / 设置 → 工具与个性化）。
/// 只导入、不导出，结果一律存成本地歌单，无需登录：
/// 粘贴各平台歌单链接一键导入整单；粘贴文本歌单或选择
/// 歌单文件则逐首在全部平台统一搜索匹配后存本地，
/// 没匹配上的歌逐首列出，可以拷贝出来手动找。
struct PlaylistTransferView: View {
    /// 导入成功后回调（统一导入 sheet 用它通知外层刷新）。
    var onImported: (() -> Void)? = nil

    @StateObject private var filePicker = FilePicker()

    @State private var pastedText = ""
    @State private var importProgress: (done: Int, total: Int, current: String)?
    @State private var importResult: TransferImportResult?
    @State private var importError: String?
    @State private var importTask: Task<Void, Never>?

    var body: some View {
        Form {
            importSection
            if let importResult {
                resultSection(importResult)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .sheetWallpaperBackground()
        .tint(Theme.accentText)
        .navigationTitle("导入歌单")
        .filePickerHost(filePicker)
        .onDisappear { importTask?.cancel() }
    }

    // MARK: - 导入

    private var importSection: some View {
        Section {
            TextEditor(text: $pastedText)
                .frame(minHeight: 96)
                .font(Theme.Typography.body)
                .overlay(alignment: .topLeading) {
                    if pastedText.isEmpty {
                        Text("粘贴网易云 / QQ / 酷狗 / 汽水 / 波点歌单链接，或文本歌单一行一首")
                            .font(Theme.Typography.body)
                            .foregroundStyle(.tertiary)
                            .padding(.top, 8)
                            .padding(.leading, 4)
                            .allowsHitTesting(false)
                    }
                }
            Button {
                startPastedImport()
            } label: {
                Label("一键导入到本地歌单", systemImage: "square.and.arrow.down")
            }
            .disabled(pastedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                      || importProgress != nil)

            Button {
                pickImportFile()
            } label: {
                Label("选择歌单文件导入", systemImage: "doc.badge.plus")
            }
            .disabled(importProgress != nil)

            if let importProgress {
                VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                    ProgressView(
                        value: Double(importProgress.done),
                        total: Double(max(importProgress.total, 1)))
                    Text(importProgress.current.isEmpty
                         ? "正在存入本地歌单…"
                         : "匹配中 \(min(importProgress.done + 1, importProgress.total))/\(importProgress.total)：\(importProgress.current)")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Button("取消导入", role: .destructive) {
                        importTask?.cancel()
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
            Text("链接导入整单存入本地歌单；文本 / 文件逐首在全部平台统一搜索，歌名与歌手都对得上才加入，对不上的会列出来，不会塞错歌。无需登录。")
        }
        .settingsGlassRow()
    }

    /// 粘贴内容：是链接就整单导入；不是链接就按文本歌单逐首匹配。
    /// 链接解析失败（短链无编号、单曲 / 专辑链接、不支持的域名）
    /// 直接报错，不退回文本导入把链接当歌名。
    private func startPastedImport() {
        let text = pastedText
        if PlaylistLinkParser.containsLink(text) {
            do {
                let link = try PlaylistLinkParser.parse(text)
                runImport(progress: (0, 1, "正在读取\(link.provider.name)歌单…")) {
                    try await PlaylistTransferEngine.importLink(link)
                }
            } catch {
                importError = error.localizedDescription
                importResult = nil
            }
            return
        }
        do {
            let transfer = try TransferPlaylist.parseText(text, fallbackName: "导入的歌单")
            startTextImport(transfer)
        } catch {
            importError = error.localizedDescription
            importResult = nil
        }
    }

    private func pickImportFile() {
        filePicker.present(contentTypes: [.json, .plainText, .text], asCopy: true) { result in
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                do {
                    let data = try Data(contentsOf: url)
                    let fallback = url.deletingPathExtension().lastPathComponent
                    let transfer = try TransferPlaylist.parse(data, fallbackName: fallback)
                    startTextImport(transfer)
                } catch {
                    importError = error.localizedDescription
                    importResult = nil
                }
            case .failure(let error):
                importError = error.localizedDescription
                importResult = nil
            }
        }
    }

    private func startTextImport(_ transfer: TransferPlaylist) {
        runImport(progress: (0, transfer.entries.count, "")) {
            try await PlaylistTransferEngine.importToLocal(transfer) { done, total, current in
                importProgress = (done, total, current)
            }
        }
    }

    private func runImport(
        progress: (done: Int, total: Int, current: String),
        work: @escaping @MainActor () async throws -> TransferImportResult
    ) {
        importError = nil
        importResult = nil
        importProgress = progress
        importTask = Task {
            do {
                let result = try await work()
                importResult = result
                if result.localPlaylistID != nil {
                    pastedText = ""
                    onImported?()
                }
            } catch is CancellationError {
                importError = String(localized: "导入已取消，没有存入本地歌单，可以重新开始。")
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
            if result.localPlaylistID != nil {
                Label(
                    "已存入本地歌单「\(result.playlistName)」：\(result.matched)/\(result.total) 首",
                    systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Theme.accentText)
            } else {
                Label(
                    "没有匹配到任何歌曲，未建歌单",
                    systemImage: "exclamationmark.circle.fill")
                    .foregroundStyle(Theme.destructiveText)
            }
            if !result.unmatched.isEmpty {
                Text("没匹配上的 \(result.unmatched.count) 首（各平台都搜不到或歌手对不上）：")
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
