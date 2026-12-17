import Foundation

/// 五星评分：给歌曲打 1…5 星，存在本机。
/// 键是「平台:歌曲id」，跨平台同名歌互不影响；
/// 平台未知时用歌曲自带平台推断，再不行归到当前平台。
/// 评分在播放页菜单里打，歌单页可按评分排序（见歌单排序）。
@MainActor
final class TrackRatingStore: ObservableObject {
    static let shared = TrackRatingStore()

    @Published private(set) var ratings: [String: Int] = [:]

    private let defaults: UserDefaults
    private static let storageKey = "trackRatings.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([String: Int].self, from: data) {
            ratings = decoded
        }
    }

    static func key(provider: MusicProvider, trackID: Int) -> String {
        "\(provider.rawValue):\(trackID)"
    }

    func rating(for track: Track) -> Int {
        let provider = track.provider ?? MusicProviderContext.shared.current
        return ratings[Self.key(provider: provider, trackID: track.id)] ?? 0
    }

    /// 打星；0 表示清除评分。超出 0…5 的值钳制。
    func setRating(_ stars: Int, for track: Track) {
        let provider = track.provider ?? MusicProviderContext.shared.current
        setRating(stars, provider: provider, trackID: track.id)
    }

    func setRating(_ stars: Int, provider: MusicProvider, trackID: Int) {
        let clamped = min(max(stars, 0), 5)
        let key = Self.key(provider: provider, trackID: trackID)
        if clamped == 0 {
            ratings.removeValue(forKey: key)
        } else {
            ratings[key] = clamped
        }
        persist()
    }

    /// 已评分歌曲数（设置/报告里展示用）。
    var ratedCount: Int { ratings.count }

    private func persist() {
        if let data = try? JSONEncoder().encode(ratings) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
