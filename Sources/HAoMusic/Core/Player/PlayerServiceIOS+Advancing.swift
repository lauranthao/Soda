#if os(iOS)
import CarPlay
import Combine
import AVFoundation
import Foundation
import OSLog
import UIKit

// PlayerServiceIOS+Advancing.swift — split from PlayerServiceIOS.swift (0.3.0 Phase 10 B-leg).
// Advancing to the next track of the @MainActor PlayerService.
// Method bodies are verbatim from the original file; only access levels
// were widened from `private` to internal, so these extensions can be
// reached from the other PlayerServiceIOS+*.swift files. No behaviour changed.

@MainActor
extension PlayerService {
    // MARK: - Advancing to the next track

    func advanceToNext(userInitiated: Bool) {
        // The step is decided once by the shared plan: offline / FM /
        // play-next /
        // queue / Qishui load-more / wait / end. HAo's liked-roam,
        // similar-autoplay and drain live in the .endOfQueue case and
        // in the .queue(0) wrap intercept below — the plan itself
        // stays platform-free.
        let step = PlaybackAdvancePlan.next(
            queueCount: activeQueue.count, currentIndex: currentIndex,
            hasPlayNext: !playNextList.isEmpty, isFM: isFMMode,
            offlineHasCandidates: usesOfflineQueue && !nextCandidates().isEmpty,
            repeatMode: repeatMode, qishuiFeed: source.qishuiFeed,
            isLoadingQishuiFeed: isLoadingQishuiFeed)
        switch step {
        case .offline:
            pendingAutoAdvance = !userInitiated
            advanceOffline()
        case .personalFM:
            Task { await fmAdvance(manual: userInitiated) }
        case .playNext:
            let track = playNextList.removeFirst()
            pendingAutoAdvance = !userInitiated
            startPlaying(track, manual: userInitiated)
        case .queue(let idx):
            // Batch leg A (items 12/13): a liked-roam session reshuffles
            // and loops at a genuine tail instead of wrapping — the plan
            // reports a wrap as .queue(0), so intercept a tail wrap
            // (last track) before wrapping. A manual next at the tail
            // reshuffles too: the natural loop and the manual press
            // must agree, or the manual press replays the same order
            // from the top while the natural end reshuffles.
            if idx == 0, isLikedRoam, currentIndex == activeQueue.count - 1 {
                restartLikedRoam()
                return
            }
            currentIndex = idx
            pendingAutoAdvance = !userInitiated
            startPlaying(activeQueue[idx], manual: userInitiated)
        case .loadMoreQishui(let feed):
            loadMoreQishui(feed, userInitiated: userInitiated)
        case .endOfQueue:
            // A Qishui stream never wraps, roams or similar-autoplays
            // past its last loaded song: it just stops.
            if source.qishuiFeed != nil {
                // At the end of the queue: a manual next press
                // says so instead of stopping silently; a natural end
                // just stops (here: drain, the HAo tail state).
                if userInitiated {
                    ToastCenter.shared.show(String(localized: "已经是最后一首了"))
                } else {
                    drainAtTail()
                }
                return
            }
            // Batch leg A (items 12/13): at a tail a liked-roam session
            // reshuffles and loops, and similar-autoplay may extend the
            // queue — both on natural end, and the roam loop on a manual
            // next too, never while 心动模式 runs. A manual next at the
            // roam tail reshuffles instead of saying "already the last
            // song": the roam has no last song.
            if isLikedRoam {
                restartLikedRoam()
                return
            }
            // 心动模式 never stops at its own tail: a natural end fetches
            // a fresh intelligence batch (same seed rule as the Home
            // card) and keeps playing. A manual next press at the tail
            // still says so instead of fetching silently.
            if !userInitiated, currentContext?.kind == .heartbeat {
                continueHeartbeat()
                return
            }
            if userInitiated {
                ToastCenter.shared.show(String(localized: "已经是最后一首了"))
            } else if shouldSimilarAutoplay {
                trySimilarAutoplay()
            } else {
                drainAtTail()
            }
        case .waitForQishui, .idle:
            break
        }
    }

