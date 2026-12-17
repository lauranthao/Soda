#if os(iOS)
import AVFoundation
import Foundation
import OSLog

// PlayerServiceIOS+SmartShuffle.swift — smart shuffle and same-album
// gapless hand-overs.
//
// Smart shuffle: while shuffle is on and the smart switch is on, one
// similar song is inserted after every few queue songs, so the queue
// grows as it plays. The insert is a real queue entry (visible in
// the queue page, removable, skippable); a failed fetch inserts
// nothing and playback carries on exactly as plain shuffle would.
//
// Same-album gapless reuses the AutoMix spare deck: the next album
// track is resolved and installed on the spare ahead of the seam and
// promoted the moment the current item ends, with no overlap and no
// resolve gap. AutoMix wins every seam while it is on — gapless
// never arms then (see `AlbumGaplessPlanner.isEligible`).

@MainActor
extension PlayerService {

    // MARK: - Smart shuffle eligibility

    /// Whether smart shuffle may count and insert right now. FM,
    /// 心动模式, a liked roam, a Qishui feed and the offline queue
    /// all build their next song elsewhere, so smart shuffle stands
    /// down in each of them.
    var smartShuffleActive: Bool {
        SettingsManager.shared.smartShuffleEnabled
            && shuffleEnabled
            && !isFMMode
            && !isLikedRoam
            && currentContext?.kind != .heartbeat
            && source.qishuiFeed == nil
            && !usesOfflineQueue
    }

    /// A fresh queue starts smart shuffle from zero: the inserted
    /// set, the counter and any in-flight fetch belong to the old
    /// queue. Called from `play()` before the first song starts.
    func resetSmartShuffle() {
        smartShuffleFetchGeneration += 1
        smartShuffleFetchTask?.cancel()
        smartShuffleFetchTask = nil
        smartShuffleInsertedIDs = []
        smartShuffleQueueSongsSinceInsert = 0
        smartShuffleLastCountedTrackID = nil
    }

    /// Count one started song toward the next insert. Called at the
    /// end of `startPlaying`, so every entry point counts the same
    /// way and manual skips / picks behave exactly as before — this
    /// only ever adds a song behind the current one, it never
    /// changes which song a press plays. An inserted recommendation
    /// resets the count instead of advancing it; a resume of the
    /// same song is not counted twice.
    func noteSmartShuffleTrackStarted(_ track: Track) {
        guard smartShuffleActive else { return }
        guard smartShuffleLastCountedTrackID != track.id else { return }
        smartShuffleLastCountedTrackID = track.id
        if smartShuffleInsertedIDs.contains(track.id) {
            smartShuffleQueueSongsSinceInsert = 0
            return
        }
        smartShuffleQueueSongsSinceInsert += 1
        let hasUpcoming = currentIndex >= 0 && currentIndex + 1 < shuffledQueue.count
        guard SmartShufflePlanner.insertDue(
            queueSongsSinceInsert: smartShuffleQueueSongsSinceInsert,
            hasUpcomingQueueSong: hasUpcoming)
        else { return }
        fetchSmartShuffleInsert(seed: track)
    }

