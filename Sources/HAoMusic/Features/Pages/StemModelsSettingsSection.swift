#if os(macOS)
import SwiftUI

/// The 分离模型 rows of the settings page.
///
/// Deliberately *not* wrapped in a `Section`: it is dropped inside the AutoMix
/// group next to the 增强过渡 toggle, which is the only place the models mean
/// anything, and a nested Section there would draw a second card.
@MainActor
struct StemModelsSettingsSection: View {

    @ObservedObject private var downloader = StemModelDownloader.shared

    var body: some View {
        // No `.task` here: on a ForEach it would run once per row, hashing
        // every model once per row. The caller loads the state once.
        ForEach(downloader.specs) { spec in
            row(for: spec)
        }
    }

    @ViewBuilder
    private func row(for spec: StemModelSpec) -> some View {
        let state = downloader.state(for: spec)
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                Text(spec.displayName)
                Text("\(spec.sizeLabel) · \(statusText(state))")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(state.isFailure ? Theme.destructiveText : Color.secondary)
                    .monospacedDigit()
                if case .downloading(let progress) = state {
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                        .tint(Theme.accentText)
                        .frame(maxWidth: Self.downloadProgressWidth)
                }
            }
            Spacer()
            control(spec, state)
        }
    }

    /// Named width for the model download bar: no token covers a
    /// mid-length progress bar, so it is named here rather than inline.
    private static let downloadProgressWidth: CGFloat = 200

    @ViewBuilder
    private func control(_ spec: StemModelSpec, _ state: StemModelState) -> some View {
        switch state {
        case .installed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Theme.successText)
        case .downloading:
            Button("取消") { downloader.cancel(spec) }
                .buttonStyle(.borderless)
        case .verifying:
            ProgressView()
                .controlSize(.small)
        case .notInstalled:
            Button("下载") { downloader.download(spec) }
        case .failed:
            Button("重试") { downloader.download(spec) }
        }
    }

    private func statusText(_ state: StemModelState) -> String {
        switch state {
        case .notInstalled:
            return String(localized: "未下载")
        case .downloading(let progress):
            return String(localized: "下载中 \(Int(progress * 100))%")
        case .verifying:
            return String(localized: "校验中…")
        case .installed:
            return String(localized: "已安装")
        case .failed(let message):
            return message
        }
    }
}

extension StemModelState {
    fileprivate var isFailure: Bool {
        if case .failed = self { return true }
        return false
    }
}
#endif
