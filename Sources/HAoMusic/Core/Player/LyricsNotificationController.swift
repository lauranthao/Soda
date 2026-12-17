#if os(iOS)
import Foundation
import UIKit
import UserNotifications

/// Notification lyrics.
///
/// While the app is in the background and a song is playing, the
/// current lyric line is posted as a notification (title = song,
/// body = the line, cover attached). Every post reuses the identifier
/// `hao.lyrics`, so each new line replaces the previous notification
/// instead of stacking one per line. Nothing is posted in the
/// foreground (the app itself shows the lyrics there), nothing while
/// paused, and the notification is removed when playback stops or
/// the app comes back.
///
/// Authorization is requested from the Settings toggle that enables
/// this, never from playback — sync() silently no-ops when not
/// authorized.
@MainActor
final class LyricsNotificationController {
    static let shared = LyricsNotificationController()
    static let identifier = "hao.lyrics"

    private var foregroundObserver: NSObjectProtocol?
    /// Bumped by every sync/remove: an async post that lands after a
    /// newer line (or a pause) must not overwrite it.
    private var generation = 0
    /// True only after a notification was actually posted, so the
    /// per-line sync does not pay two IPC removals when off.
    private var hasPosted = false

    private init() {
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in self?.remove() }
        }
    }

    /// Asks for notification permission. Call from the Settings toggle
    /// that turns this on — the only place that prompts.
    func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { _, _ in }
    }

    /// Posts (or replaces) the lyric notification for the current
    /// line. Call on line change, track change and play-state change.
    func sync(track: Track?, lyricLine: String, isPlaying: Bool) {
        generation += 1
        let request = generation
        guard SettingsManager.shared.notificationLyrics,
              UIApplication.shared.applicationState == .background,
              isPlaying,
              let track, !lyricLine.isEmpty else {
            // Off / foreground / paused / no line: no stale lyric may linger.
            remove()
            return
        }
        Task {
            let center = UNUserNotificationCenter.current()
            let settings = await center.notificationSettings()
            guard settings.authorizationStatus == .authorized, generation == request else { return }
            let content = UNMutableNotificationContent()
            content.title = track.name
            content.subtitle = track.artistNames
            content.body = lyricLine
            if let attachment = await Self.coverAttachment(for: track) {
                content.attachments = [attachment]
            }
            guard generation == request else { return }
            let notification = UNNotificationRequest(
                identifier: Self.identifier, content: content, trigger: nil)
            try? await center.add(notification)
            hasPosted = true
        }
    }

    /// Removes the lyric notification (playback stopped / drained).
    func remove() {
        generation += 1
        guard hasPosted else { return }
        hasPosted = false
        let center = UNUserNotificationCenter.current()
        center.removeDeliveredNotifications(withIdentifiers: [Self.identifier])
        center.removePendingNotificationRequests(withIdentifiers: [Self.identifier])
    }

    /// Downloads the cover to a temp file for the attachment. The
    /// file is overwritten per track, so at most one temp cover exists.
    /// The cover is downloaded once per track, not once per lyric
    /// line: sync() runs on every line change, and re-downloading the
    /// same cover each line wastes data and battery.
    private static var lastCoverTrackID: Int?
    private static var lastCoverURL: String?

    private static func coverAttachment(for track: Track) async -> UNNotificationAttachment? {
        // `Track` has no `picUrl` of its own — the cover lives on
        // `track.album.picUrl` (the `picUrl` at Track.swift:22 belongs
        // to `AlbumRef`, not `Track`).
        guard let urlString = track.album.picUrl, let url = URL(string: urlString) else { return nil }
        let fileURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("hao-lyrics-cover.jpg")
        // Same track as the last line: the file already holds this
        // cover, so reuse it instead of downloading it again.
        if lastCoverTrackID == track.id, lastCoverURL == urlString,
           FileManager.default.fileExists(atPath: fileURL.path) {
            return try? UNNotificationAttachment(identifier: "cover", url: fileURL)
        }
        guard let (data, _) = try? await URLSession.shared.data(from: url),
              !data.isEmpty else { return nil }
        do {
            try data.write(to: fileURL, options: Data.WritingOptions.atomic)
            lastCoverTrackID = track.id
            lastCoverURL = urlString
            return try UNNotificationAttachment(identifier: "cover", url: fileURL)
        } catch {
            return nil
        }
    }
}
#endif
