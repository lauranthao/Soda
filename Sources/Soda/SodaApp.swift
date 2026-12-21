import SwiftUI

@main
struct SodaApp: App {
    @StateObject private var library = Library.shared
    @StateObject private var player = Player.shared
    @State private var pendingLineVersion: Int?
    @State private var lineUpdateMessage: String?
    var body: some Scene {
        WindowGroup {
            ThemedRoot {
                #if DEBUG
                if let style = ScreenshotMode.lyricsStyle {
                    ScreenshotModeView(style: style)
                } else if let page = ScreenshotMode.page {
                    ScreenshotPageView(page: page)
                } else {
                    ContentView()
                }
                #else
                ContentView()
                #endif
            }
                .environmentObject(library)
                .environmentObject(player)
                .alert("线路有更新", isPresented: Binding(
                    get: { pendingLineVersion != nil },
                    set: { if !$0 { pendingLineVersion = nil } })) {
                    Button("立即更新") {
                        Task {
                            do {
                                let update = try await NativeSourceProvider
                                    .refreshConfiguration()
                                lineUpdateMessage =
                                    "线路配置已更新到 v\(update.config.version)"
                            } catch {
                                lineUpdateMessage =
                                    "更新失败：\(error.localizedDescription)"
                            }
                        }
                    }
                    Button("稍后", role: .cancel) {
                        if let version = pendingLineVersion {
                            UserDefaults.standard.set(
                                version,
                                forKey: "nativeSource.dismissedVersion")
                        }
                    }
                } message: {
                    Text("新的线路配置 v\(pendingLineVersion ?? 0) 已发布，很多歌播不了时更新一下就能恢复。")
                }
                .alert("线路配置", isPresented: Binding(
                    get: { lineUpdateMessage != nil },
                    set: { if !$0 { lineUpdateMessage = nil } })) {
                    Button("好", role: .cancel) {}
                } message: {
                    Text(lineUpdateMessage ?? "")
                }
                .onAppear {
                    player.onPlay = { [weak library] song in library?.addRecent(song) }
                    // Check for a newer line configuration at most
                    // every six hours and remind the user; applying
                    // it is their tap, never silent.
                    let defaults = UserDefaults.standard
                    let lastCheck = defaults.double(
                        forKey: "nativeSource.lastUpdateCheckAt")
                    if Date().timeIntervalSince1970 - lastCheck > 6 * 3600 {
                        defaults.set(Date().timeIntervalSince1970,
                                     forKey: "nativeSource.lastUpdateCheckAt")
                        Task {
                            guard let version = await NativeSourceProvider
                                    .availableConfigurationVersion(),
                                  version != defaults.integer(
                                    forKey: "nativeSource.dismissedVersion")
                            else { return }
                            pendingLineVersion = version
                        }
                    }
                }
        }
    }
}
