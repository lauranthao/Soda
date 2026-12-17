import SwiftUI

/// 场景/情绪电台: one tap starts a 学习 / 通勤 / 夜晚 / 运动 queue.
///
/// No platform exposes a scene-radio endpoint for these four scenes
/// (QQ's listening modes and Qishui's feed scenes are their own
/// recommendation modes, not scene playlists), so a scene is served
/// from the platforms' own playlist search: providers are asked in the
/// listener's platform order, serially, and the first playlist with
/// playable tracks starts at once — the remaining platforms are never
/// waited on. The card and the started line name the source platform
/// and playlist, so where the queue came from is never a guess.
enum SceneRadioKind: String, CaseIterable, Identifiable {
    case study, commute, night, workout

    var id: String { rawValue }

    var title: String {
        switch self {
        case .study: return String(localized: "学习")
        case .commute: return String(localized: "通勤")
        case .night: return String(localized: "夜晚")
        case .workout: return String(localized: "运动")
        }
    }

    var subtitle: String {
        switch self {
        case .study: return String(localized: "专注不分心")
        case .commute: return String(localized: "路上听什么")
        case .night: return String(localized: "睡前放松")
        case .workout: return String(localized: "燃起来")
        }
    }

    /// The playlist-search keyword sent to each platform.
    var keyword: String {
        switch self {
        case .study: return "学习专注"
        case .commute: return "通勤"
        case .night: return "深夜"
        case .workout: return "运动健身"
        }
    }

    /// SF Symbols already used elsewhere in this repo.
    var icon: String {
        switch self {
        case .study: return "book"
        case .commute: return "headphones"
        case .night: return "moon.fill"
        case .workout: return "bolt.fill"
        }
    }
}

struct SceneRadioResult {
    let scene: SceneRadioKind
    let provider: MusicProvider
    let playlist: PlaylistSummary
    let tracks: [Track]
}

enum SceneRadioError: LocalizedError {
    /// Every platform either failed or had no usable playlist. The
    /// per-platform reasons ride along so the failure is reported as
    /// it happened, never as a bare "no content".
    case unavailable(scene: SceneRadioKind, reasons: [String])

    var errorDescription: String? {
        switch self {
        case .unavailable(let scene, let reasons):
            let head = String(localized: "\(scene.title)电台暂时开不了")
            guard !reasons.isEmpty else { return head }
            return head + "：" + reasons.joined(separator: "；")
        }
    }
}

@MainActor
enum SceneRadioService {
    /// One platform's attempt: a result, nil for "searched fine, no
    /// usable playlist", or a throw for a real failure.
    typealias Fetch = @MainActor (MusicProvider, SceneRadioKind) async throws -> SceneRadioResult?

    /// Serial fastest-first across platforms: the first playable
    /// result wins and later platforms are not asked at all.
    static func start(scene: SceneRadioKind, providers: [MusicProvider],
                      fetch: Fetch = liveFetch) async throws -> SceneRadioResult {
        var reasons: [String] = []
        for provider in providers {
            try Task.checkCancellation()
            do {
                if let result = try await fetch(provider, scene), !result.tracks.isEmpty {
                    return result
                }
                reasons.append(String(localized: "\(provider.shortName)没有合适的歌单"))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                reasons.append("\(provider.shortName)：\(error.localizedDescription)")
            }
        }
        throw SceneRadioError.unavailable(scene: scene, reasons: reasons)
    }