    /// Fetch songs similar to the seed and insert the first usable
    /// one right after the current song. One fetch at a time. Every
    /// failure — network, an unsupported platform seed, an empty or
    /// fully blocked / already-queued result — inserts nothing,
    /// logs what happened, and leaves playback untouched; the next
    /// attempt comes after another few queue songs, never in a
    /// retry loop against a dead endpoint.
    private func fetchSmartShuffleInsert(seed: Track) {
        guard smartShuffleFetchTask == nil else { return }
        let seedID = seed.id
        smartShuffleFetchGeneration += 1
        let generation = smartShuffleFetchGeneration
        smartShuffleFetchTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.smartShuffleFetchGeneration == generation {
                    self.smartShuffleFetchTask = nil
                }
            }
            let candidates: [Track]
            do {
                candidates = try await MusicAPI.similarSongs(seed: seed, limit: 30)
            } catch {
                if !Task.isCancelled {
                    RuntimeLog.shared.log(
                        "智能随机",
                        "相似歌曲获取失败 seed=\(seedID) provider=\(seed.provider?.rawValue ?? "unknown") error=\(error.localizedDescription)，本轮不穿插")
                    self.smartShuffleQueueSongsSinceInsert = 0
                }
                return
            }
            guard !Task.isCancelled else { return }
            // The listener may have skipped, switched mode or played
            // a fresh queue while the fetch ran. Only insert into
            // the session that asked, behind the seed that asked.
            guard self.smartShuffleActive, self.currentTrack?.id == seedID else {
                // A skip is not a failure: count the next queue song
                // as the trigger again, with its own seed.
                if self.smartShuffleActive {
                    self.smartShuffleQueueSongsSinceInsert =
                        SmartShufflePlanner.queueSongsPerInsert - 1
                }
                return
            }
            // A hand-over already running owns the seam; inserting
            // behind the current song would change the song it is
            // handing over to. Skip this round the same way.
            guard self.autoMixState != .transitioning else {
                self.smartShuffleQueueSongsSinceInsert =
                    SmartShufflePlanner.queueSongsPerInsert - 1
                return
            }
            let knownIDs = Set(self.queue.map(\.id))
                .union(self.shuffledQueue.map(\.id))
                .union(self.playNextList.map(\.id))
            guard let pick = SmartShufflePlanner.pick(
                candidates: candidates, seedID: seedID, knownIDs: knownIDs,
                isBlocked: { BlockedContentStore.shared.isBlocked($0) })
            else {
                RuntimeLog.shared.log(
                    "智能随机", "相似歌曲无可用候选 seed=\(seedID)，本轮不穿插")
                self.smartShuffleQueueSongsSinceInsert = 0
                return
            }
            // The shuffled order is the one being walked: the pick
            // goes right after the current song there. The listed
            // order only gains it at the tail, so turning shuffle
            // off later does not drop a recommendation into the
            // middle of an album or playlist.
            let insertIndex = min(self.currentIndex + 1, self.shuffledQueue.count)
            self.shuffledQueue.insert(pick, at: insertIndex)
            self.queue.append(pick)
            self.smartShuffleInsertedIDs.insert(pick.id)
            self.smartShuffleQueueSongsSinceInsert = 0
            // The insert changed what plays next, so a hand-over
            // planned toward the old next song is stale. Drop it;
            // the clock tick re-plans toward the inserted song.
            if self.autoMixState == .planning
                || self.autoMixState == .planned
                || self.autoMixState == .prepared {
                self.cancelAutoMix()
            }
            RuntimeLog.shared.log(
                "智能随机",
                "穿插相似歌曲 track=\(pick.id) seed=\(seedID) source=\(String(describing: self.source))")
            self.persistState()
        }
    }

    // MARK: - Same-album gapless

    /// The next listed-order track, when a gapless hand-over may be
    /// armed for it. Listed order only: in shuffle the active queue
    /// is the shuffled one and this returns nil through the planner.
    private func albumGaplessNextTrack() -> Track? {
        // The current song must be the queue step at `currentIndex`
        // itself: a play-next song playing over the queue is not an
        // album sequence, whatever it happens to be.
        guard let current = currentTrack,
              currentIndex >= 0, currentIndex + 1 < queue.count,
              queue[currentIndex].id == current.id
        else { return nil }
        let next = queue[currentIndex + 1]
        guard AlbumGaplessPlanner.isEligible(
            current: current, next: next,
            gaplessEnabled: SettingsManager.shared.albumGaplessEnabled,
            autoMixEnabled: SettingsManager.shared.automixEnabled,
            shuffleEnabled: shuffleEnabled,
            repeatOne: repeatMode == .one,
            hasPlayNext: !playNextList.isEmpty,
            isFM: isFMMode,
            usesOfflineQueue: usesOfflineQueue,
            isLikedRoam: isLikedRoam,
            isHeartbeat: currentContext?.kind == .heartbeat)
        else { return nil }
        return next
    }

    /// Whether the armed plan is a gapless one (as opposed to an
    /// AutoMix blend). Gapless plans start at the item end, never
    /// from the clock tick.
    var albumGaplessArmed: Bool {
        guard let plan = autoMixPlan, case .gapless = plan.plan else { return false }
        return true
    }

    /// Called from the clock tick: arm a gapless hand-over for a
    /// same-album adjacent pair, and drop an armed one the moment
    /// it stops being eligible (switch turned off, shuffle turned
    /// on, a play-next item queued, AutoMix turned on…). Arming is
    /// only the plan; `maybePrepareAutoMix` loads the spare deck in
    /// its usual window before the seam, and a spare that cannot be
    /// loaded drops the plan there — the advance then resolves the
    /// next song the ordinary way, never a stall.
    func maybePlanAlbumGapless() {
        if albumGaplessArmed {
            if autoMixState == .planned || autoMixState == .prepared,
               albumGaplessNextTrack()?.id != autoMixNextTrackValue?.id
                || currentTrack?.id != autoMixPlannedForTrackID {
                cancelAutoMix()
            }
            return
        }
        guard autoMixState == .idle,
              isPlaying,
              sleepTimer.state != .endOfCurrentTrack,
              let current = currentTrack,
              let next = albumGaplessNextTrack()
        else { return }
        autoMixPlan = .plain(.gapless)
        autoMixNextTrackValue = next
        autoMixPlannedForTrackID = current.id
        autoMixState = .planned
    }

    /// At the current item's end: if a gapless spare is loaded and
    /// ready and the pair is still the queue's next step, start the
    /// spare at full volume and promote it — the seam is the item
    /// end itself, with no overlap and no resolve wait. Returns
    /// false when there is nothing to promote, and the caller
    /// advances normally. The switches are re-read here, so turning
    /// gapless off (or AutoMix on) mid-song takes effect at this
    /// seam even if the spare was already prepared.
    func promoteAlbumGaplessIfReady() -> Bool {
        guard albumGaplessArmed,
              autoMixState == .prepared,
              autoMixSpareReady,
              isPlaying,
              repeatMode != .one,
              sleepTimer.state != .endOfCurrentTrack,
              let next = autoMixNextTrackValue,
              albumGaplessNextTrack()?.id == next.id
        else { return false }
        autoMixState = .transitioning
        sparePlayer.volume = 1
        // Setting a nonzero rate starts the spare from its head.
        sparePlayer.rate = 1
        promoteSpareDeck()
        return true
    }
}
#endif
