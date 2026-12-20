import SwiftUI

@main
struct SodaApp: App {
    @StateObject private var library = Library.shared
    @StateObject private var player = Player.shared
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
                .onAppear {
                    player.onPlay = { [weak library] song in library?.addRecent(song) }
                    // View rebuilds re-fire onAppear; only refresh
                    // the line configuration when it is stale.
                    let last = NativeSourceProvider.lastConfigurationUpdate
                    if last == nil || Date().timeIntervalSince(last!) > 6 * 3600 {
                        Task { _ = try? await NativeSourceProvider.refreshConfiguration() }
                    }
                }
        }
    }
}
