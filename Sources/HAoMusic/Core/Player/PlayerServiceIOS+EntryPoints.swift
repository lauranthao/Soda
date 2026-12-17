#if os(iOS)
import CarPlay
import Combine
import AVFoundation
import Foundation
import OSLog
import UIKit

// PlayerServiceIOS+EntryPoints.swift — split from PlayerServiceIOS.swift (0.3.0 Phase 10 B-leg).
// Entry points, transport, queue operations and shuffle of the @MainActor PlayerService.
// Method bodies are verbatim from the original file; only access levels
// were widened from `private` to internal, so these extensions can be
// reached from the other PlayerServiceIOS+*.swift files. No behaviour changed.

@MainActor
extension PlayerService {
    // MARK: - Entry points, transport, queue operations and shuffle

    /// - Parameter context: the place these tracks came from. Supplying it
    ///   lists that place in the Dock menu's recently played section; callers
    ///   playing an ad-hoc selection (search results, a single track) omit it.
    func play(tracks: [Track], source: PlaySource, startAt track: Track? = nil,
              context: PlayContext? = nil) {
        guard !tracks.isEmpty else { return }
        if let context { recordRecent(context) }
        // A fresh queue replaces whatever a mode displaced; the saved
        // queue is gone, not restored — except entering 心动模式, which
        // is a mode like FM: the queue it displaces is saved so leaving
        // 心动模式 can restore it (see exitHeartbeat). saveDisplacedQueue
        // only saves on first entry, so entering 心动模式 from FM does
        // not overwrite the pre-FM backup.
        if context?.kind == .heartbeat {
            saveDisplacedQueue()
        } else {
            discardDisplacedQueue()
        }
        // Batch leg A (items 12/13): an explicit play starts a fresh
        // session — it clears any roam session and records where this
        // queue came from (`.heartbeat` while 心动模式 runs).
        currentContext = context
        // Smart shuffle's inserted set and counter belong to the
        // queue being replaced, not to this one.
        resetSmartShuffle()
        isLikedRoam = false
        isFMMode = false
        fmProvider = nil
        qishuiFeedState = nil
        fmUpcoming = []
        queue = tracks
        self.source = source
        playNextList.removeAll()
        let startTrack = track ?? tracks[0]
        if shuffleEnabled {
            reshuffle(keeping: startTrack)
            currentIndex = 0
        } else {
            currentIndex = tracks.firstIndex(where: { $0.id == startTrack.id }) ?? 0
        }
        startPlaying(activeQueue[currentIndex], manual: true)
        // A fresh queue starts a fresh Qishui stream: the continuation's
        // in-flight load and played history belong to the old queue, and
        // a new queue is never drained or mid-load.
        qishuiContinuation.reset()
        qishuiFeedDrained = false
        isLoadingQishuiFeed = false
    }

