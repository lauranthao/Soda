import Foundation

@MainActor
final class Library: ObservableObject {
    @Published var liked: [Song] = []
    @Published var playlists: [Playlist] = []
    @Published var recent: [Song] = []
    @Published var downloads: [Song] = []

    private var file: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("soda-library.json")
    }
    private struct Store: Codable {
        var liked: [Song]; var playlists: [Playlist]; var recent: [Song]; var downloads: [Song]
    }
    init() {
        if let data = try? Data(contentsOf: file),
           let s = try? JSONDecoder().decode(Store.self, from: data) {
            liked = s.liked; playlists = s.playlists; recent = s.recent; downloads = s.downloads
        }
    }
    func save() {
        let s = Store(liked: liked, playlists: playlists, recent: recent, downloads: downloads)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: file, options: .atomic) }
    }
    func isLiked(_ song: Song) -> Bool { liked.contains { $0.id == song.id } }
    func toggleLike(_ song: Song) {
        if isLiked(song) { liked.removeAll { $0.id == song.id } } else { liked.insert(song, at: 0) }
        save()
    }
    func addRecent(_ song: Song) {
        recent.removeAll { $0.id == song.id }
        recent.insert(song, at: 0)
        if recent.count > 200 { recent = Array(recent.prefix(200)) }
        save()
    }
    func addPlaylist(name: String, songs: [Song]) {
        playlists.insert(Playlist(name: name, songs: songs), at: 0); save()
    }
    func addToPlaylist(_ id: String, song: Song) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        if !playlists[i].songs.contains(where: { $0.id == song.id }) {
            playlists[i].songs.append(song); save()
        }
    }
    func deletePlaylist(_ id: String) { playlists.removeAll { $0.id == id }; save() }
    func addDownload(_ song: Song) {
        downloads.removeAll { $0.id == song.id }
        downloads.insert(song, at: 0); save()
    }
    func deleteDownload(_ song: Song) {
        if let path = song.localFile { try? FileManager.default.removeItem(atPath: path) }
        downloads.removeAll { $0.id == song.id }; save()
    }
}