    /// The first playlist (of the top few) whose tracks load and
    /// survive filtering. One playlist's detail failing must not
    /// abandon the whole platform — the next playlist may open
    /// fine. Failures are logged and kept: if every playlist
    /// fails, the last error is what the platform reports, not a
    /// bare "no suitable playlist". The loader is injected so the
    /// fall-through is testable without a network.
    static func firstPlayable(
        playlists: [PlaylistSummary], provider: MusicProvider,
        load: @MainActor (PlaylistSummary) async throws -> [Track]
    ) async throws -> (playlist: PlaylistSummary, tracks: [Track])? {
        var lastError: Error?
        for playlist in playlists.prefix(5) {
            do {
                let playable = BlockedContentStore.shared.filtering(
                    try await load(playlist))
                if !playable.isEmpty {
                    return (playlist, playable)
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                lastError = error
                RuntimeLog.shared.log(
                    "场景电台",
                    "\(provider.shortName)歌单 \(playlist.id) 打开失败：\(error.localizedDescription)，试下一个")
            }
        }
        if let lastError { throw lastError }
        return nil
    }

    /// The live per-platform attempt: playlist search, then the
    /// first usable playlist. Runs inside the provider's scope so
    /// detail and song-detail calls resolve on that platform without
    /// switching the listener's account.
    static func liveFetch(provider: MusicProvider, scene: SceneRadioKind) async throws -> SceneRadioResult? {
        try await MusicProviderContext.scope(provider) {
            let result = try await PlatformMusicAPI.shared.search(
                provider: provider, keyword: scene.keyword, type: .playlists, limit: 10, offset: 0)
            guard let found = try await firstPlayable(
                playlists: result.playlists ?? [], provider: provider,
                load: { playlist in
                    let detail = try await MusicAPI.playlistDetail(id: playlist.id)
                    var tracks = detail.playlist.tracks
                    if tracks.isEmpty, provider == .netease {
                        // NetEase detail can carry ids only; resolve them
                        // the same way the home playlist cards do.
                        let ids = detail.playlist.trackIds.map(\.id)
                        if !ids.isEmpty {
                            tracks = try await MusicAPI.songDetails(ids: Array(ids.prefix(500))).songs
                        }
                    }
                    return tracks
                })
            else { return nil }
            return SceneRadioResult(scene: scene, provider: provider,
                                    playlist: found.playlist, tracks: found.tracks)
        }
    }
}

/// The 场景电台 cards at the top of the 漫游 page: four scenes, one tap
/// to start. While a scene is opening the other cards wait (one start
/// at a time — two queues racing would leave the slower one to win);
/// a failure stays on the page with its reason and a retry.
struct SceneRadioSection: View {
    @EnvironmentObject private var player: PlayerService
    @State private var starting: SceneRadioKind?
    @State private var failure: (scene: SceneRadioKind, message: String)?
    @State private var startedLine: String?
    /// The in-flight start, held so leaving the page (or starting
    /// over) cancels it: an unheld task landed whenever it
    /// finished and hijacked whatever the listener had started
    /// playing in the meantime. The generation guards the landing
    /// the same way if cancellation arrives too late.
    @State private var startTask: Task<Void, Never>?
    @State private var startGeneration = 0

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.component) {
            SectionHeader(title: "场景电台",
                          subtitle: String(localized: "五平台歌单聚合，首个可用即播"),
                          largeTitle: true)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Theme.Spacing.component),
                                GridItem(.flexible(), spacing: Theme.Spacing.component)],
                      spacing: Theme.Spacing.component) {
                ForEach(SceneRadioKind.allCases) { scene in
                    sceneCard(scene)
                }
            }
            if let startedLine {
                HStack(spacing: Theme.Spacing.small) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Theme.accentText)
                    Text(startedLine)
                        .font(Theme.Typography.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .padding(.horizontal, Theme.Spacing.control)
                .padding(.vertical, Theme.Spacing.small)
                .background(Theme.Surface.wash,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                )
                .transition(.opacity)
            }
            if let failure {
                ShelfErrorRow(message: failure.message) {
                    start(failure.scene)
                }
                .padding(.horizontal, -Theme.Layout.contentInset)
            }
        }
        .animation(AppAnimation.fade, value: startedLine)
        .onDisappear {
            startGeneration += 1
            startTask?.cancel()
            startTask = nil
            starting = nil
        }
    }

    private func sceneCard(_ scene: SceneRadioKind) -> some View {
        Button {
            start(scene)
        } label: {
            HStack(spacing: Theme.Spacing.small) {
                ZStack {
                    Circle()
                        .fill(Theme.accentGradient)
                        .frame(width: 42, height: 42)
                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(Theme.Shadow.accent)
                    if starting == scene {
                        ProgressView()
                            .controlSize(.small)
                            .tint(.white)
                    } else {
                        Image(systemName: scene.icon)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                }
                VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                    Text(scene.title)
                        .font(Theme.Typography.cardTitle)
                        .tracking(-0.2)
                        .foregroundStyle(.primary)
                    Text(starting == scene ? String(localized: "正在开台…") : scene.subtitle)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accentText)
                    .frame(width: 28, height: 28)
                    .background(Theme.Surface.wash, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            }
            .padding(.horizontal, Theme.Spacing.control)
            .padding(.vertical, Theme.Spacing.component)
            .background(
                LinearGradient(colors: [Theme.accent.opacity(0.08), Theme.Surface.cardFill],
                               startPoint: .topLeading, endPoint: .bottomTrailing),
                in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .themeShadow(Theme.Shadow.cover)
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        }
        .buttonStyle(.pressable)
        .disabled(starting != nil)
        .accessibilityLabel(Text("\(scene.title)电台"))
    }

    private func start(_ scene: SceneRadioKind) {
        guard starting == nil else { return }
        starting = scene
        failure = nil
        startGeneration += 1
        let generation = startGeneration
        startTask?.cancel()
        startTask = Task { @MainActor in
            defer {
                if generation == startGeneration {
                    starting = nil
                    startTask = nil
                }
            }
            do {
                let result = try await SceneRadioService.start(
                    scene: scene, providers: PlatformOrderStore.orderedProviders())
                // A cancelled or superseded start never lands: the
                // listener has moved on and may be playing something
                // else by now.
                guard !Task.isCancelled, generation == startGeneration else { return }
                // The queue is that playlist's, so the source says so;
                // the scene itself is named in the line below.
                player.play(tracks: result.tracks, source: .playlist(result.playlist.id),
                            context: .playlist(id: result.playlist.id, name: result.playlist.name))
                startedLine = String(localized: "已开启\(scene.title)电台 · 来源：\(result.provider.name)歌单《\(result.playlist.name)》")
            } catch is CancellationError {
                return
            } catch {
                guard generation == startGeneration else { return }
                startedLine = nil
                failure = (scene, error.localizedDescription)
            }
        }
    }
}
