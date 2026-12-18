import SwiftUI

@main
struct SodaApp: App {
    @StateObject private var library = Library.shared
    @StateObject private var player = Player.shared
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(player)
                .onAppear {
                    player.onPlay = { [weak library] song in library?.addRecent(song) }
                    Task { _ = try? await NativeSourceProvider.refreshConfiguration() }
                }
        }
    }
}