    /// The Qishui queue ran dry but the stream has more: pause, record the
    /// song that just ended, and load the next batch through the single-flight
    /// continuation.
    private func loadMoreQishui(_ state: QishuiFeedState, userInitiated: Bool) {
        pause()
        qishuiFeedDrained = true
        isLoadingQishuiFeed = true
        qishuiContinuation.record(currentTrack, position: progress)
        let excluded = PlaybackAdvancePlan.qishuiExclusions(
            queue: queue, playNext: playNextList, current: currentTrack)
        qishuiContinuation.load(state, excluding: excluded) { [weak self] result in
            guard let self else { return }
            self.isLoadingQishuiFeed = false
            let message: String
            switch result {
            case .success(let batch):
                self.source = self.source.withQishuiFeed(batch.state)
                let tracks = batch.tracks
                if !tracks.isEmpty {
                    self.queue.append(contentsOf: tracks)
                    if self.shuffleEnabled { self.shuffledQueue.append(contentsOf: tracks) }
                    self.advanceToNext(userInitiated: userInitiated)
                    return
                }
                message = String(localized: "汽水暂时没有新的推荐歌曲")
            case .failure(let error):
                message = error.localizedDescription
            }
            self.persistState()
            ToastCenter.shared.show(message)
        }
    }

    /// The natural-end stopped state: drain the spent item so a later
    /// play press re-resolves from the top instead of no-op playing a
    /// spent item (and opening a fresh reporting session for a song
    /// already heard whole), and reset the clock so it restarts clean.
    private func drainAtTail() {
        isPlaying = false
        progress = 0
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        NowPlayingManager.shared.updateElapsed(progress, rate: 0)
        persistState()
        // Batch leg A item 5: the queue ended — no song to show.
        endLyricOutputs()
    }

    /// Item 12: reshuffle the liked queue and restart from its new head.
    /// The seed is rebuilt from the current liked set + recent plays,
    /// so songs unliked mid-roam drop out instead of looping back in
    /// from a frozen snapshot.
    private func restartLikedRoam() {
        let liked = AccountStore.shared.likedTrackIDs
        let recentIDs = Set(LocalPlaybackHistory.shared.records.map(\.song.id))
        queue = queue.filter { liked.contains($0.id) || recentIDs.contains($0.id) }
        guard let first = queue.randomElement() else { drainAtTail(); return }
        reshuffle(keeping: first)
        currentIndex = 0
        pendingAutoAdvance = true
        startPlaying(activeQueue[0], manual: false)
    }

    /// Item 13: whether similar-autoplay may extend the queue at a
    /// natural tail — setting on, not a roam session, not 心动模式
    /// (`.heartbeat` context), and a track actually ended.
    private var shouldSimilarAutoplay: Bool {
        SettingsManager.shared.similarAutoplay
            && !isLikedRoam
            && currentContext?.kind != .heartbeat
            && currentTrack != nil
    }

    /// Leaves 心动模式 and restores the queue that was playing before
    /// it started (same track, same position). When nothing was
    /// displaced, 心动模式 just stops and the player goes quiet.
    func exitHeartbeat() {
        guard currentContext?.kind == .heartbeat else { return }
        if restoreDisplacedQueue() { return }
        currentContext = nil
        queue = []
        shuffledQueue = []
        playNextList = []
        currentIndex = -1
        source = .none
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        isPlaying = false
        persistState()
    }

    /// 心动模式 at a natural tail: fetch a fresh intelligence batch
    /// (same seed rule as the Home card and the session restore) and
    /// keep playing. On failure or an empty result, drain exactly as
    /// the old tail did — no fake extension, no crash.
    private func continueHeartbeat() {
        let endedID = currentTrack?.id
        Task {
            do {
                guard let liked = AccountStore.shared.likedSongsPlaylist,
                      let seed = AccountStore.shared.likedTrackIDs.randomElement() else {
                    if self.currentTrack?.id == endedID { self.drainAtTail() }
                    return
                }
                let candidates = try await MusicAPI.intelligenceList(songID: seed, playlistID: liked.id)
                    .filter { $0.id != endedID }
                // The user may have started something else while the
                // fetch ran — only continue if this session is still
                // a heartbeat session on the same track.
                guard !candidates.isEmpty,
                      self.currentContext?.kind == .heartbeat,
                      self.currentTrack?.id == endedID else {
                    if self.currentTrack?.id == endedID { self.drainAtTail() }
                    return
                }
                let knownIDs = Set(self.activeQueue.map(\.id))
                let fresh = candidates.filter { !knownIDs.contains($0.id) }
                guard let first = fresh.first else {
                    if self.currentTrack?.id == endedID { self.drainAtTail() }
                    return
                }
                self.queue.append(contentsOf: fresh)
                if self.shuffleEnabled { self.shuffledQueue.append(contentsOf: fresh) }
                guard let nextIndex = self.activeQueue.firstIndex(where: { $0.id == first.id }) else {
                    self.drainAtTail()
                    return
                }
                self.currentIndex = nextIndex
                self.pendingAutoAdvance = true
                self.startPlaying(self.activeQueue[nextIndex], manual: false)
            } catch {
                if self.currentTrack?.id == endedID { self.drainAtTail() }
            }
        }
    }
    /// Item 13: fetch songs similar to the track that just ended and
    /// append them to the queue, continuing into the first one. On
    /// failure or an empty result, drain exactly as the old tail did.
    /// The seed's own platform decides the similar endpoint (QQ
    /// seeds go to QQ, NetEase seeds to NetEase); a
    /// Kugou/Qishui/Bodian tail has no similar endpoint, logs, and
    /// drains — no fake extension, no crash, and no foreign id
    /// sent to the base platform.
    private func trySimilarAutoplay() {
        guard let seed = currentTrack else { drainAtTail(); return }
        let seedID = seed.id
        let knownIDs = Set(activeQueue.map(\.id))
        Task {
            do {
                let candidates = try await MusicAPI.similarSongs(seed: seed, limit: 30)
                    .filter { $0.id != seedID && !knownIDs.contains($0.id) }
                // The user may have started something else while the
                // fetch ran — only continue if this seed is still current.
                guard !candidates.isEmpty, self.currentTrack?.id == seedID else {
                    if self.currentTrack?.id == seedID { self.drainAtTail() }
                    return
                }
                self.queue.append(contentsOf: candidates)
                if self.shuffleEnabled { self.shuffledQueue.append(contentsOf: candidates) }
                guard let nextIndex = self.activeQueue.firstIndex(where: { $0.id == candidates[0].id }) else {
                    self.drainAtTail()
                    return
                }
                self.currentIndex = nextIndex
                self.pendingAutoAdvance = true
                self.startPlaying(self.activeQueue[nextIndex], manual: false)
            } catch {
                RuntimeLog.shared.log(
                    "相似续播",
                    "相似歌曲获取失败 seed=\(seedID) provider=\(seed.provider?.rawValue ?? "unknown") error=\(error.localizedDescription)，队列收尾")
                if self.currentTrack?.id == seedID { self.drainAtTail() }
            }
        }
    }

