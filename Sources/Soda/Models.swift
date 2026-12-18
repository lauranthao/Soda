import Foundation

enum Platform: String, Codable, CaseIterable {
    case netease, qq, kugou, qishui, bodian, kuwo, migu, spotify, youtube, local
    var name: String {
        switch self {
        case .netease: return "网易云"
        case .qq: return "QQ音乐"
        case .kugou: return "酷狗"
        case .qishui: return "汽水"
        case .bodian: return "波点"
        case .kuwo: return "酷我"
        case .migu: return "咪咕"
        case .spotify: return "Spotify"
        case .youtube: return "YouTube Music"
        case .local: return "本地"
        }
    }
}

struct Song: Identifiable, Codable, Equatable, Hashable {
    var id: String { platform.rawValue + ":" + handle + ":" + name }
    var name: String
    var artist: String
    var album: String = ""
    var cover: String? = nil
    var durationMS: Int = 0
    var platform: Platform
    var handle: String
    var mediaMid: String? = nil
    var numericID: String? = nil
    var localFile: String? = nil
    /// Local files are stored by file name only: the sandbox
    /// container path changes across reinstalls, so a stored
    /// absolute path points nowhere after the next install and
    /// playback fails even though the file is still there.
    /// Legacy absolute paths resolve by their last component.
    var localFileURL: URL? {
        guard let localFile, !localFile.isEmpty else { return nil }
        let docs = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
        let name = (localFile as NSString).lastPathComponent
        let candidates = [
            docs.appendingPathComponent("Downloads").appendingPathComponent(name),
            docs.appendingPathComponent(name),
            URL(fileURLWithPath: localFile),
        ]
        return candidates.first {
            FileManager.default.fileExists(atPath: $0.path)
        } ?? candidates[0]
    }
    var hasLocalFile: Bool {
        guard let url = localFileURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
    var durationText: String {
        let s = max(durationMS / 1000, 0)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct Playlist: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var songs: [Song] = []
    /// Custom cover image file name under Documents/playlist-covers.
    var coverFile: String? = nil
}

enum Quality: String, CaseIterable, Identifiable {
    case master = "master", hires = "flac24bit", lossless = "flac", high = "320k", standard = "128k"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .master: return "母带"
        case .hires: return "Hi-Res"
        case .lossless: return "无损"
        case .high: return "高音质"
        case .standard: return "标准"
        }
    }
    var detail: String {
        switch self {
        case .master: return "超清母带"
        case .hires: return "FLAC 24bit"
        case .lossless: return "FLAC 无损"
        case .high: return "320k"
        case .standard: return "128k"
        }
    }
}

struct ArtistHit: Identifiable, Equatable {
    var id: String; var name: String; var cover: String?; var detail: String
}
struct AlbumHit: Identifiable, Equatable {
    var id: String; var name: String; var artist: String; var cover: String?; var detail: String
}
struct PlaylistHit: Identifiable, Equatable {
    var id: String; var name: String; var cover: String?; var detail: String
}
struct SongComment: Identifiable, Equatable {
    var id: String; var nickname: String; var avatar: String?
    var content: String; var liked: Int; var timeMS: Int
    var timeText: String {
        let d = Date(timeIntervalSince1970: Double(timeMS) / 1000)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}
struct PlayStat: Codable, Equatable {
    var song: Song; var count: Int; var lastMS: Int
}
