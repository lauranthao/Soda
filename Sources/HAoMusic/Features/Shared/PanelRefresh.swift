import SwiftUI

extension Notification.Name {
    static let panelDataChanged = Notification.Name("HAoMusic.panelDataChanged")
}

/// Runs only while the page is mounted and active. Every resource decides its
/// own expiry; foreground/network transitions merely ask it to check freshness.
///
/// A scope or network flap re-runs the modifier's task, but the load
/// itself runs as an unstructured task, so the next pass waits for the
/// in-flight load to finish instead of cancelling it mid-flight and
/// starting over. The gate then makes a same-key re-run within its
/// lifetime a no-op. Without this, every flap restarts a slow
/// platform's load from zero and the page's loading flag never clears —
/// the permanent spinner on QQ playlists. (2026-12-06: the album flow
/// kept spinning on QQ playlists, so the load was reworked to wait for
/// the in-flight load instead of restarting it.)
private struct PanelRefreshModifier: ViewModifier {
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var downloads = DownloadManager.shared
    @State private var revision = 0
    @State private var inflight = Inflight()
    let key: String

    /// Models skip a request while an identical one is in flight. A context change
    /// cancels that request, so the next pass must wait for it to unwind; otherwise
    /// the new pass is skipped and the cancelled one discards its results.
    @MainActor private final class Inflight {
        var task: Task<Void, Never>?
    }

    private func run() async {
        if let previous = inflight.task { await previous.value }
        guard !Task.isCancelled else { return }
        let work = Task { await action(false) }
        inflight.task = work
        await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
    }
    let action: (Bool) async -> Void

    private var context: String {
        "\(key):\(account.offlineScope ?? "pending"):\(phase):\(downloads.network.connected):\(revision)"
    }

    func body(content: Content) -> some View {
        content
            .refreshable { await action(true) }
            .onReceive(NotificationCenter.default.publisher(for: .panelDataChanged)) { _ in revision += 1 }
            .task(id: context) {
                guard phase == .active else { return }
                repeat {
                    await run()
                    guard !Task.isCancelled else { return }
                    guard !downloads.network.isKnown || downloads.network.connected else { return }
                    do { try await Task.sleep(nanoseconds: 60_000_000_000) }
                    catch { return }
                } while !Task.isCancelled
            }
    }
}

extension View {
    func panelRefresh(key: String, action: @escaping (Bool) async -> Void) -> some View {
        modifier(PanelRefreshModifier(key: key, action: action))
    }
}
