import SwiftUI

/// Settings → 更新音源： the built-in seven lines and their health.
/// Each line resolves one fixed test song directly from this device,
/// over its own connection — the same route playback takes — and the
/// row reports reachability and elapsed time. The update button
/// fetches the latest line configuration, records when it checked,
/// and re-runs the line check; a failure says so plainly.
struct AudioSourcesPage: View {
    @State private var results: [NativeLine: NativeLineProbeResult] = [:]
    @State private var isChecking = false
    @State private var isUpdating = false
    @State private var updateMessage: String?
    @State private var updateFailed = false
    @State private var lastUpdated: Date? = NativeSourceProvider.lastConfigurationUpdate

    var body: some View {
        Form {
            Section {
                ForEach(NativeLine.allCases) { line in
                    lineRow(line)
                }
            } header: {
                Text("内置七源")
            } footer: {
                Text("每条线路用一首测试歌在本机直连解析一次，绿点为通。播放时的解析也走手机自己的网络。")
            }
            .settingsGlassRow()
            Section {
                Button {
                    Task { await checkLines() }
                } label: {
                    HStack {
                        Text("重新检测")
                        Spacer()
                        if isChecking {
                            ProgressView()
                        }
                    }
                }
                .disabled(isChecking || isUpdating)
                Button {
                    Task { await updateSource() }
                } label: {
                    HStack {
                        Text("更新音源")
                        Spacer()
                        if isUpdating {
                            ProgressView()
                        }
                    }
                }
                .disabled(isUpdating)
                if let lastUpdated {
                    HStack {
                        Text("上次更新")
                        Spacer()
                        Text(lastUpdated.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(.secondary)
                    }
                }
                if let updateMessage {
                    Text(updateMessage)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(updateFailed ? Theme.destructiveText : .secondary)
                }
            } footer: {
                Text("更新会拉取最新线路配置，成功后重新检测七条线路。")
            }
            .settingsGlassRow()
        }
        // Form 默认是不透明底，会盖住身后的壁纸。去底，行走玻璃面。
        .scrollContentBackground(.hidden)
        .tint(Theme.accentText)
        .navigationTitle("更新音源")
        .task {
            await checkLines()
        }
    }

    private func lineRow(_ line: NativeLine) -> some View {
        let result = results[line]
        return HStack(spacing: 12) {
            Circle()
                .fill(statusColor(result))
                .frame(width: 11, height: 11)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.displayName)
                if let result, !result.isReachable,
                   let message = result.errorMessage, !message.isEmpty {
                    Text(message)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            Text(statusText(result))
                .foregroundStyle(statusColor(result))
            Text(result.map { "\($0.milliseconds) ms" } ?? "—")
                .font(Theme.Typography.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .frame(minWidth: 64, alignment: .trailing)
        }
    }

    private func statusColor(_ result: NativeLineProbeResult?) -> Color {
        guard let result else { return .orange }
        return result.isReachable ? .green : .red
    }

    private func statusText(_ result: NativeLineProbeResult?) -> String {
        guard let result else { return "检测中" }
        return result.isReachable ? "通" : "不通"
    }

    /// All seven lines at once; each row fills in as its line answers.
    @MainActor
    private func checkLines() async {
        guard !isChecking else { return }
        isChecking = true
        results = [:]
        await withTaskGroup(of: NativeLineProbeResult.self) { group in
            for line in NativeLine.allCases {
                group.addTask {
                    await NativeSourceProvider.probe(line: line)
                }
            }
            for await result in group {
                results[result.line] = result
            }
        }
        isChecking = false
    }

    @MainActor
    private func updateSource() async {
        guard !isUpdating else { return }
        isUpdating = true
        do {
            let update = try await NativeSourceProvider.refreshConfiguration()
            lastUpdated = update.updatedAt
            updateMessage = "已更新，线路配置 \(update.lines.count) 条"
            updateFailed = false
            isUpdating = false
            await checkLines()
        } catch {
            updateMessage = "更新失败：\(error.localizedDescription)"
            updateFailed = true
            isUpdating = false
        }
    }
}
