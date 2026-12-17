// NetEase playback log: start/finish events sent as NCBL clientlog packets,
// with remote confirmation against the server's recent-songs list.
// Licence attribution: see ThirdPartyNotices.
//
// This is a different pipeline from the weblog scrobble (MusicAPI
// scrobbleStart/scrobbleFinish, /feedback/weblog "startplay"/"play"): the
// clientlog host, the encrypted NCBL packet and the _plv/_pld events are
// NetEase's desktop log-ingestion protocol, not the weblog. The reporter
// keeps event order and the account that actually started each song.
// `accepted` fires when the server takes a write; it defaults to a no-op
// in HAo Music (there is no sidebar resource to refresh) and the wiring
// part decides what to attach.
import Foundation
import os.log
#if os(iOS)
import UIKit
#endif

@MainActor
final class PlaybackHistoryReporter {
    struct Session {
        let id = UUID()
        let trackID: Int
        let sourceID: Int
        let account: String
        let song: NeteasePlaybackLog.Song
        let startedAt: Date
    }

    private static let log = Logger(subsystem: "sb.moe.kumone", category: "playback-history")
    private let client: MusicClient
    private let upload: (NeteasePlaybackLog.Song, NeteasePlaybackLog.Event, Int, Bool) async throws -> Void
    private let accepted: () -> Void
    private var submission: Task<Void, Never>?
    private var reconciliation: Task<Void, Never>?
    private var activeSessions = Set<UUID>()
    private var activeAccount: String?

    init(client: MusicClient = .shared,
         upload: ((NeteasePlaybackLog.Song, NeteasePlaybackLog.Event, Int, Bool) async throws -> Void)? = nil,
         accepted: (() -> Void)? = nil) {
        self.client = client
        self.upload = upload ?? { song, event, seconds, completed in
            try await client.uploadPlaybackLog(song: song, event: event, seconds: seconds, completed: completed)
        }
        self.accepted = accepted ?? {}
    }

    func start(trackID: Int, sourceID: Int, duration: TimeInterval = 0,
               quality: String? = nil, fee: Int = 0, bitrate: Int? = nil) -> Session? {
        guard trackID > 0, MusicProviderContext.shared.current == .netease,
              let account = client.authenticationFingerprint else { return nil }
        if activeAccount != account { activeSessions.removeAll(); activeAccount = account }
        let length = duration.isFinite ? Int(min(max(duration, 0), Double(Int.max / 2))) : 0
        let song = NeteasePlaybackLog.Song(id: trackID, sourceID: sourceID, duration: length,
                                           quality: quality, fee: fee, bitrate: bitrate)
        let session = Session(trackID: trackID, sourceID: sourceID, account: account, song: song, startedAt: .now)
        activeSessions.insert(session.id)
        enqueue(session, event: .start, seconds: 0) { [upload] _ in
            try await upload(song, .start, 0, false)
        }
        return session
    }

    func finish(_ session: Session, playbackTime: TimeInterval, duration: TimeInterval, completed: Bool) {
        guard activeSessions.remove(session.id) != nil else { return }
        let length = duration.isFinite ? max(0, duration) : 0
        let elapsed = playbackTime.isFinite ? max(0, playbackTime) : 0
        let time = completed ? length : (length > 0 ? min(elapsed, length) : elapsed)
        // Clamp before converting to Int, including malformed remote durations.
        let seconds = Int(min(time, Double(Int.max / 2)))
        // No duration event for a selection that never actually played.
        guard seconds > 0 else { return }
        enqueue(session, event: .finish, seconds: seconds) { [upload] _ in
            try await upload(session.song, .finish, seconds, completed)
        }
    }

    private func enqueue(_ session: Session, event: NeteasePlaybackLog.Event, seconds: Int,
                         send: @escaping (MusicClient) async throws -> Void) {
        let previous = submission
        let client = client
        submission = Task { @MainActor in
            await previous?.value
            guard client.authenticationFingerprint == session.account else { return }
            #if os(iOS)
            // A natural end can stop background audio before the duration log
            // reaches the server. Keep this bounded network operation alive.
            let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Playback report")
            defer {
                if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
            }
            #endif
            do {
                try await send(client)
                Self.log.notice("Playback log accepted: event=\(event.rawValue, privacy: .public), song=\(session.trackID, privacy: .public), seconds=\(seconds, privacy: .public); history not yet confirmed")
                if client === MusicClient.shared, client.authenticationFingerprint == session.account {
                    accepted()
                    scheduleReconciliation(session: session)
                }
            } catch is CancellationError {
                return
            } catch {
                Self.log.error("Playback report failed for song \(session.trackID, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    // A file acknowledgement is separate from history/statistics ingestion.
    // Confirm remote timestamps instead of presenting an upload as synchronized.
    private func scheduleReconciliation(session: Session) {
        reconciliation?.cancel()
        let client = client
        reconciliation = Task { @MainActor in
            var historyConfirmed = false
            // History usually appears first. Keep refreshing statistics for
            // three minutes even after that confirmation, without re-uploading.
            for delay: UInt64 in [3, 12, 30, 75, 60] {
                do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) }
                catch { return }
                guard client.authenticationFingerprint == session.account else { return }
                accepted()
                guard !historyConfirmed else { continue }
                do {
                    let records = try await MusicAPI.recentSongs(limit: 100, using: client)
                    guard client.authenticationFingerprint == session.account else { return }
                    let earliest = Date(timeIntervalSince1970: floor(session.startedAt.timeIntervalSince1970))
                    // HAo's RecentPlay.playedAt is optional (nil when the
                    // service omits playTime); an undated record cannot
                    // confirm this play.
                    if records.contains(where: { $0.song.id == session.trackID && ($0.playedAt ?? .distantPast) >= earliest }) {
                        Self.log.notice("Remote playback history confirmed for song \(session.trackID, privacy: .public)")
                        historyConfirmed = true
                    }
                } catch is CancellationError { return }
                catch {
                    let failure = error as NSError
                    Self.log.notice("Playback history verification unavailable for song \(session.trackID, privacy: .public): \(failure.domain, privacy: .public) code=\(failure.code, privacy: .public)")
                }
            }
            if !historyConfirmed {
                Self.log.notice("Playback log accepted but remote history remains unconfirmed for song \(session.trackID, privacy: .public)")
            }
        }
    }

    func waitForPendingSubmissions() async {
        await submission?.value
    }
}
