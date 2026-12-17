import Foundation
import os.log

/// Per-play listening log for the listening report.
///
/// Every audible listening session is one event: the track, when it
/// started, and how many seconds were actually heard. The report
/// aggregates these events by period (week / month / year / all),
/// so it can show a trend, a streak and a peak listening hour —
/// things the deduped 500-record history cannot, because it only
/// keeps each track's last played time and no per-play timestamps.
///
/// A session counts as a play the way the reference does: heard for
/// at least 30 seconds, or at least half the track for a short song.
/// Minutes always count the heard seconds, even for a session too
/// short to be a play.
///
/// Storage is one JSON file next to the history store
/// (`ApplicationSupport/listening-log.json`, atomic write + file
/// protection, mirroring `LocalPlaybackHistory`). Schema v1:
/// `{version: 1, events: [{provider, song, startedAt,
/// listenedSeconds}]}`. A corrupt file or an unknown future version
/// loads as empty instead of crashing. Events are kept in
/// chronological order and capped at 5,000 (oldest dropped first),
/// so the file stays bounded while a year of listening still fits.
@MainActor
final class ListeningLogStore: ObservableObject {
    private static let log = Logger(subsystem: "sb.moe.kumone", category: "listening-log")
    static let shared = ListeningLogStore()

    /// The cap: a heavy listener reaches this in about five months;
    /// the report shows whatever the log covers.
    static let maxEvents = 5000

    static nonisolated func defaultFileURL() -> URL {
        HAoPaths.applicationSupport.appendingPathComponent("listening-log.json")
    }

    /// One audible listening session. `id` is unique per event, not
    /// per track: the same track heard twice is two events.
    struct Event: Codable, Hashable, Identifiable {
        /// The platform this play came from (`MusicProvider` rawValue).
        var provider: String
        var song: Track
        var startedAt: Date
        var listenedSeconds: TimeInterval
        /// Seeded from the recent-play history: the play happened, but
        /// how long it was heard is unknown, so `listenedSeconds`
        /// stays 0 and minutes never count it. Optional so logs
        /// written before the field existed still decode.
        var seeded: Bool? = nil
        var id: String { "\(provider):\(song.id):\(startedAt.timeIntervalSince1970)" }

        /// Whether this session counts as a play: heard for at least
        /// 30 seconds, or at least half the track for a short song.
        var isPlay: Bool {
            seeded == true || listenedSeconds >= 30 || listenedSeconds >= song.duration / 2
        }
    }

    /// Versioned envelope so a future schema can migrate field-by-field.
    private struct Envelope: Codable {
        var version: Int = 1
        var events: [Event] = []
        /// The one-time history seed already ran (or the listener
        /// cleared the log): either way it must never run again, or
        /// cleared records resurrect from the history on next open.
        /// Optional so older files decode.
        var seeded: Bool? = nil
        var cleared: Bool? = nil
    }

    private static let currentVersion = 1

    private let fileURL: URL

    @Published private(set) var events: [Event] = []
    private var seeded = false
    private var cleared = false

    init(fileURL: URL = defaultFileURL()) {
        self.fileURL = fileURL
        load()
    }

    /// Appends one session and persists. Oldest events drop off past
    /// the cap; the newest ones are always kept.
    func append(_ event: Event) {
        events.append(event)
        if events.count > Self.maxEvents {
            events.removeFirst(events.count - Self.maxEvents)
        }
        persist()
    }

    /// Clears the log. Only this device's records go away.
    func clear() {
        events = []
        cleared = true
        persist()
    }

    /// One-time seed from the recent-play history, so the report has
    /// real content from the first open instead of starting empty.
    /// Each history record becomes one event at its last played time.
    /// The history proves the play, not its length, so the seeded
    /// event carries no listened seconds (minutes stay honest; the
    /// play still counts). Runs once ever: the seeded/cleared marks
    /// persist, so clearing the log cannot resurrect it.
    func seedIfEmpty(from history: LocalPlaybackHistory) {
        guard events.isEmpty, !seeded, !cleared, !history.records.isEmpty else { return }
        seeded = true
        events = history.records.map { record in
            Event(provider: record.provider, song: record.song,
                  startedAt: record.playedAt, listenedSeconds: 0, seeded: true)
        }
        .sorted { $0.startedAt < $1.startedAt }
        if events.count > Self.maxEvents {
            events.removeFirst(events.count - Self.maxEvents)
        }
        persist()
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data),
              envelope.version <= Self.currentVersion else {
            events = []
            return
        }
        seeded = envelope.seeded ?? !envelope.events.isEmpty
        cleared = envelope.cleared ?? false
        var seen = Set<String>()
        events = Array(envelope.events.filter { seen.insert($0.id).inserted }.prefix(Self.maxEvents))
    }

    private func persist() {
        do {
            try DownloadFileProtection.prepareDirectory(fileURL.deletingLastPathComponent())
            let envelope = Envelope(version: Self.currentVersion, events: events, seeded: seeded, cleared: cleared)
            try JSONEncoder().encode(envelope).write(to: fileURL, options: .atomic)
            try DownloadFileProtection.protect(fileURL)
        } catch {
            Self.log.error("ListeningLogStore: failed to save: \(error.localizedDescription, privacy: .public)")
        }
    }
}
