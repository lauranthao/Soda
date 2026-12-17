#if os(iOS)
import AppIntents
import Foundation

/// Siri / 快捷指令点歌。
///
/// 「用 HAo Music 播放歌曲」，Siri 再问歌名：在当前平台搜索，播第一首
/// 能对上的歌（搜索结果第一首），队列带上整页结果，
/// 切歌不丢上下文。暂停 / 继续 / 下一首 / 上一首不用打开 App
/// 也能执行（AudioPlaybackIntent，系统允许后台控制音频）。
/// 点歌要联网搜索，必须打开 App 执行（openAppWhenRun）。
struct PlaySongIntent: AppIntent {
    static let title: LocalizedStringResource = "播放歌曲"
    static let description = IntentDescription("在 HAo Music 里搜索并播放一首歌")
    static let openAppWhenRun = true

    @Parameter(title: "歌名或歌手")
    var query: String

    static var parameterSummary: some ParameterSummary {
        Summary("播放 \(\.$query)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let keywords = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keywords.isEmpty else {
            return .result(dialog: "想听什么歌？")
        }
        let result = try await MusicAPI.search(keywords, type: .songs, limit: 30)
        let songs = result.songs ?? []
        guard let first = songs.first else {
            return .result(dialog: "没搜到「\(keywords)」")
        }
        PlayerService.shared.play(tracks: songs, source: .none, startAt: first)
        PlayerService.shared.showNowPlaying = true
        return .result(dialog: "正在播放 \(first.name) - \(first.artistNames)")
    }
}

/// 播放我的歌单：按名字在当前平台歌单里找，播第一首。
struct PlayPlaylistIntent: AppIntent {
    static let title: LocalizedStringResource = "播放歌单"
    static let description = IntentDescription("播放 HAo Music 里名字对得上的歌单")
    static let openAppWhenRun = true

    @Parameter(title: "歌单名")
    var name: String

    static var parameterSummary: some ParameterSummary {
        Summary("播放歌单 \(\.$name)")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let account = AccountStore.shared
        let playlists = account.createdPlaylists + account.subscribedPlaylists
        let wanted = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = playlists.first(where: { $0.name == wanted })
            ?? playlists.first(where: { $0.name.localizedCaseInsensitiveContains(wanted) }) else {
            return .result(dialog: "没找到歌单「\(wanted)」，先在音乐库里确认歌单名")
        }
        let detail = try await MusicAPI.playlistDetail(id: match.id).playlist
        guard let first = detail.tracks.first else {
            return .result(dialog: "歌单「\(match.name)」是空的")
        }
        PlayerService.shared.play(tracks: detail.tracks, source: .playlist(match.id), startAt: first)
        PlayerService.shared.showNowPlaying = true
        return .result(dialog: "正在播放歌单「\(match.name)」")
    }
}

struct TogglePlaybackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "播放或暂停"
    static let description = IntentDescription("播放或暂停 HAo Music 当前歌曲")

    @MainActor
    func perform() async throws -> some IntentResult {
        PlayerService.shared.togglePlayPause()
        return .result()
    }
}

struct NextTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "下一首"
    static let description = IntentDescription("切到 HAo Music 的下一首歌")

    @MainActor
    func perform() async throws -> some IntentResult {
        PlayerService.shared.next()
        return .result()
    }
}

struct PreviousTrackIntent: AudioPlaybackIntent {
    static let title: LocalizedStringResource = "上一首"
    static let description = IntentDescription("切到 HAo Music 的上一首歌")

    @MainActor
    func perform() async throws -> some IntentResult {
        PlayerService.shared.previous()
        return .result()
    }
}

/// Siri 短语：装好 App 后不用手动建快捷指令就能喊。
struct HAoMusicShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlaySongIntent(),
            phrases: [
                "用 \(.applicationName) 播放歌曲",
                "在 \(.applicationName) 里播放歌曲",
                "\(.applicationName) 播放歌曲",
            ],
            shortTitle: "播放歌曲",
            systemImageName: "music.note")
        AppShortcut(
            intent: PlayPlaylistIntent(),
            phrases: [
                "用 \(.applicationName) 播放歌单",
                "\(.applicationName) 播放歌单",
            ],
            shortTitle: "播放歌单",
            systemImageName: "music.note.list")
        AppShortcut(
            intent: TogglePlaybackIntent(),
            phrases: [
                "用 \(.applicationName) 暂停",
                "用 \(.applicationName) 继续播放",
            ],
            shortTitle: "播放或暂停",
            systemImageName: "playpause")
        AppShortcut(
            intent: NextTrackIntent(),
            phrases: [
                "用 \(.applicationName) 下一首",
                "\(.applicationName) 切歌",
            ],
            shortTitle: "下一首",
            systemImageName: "forward.fill")
    }
}
#endif
