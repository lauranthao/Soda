import Foundation
import os.log

/// Local per-track play counts (Phase 4, 0.3.0).
///
/// One count per track, keyed by `Track.id` — the id is globally unique
/// by construction (NetEase ids are positive; QQ / KuGou / 汽水 / 波点
/// ids are stable negative hashes of their platform handles; local
/// imports take sequential negative ids that only move down, so an id
/// is never reused). A count is recorded when playback of a track
/// starts (`PlayerServiceIOS.startPlaying`, next to the local
/// recent-play record) — the same event the `lastPlayed` rule reads,
/// so the two rules agree on what "played" means. A repeat-one loop
/// restarts from seek() and does not pass through startPlaying, so it
/// adds no count — the same gap the local recent record has.
///
/// Storage is one JSON file next to the smart-playlist rules
/// (`ApplicationSupport/playlists/play-counts.json`, atomic write +
/// file protection, mirroring `SmartPlaylistStore`). Schema v1:
/// `{version: 1, records: [{trackID, count, lastPlayedAt}]}`.
/// `lastPlayedAt` is recorded for the Phase 10 listening-stats
/// centre; smart-playlist candidates do not read it yet (their
/// last-played time still comes from recents / downloads / local
/// recents, as before).
///
/// Deleting a track does not prune its record: a download deletion
/// leaves a streamable track (its count must survive), and a deleted
/// local import's id is never reused, so an orphaned record can never
/// attach to a different song — it simply never matches a candidate.
/// Counts are re-derivable from future plays, so a corrupt file or an
/// unknown future version loads as empty instead of crashing.
@MainActor
final class PlayCountStore {
    private static let log = Logger(subsystem: "sb.moe.kumone", category: "play-count")
    static let shared = PlayCountStore()

    static nonisolated func defaultFileURL() -> URL {
        HAoPaths.applicationSupport
            .appendingPathComponent("playlists", isDirectory: true)
            .appendingPathComponent("play-counts.json")
    }

    /// One track's counts. `lastPlayedAt` is the last startPlaying time.
    struct Record: Codable, Hashable {
        var trackID: Int
        var count: Int
        var lastPlayedAt: Date
    }

    /// Versioned envelope so a future schema can migrate field-by-field.
    private struct Envelope: Codable {
        var version: Int = 1
        var records: [Record] = []
    }

    private static let currentVersion = 1

    /// In-memory records by track id.
    private var records: [Int: Record] = [:]
    private let fileURL: URL

    init(fileURL: URL = defaultFileURL()) {
        self.fileURL = fileURL
        load()
    }

    /// Plays of this track, 0 when never played in-app.
    func count(for trackID: Int) -> Int {
        records[trackID]?.count ?? 0
    }

    /// Last in-app play start of this track, if it was played.
    func lastPlayedAt(for trackID: Int) -> Date? {
        records[trackID]?.lastPlayedAt
    }

    /// Records one play of a track: count + 1, last-played = now.
    /// Called from `PlayerServiceIOS.startPlaying` for every track,
    /// whatever its source; local, downloaded and streamed tracks all
    /// count, and no login is needed.
    func recordPlayed(_ track: Track) {
        var record = records[track.id] ?? Record(trackID: track.id, count: 0, lastPlayedAt: .now)
        record.count += 1
        record.lastPlayedAt = Date()
        records[track.id] = record
        persist()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.version <= Self.currentVersion else {
            records = [:]
            return
        }
        var loaded: [Int: Record] = [:]
        for record in envelope.records where record.count > 0 {
            loaded[record.trackID] = record
        }
        records = loaded
    }

    private func persist() {
        do {
            try DownloadFileProtection.prepareDirectory(fileURL.deletingLastPathComponent())
            let envelope = Envelope(version: Self.currentVersion,
                                    records: records.values.sorted { $0.trackID < $1.trackID })
            try JSONEncoder().encode(envelope).write(to: fileURL, options: .atomic)
            try DownloadFileProtection.protect(fileURL)
        } catch {
            Self.log.error("PlayCountStore: failed to save: \(error.localizedDescription, privacy: .public)")
        }
    }
}
