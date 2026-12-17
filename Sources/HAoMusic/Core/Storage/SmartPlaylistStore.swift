import Foundation
import os.log

/// Smart-playlist storage (Phase 5, 0.2.0): the saved rules plus their
/// live matches. The rules live in one JSON file next to the playlist
/// snapshots (`ApplicationSupport/playlists/smart-playlists.json`,
/// atomic write + file protection, mirroring `PlaylistSnapshotStore`).
/// The matching tracks are never stored — they are re-evaluated from
/// the on-device library on every refresh.
///
/// The store never talks to the network. Candidates come from data
/// already on the device; the 最近播放 list is merged in by the views
/// that already load it (`applyRecents`), never fetched here.
///
/// Deleting a smart playlist deletes only its rule record. It never
/// touches a track, a download or a local audio file.
@MainActor
final class SmartPlaylistStore: ObservableObject {
    private static let log = Logger(subsystem: "sb.moe.kumone", category: "smart-playlist")
    static let shared = SmartPlaylistStore()

    static nonisolated func defaultFileURL() -> URL {
        HAoPaths.applicationSupport
            .appendingPathComponent("playlists", isDirectory: true)
            .appendingPathComponent("smart-playlists.json")
    }

    /// The candidates the last refresh evaluated. Kept so `applyRecents`
    /// can merge play times without rebuilding the pool.
    private(set) var candidates: [SmartPlaylistCandidate] = []
    /// The last recents list merged in, so a later `refresh()` re-applies
    /// it instead of dropping the play times.
    private var lastRecents: [RecentPlay] = []

    @Published private(set) var playlists: [SmartPlaylist] = []
    /// Matched tracks per playlist id, in candidate order.
    @Published private(set) var matches: [UUID: [Track]] = [:]

    private let fileURL: URL
    /// Local play counts (Phase 4, 0.3.0). Injectable so tests can use
    /// a temp-file store; production uses the shared store. Nil means
    /// shared — a plain default argument cannot name it, because
    /// `shared` is MainActor-isolated and the default is evaluated at
    /// the call site.
    private let playCountStore: PlayCountStore

    init(fileURL: URL = defaultFileURL(), playCountStore: PlayCountStore? = nil) {
        self.fileURL = fileURL
        self.playCountStore = playCountStore ?? .shared
        load()
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([SmartPlaylist].self, from: data) else {
            playlists = []
            return
        }
        playlists = decoded
    }

