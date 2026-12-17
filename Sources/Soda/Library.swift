import Foundation

@MainActor
final class Library: ObservableObject {
    static let shared = Library()
    @Published var liked: [Song] = []
    @Published var playlists: [Playlist] = []
    @Published var recent: [Song] = []
    @Published var downloads: [Song] = []
    @Published var stats: [PlayStat] = []
    @Published var todayPlays: Int = 0
    private var todayKey: String = ""

    private var file: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("soda-library.json")
    }
    private struct Store: Codable {
        var liked: [Song]; var playlists: [Playlist]; var recent: [Song]; var downloads: [Song]
        var stats: [PlayStat]?; var todayPlays: Int?; var todayKey: String?
    }
    init() {
        if let data = try? Data(contentsOf: file),
           let s = try? JSONDecoder().decode(Store.self, from: data) {
            liked = s.liked; playlists = s.playlists; recent = s.recent; downloads = s.downloads
            likedIDs = Set(s.liked.map(\.id))
            stats = s.stats ?? []; todayPlays = s.todayPlays ?? 0; todayKey = s.todayKey ?? ""
        }
    }
    func save() {
        let s = Store(liked: liked, playlists: playlists, recent: recent, downloads: downloads, stats: stats, todayPlays: todayPlays, todayKey: todayKey)
        if let data = try? JSONEncoder().encode(s) { try? data.write(to: file, options: .atomic) }
    }
    private var likedIDs: Set<String> = []
    func isLiked(_ song: Song) -> Bool { likedIDs.contains(song.id) }
    func toggleLike(_ song: Song) {
        if isLiked(song) {
            liked.removeAll { $0.id == song.id }; likedIDs.remove(song.id)
        } else {
            liked.insert(song, at: 0); likedIDs.insert(song.id)
        }
        save()
        Player.shared.syncLiveActivity(force: true)
    }
    func addRecent(_ song: Song) {
        let key = Self.dayKey()
        if todayKey != key { todayKey = key; todayPlays = 0 }
        todayPlays += 1
        if let i = stats.firstIndex(where: { $0.song.id == song.id }) {
            stats[i].count += 1; stats[i].song = song
            stats[i].lastMS = Int(Date().timeIntervalSince1970 * 1000)
        } else {
            stats.append(PlayStat(song: song, count: 1, lastMS: Int(Date().timeIntervalSince1970 * 1000)))
        }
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

extension Library {
    static func dayKey() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
    var totalPlays: Int { stats.reduce(0) { $0 + $1.count } }
    var topSongs: [PlayStat] { Array(stats.sorted { $0.count > $1.count }.prefix(10)) }
    var topArtists: [(String, Int)] {
        var map: [String: Int] = [:]
        for stat in stats { map[stat.song.artist, default: 0] += stat.count }
        return Array(map.sorted { $0.value > $1.value }.prefix(5)).map { ($0.key, $0.value) }
    }
    var todayCount: Int { todayKey == Self.dayKey() ? todayPlays : 0 }
}
