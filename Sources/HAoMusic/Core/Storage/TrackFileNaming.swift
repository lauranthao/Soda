import Foundation

/// The one display name a track's file carries outside the store:
/// 「歌手 - 歌名.<格式>」. The download export, the Files-app mirror
/// and the ringtone trim all name through here so the same song is
/// the same file name everywhere the listener can see it.
enum TrackFileNaming {

    /// Path-hostile characters become spaces (runs of whitespace
    /// collapse to one, so "Song: One" names as "Song One"); the
    /// artist separator
    /// " / " becomes "、" so multi-artist names stay readable
    /// instead of turning into folders. An empty result falls back
    /// to a plain placeholder rather than a hidden dotfile.
    static func baseName(artistNames: String, title: String) -> String {
        let artists = artistNames.replacingOccurrences(of: " / ", with: "、")
        let raw = artists.isEmpty ? title : "\(artists) - \(title)"
        let cleaned = raw
            .components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>"))
            .joined(separator: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return cleaned.isEmpty ? String(localized: "未命名歌曲") : cleaned
    }

    static func fileName(for track: Track, format: OfflineAudioFormat) -> String {
        "\(baseName(artistNames: track.artistNames, title: track.name)).\(format.rawValue)"
    }

    static func fileName(for track: Track, pathExtension: String) -> String {
        "\(baseName(artistNames: track.artistNames, title: track.name)).\(pathExtension)"
    }

    /// `name`, or `name 2`, `name 3`… when the folder already holds
    /// it — two different songs can share a display name, and the
    /// second must never overwrite the first.
    static func uniqueFileName(_ name: String, existing: Set<String>) -> String {
        guard existing.contains(name) else { return name }
        let base = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        var suffix = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(suffix)" : "\(base) \(suffix).\(ext)"
            if !existing.contains(candidate) { return candidate }
            suffix += 1
        }
    }
}
