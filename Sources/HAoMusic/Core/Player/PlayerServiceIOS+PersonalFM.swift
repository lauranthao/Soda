#if os(iOS)
import CarPlay
import Combine
import AVFoundation
import Foundation
import OSLog
import UIKit

// PlayerServiceIOS+PersonalFM.swift — split from PlayerServiceIOS.swift (0.3.0 Phase 10 B-leg).
// Personal FM (incl. Qishui scene feeds) of the @MainActor PlayerService.
// Method bodies are verbatim from the original file; only access levels
// were widened from `private` to internal, so these extensions can be
// reached from the other PlayerServiceIOS+*.swift files. No behaviour changed.

@MainActor
extension PlayerService {
    // MARK: - Personal FM (incl. Qishui scene feeds)

    func startFM() {
        guard !isFMMode || !isPlaying else { return }
        // Entering FM displaces the current queue: snapshot it first so
        // leaving FM can put the listener back where they were.
        saveDisplacedQueue()
        fmProvider = nil
        if MusicProviderContext.shared.current == .qq { PlatformMusicAPI.shared.resetQQFM() }
        qishuiFeedState = nil
        fmUpcoming = []
        recordRecent(.fm)
        // FM is a context of its own — similar
        // autoplay must never treat an FM tail as a plain queue tail
        // (FM advances through fmAdvance, but the flag is the guard).
        currentContext = .fm
        isLikedRoam = false
        isFMMode = true
        shuffleEnabled = false
        repeatMode = .off
        queue = []
        shuffledQueue = []
        playNextList = []
        currentIndex = -1
        source = .none
        Task { await fmAdvance(manual: true) }
        persistState()
    }

    /// Leaves personal FM and restores the queue that was playing
    /// before FM started (same track, same position). When nothing was
    /// displaced, FM just stops and the player goes quiet.
    func exitFM() {
        guard isFMMode else { return }
        if restoreDisplacedQueue() { return }
        isFMMode = false
        fmProvider = nil
        qishuiFeedState = nil
        fmUpcoming = []
        currentContext = nil
        queue = []
        shuffledQueue = []
        playNextList = []
        currentIndex = -1
        source = .none
        pause()
        persistState()
    }

