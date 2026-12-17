import SwiftUI

@main
struct SodaApp: App {
    @StateObject private var library = Library()
    @StateObject private var player = Player()
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(library)
                .environmentObject(player)
                .onAppear {
                    player.onPlay = { [weak library] song in library?.addRecent(song) }
                    NativeSourceProvider.warmUp()
                }
        }
    }
}
