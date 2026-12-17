import Foundation

/// The Files-app face of downloads: every completed download is
/// mirrored into Documents/下载 as 「歌手 - 歌名.<格式>」 with its
/// lyrics beside it as the same name in `.lrc`, so the listener can
/// see, share and back up their songs in the Files app.
///
/// The playable store is untouched — leases, verification and the
/// sqlite index stay in Application Support, and playback never
/// reads the mirror. The mirror is a second file (an APFS clone where the
/// volume allows), written after a download completes and removed
/// when the download is removed. A small manifest maps track id to
/// file name so a same-named different song never overwrites, and
/// removal deletes exactly the file this app wrote — a file the
/// listener renamed or moved in Files is theirs and stays.
actor DocumentsDownloadMirror {
    static let shared = DocumentsDownloadMirror(
        directory: HAoPaths.documents
            .appendingPathComponent("下载", isDirectory: true))

    private let directory: URL
    private var manifest: [String: String]?

    init(directory: URL) {
        self.directory = directory
    }

    private var manifestURL: URL {
        directory.appendingPathComponent(".haomusic-mirror.json")
    }

    /// Mirror one completed download and, when lyrics are already
    /// held, its `.lrc`. Re-mirroring the same track (a quality
    /// upgrade) replaces its own file in place.
    func mirror(track: Track, sourceURL: URL, format: OfflineAudioFormat,
                lyrics: LyricResponse?) {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            var names = loadManifest()
            let key = String(track.id)
            let desired = TrackFileNaming.fileName(for: track, format: format)
            let name: String
            if let existing = names[key],
               (existing as NSString).pathExtension == format.rawValue {
                name = existing
            } else {
                if let stale = names[key] {
                    try? FileManager.default.removeItem(
                        at: directory.appendingPathComponent(stale))
                    try? FileManager.default.removeItem(
                        at: directory.appendingPathComponent(
                            (stale as NSString).deletingPathExtension + ".lrc"))
                }
                let taken = Set(names.values)
                name = TrackFileNaming.uniqueFileName(desired, existing: taken)
            }
            let destination = directory.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: destination.path) {
                try FileManager.default.removeItem(at: destination)
            }
            try FileManager.default.copyItem(at: sourceURL, to: destination)
            names[key] = name
            saveManifest(names)
            if let lyrics {
                writeLyrics(lyrics, beside: name)
            }
        } catch {
            // The download itself is complete and playable; a mirror
            // failure (disk full, Files folder removed mid-write) is
            // retried on the next launch's backfill, never surfaced
            // as a download failure.
            let message = "下载镜像失败 track=\(track.id) \(error.localizedDescription)"
            Task { @MainActor in
                RuntimeLog.shared.log(RuntimeLog.Category.download, message)
            }
        }
    }

    /// Lyrics landed after the audio (the metadata fetch runs behind
    /// the download): write the `.lrc` beside the mirrored file.
    /// No mirrored file, no orphan lyrics.
    func mirrorLyrics(trackID: Int, lyrics: LyricResponse) {
        let names = loadManifest()
        guard let name = names[String(trackID)],
              FileManager.default.fileExists(
                atPath: directory.appendingPathComponent(name).path)
        else { return }
        writeLyrics(lyrics, beside: name)
    }

    /// Whether this track already has its mirrored file on disk.
    func hasMirror(trackID: Int) -> Bool {
        guard let name = loadManifest()[String(trackID)] else { return false }
        return FileManager.default.fileExists(
            atPath: directory.appendingPathComponent(name).path)
    }

    /// The download was removed: its mirrored audio and lyrics go
    /// with it. Only the manifest's own file names are deleted.
    func removeMirror(trackID: Int) {
        var names = loadManifest()
        guard let name = names.removeValue(forKey: String(trackID)) else { return }
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent(name))
        try? FileManager.default.removeItem(
            at: directory.appendingPathComponent(
                (name as NSString).deletingPathExtension + ".lrc"))
        saveManifest(names)
    }

    /// The `.lrc` body worth writing: the timed original first, the
    /// verbatim body when that is all the platform gave. A pure
    /// instrumental marker is not lyrics and writes nothing.
    static func lrcBody(from lyrics: LyricResponse) -> String? {
        for candidate in [lyrics.lrc?.lyric, lyrics.yrc?.lyric] {
            guard let candidate, !candidate.isEmpty else { continue }
            let timed = candidate.contains("[00:") || candidate.contains("[01:")
                || candidate.range(of: #"\[\d{2}:\d{2}"#, options: .regularExpression) != nil
            if timed { return candidate }
        }
        return nil
    }

    private func writeLyrics(_ lyrics: LyricResponse, beside audioName: String) {
        guard let body = Self.lrcBody(from: lyrics),
              let data = body.data(using: .utf8) else { return }
        let url = directory.appendingPathComponent(
            (audioName as NSString).deletingPathExtension + ".lrc")
        try? data.write(to: url, options: .atomic)
    }

    private func loadManifest() -> [String: String] {
        if let manifest { return manifest }
        let loaded = (try? Data(contentsOf: manifestURL))
            .flatMap { try? JSONDecoder().decode([String: String].self, from: $0) }
            ?? [:]
        manifest = loaded
        return loaded
    }

    private func saveManifest(_ names: [String: String]) {
        manifest = names
        guard let data = try? JSONEncoder().encode(names) else { return }
        try? data.write(to: manifestURL, options: .atomic)
    }
}