    /// Starts a Qishui listening scene: the first feed page plays as a
    /// queue, and FM keeps pulling the next pages as the queue drains.
    func playQishuiScene(_ scene: QishuiListeningScene) {
        guard MusicProviderContext.shared.current == .qishui else { return }
        pause()
        let state = QishuiMusicAPI.shared.feedState(.scene(scene))
        // The feed fetch outlives a platform switch: re-check the ticket
        // after every await, or a scene fetched under Qishui starts
        // playing after the listener already left for another platform.
        let ticket = MusicProviderContext.shared.ticket
        Task { [weak self] in
            guard let self else { return }
            do {
                let page = try await QishuiMusicAPI.shared.feedPage(state)
                try MusicProviderContext.shared.check(ticket)
                guard !page.songs.isEmpty else {
                    ToastCenter.shared.show(String(localized: "此场景暂无推荐歌曲"))
                    return
                }
                let tracks = BlockedContentStore.shared.filtering(
                    try PlatformMusicAPI.shared.tracks(page.songs))
                try MusicProviderContext.shared.check(ticket)
                guard !tracks.isEmpty else {
                    ToastCenter.shared.show(String(localized: "此场景歌曲都在不感兴趣或屏蔽名单里"))
                    return
                }
                self.play(tracks: tracks, source: .none)
                self.qishuiFeedState = page.state
                // A Qishui scene is a Qishui FM session: the FM page's
                // provider badge must say so (Phase 4 roaming display).
                self.fmProvider = .qishui
                self.isFMMode = true
            } catch is CancellationError {
                return
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }

    func fmNext() {
        guard isFMMode else { return }
        // A double-tap on next must not drop two songs: the second tap
        // while an advance is already running is a no-op.
        guard !isFMAdvancing else { return }
        isFMAdvancing = true
        Task {
            await fmAdvance(manual: true)
            isFMAdvancing = false
        }
    }

    func fmTrash() {
        guard isFMMode, let track = currentTrack else { return }
        Task {
            await fmAdvance(manual: true)
            // Strict per-platform isolation (B1): `/radio/trash/add` is
            // NetEase-only (catalog `.fmFeedback`: QQ/Kugou nil) — a
            // foreign FM track's id must never reach it. The advance
            // already happened; there is nothing to record for a foreign
            // track, so skip silently instead of failing with a toast.
            guard track.isNetEaseResolvable else { return }
            do {
                try await MusicAPI.fmTrash(id: track.id)
            } catch {
                // A silent try? used to leave the listener believing the
                // song was marked "don't like" while the server never
                // recorded it (01-F12): say so, like toggleLike does.
                Self.resolveLog.error("FM trash failed: \(String(describing: error), privacy: .public)")
                ToastCenter.shared.show(String(localized: "标记“不喜欢”失败，请稍后重试"))
            }
        }
    }

    /// 05-F11: report an FM failure where the listener can see it. The
    /// message is published for the CarPlay FM tab (which renders it as
    /// the tab's error state) and a phone toast is only the fallback when
    /// CarPlay is not connected — never both, so the driver never gets a
    /// toast in their pocket instead of a message on the car screen, and
    /// the phone never shows a toast duplicating the tab.
    func reportFMFailure(_ message: String) {
        fmErrorMessage = message
        guard !isCarPlayConnected else { return }
        ToastCenter.shared.show(message)
    }

    /// Whether a CarPlay session is live right now.
    var isCarPlayConnected: Bool {
        UIApplication.shared.connectedScenes.contains { $0 is CPTemplateApplicationScene }
    }

    /// The next Qishui scene page through `continueFeed`: skips songs the
    /// listener already has (queue tail 200 + play-next + current) and
    /// reports what just played, instead of the bare `feedPage` that could
    /// recommend the same songs again. Returns nil when the feed says there
    /// are no more pages. Concurrent callers share one fetch.
    private func nextQishuiFMPage() async throws -> QishuiFeedPage? {
        if let task = qishuiFMPageTask { return try await task.value }
        guard let feedState = qishuiFeedState, feedState.hasMore else { return nil }
        qishuiContinuation.record(currentTrack, position: progress)
        let excluded = Set(PlaybackAdvancePlan.qishuiExclusions(queue: queue, playNext: playNextList, current: currentTrack)
            .compactMap { $0.qishuiTrackID ?? $0.platformSong?.qishui?.trackID })
        let played = qishuiContinuation.playedHistory
        let task = Task { try await QishuiMusicAPI.shared.continueFeed(feedState, excluding: excluded, played: played) }
        qishuiFMPageTask = task
        defer { qishuiFMPageTask = nil }
        return try await task.value
    }

    func fmAdvance(manual: Bool = false) async {
        if usesOfflineQueue {
            advanceOffline()
            return
        }
        // A "play next" request is not dropped by FM: the queued song
        // plays first and FM resumes after it. Without this the song
        // sits in playNextList while FM keeps pulling from its own
        // feed, and the listener's explicit request is silently lost.
        if let next = playNextList.first {
            playNextList.removeFirst()
            pendingAutoAdvance = true
            startPlaying(next, manual: manual)
            return
        }
        // A new advance starts clean; a failure below re-sets it.
        fmErrorMessage = nil
        if fmUpcoming.isEmpty {
            if qishuiFeedState != nil {
                // Qishui scene feed continues page by page, through
                // continueFeed (see nextQishuiFMPage).
                do {
                    guard let page = try await nextQishuiFMPage() else {
                        qishuiFeedState = nil
                        reportFMFailure(String(localized: "此场景暂无更多推荐"))
                        return
                    }
                    qishuiFeedState = page.state
                    fmUpcoming = BlockedContentStore.shared.filtering(
                        (try? PlatformMusicAPI.shared.tracks(page.songs)) ?? [])
                } catch {
                    // B10: a dead feed is a failure to report, not an
                    // empty scene — a cancelled fetch just ends the
                    // advance silently (the listener is still on the
                    // current song).
                    guard !(error is CancellationError) else { return }
                    qishuiFeedState = nil
                    reportFMFailure(PlaybackFailure.describe(error))
                    return
                }
                if fmUpcoming.isEmpty {
                    qishuiFeedState = nil
                    reportFMFailure(String(localized: "此场景暂无更多推荐"))
                    return
                }
            } else {
                for attempt in 0..<3 {
                    if let tracks = try? await fetchFMTracks(), !tracks.isEmpty {
                        fmUpcoming = tracks
                        break
                    }
                    if attempt == 2 {
                        reportFMFailure(String(localized: "获取私人漫游数据失败"))
                        return
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
            }
        }
        guard !fmUpcoming.isEmpty else { return }
        let track = fmUpcoming.removeFirst()
        pendingAutoAdvance = true
        startPlaying(track, manual: manual)
        if fmUpcoming.count < 1 {
            if qishuiFeedState != nil {
                do {
                    if let page = try await nextQishuiFMPage() {
                        qishuiFeedState = page.state
                        // A manual next may have joined this same fetch
                        // and already landed the page: only append songs
                        // not already waiting, or the list repeats.
                        let known = Set(fmUpcoming.map(\.id))
                        let fresh = BlockedContentStore.shared.filtering(
                                (try? PlatformMusicAPI.shared.tracks(page.songs)) ?? [])
                            .filter { !known.contains($0.id) }
                        fmUpcoming.append(contentsOf: fresh)
                    }
                } catch {
                    // B10: the refill runs in the background while the
                    // new song is already playing — a failed page only
                    // means the next advance refills then; report it so
                    // the failure is visible instead of silently empty.
                    // A cancelled refill is superseded, not a failure.
                    if !(error is CancellationError) {
                        reportFMFailure(PlaybackFailure.describe(error))
                    }
                }
            } else if let more = try? await fetchFMTracks() {
                let known = Set(fmUpcoming.map(\.id))
                fmUpcoming.append(contentsOf: more.filter { !known.contains($0.id) })
            }
        }
    }

    /// FM feed per provider: NetEase 私人漫游, QQ 雷达 / 猜你喜欢,
    /// KuGou 私人 FM, Bodian 推荐. Qishui scenes run through the feed
    /// state in fmAdvance instead of this helper.
    func fetchFMTracks() async throws -> [Track] {
        // FM roaming (Phase 4): the session's platform, not the
        // account's. Nil = the current platform (the pre-roaming
        // behaviour, unchanged).
        let provider = fmProvider ?? MusicProviderContext.shared.current
        // 漫游 is a recommendation feed: the local block list applies
        // (PlatformMusicAPI already filters its own feeds; the NetEase
        // direct call and a second pass here keep every path honest).
        if provider == .netease {
            return BlockedContentStore.shared.filtering(try await MusicAPI.personalFM())
        }
        return BlockedContentStore.shared.filtering(
            try await PlatformMusicAPI.shared.personalFM(provider: provider))
    }
}
#endif