    private func persist() {
        do {
            try DownloadFileProtection.prepareDirectory(fileURL.deletingLastPathComponent())
            try JSONEncoder().encode(playlists).write(to: fileURL, options: .atomic)
            try DownloadFileProtection.protect(fileURL)
        } catch {
            Self.log.error("SmartPlaylistStore: failed to save: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - CRUD (rules only — never tracks or files)

    /// Insert a new playlist or replace the one with the same id.
    /// `updatedAt` is bumped here, so callers never set it by hand.
    func savePlaylist(_ playlist: SmartPlaylist) {
        var playlist = playlist
        playlist.updatedAt = .now
        if let index = playlists.firstIndex(where: { $0.id == playlist.id }) {
            playlists[index] = playlist
        } else {
            playlists.append(playlist)
        }
        persist()
        evaluateAll()
    }

    /// Deletes only the rule record. Tracks, downloads and local audio
    /// files are untouched — a smart playlist owns no songs.
    func deletePlaylist(_ playlist: SmartPlaylist) {
        playlists.removeAll { $0.id == playlist.id }
        matches[playlist.id] = nil
        persist()
    }

    func playlist(id: UUID) -> SmartPlaylist? {
        playlists.first { $0.id == id }
    }

    // MARK: - Matching

    /// Rebuilds the candidate pool from the on-device library and
    /// re-evaluates every playlist. Safe to call repeatedly.
    func refresh() async {
        candidates = await assembleCandidates()
        mergeRecents(lastRecents)
        evaluateAll()
    }

    /// Merges a loaded 最近播放 list into the candidates (play times by
    /// track id; recent-only songs join as `.recent` candidates) and
    /// re-evaluates. A play without a play time (Bodian's history has
    /// none) keeps an unknown `lastPlayedAt`: it never counts as recently
    /// played. The list itself is loaded by the calling view with
    /// the same guards the library uses (logged in, not QQ) — this store
    /// never fetches it.
    func applyRecents(_ plays: [RecentPlay]) {
        lastRecents = plays
        mergeRecents(plays)
        evaluateAll()
    }

    private func evaluateAll() {
        var next: [UUID: [Track]] = [:]
        for playlist in playlists {
            next[playlist.id] = SmartPlaylistEvaluator.evaluate(candidates, playlist: playlist)
        }
        matches = next
    }

    private func mergeRecents(_ plays: [RecentPlay]) {
        guard !plays.isEmpty else { return }
        var byID: [Int: Int] = [:]
        for (index, candidate) in candidates.enumerated() { byID[candidate.track.id] = index }
        for play in plays {
            // An undated play stays undated: stamping it with now would
            // make the song match any "played within the last N days"
            // rule, and would overwrite a known play time with a guess
            // on the next merge. The evaluator already treats a missing
            // date as "unknown is not recent".
            if let index = byID[play.song.id] {
                let old = candidates[index]
                let merged = play.playedAt.map { max(old.lastPlayedAt ?? .distantPast, $0) } ?? old.lastPlayedAt
                candidates[index] = SmartPlaylistCandidate(
                    track: old.track, addedDate: old.addedDate,
                    lastPlayedAt: merged, playCount: old.playCount, source: old.source)
            } else {
                candidates.append(SmartPlaylistCandidate(
                    track: play.song, addedDate: nil,
                    lastPlayedAt: play.playedAt,
                    playCount: playCountStore.count(for: play.song.id), source: .recent))
                byID[play.song.id] = candidates.count - 1
            }
        }
    }

    /// Candidates from data already on the device, deduplicated by track
    /// id, in assembly order (local by import date, then downloads, then
    /// liked — matches keep this order). Merge priority is
    /// local > downloaded > liked: a song that is both local and liked
    /// is a local song, and the earlier source keeps its `source` label
    /// while the later one only fills metadata the earlier one lacked.
    private func assembleCandidates() async -> [SmartPlaylistCandidate] {
        var ordered: [SmartPlaylistCandidate] = []
        var indexByID: [Int: Int] = [:]
        func insert(_ candidate: SmartPlaylistCandidate) {
            guard let index = indexByID[candidate.track.id] else {
                indexByID[candidate.track.id] = ordered.count
                ordered.append(candidate)
                return
            }
            var existing = ordered[index]
            if existing.addedDate == nil, let addedDate = candidate.addedDate {
                existing = SmartPlaylistCandidate(track: existing.track, addedDate: addedDate, lastPlayedAt: existing.lastPlayedAt, playCount: existing.playCount, source: existing.source)
            }
            if existing.lastPlayedAt == nil, let lastPlayedAt = candidate.lastPlayedAt {
                existing = SmartPlaylistCandidate(track: existing.track, addedDate: existing.addedDate, lastPlayedAt: lastPlayedAt, playCount: existing.playCount, source: existing.source)
            }
            ordered[index] = existing
        }

        // Local files first: they carry both an import date and a
        // persisted last-played time.
        let local = LocalMusicStore.shared
        for (track, dateAdded) in local.tracksWithAddedDate {
            insert(SmartPlaylistCandidate(track: track, addedDate: dateAdded,
                                          lastPlayedAt: local.lastPlayedAt(for: track.id),
                                          playCount: playCountStore.count(for: track.id),
                                          source: .local))
        }
        // Downloads: last played comes from the audio assets.
        for item in DownloadManager.shared.offlineTracks where item.isDownloaded {
            let lastPlayed = item.assets.compactMap(\.lastPlayed).max()
            insert(SmartPlaylistCandidate(track: item.track, addedDate: nil,
                                          lastPlayedAt: lastPlayed,
                                          playCount: playCountStore.count(for: item.track.id),
                                          source: .downloaded))
        }
        // Liked songs, but only from the snapshot cached on disk — the
        // store never fetches a playlist over the network. Until the
        // liked list has been opened once, its songs are simply absent
        // from the pool (they join on the next refresh after that).
        if let liked = AccountStore.shared.likedSongsPlaylist,
           let scope = AccountStore.shared.offlineScope,
           let saved = await PlaylistSnapshotStore.shared.load(id: liked.id, scope: scope) {
            for track in saved.detail.tracks {
                insert(SmartPlaylistCandidate(track: track, addedDate: nil,
                                              lastPlayedAt: nil,
                                              playCount: playCountStore.count(for: track.id),
                                              source: .liked))
            }
        }
        // Candidate order is the assembly order (local by import date,
        // then downloads, then liked): matches keep it.
        return ordered
    }
}