    func playTrack(_ track: Track) {
        if let idx = activeQueue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = idx
            startPlaying(track, manual: true)
        } else {
            play(tracks: [track], source: .none)
        }
    }

    /// Item 12 喜爱歌曲漫游：shuffle the liked list and loop it — at a
    /// natural queue tail the session reshuffles and restarts instead of
    /// stopping. Distinct from 心动模式, which builds an intelligence
    /// list from one seed and never loops the liked list itself.
    /// The seed is liked songs mixed with recent plays (the listener's
    /// own habit), not the liked list alone — a one-song liked list
    /// would otherwise loop that single song forever.
    func startLikedRoam(tracks: [Track]) {
        guard !tracks.isEmpty else { return }
        let recent = LocalPlaybackHistory.shared.records
            .map(\.song)
            .filter { song in !tracks.contains(where: { $0.id == song.id }) }
        let seeds = tracks + recent
        shuffleEnabled = true
        play(tracks: seeds, source: .none, startAt: seeds.randomElement(), context: nil)
        isLikedRoam = true
    }

    /// Ends a liked-roam session: the queue stays as it is, but the
    /// next natural tail drains instead of reshuffling and looping.
    func stopLikedRoam() {
        isLikedRoam = false
        persistState()
    }

    /// Insert a track right after the current one.
    func addToPlayNext(_ track: Track, playNow: Bool = false) {
        // The inserted song is what plays next now; a hand-over
        // planned toward the old next song is stale. Drop it — the
        // tick re-plans only for a plain queue step, and an inserted
        // next song never gets a plan.
        cancelAutoMix()
        playNextList.append(track)
        if playNow || currentTrack == nil {
            advanceToNext(userInitiated: true)
        } else {
            ToastCenter.shared.show(String(localized: "已添加到下一首播放"))
        }
        persistState()
    }

    func togglePlayPause() {
        guard let track = currentTrack else { return }
        // A Qishui batch is loading: the tap pauses instead of racing
        // the load.
        if isLoadingQishuiFeed {
            pause()
            return
        }
        // Paused after a Qishui batch ran dry with more to give: the tap
        // retries the load instead of replaying the spent tail.
        if !isPlaying, qishuiFeedDrained, source.qishuiFeed?.hasMore == true {
            advanceToNext(userInitiated: true)
            return
        }
        if isPlaying {
            pause()
            return
        } else if engine.currentItem == nil {
            // Restored session: re-resolve the source. A track already at
            // its end (queue tail drained, or restored at the end) restarts
            // from the top instead of seeking to its last instant and
            // ending again at once.
            let resumeAt = progress >= duration - 0.5 ? 0 : progress
            startPlaying(track, resumeAt: resumeAt, manual: true)
            return
        } else {
            #if os(iOS)
            activateAudioSession()
            #endif
            engine.play()
            isPlaying = true
            beginPlaybackReporting()
        }
        NowPlayingManager.shared.updateElapsed(progress, rate: isPlaying ? 1 : 0)
        syncLyricOutputs()
    }

    /// Resumes playback directly, without toggling: the caller has
    /// already decided the target state is playing, so a state change
    /// between the decision and this call must not flip it to a pause.
    /// Listen-together applies the room's play state through here, so a
    /// remote "play" can never become a local pause.
    func resumePlayback() {
        guard let track = currentTrack, !isPlaying else { return }
        if engine.currentItem == nil {
            // Restored session: re-resolve the source. A track already at
            // its end restarts from the top instead of seeking to its last
            // instant and ending again at once.
            let resumeAt = progress >= duration - 0.5 ? 0 : progress
            startPlaying(track, resumeAt: resumeAt, manual: true)
            return
        } else {
            #if os(iOS)
            activateAudioSession()
            #endif
            engine.play()
            isPlaying = true
            beginPlaybackReporting()
        }
        NowPlayingManager.shared.updateElapsed(progress, rate: isPlaying ? 1 : 0)
        syncLyricOutputs()
    }

    // MARK: - Sleep timer fade-out

    /// The countdown reached its deadline. With fade-out on (the
    /// default) and music playing, the volume eases to silence
    /// over `SleepFade.duration` and only then pauses; paused or
    /// fade-off stops at once, exactly as before. The fade only
    /// moves the player's own level — the system volume is never
    /// touched — and the starting level is restored after the
    /// stop, so the next play sounds as it did before.
    func handleSleepDeadline() {
        guard SettingsManager.shared.sleepTimerFadeOut, isPlaying, currentTrack != nil else {
            pause()
            return
        }
        startSleepFade(duration: SleepFade.duration, endsTrack: false)
    }

    /// End-of-current-track mode: start the fade over the track's
    /// remaining seconds so silence lands on the seam. Called from
    /// the progress tick; no-ops outside the last
    /// `SleepFade.duration` seconds, while paused, or with
    /// fade-out off (the seam then stops as before).
    func maybeStartSleepFadeAtTrackEnd(at seconds: TimeInterval) {
        guard SettingsManager.shared.sleepTimerFadeOut,
              sleepTimer.state == .endOfCurrentTrack,
              isPlaying, sleepFadeTask == nil, duration > 0 else { return }
        let remaining = duration - seconds
        guard remaining > 0, remaining <= SleepFade.duration else { return }
        startSleepFade(duration: remaining, endsTrack: true)
    }

    private func startSleepFade(duration: TimeInterval, endsTrack: Bool) {
        guard sleepFadeTask == nil, isPlaying else { return }
        // A blend in flight writes deck volumes every tick and
        // would fight the fade; abandon it the way pause() does,
        // so the outgoing song fades alone.
        if autoMixState == .transitioning { cancelAutoMix() }
        let base = engine.volume
        sleepFadeBaseVolume = base
        sleepFadeEndsTrack = endsTrack
        sleepFadeTask = Task { [weak self] in
            let steps = SleepFade.steps
            for step in 1...steps {
                try? await Task.sleep(for: .seconds(duration / Double(steps)))
                guard let self, !Task.isCancelled else { return }
                engine.volume = SleepFade.level(
                    base: base, progress: Double(step) / Double(steps))
            }
            guard let self, !Task.isCancelled else { return }
            finishSleepFade()
        }
    }

    private func finishSleepFade() {
        let endsTrack = sleepFadeEndsTrack
        sleepFadeTask = nil
        sleepFadeEndsTrack = false
        if let base = sleepFadeBaseVolume {
            engine.volume = base
            sleepFadeBaseVolume = nil
        }
        if endsTrack {
            // The pre-fade reached silence at the seam: land in
            // the same stopped state the item-end path produces,
            // reporting included — the song played to its end, and
            // skipping the finish left its play unreported.
            finishPlaybackReporting(completed: true)
            _ = sleepTimer.consumeEndOfCurrentTrack()
            progress = duration
            updateLyricsCursor(at: duration)
            pause()
            engine.replaceCurrentItem(with: nil)
            releaseCurrentPlaybackResources()
            endLyricOutputs()
        } else {
            pause()
        }
    }

    /// A manual action during the fade (pause, seek, picking a
    /// song) means the listener is awake and in charge: stop
    /// fading and put the level back. The timer itself has
    /// already fired or stays armed for the track end, where the
    /// tick re-arms the pre-fade if the seek landed in its window.
    func cancelSleepFade() {
        guard sleepFadeTask != nil else { return }
        sleepFadeTask?.cancel()
        sleepFadeTask = nil
        sleepFadeEndsTrack = false
        if let base = sleepFadeBaseVolume {
            engine.volume = base
            sleepFadeBaseVolume = nil
        }
    }

    func pause() {
        cancelSleepFade()
        // Pausing during an interruption is the listener's explicit
        // decision not to resume: clear the resume flag, or the
        // interruption's `.ended` would play over their choice.
        if isInterrupted {
            wasPlayingBeforeInterruption = false
        }
        // Pausing mid-transition abandons the blend: both decks stop and
        // the outgoing song plays on alone when resumed. A prepared spare
        // (not yet transitioning) survives a pause — it is already silent.
        if autoMixState == .transitioning {
            cancelAutoMix()
        }
        // A rate glide still running after a promotion must not keep
        // setting a non-zero rate: that would resume the paused player.
        cancelRateGlide()
        engine.pause()
        isPlaying = false
        AudioSpectrum.shared.reset()
        NowPlayingManager.shared.updateElapsed(progress, rate: 0)
        persistState()
        syncLyricOutputs()
    }

    func next() {
        advanceToNext(userInitiated: true)
    }

    func previous() {
        // Within the first 3 seconds, previous replays this track
        // (the Apple Music / NetEase convention); past that it goes to
        // the previous track. At the queue start it wraps only when
        // there is another track to play.
        guard !isFMMode, !activeQueue.isEmpty else { return }
        if progress > 3 {
            seek(to: 0)
            return
        }
        var idx = currentIndex - 1
        if idx < 0 {
            guard repeatMode == .all, activeQueue.count > 1 else { return }
            idx = activeQueue.count - 1
        }
        currentIndex = idx
        startPlaying(activeQueue[idx], manual: true)
    }

    func seek(to seconds: TimeInterval, completion: (@MainActor () -> Void)? = nil) {
        cancelSleepFade()
        // A seek during a transition breaks the decks' alignment, so the
        // blend is abandoned. A seek outside a transition leaves the plan
        // alone — it is position-based, so it still holds.
        if autoMixState == .transitioning {
            cancelAutoMix()
        }
        cloudHistoryReporter.discontinuity()
        kugouReporter.willSeek(position: livePlaybackTime)
        progress = seconds
        lyricsCursor.seekRevision &+= 1
        // A seek bypasses the hold below: the new position is the truth,
        // not timer jitter — without this a small backwards seek left the
        // cursor stuck on the old line until playback crossed back into it.
        updateLyricsCursor(at: seconds, bypassingHold: true)
        // A seek jumps the progress without changing the song, line or
        // play state: force-push the Live Activity, or the island keeps
        // the pre-seek progress (its dedup would swallow the update).
        syncLiveActivity(force: true)
        // The floating window's timebase only follows song and
        // play-state changes, so a seek must force its timeline
        // (and frame) to the seek target explicitly.
        FloatingLyricsController.sharedIfCreated?.synchronizeAfterSeek()
        // No item yet (still resolving): the engine seek below is a no-op,
        // so remember the target for the install to pick up (01-F09).
        // A live item takes the seek itself and voids any stale target.
        pendingSeekPosition = engine.currentItem == nil ? seconds : nil
        engine.seek(to: CMTime(seconds: seconds, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            guard let completion else { return }
            Task { @MainActor in completion() }
        }
        NowPlayingManager.shared.updateElapsed(seconds, rate: isPlaying ? 1 : 0)
        // R4: a seek issued while a scrub is in progress must not persist
        // state. A continuous scrub (or rapid successive seeks) would
        // otherwise enqueue a full session encode per tick — the 150 ms
        // coalescing in PlaybackStateStorage only merges writes inside one
        // window, so a 2 s scrub at 10 seeks/s still costs ~10 disk
        // writes. The seek itself still moves (progress / engine / lock
        // screen above), only the write is skipped. The drag-end seek
        // persists: both scrub UIs clear `isScrubbing` before calling
        // seek (NowPlayingControlsView / PlayerBar), so the final
        // position is always saved. Deliberately NOT guarded inside
        // persistState(): pause / interruption / background checkpoint
        // must still write even mid-scrub, or a kill would lose progress.
        if !isScrubbing {
            persistState()
        }
    }

    func toggleShuffle() {
        guard !isFMMode else { return }
        // The next song changes with the order; a hand-over planned
        // toward the old next song is stale.
        cancelAutoMix()
        shuffleEnabled.toggle()
        persistState()
        guard let current = currentTrack else { return }
        if shuffleEnabled {
            reshuffle(keeping: current)
            currentIndex = 0
        } else {
            currentIndex = queue.firstIndex(where: { $0.id == current.id }) ?? 0
        }
    }

    func cycleRepeatMode() {
        guard !isFMMode else { return }
        // Repeat-one (or leaving it) changes what the seam does; a
        // hand-over planned under the old mode is stale.
        cancelAutoMix()
        repeatMode = repeatMode.next
        persistState()
    }

    /// Single-button mode cycle for the iOS minimal transport row:
    /// sequential → loop all → loop one → shuffle → sequential.
    func cyclePlaybackMode() {
        guard !isFMMode else { return }
        cancelAutoMix()
        if shuffleEnabled {
            toggleShuffle()
            repeatMode = .off
        } else {
            switch repeatMode {
            case .off:
                repeatMode = .all
            case .all:
                repeatMode = .one
            case .one:
                repeatMode = .off
                toggleShuffle()
            }
        }
        persistState()
    }

    /// Jump to a track in the upcoming list (queue panel click).
    func jumpTo(_ track: Track) {
        if let nextIdx = playNextList.firstIndex(where: { $0.id == track.id }) {
            playNextList.removeSubrange(0...nextIdx)
            startPlaying(track, manual: true)
            return
        }
        if let idx = activeQueue.firstIndex(where: { $0.id == track.id }) {
            currentIndex = idx
            startPlaying(track, manual: true)
        }
    }

    /// Removes a track from the upcoming list. Only an occurrence after
    /// the current song is removed: the first match by id may sit before
    /// the current song (a repeated song), and removing that would shift
    /// the current index so it points at the wrong song. Callers that
    /// know the row use removeUpcoming(at:matching:) instead.
    func removeFromUpcoming(_ track: Track) {
        // Removing an upcoming song can change what plays next; a
        // hand-over planned toward it is stale.
        cancelAutoMix()
        if let idx = playNextList.firstIndex(where: { $0.id == track.id }) {
            playNextList.remove(at: idx)
            persistState()
            return
        }
        guard track.id != currentTrack?.id else { return }
        // The upcoming songs live after the current index in the active
        // order (shuffled when shuffle is on, plain queue otherwise).
        let active = shuffleEnabled ? shuffledQueue : queue
        guard let activeIdx = active.firstIndex(where: { $0.id == track.id }),
              activeIdx > currentIndex else { return }
        if shuffleEnabled {
            shuffledQueue.remove(at: activeIdx)
            if let idx = queue.firstIndex(where: { $0.id == track.id }) { queue.remove(at: idx) }
        } else {
            queue.remove(at: activeIdx)
            if let idx = shuffledQueue.firstIndex(where: { $0.id == track.id }) { shuffledQueue.remove(at: idx) }
        }
        persistState()
    }

    /// Queue rows carry their occurrence, so a repeated song selects the row
    /// the listener clicked rather than its first occurrence.
    func jumpToUpcoming(at index: Int, matching trackID: Int) {
        guard let selected = upcomingCandidate(at: index, matching: trackID) else { return }
        switch selected.origin {
        case .inserted(let offset):
            playNextList.removeSubrange(0...offset)
        case .queue(let offset):
            if !playNextList.isEmpty { playNextList.removeAll() }
            currentIndex = offset
        case .fm: return
        }
        startPlaying(selected.track, manual: true)
    }

    /// Removes the row itself: a repeated song leaves the occurrence the
    /// listener chose, not its first one, so the current index stays put.
    func removeUpcoming(at index: Int, matching trackID: Int) {
        guard let selected = upcomingCandidate(at: index, matching: trackID) else { return }
        cancelAutoMix()
        switch selected.origin {
        case .inserted(let offset): playNextList.remove(at: offset)
        case .queue(let offset): removeQueueRow(at: offset, trackID: selected.track.id)
        case .fm: return
        }
        persistState()
    }

    /// The row sits after the current index in the active order; the other
    /// order drops one copy of the same song so both stay the same length.
    func removeQueueRow(at offset: Int, trackID: Int) {
        if shuffleEnabled {
            shuffledQueue.remove(at: offset)
            if let idx = queue.firstIndex(where: { $0.id == trackID }) { queue.remove(at: idx) }
        } else {
            queue.remove(at: offset)
            if let idx = shuffledQueue.firstIndex(where: { $0.id == trackID }) { shuffledQueue.remove(at: idx) }
        }
        persistState()
    }

    /// The row at `index` of `upcomingTracks`, if it still shows `trackID`.
    func upcomingCandidate(at index: Int, matching trackID: Int) -> PlaybackQueueCandidate? {
        let candidates = PlaybackQueuePlan.next(queue: activeQueue, currentIndex: currentIndex, inserted: playNextList,
                                                fm: [], isFM: false, repeatAll: false, limit: max(0, index + 1))
        guard candidates.indices.contains(index), candidates[index].track.id == trackID else { return nil }
        return candidates[index]
    }

    func reshuffle(keeping first: Track) {
        var rest = queue
        if let index = rest.firstIndex(where: { $0.id == first.id }) { rest.remove(at: index) }
        rest.shuffle()
        shuffledQueue = [first] + rest
    }
}
#endif
