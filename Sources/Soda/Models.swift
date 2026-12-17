import Foundation

enum Platform: String, Codable, CaseIterable {
    case netease, qq, kugou, qishui, bodian, local
    var name: String {
        switch self {
        case .netease: return "网易云"
        case .qq: return "QQ音乐"
        case .kugou: return "酷狗"
        case .qishui: return "汽水"
        case .bodian: return "波点"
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
    var durationText: String {
        let s = max(durationMS / 1000, 0)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

struct Playlist: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var songs: [Song] = []
}

enum Quality: String, CaseIterable, Identifiable {
    case hires = "flac24bit", lossless = "flac", high = "320k", standard = "128k"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .hires: return "Hi-Res"
        case .lossless: return "无损"
        case .high: return "高音质"
        case .standard: return "标准"
        }
    }
}
