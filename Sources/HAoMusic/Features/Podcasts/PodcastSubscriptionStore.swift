import Combine
import Foundation

/// Local podcast subscriptions, persisted as one JSON file next to the
/// other app data (the same shape as PlaylistSnapshotStore's per-item
/// files, but one list file: a subscription is a small record, not a
/// snapshot with its own refresh lifecycle).
///
/// Local-first: subscribing works logged out — the list is on this
/// device either way, and the podcast home always shows it, so a
/// subscription never ends up with no entry point. When the NetEase
/// account is signed in, the toggle also calls the server
/// (`/api/djradio/sub` / `/api/djradio/unsub`); a server failure rolls
/// the local change back and shows the error, the same pattern as
/// AccountStore.toggleLike. The server list, when loaded, merges with
/// the local list (union) so a subscription made while logged out is
/// never wiped by a login.
@MainActor
final class PodcastSubscriptionStore: ObservableObject {
    static let shared = PodcastSubscriptionStore()

    @Published private(set) var subscriptions: [Podcast] = []

    private let fileURL: URL

    init(directory: URL? = nil) {
        let dir = directory
            ?? HAoPaths.applicationSupport.appendingPathComponent("podcasts", isDirectory: true)
        self.fileURL = dir.appendingPathComponent("subscriptions.json")
        self.subscriptions = Self.load(from: fileURL)
    }

    func isSubscribed(id: Int) -> Bool {
        subscriptions.contains { $0.id == id }
    }

    func setSubscribed(_ podcast: Podcast, to subscribed: Bool) async {
        var updated = podcast
        updated.isSubscribed = subscribed
        let previous = subscriptions
        if subscribed {
            if let index = subscriptions.firstIndex(where: { $0.id == podcast.id }) {
                subscriptions[index] = updated
            } else {
                subscriptions.append(updated)
            }
        } else {
            subscriptions.removeAll { $0.id == podcast.id }
        }
        persist()
        guard MusicProviderContext.shared.current == .netease,
              MusicClient.shared.isLoggedIn else { return }
        do {
            try await MusicAPI.setPodcastSubscribed(id: podcast.id, isSubscribed: subscribed)
        } catch {
            // Server refused: roll back, so the button never claims a
            // subscription the account does not have.
            subscriptions = previous
            persist()
            ToastCenter.shared.show(error.localizedDescription)
        }
    }

    func toggle(_ podcast: Podcast) async {
        await setSubscribed(podcast, to: !isSubscribed(id: podcast.id))
    }

    /// Merge a server subscription list into the local one (union by id).
    /// Called from the podcast home when signed in.
    func mergeServerSubscriptions(_ server: [Podcast]) {
        var merged = subscriptions
        for podcast in server {
            var subscribed = podcast
            subscribed.isSubscribed = true
            if let index = merged.firstIndex(where: { $0.id == podcast.id }) {
                merged[index] = subscribed
            } else {
                merged.append(subscribed)
            }
        }
        guard merged != subscriptions else { return }
        subscriptions = merged
        persist()
    }

    private func persist() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try JSONEncoder().encode(subscriptions).write(to: fileURL, options: .atomic)
        } catch {
            // A failed write leaves the in-memory list as the truth for
            // this session; the next launch reloads the last good file.
        }
    }

    private static func load(from url: URL) -> [Podcast] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([Podcast].self, from: data) else { return [] }
        return decoded.filter { $0.id > 0 }
    }
}