    func handleItemEnded() {
        // The outgoing deck ended mid-transition: the hand-over is done,
        // promote the spare instead of advancing.
        if autoMixState == .transitioning {
            promoteSpareDeck()
            return
        }
        // The track ended inside a countdown fade: the deadline
        // already passed, so this is the sleep stop, not an
        // advance — restore the level and land stopped instead of
        // promoting the gapless spare or starting the next song
        // only to pause it mid-fade. (The end-of-track pre-fade
        // lands in the consume branch below, which also cancels
        // the fade; gapless never arms in that mode.)
        if sleepFadeTask != nil, sleepTimer.state != .endOfCurrentTrack {
            finishPlaybackReporting(completed: true)
            cancelSleepFade()
            progress = duration
            updateLyricsCursor(at: duration)
            pause()
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
            endLyricOutputs()
            return
        }
        // Same-album gapless: the spare deck already holds the next
        // album track, loaded and ready. Promote it at this exact
        // seam instead of resolving the next song now. Anything not
        // ready or no longer eligible falls through to the ordinary
        // advance below — never a stall waiting on the spare.
        if promoteAlbumGaplessIfReady() {
            return
        }
        // A plan or a prepared spare with no transition running is stale
        // once the song ends — drop it and advance normally.
        if autoMixState != .idle {
            cancelAutoMix()
        }
        finishPlaybackReporting(completed: true)

        if sleepTimer.consumeEndOfCurrentTrack() {
            cancelSleepFade()
            progress = duration
            updateLyricsCursor(at: duration)
            pause()
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
            // The song is over and the timer stopped it: end the lyric
            // outputs (island / notification) instead of leaving them
            // showing a paused song that will never resume.
            endLyricOutputs()
            return
        }

        if !isPlaying {
            // Ended while paused: the item is spent and no further end
            // event will arrive, so converge to the tail stopped state
            // instead of leaving a dead item behind (01-F10). Draining
            // it sends the next play press down the re-resolve branch,
            // which restarts from the top (see togglePlayPause).
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
            NowPlayingManager.shared.updateElapsed(progress, rate: 0)
            persistState()
            return
        }

        if repeatMode == .one, !isFMMode {
            seek(to: 0)
            engine.play()
            isPlaying = true
            // A repeat-one replay is a new play, not a continuation:
            // the listening log already opens a new event for it
            // (beginPlaybackReporting above, after the finish at the
            // top of this function), so the play count must add one
            // too — otherwise the count and the log disagree. The
            // replay never passes through startPlaying, and the item
            // is already ready, so itemBecameReady does not fire.
            if let track = currentTrack {
                if LocalMusicStore.shared.isLocal(track.id) {
                    LocalMusicStore.shared.recordPlayed(track.id)
                }
                PlayCountStore.shared.recordPlayed(track)
                maybeAutoCache(track)
            }
            beginPlaybackReporting()
            return
        }
        advanceToNext(userInitiated: false)
    }
}
#endif
