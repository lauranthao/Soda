import Combine
import Foundation

/// One song the listener marked 不感兴趣. The provider + track id pin
/// the exact track; the title + artist names catch the same recording
/// served by another platform (merged search shows whichever version
/// ranks first, so an id-only block would let the song back in through
/// a different platform).
struct BlockedSong: Codable, Hashable, Identifiable {
    let provider: String
    let trackID: Int
    let title: String
    let artistNames: String
    let addedAt: Date

    var id: String { "\(provider):\(trackID)" }
}

/// One artist the listener blocked. Artist ids are platform-local (and
/// some platforms' search tracks carry id 0), so the normalized name is
/// the cross-platform key; provider + id still match when both exist.
struct BlockedArtist: Codable, Hashable, Identifiable {
    let provider: String
    let artistID: Int
    let name: String
    let addedAt: Date

    var id: String { "\(provider):\(artistID):\(BlockedContentStore.normalized(name))" }
}

/// The local 不感兴趣 / 屏蔽歌手 list. This is HAo's own list, kept on
/// this device only — it never touches any platform account (the
/// NetEase server-side 减少推荐 stays a separate action).
///
/// Scope, by design: only recommendation surfaces consult this store —
/// 推荐 / 每日推荐 / 漫游 feeds and search results. A playlist the
/// listener opened, an artist page they navigated to, their library
/// and downloads are never filtered: blocking is about what the app
/// pushes at them, not about hiding what they went looking for.
@MainActor
final class BlockedContentStore: ObservableObject {
    static let shared = BlockedContentStore()

    @Published private(set) var songs: [BlockedSong] = []
    @Published private(set) var artists: [BlockedArtist] = []

    private let defaults: UserDefaults
    private nonisolated static let songsKey = "music.blockedSongs.v1"
    private nonisolated static let artistsKey = "music.blockedArtists.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        songs = Self.read(BlockedSong.self, key: Self.songsKey, defaults: defaults)
        artists = Self.read(BlockedArtist.self, key: Self.artistsKey, defaults: defaults)
    }

    private nonisolated static func read<T: Decodable>(_ type: T.Type, key: String,
                                                       defaults: UserDefaults) -> [T] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([T].self, from: data) else { return [] }
        return decoded
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(songs) {
            defaults.set(data, forKey: Self.songsKey)
        }
        if let data = try? JSONEncoder().encode(artists) {
            defaults.set(data, forKey: Self.artistsKey)
        }
    }

    /// Name matching key: case- and spacing-insensitive, so "Aimer" /
    /// "aimer " and full-width spacing variants still match.
    nonisolated static func normalized(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    // MARK: - Mutations

    /// Marks a song 不感兴趣. Returns false when it was already listed
    /// (the menu then offers 取消不感兴趣 instead).
    @discardableResult
    func blockSong(_ track: Track) -> Bool {
        let entry = BlockedSong(
            provider: (track.provider ?? .netease).rawValue,
            trackID: track.id,
            title: track.name,
            artistNames: track.artistNames,
            addedAt: Date())
        guard !songs.contains(where: { $0.id == entry.id }) else { return false }
        songs.insert(entry, at: 0)
        persist()
        return true
    }

    func unblockSong(_ entry: BlockedSong) {
        songs.removeAll { $0.id == entry.id }
        persist()
    }

    /// Removes every entry that matches this track (the menu's
    /// 取消不感兴趣), including a cross-platform title match.
    func unblockSong(matching track: Track) {
        songs.removeAll { matches(song: $0, track: track) }
        persist()
    }

    @discardableResult
    func blockArtist(_ artist: ArtistRef, provider: MusicProvider) -> Bool {
        let name = artist.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return false }
        let entry = BlockedArtist(provider: provider.rawValue, artistID: artist.id,
                                  name: name, addedAt: Date())
        guard !artists.contains(where: { Self.normalized($0.name) == Self.normalized(name) }) else {
            return false
        }
        artists.insert(entry, at: 0)
        persist()
        return true
    }

    func unblockArtist(_ entry: BlockedArtist) {
        artists.removeAll { $0.id == entry.id }
        persist()
    }

    func unblockArtist(named name: String) {
        let key = Self.normalized(name)
        artists.removeAll { Self.normalized($0.name) == key }
        persist()
    }

    func clearAll() {
        songs = []
        artists = []
        persist()
    }

    var isEmpty: Bool { songs.isEmpty && artists.isEmpty }

    // MARK: - Matching

    private func matches(song entry: BlockedSong, track: Track) -> Bool {
        if entry.trackID == track.id,
           entry.provider == (track.provider ?? .netease).rawValue {
            return true
        }
        // The same recording from another platform: same title, same
        // artist line. Both must match — a shared title alone (live /
        // cover versions by other artists) is a different song.
        return Self.normalized(entry.title) == Self.normalized(track.name)
            && Self.normalized(entry.artistNames) == Self.normalized(track.artistNames)
            && !entry.title.isEmpty
    }

    func isArtistBlocked(name: String, provider: MusicProvider? = nil, artistID: Int = 0) -> Bool {
        let key = Self.normalized(name)
        return artists.contains { entry in
            if artistID != 0, entry.artistID == artistID,
               let provider, entry.provider == provider.rawValue {
                return true
            }
            return !key.isEmpty && Self.normalized(entry.name) == key
        }
    }

    /// Song-level block only (not via a blocked artist) — the track
    /// menu's 不感兴趣 / 取消不感兴趣 toggle reads this.
    func isSongBlocked(_ track: Track) -> Bool {
        songs.contains { matches(song: $0, track: track) }
    }

    func isBlocked(_ track: Track) -> Bool {
        if songs.contains(where: { matches(song: $0, track: track) }) { return true }
        return track.artists.contains {
            isArtistBlocked(name: $0.name, provider: track.provider, artistID: $0.id)
        }
    }

    /// Recommendation/search filtering. An empty list returns the input
    /// untouched, so the common path costs one emptiness check.
    func filtering(_ tracks: [Track]) -> [Track] {
        guard !isEmpty else { return tracks }
        return tracks.filter { !isBlocked($0) }
    }

    func filteringArtists(_ summaries: [ArtistSummary]) -> [ArtistSummary] {
        guard !artists.isEmpty else { return summaries }
        return summaries.filter { !isArtistBlocked(name: $0.name, artistID: $0.id) }
    }

    /// Albums by a blocked artist: the album's artist line is the
    /// only artist field a summary carries, so each credited name
    /// is checked (a collaboration with a blocked artist goes too).
    func filteringAlbums(_ summaries: [AlbumSummary]) -> [AlbumSummary] {
        guard !artists.isEmpty else { return summaries }
        return summaries.filter { album in
            !album.artistName.split(separator: "/").contains {
                isArtistBlocked(name: $0.trimmingCharacters(in: .whitespaces))
            }
        }
    }

    /// Playlists whose creator is a blocked artist. A playlist with
    /// no creator field cannot be attributed, so it stays.
    func filteringPlaylists(_ summaries: [PlaylistSummary]) -> [PlaylistSummary] {
        guard !artists.isEmpty else { return summaries }
        return summaries.filter { playlist in
            guard let creator = playlist.creator, !creator.nickname.isEmpty else { return true }
            return !isArtistBlocked(name: creator.nickname, artistID: creator.userId)
        }
    }
}
