#if os(iOS)
import AVFoundation
import Foundation
import OSLog

// PlayerServiceIOS+AutoMix.swift — the iOS AutoMix coordinator.
//
// One player, one song at a time is the shape `PlayerService` was built
// around: `startPlaying` silences the outgoing song the moment a new one
// is chosen, and a single `engine` plays it. A hand-over breaks that
// shape in three places, and this file owns all three:
//
//  1. Planning — while the current song plays, analyze this track and the
//     next one and ask `TransitionPlanner` for a hand-over. The analysis
//     reuses the downbeat path exactly: a stored analysis first, else the
//     complete cached file (`AudioCache.fallbackEntry` + `TrackAnalyzer`).
//     A pair with no analysis falls back to a fixed crossfade, and a pair
//     that cannot be matched at all falls back to a normal song end.
//  2. Preparation — in the seconds before the seam, resolve the next song
//     and install it on a spare deck, paused and silent, at the plan's
//     `inPoint`. The spare's leases are held separately so the outgoing
//     deck's are never released early.
//  3. Execution — at the plan's `outPoint` the spare starts and a 50 ms
//     envelope task drives both decks (volume, tempo, EQ) until the
//     hand-over is done, then the spare is promoted to `engine` and the
//     old deck becomes the spare.
//
// The coordinator never silences a song, never re-resolves a URL the
// normal chain already has, and never reports a play twice: a hand-over
// that fails at any step degrades to the ordinary advance — the song
// the listener is on keeps playing and the next one starts the way it
// always has.

@MainActor
extension PlayerService {

    // MARK: - AutoMix state

    /// What the AutoMix state machine is doing right now.
    enum AutoMixState: Equatable {
        /// Nothing armed, nothing running.
        case idle
        /// Analyzing the pair and asking the planner.
        case planning
        /// A plan is armed and waiting for the preparation window.
        case planned
        /// The spare deck is loaded, paused and silent, waiting at `inPoint`.
        case prepared
        /// The envelope is running on both decks.
        case transitioning
    }

    /// Whether a hand-over is even possible for the track now playing:
    /// the switch is on, the song is playing, and the queue is not in a
    /// mode that decides the next song elsewhere (repeat-one, FM, offline).
    var autoMixArmed: Bool {
        SettingsManager.shared.automixEnabled
            && isPlaying
            && repeatMode != .one
            && !isFMMode
            && !usesOfflineQueue
            && sleepTimer.state != .endOfCurrentTrack
            && currentTrack != nil
    }

    /// The next track the queue will advance to, if the advance is a plain
    /// queue step. Three steps are not plain and never get a plan — the
    /// advance decides them elsewhere, so a hand-over toward them would
    /// complete to a song the advance never plays:
    /// - a PlayNext item (`.inserted` origin): the listener queued it to
    ///   play next by hand, not as the next queue step;
    /// - a liked-roam tail wrap: at the tail the advance reshuffles the
    ///   roam instead of wrapping to `queue[0]`;
    /// - a heartbeat context: the list is built dynamically, so the
    ///   "next" song is not a stable queue step.
    /// FM, offline and Qishui load-more steps decide the next song
    /// elsewhere, so they return nil here and the pair is never planned
    /// — the advance proceeds normally instead.
    func autoMixNextTrack() -> Track? {
        guard currentContext?.kind != .heartbeat else { return nil }
        if isLikedRoam, currentIndex == activeQueue.count - 1 { return nil }
        guard let candidate = nextCandidates().first else { return nil }
        if case .inserted = candidate.origin { return nil }
        let track = candidate.track
        guard track.id != currentTrack?.id else { return nil }
        return track
    }

    // MARK: - Planning

    /// Called from the clock observer: once per pair, while the current
    /// song is playing, kick off the analysis + planning task. A no-op
    /// when AutoMix is off, when a plan is already armed for this pair,
    /// or when there is no next track to plan toward.
    func maybePlanAutoMix() {
        guard autoMixArmed,
              autoMixState == .idle,
              let outgoing = currentTrack,
              let incoming = autoMixNextTrack(),
              autoMixPlannedForTrackID != outgoing.id
        else { return }
        autoMixState = .planning
        autoMixPlannedForTrackID = outgoing.id
        autoMixPlanningTask?.cancel()
        autoMixPlanningTask = Task { [weak self] in
            guard let self else { return }
            await self.planAutoMix(outgoing: outgoing, incoming: incoming)
        }
    }

    /// Analyze the pair and ask the planner for a hand-over. Runs on a
    /// background task; the plan is armed on the main actor when it lands.
    /// Any failure — no analysis, no match, a cancelled task — leaves the
    /// state idle, so the advance proceeds the ordinary way.
    private func planAutoMix(outgoing: Track, incoming: Track) async {
        // A superseding track voids this plan before it is even armed.
        // The planned id is cleared too, so the new pair can be planned
        // for: it is keyed by the outgoing track, and the pair that
        // changed under us is not the pair it names.
        guard autoMixState == .planning,
              currentTrack?.id == outgoing.id,
              autoMixNextTrack()?.id == incoming.id
        else {
            autoMixState = .idle
            autoMixPlannedForTrackID = nil
            return
        }

        let preferences = AutoMixPreferences.shared
        let outgoingAnalysis = await autoMixAnalysis(for: outgoing)
        let incomingAnalysis = await autoMixAnalysisWithStaging(
            for: incoming, outgoing: outgoing)
        guard !Task.isCancelled else { return }

        let planned: PlannedTransition?
        if preferences.mode == .fixed {
            // Fixed mode never asks the planner: a clock crossfade, with
            // the incoming deck starting past a quiet opening when one is
            // known.
            let inPoint = preferences.skipQuietOpening
                ? (incomingAnalysis?.introEnd ?? 0)
                : 0
            planned = fixedCrossfadePlan(
                outgoing: outgoing, incoming: incoming,
                duration: preferences.fixedDuration, inPoint: inPoint)
        } else if let outgoingAnalysis, let incomingAnalysis {
            planned = autoMixBeatMatchedPlan(
                outgoing: outgoingAnalysis, incoming: incomingAnalysis,
                preferences: preferences)
        } else {
            // One side has no analysis: fall back to the configured
            // fallback instead of guessing a beat match.
            planned = fallbackPlan(
                outgoing: outgoing, incoming: incoming,
                outgoingAnalysis: outgoingAnalysis,
                incomingAnalysis: incomingAnalysis,
                preferences: preferences)
        }

        guard !Task.isCancelled else { return }
        guard autoMixState == .planning,
              currentTrack?.id == outgoing.id,
              autoMixNextTrack()?.id == incoming.id else {
            autoMixState = .idle
            autoMixPlannedForTrackID = nil
            return
        }
        guard let planned, !matchesGapless(planned) else {
            // No hand-over for this pair: the planner said gapless, or
            // the fallback said normal. The advance proceeds as usual.
            autoMixState = .idle
            return
        }
        autoMixPlan = planned
        autoMixNextTrackValue = incoming
        autoMixState = .planned
    }

    /// A stored analysis first, else analyze the track's complete cached
    /// file — the downbeat path, verbatim. A track still streaming has no
    /// complete file yet, so this returns nil; the incoming track's
    /// staging path (`autoMixAnalysisWithStaging`) is the one that waits
    /// for or stages the file.
    private func autoMixAnalysis(for track: Track) async -> TrackAnalysis? {
        if let stored = await AnalysisStore.shared.loadAnalysis(forTrackID: track.id) {
            return stored
        }
        guard !Task.isCancelled else { return nil }
        guard let entry = try? await AudioCache.shared.fallbackEntry(
            for: track.id, allowsUnblock: true)
        else { return nil }
        guard !Task.isCancelled else { return nil }
        let analysis: TrackAnalysis
        do {
            analysis = try await TrackAnalyzer.analyzeInBackground(fileAt: entry.fileURL)
        } catch {
            return nil
        }
        guard !Task.isCancelled else { return nil }
        let source: String
        switch entry.metadata.source {
        case .origin: source = Upstream.tag
        case .unblock(let name): source = "unblock:\(name)"
        }
        await AnalysisStore.shared.storeAnalysis(
            analysis, forTrackID: track.id,
            level: entry.metadata.servedQuality ?? servedQuality ?? "standard",
            source: source)
        return analysis
    }

    // MARK: - Streaming staging

    /// The incoming track's analysis, with staging. The fast path is the
    /// same as the outgoing's — a stored analysis, or a complete file
    /// already in the cache. When neither exists, the track is still
    /// streaming, so this waits for the queue prefetcher (or the player
    /// loader) to land a complete file, and — on an unmetered network —
    /// stages the file itself when nothing else does. A track that never
    /// lands still returns nil and the pair falls back; staging is a
    /// best effort, never a block on the hand-over.
    ///
    /// The outgoing track gets no staging: it is already playing, and
    /// its file only completes when it ends. A parallel download of it
    /// would spend the same bytes twice.
    private func autoMixAnalysisWithStaging(
        for track: Track, outgoing: Track
    ) async -> TrackAnalysis? {
        if let analysis = await autoMixAnalysis(for: track) { return analysis }
        guard !Task.isCancelled else { return nil }
        guard AutoMixPreferences.shared.analyzesStreamingTracks else { return nil }
        // Wait for the prefetcher (or the player loader) to land a
        // complete file. The plan must be armed before the prepare
        // window opens, so the wait stops once the outgoing is inside it.
        if await waitForCachedFile(for: track, outgoing: outgoing),
           let analysis = await autoMixAnalysis(for: track) {
            return analysis
        }
        guard !Task.isCancelled else { return nil }
        // Nothing landed: stage the file ourselves, but only on an
        // unmetered network with the device not saving power — the same
        // gate the queue prefetcher uses. On a metered network the spare
        // still loads from the network at prepare time; the pair just
        // crossfades instead of beat-matching.
        guard QueuePrefetcher.permits(
            network: networkState,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled
        ) else { return nil }
        guard await stageTrackForAnalysis(track) else { return nil }
        guard !Task.isCancelled else { return nil }
        return await autoMixAnalysis(for: track)
    }

    /// Poll the cache for a complete file, until it appears or the
    /// outgoing track enters the prepare window. Returns true when a
    /// complete file is now cached.
    private func waitForCachedFile(
        for track: Track, outgoing: Track
    ) async -> Bool {
        let start = Date()
        while !Task.isCancelled {
            if let _ = try? await AudioCache.shared.fallbackEntry(
                for: track.id, allowsUnblock: true) {
                return true
            }
            // The plan must be armed before the prepare window (15s
            // before the outPoint, which sits near the track's end).
            // Stop waiting once the outgoing is inside 30s of its end,
            // or after 150s — a prefetch that slow is not going to land
            // in time.
            let remaining = max(duration - progress, 0)
            if remaining < 30 || Date().timeIntervalSince(start) > 150 {
                return false
            }
            try? await Task.sleep(for: .seconds(2))
        }
        return false
    }

    /// Download one track's full audio into the cache, so it can be
    /// analyzed. Mirrors the queue prefetcher's `store`: the same URL
    /// resolution (NetEase only), the same no-expensive-network request,
    /// the same cache commit. Returns true when a complete file is now
    /// cached. Skips when the player loader is already fetching this
    /// song — a second download of the same bytes helps nobody.
    private func stageTrackForAnalysis(_ track: Track) async -> Bool {
        guard !Task.isCancelled else { return false }
        let quality = SettingsManager.shared.effectiveQuality.rawValue
        // The loader's copy lands in the cache anyway; never stage a
        // song already being fetched.
        if await AudioCache.shared.hasInflightWrite(
            trackID: track.id, requestedQuality: quality) {
            return false
        }
        guard let source = try? await QueuePrefetcher.resolveSongURL(
            track: track, quality: quality) else { return false }
        guard !Task.isCancelled else { return false }
        let limitMB = await SettingsManager.shared.effectiveAudioCacheSizeMB()
        guard CachingAudioResourceLoader.canCache(
            contentLength: max(source.byteCount, 1), maximumSizeMB: limitMB
        ) else { return false }

        var urlRequest = URLRequest(url: CDNHost.preferred(for: source.url))
        urlRequest.allowsExpensiveNetworkAccess = false
        urlRequest.allowsConstrainedNetworkAccess = false
        let temporary: URL
        let response: URLResponse
        do {
            (temporary, response) = try await URLSession.shared.download(for: urlRequest)
            if let url = response.url { CDNHost.markReachable(url) }
        } catch {
            // One CDN failover, like the prefetcher.
            guard let twin = CDNHost.failover(from: source.url, after: error) else { return false }
            var retry = urlRequest
            retry.url = twin
            do {
                (temporary, response) = try await URLSession.shared.download(for: retry)
                if let url = response.url { CDNHost.markReachable(url) }
            } catch {
                return false
            }
        }
        let fileManager = FileManager.default
        var kept = false
        defer { if !kept { try? fileManager.removeItem(at: temporary) } }
        guard !Task.isCancelled else { return false }
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else { return false }
        let byteCount = Int64(
            (try? temporary.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard byteCount > 0 else { return false }
        guard CachingAudioResourceLoader.canCache(
            contentLength: byteCount, maximumSizeMB: limitMB
        ) else { return false }
        let contentType = http.mimeType ?? http.value(forHTTPHeaderField: "Content-Type")
        let sanitizedExtension = source.fileExtension.map { $0.lowercased() }.flatMap { ext -> String? in
            guard !ext.isEmpty, ext.count <= 10,
                  ext.unicodeScalars.allSatisfy(CharacterSet.alphanumerics.contains),
                  CachingAudioResourceLoader.resourceContentType(for: ext) != nil
            else { return nil }
            return ext
        }
        guard let fileExtension = sanitizedExtension
            ?? CachingAudioResourceLoader.fileExtension(
                for: source.url, contentType: contentType)
        else { return false }
        let session: AudioCacheWriteSession
        do {
            session = try await AudioCache.shared.beginWrite(
                trackID: track.id, requestedQuality: quality,
                servedQuality: source.servedQuality, source: .origin,
                fileExtension: fileExtension, maximumSizeMB: limitMB)
        } catch {
            return false
        }
        do {
            try fileManager.removeItem(at: session.partialFileURL)
            try fileManager.moveItem(at: temporary, to: session.partialFileURL)
            kept = true
        } catch {
            try? await AudioCache.shared.discard(session)
            return false
        }
        guard !Task.isCancelled else {
            try? await AudioCache.shared.discard(session)
            return false
        }
        let result: AudioCacheCommitResult
        do {
            result = try await AudioCache.shared.commitAndRetain(
                session, byteCount: byteCount, contentType: contentType)
        } catch {
            try? await AudioCache.shared.discard(session)
            return false
        }
        switch result {
        case .retained(_, let lease):
            try? await AudioCache.shared.release(lease)
            return true
        case .deferredDiscard, .rejectedForCurrentLimit:
            try? await AudioCache.shared.discard(session)
            return false
        }
    }

    /// The planner, configured from the preferences. The tempo knobs come
    /// from one dial — the widest bend the listener allows — and the
    /// confidence floor from another. The dial is written into BOTH cap
    /// pairs: with the ramp on, the planner gates on the `rampMax*`
    /// caps, not the stepped ones, so writing only the stepped caps
    /// would leave the dial unenforced. Off zeroes both pairs, so only
    /// a pair that already agrees may be beat-matched, and then at
    /// rates 1.0.
    private func autoMixBeatMatchedPlan(
        outgoing: TrackAnalysis,
        incoming: TrackAnalysis,
        preferences: AutoMixPreferences
    ) -> PlannedTransition? {
        var config = TransitionPlanner.Config.standard
        config.bpmConfidenceThreshold = preferences.minimumAnalysisConfidence
        config.preferredOverlapBars = preferences.transitionBars
        if preferences.tempoMatchingEnabled {
            let maxBend = preferences.maximumTempoAdjustmentPercent / 100
            config.maxRateDeviation = maxBend
            config.maxBPMDeltaRatio = maxBend
            config.rampMaxRateDeviation = maxBend
            config.rampMaxBPMDeltaRatio = maxBend
        } else {
            // No tempo bending: only a pair that already agrees may be
            // beat-matched, and then at rates 1.0. Anything else falls
            // through to a crossfade.
            config.maxRateDeviation = 0
            config.maxBPMDeltaRatio = 0
            config.rampMaxRateDeviation = 0
            config.rampMaxBPMDeltaRatio = 0
        }
        return TransitionPlanner.plan(
            outgoing: outgoing,
            incoming: incoming,
            stems: .none,
            config: config,
            context: .none)
    }

    /// A fixed-length crossfade: the outgoing song plays to
    /// `duration − length`, the incoming deck starts at `inPoint`.
    /// A short incoming track with a late in-point has no room for
    /// the overlap — the deck would be promoted spent — so the plan
    /// is refused and the pair advances normally.
    private func fixedCrossfadePlan(
        outgoing: Track,
        incoming: Track,
        duration length: TimeInterval,
        inPoint: TimeInterval
    ) -> PlannedTransition? {
        let start = max(inPoint, 0)
        guard outgoing.duration > length, incoming.duration > 0,
              start + length <= incoming.duration
        else { return nil }
        return .plain(.crossfade(
            duration: length,
            outPoint: outgoing.duration - length,
            inPoint: start))
    }

    /// What the fallback dial says when a pair cannot be beat-matched.
    /// `nil` means a normal song end — no plan, no crossfade.
    private func fallbackPlan(
        outgoing: Track,
        incoming: Track,
        outgoingAnalysis: TrackAnalysis?,
        incomingAnalysis: TrackAnalysis?,
        preferences: AutoMixPreferences
    ) -> PlannedTransition? {
        switch preferences.fallbackBehavior {
        case .crossfade:
            let inPoint = preferences.skipQuietOpening
                ? (incomingAnalysis?.introEnd ?? 0)
                : 0
            return fixedCrossfadePlan(
                outgoing: outgoing, incoming: incoming,
                duration: preferences.fixedDuration, inPoint: inPoint)
        case .shortCrossfade:
            let inPoint = preferences.skipQuietOpening
                ? (incomingAnalysis?.introEnd ?? 0)
                : 0
            return fixedCrossfadePlan(
                outgoing: outgoing, incoming: incoming,
                duration: 3, inPoint: inPoint)
        case .normal:
            return nil
        }
    }

    private func matchesGapless(_ planned: PlannedTransition) -> Bool {
        if case .gapless = planned.plan { return true }
        return false
    }

    // MARK: - Preparation

    /// Called from the clock observer: when a plan is armed and the seam
    /// is near, resolve the next song and install it on the spare deck.
    /// The window is the `preloadLeadTime` dial before the seam — long
    /// enough for a resolve + install + seek, short enough that the
    /// spare does not sit loaded holding a lease for a whole song.
    func maybePrepareAutoMix() {
        guard autoMixState == .planned,
              let plan = autoMixPlan,
              let next = autoMixNextTrackValue,
              let current = currentTrack,
              duration > 0
        else { return }
        let outPoint = autoMixOutPoint(of: plan)
        let lead = max(AutoMixPreferences.shared.preloadLeadTime, 5)
        // A manual mix prepares now, wherever the seam was planned.
        guard manualMixRequested
            || duration - progress <= (duration - outPoint) + lead else { return }
        guard current.id == autoMixPlannedForTrackID else { return }
        autoMixState = .prepared
        let generation = resolveGeneration
        Task { [weak self] in
            guard let self else { return }
            let ready = await self.prepareSpareDeck(
                for: next, plan: plan, generation: generation)
            guard !Task.isCancelled else { return }
            guard self.autoMixState == .prepared,
                  self.currentTrack?.id == current.id else {
                // The pair moved on while the spare was loading: drop
                // the whole hand-over, including any ramp bend already
                // on the outgoing deck, and let the advance run normally.
                self.cancelAutoMix()
                return
            }
            if !ready {
                // The spare could not be loaded: the plan is dropped
                // and the advance proceeds the ordinary way.
                self.cancelAutoMix()
            }
        }
    }

    /// The seam of a plan: where the outgoing deck stops being alone.
    private func autoMixOutPoint(of planned: PlannedTransition) -> TimeInterval {
        switch planned.plan {
        case .beatMatched(let beatMatched): return beatMatched.outPoint
        case .crossfade(_, let outPoint, _): return outPoint
        case .gapless: return duration
        }
    }

    /// The length of the overlap, in seconds of wall clock.
    private func autoMixOverlapDuration(of planned: PlannedTransition) -> TimeInterval {
        switch planned.plan {
        case .beatMatched(let beatMatched): return beatMatched.overlapDuration
        case .crossfade(let length, _, _): return length
        case .gapless: return 0
        }
    }

    // MARK: - Spare-deck preparation

    /// Resolve the next song and install it on the spare deck, paused and
    /// silent, at the plan's `inPoint`. The chain mirrors `resolveAndLoad`
    /// — local file, download lease, audio cache, pre-resolved URL, then
    /// the official chain — but installs on the spare and never touches
    /// the outgoing deck's leases or reporting. Returns false when no
    /// branch yields a playable asset, and the pair then advances
    /// normally.
    private func prepareSpareDeck(
        for track: Track, plan: PlannedTransition, generation: Int
    ) async -> Bool {
        let inPoint = autoMixInPoint(of: plan)
        let incomingRate = autoMixIncomingStartRate(of: plan)
        return await resolveSpareAsset(
            for: track, generation: generation,
            inPoint: inPoint, incomingRate: incomingRate)
    }

    /// The incoming deck's start position.
    private func autoMixInPoint(of planned: PlannedTransition) -> TimeInterval {
        switch planned.plan {
        case .beatMatched(let beatMatched): return beatMatched.inPoint
        case .crossfade(_, _, let inPoint): return inPoint
        case .gapless: return 0
        }
    }

    /// The rate the incoming deck starts at (1.0 for a plain crossfade).
    private func autoMixIncomingStartRate(of planned: PlannedTransition) -> Float {
        switch planned.plan {
        case .beatMatched(let beatMatched): return beatMatched.incomingRate
        case .crossfade: return 1
        case .gapless: return 1
        }
    }

    /// The rate the outgoing deck runs at during the overlap (1.0 for a
    /// plain crossfade).
    private func autoMixOutgoingRate(of planned: PlannedTransition) -> Float {
        switch planned.plan {
        case .beatMatched(let beatMatched): return beatMatched.outgoingRate
        case .crossfade: return 1
        case .gapless: return 1
        }
    }

    /// Walk the official chain for the spare deck and install the first
    /// playable asset. No unlock chain: its toasts and failure-memory
    /// writes belong to real playback, and a spare that cannot be loaded
    /// just means this pair advances normally.
    private func resolveSpareAsset(
        for track: Track, generation: Int,
        inPoint: TimeInterval, incomingRate: Float
    ) async -> Bool {
        let quality = SettingsManager.shared.effectiveQuality.rawValue
        let cacheEnabled = SettingsManager.shared.enableAudioCache

        if let localURL = LocalMusicStore.shared.fileURL(for: track.id) {
            return await installSpareAsset(
                AVURLAsset(url: localURL), for: track, generation: generation,
                durationMS: track.durationMS, inPoint: inPoint,
                incomingRate: incomingRate, isLocalFile: true)
        }

        if let lease = await acquireOfflineLease(for: track, generation: generation) {
            return await installSpareAsset(
                AVURLAsset(url: lease.url), for: track, generation: generation,
                durationMS: Int(lease.descriptor.duration * 1000),
                offlineLease: lease, inPoint: inPoint, incomingRate: incomingRate)
        }
        guard generation == resolveGeneration else { return false }

        if cacheEnabled {
            do {
                if let cached = try await AudioCache.shared.entry(
                    for: track.id,
                    requestedQuality: quality,
                    allowsUnblock: false,
                    accountScope: offlineAccountScope,
                    provider: MusicProviderContext.shared.current.rawValue
                ) {
                    guard generation == resolveGeneration else { return false }
                    let lease = await AudioCache.shared.retain(cached)
                    guard generation == resolveGeneration else {
                        releaseAudioCacheLease(lease)
                        return false
                    }
                    return await installSpareAsset(
                        AVURLAsset(url: cached.fileURL), for: track,
                        generation: generation, durationMS: nil,
                        cacheLease: lease, inPoint: inPoint,
                        incomingRate: incomingRate,
                        servedQuality: cached.metadata.servedQuality,
                        sourceName: {
                            if case .unblock(let name) = cached.metadata.source { return name }
                            return nil
                        }())
                }
            } catch {
                Self.resolveLog.error("AutoMix spare cache lookup failed: \(String(describing: error), privacy: .public)")
            }
        }

        if let pre = takePreresolvedURL(for: track) {
            if pre.cacheable {
                return await loadSpareURL(
                    track, url: pre.url, durationMS: pre.durationMS,
                    generation: generation, inPoint: inPoint,
                    incomingRate: incomingRate,
                    servedQuality: pre.servedQuality,
                    sourceName: pre.sourceName)
            }
            return await installSpareAsset(
                AVURLAsset(url: pre.url), for: track, generation: generation,
                durationMS: pre.durationMS, inPoint: inPoint,
                incomingRate: incomingRate,
                servedQuality: pre.servedQuality,
                sourceName: pre.sourceName)
        }

        if let pre = await preresolveOfficialURL(for: track, quality: quality) {
            guard generation == resolveGeneration else { return false }
            if pre.cacheable {
                return await loadSpareURL(
                    track, url: pre.url, durationMS: pre.durationMS,
                    generation: generation, inPoint: inPoint,
                    incomingRate: incomingRate,
                    servedQuality: pre.servedQuality,
                    sourceName: pre.sourceName)
            }
            return await installSpareAsset(
                AVURLAsset(url: pre.url), for: track, generation: generation,
                durationMS: pre.durationMS, inPoint: inPoint,
                incomingRate: incomingRate,
                servedQuality: pre.servedQuality,
                sourceName: pre.sourceName)
        }

        return false
    }

    /// The spare-deck twin of `loadResolvedURL`: build the caching
    /// loader for a remote URL and install the cached asset on the spare.
    /// `sourceName` is the INCOMING track's source (its pre-resolved
    /// entry's name, nil for an origin URL): the loader stamps its
    /// cache write with it, so the write is attributed to the track
    /// that was actually fetched — not to the outgoing track, whose
    /// `unblockSource` happens to be standing at this point.
    private func loadSpareURL(
        _ track: Track, url: URL, durationMS: Int?,
        generation: Int, inPoint: TimeInterval, incomingRate: Float,
        servedQuality: String? = nil,
        sourceName: String? = nil
    ) async -> Bool {
        AudioCache.shared.setCurrentScope(accountScope: offlineAccountScope,
                                          provider: MusicProviderContext.shared.current.rawValue)
        let remote = CDNHost.preferred(for: url)
        var asset = AVURLAsset(url: remote)
        var resourceLoader: CachingAudioResourceLoader?
        if SettingsManager.shared.enableAudioCache, !isTrial {
            let cacheLimitMB = await SettingsManager.shared.effectiveAudioCacheSizeMB()
            guard generation == resolveGeneration else { return false }
            let source: AudioCacheSource = sourceName.map(AudioCacheSource.unblock) ?? .origin
            do {
                let loader = try CachingAudioResourceLoader(
                    remoteURL: remote,
                    trackID: track.id,
                    requestedQuality: SettingsManager.shared.effectiveQuality.rawValue,
                    servedQuality: servedQuality,
                    source: source,
                    maximumCacheSizeMB: cacheLimitMB
                )
                guard generation == resolveGeneration else {
                    loader.cancel()
                    return false
                }
                let cachedAsset = AVURLAsset(url: loader.assetURL)
                loader.attach(to: cachedAsset)
                resourceLoader = loader
                asset = cachedAsset
            } catch {
                Self.resolveLog.error("AutoMix spare will play without caching: \(String(describing: error), privacy: .public)")
            }
        }
        return await installSpareAsset(
            asset, for: track, generation: generation,
            durationMS: durationMS, remoteURL: remote,
            resourceLoader: resourceLoader, inPoint: inPoint,
            incomingRate: incomingRate, servedQuality: servedQuality,
            sourceName: sourceName)
    }

    /// The spare-deck twin of `installResolvedAsset`: build the item, tap
    /// it with the spare deck's own audio mix, and install it on the
    /// spare player — paused, silent, at `inPoint`. Nothing here touches
    /// the outgoing deck's item, leases, reporting, or Now Playing.
    private func installSpareAsset(
        _ asset: AVURLAsset,
        for track: Track,
        generation: Int,
        durationMS: Int?,
        remoteURL: URL? = nil,
        resourceLoader: CachingAudioResourceLoader? = nil,
        cacheLease: UUID? = nil,
        offlineLease: OfflinePlaybackLease? = nil,
        inPoint: TimeInterval,
        incomingRate: Float,
        servedQuality: String? = nil,
        sourceName: String? = nil,
        isLocalFile: Bool = false
    ) async -> Bool {
        let assetTrack = await loadAudioTrack(from: asset, timeout: 0.5)
        guard generation == resolveGeneration else {
            resourceLoader?.cancel()
            if let cacheLease { releaseAudioCacheLease(cacheLease) }
            if let offlineLease { Task { try? await OfflineStore.shared.release(offlineLease) } }
            return false
        }

        let item = AVPlayerItem(asset: asset)
        if let assetTrack,
           let mix = AudioSpectrum.shared.makeDeckAudioMix(for: assetTrack) {
            item.audioMix = mix
            autoMixSpareHasTap = true
        } else {
            // No tap on this deck: the ride cannot go through the tap's
            // flat gain, so the envelope falls back to the fader for it
            // (a cut fits; a lift above unity is lost — see the tick).
            autoMixSpareHasTap = false
        }
        // Tempo bends must not shift pitch: the deck runs bent only while
        // its rate differs from 1.0, and the pitch stays put.
        item.audioTimePitchAlgorithm = .timeDomain

        autoMixSpareStatusObservation?.invalidate()
        autoMixSpareStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            guard let self else { return }
            if item.status == .readyToPlay {
                Task { @MainActor in
                    self.autoMixSpareReady = true
                }
            } else if item.status == .failed {
                Task { @MainActor in
                    // A spare that cannot play is not a playback failure:
                    // the pair advances normally and no toast is shown.
                    self.autoMixSpareReady = false
                    self.cancelAutoMix()
                }
            }
        }

        if let old = autoMixSpareEndObserver {
            NotificationCenter.default.removeObserver(old)
        }
        autoMixSpareEndObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleItemEnded()
            }
        }

        autoMixSpareResourceLoader?.cancel()
        if let lease = autoMixSpareCacheLease { releaseAudioCacheLease(lease) }
        if let lease = autoMixSpareOfflineLease { Task { try? await OfflineStore.shared.release(lease) } }
        autoMixSpareResourceLoader = resourceLoader
        autoMixSpareCacheLease = cacheLease
        autoMixSpareOfflineLease = offlineLease
        autoMixSpareItem = item
        autoMixSpareReady = false
        autoMixSpareServedQuality = servedQuality
        autoMixSpareUnblockSource = sourceName

        sparePlayer.replaceCurrentItem(with: item)
        sparePlayer.volume = 0
        sparePlayer.rate = 0
        if inPoint > 0 {
            let time = CMTime(seconds: inPoint, preferredTimescale: 600)
            _ = await sparePlayer.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            guard generation == resolveGeneration else { return false }
        }
        // The seek above lands the deck at `inPoint`; the rate is set
        // when the transition starts, so the deck waits silent until then.
        sparePlayer.pause()
        return true
    }

    /// Drop the spare deck: stop it, clear its item, and release its
    /// loader and leases. The outgoing deck is untouched.
    func discardSpareDeck() {
        autoMixEnvelopeTask?.cancel()
        autoMixEnvelopeTask = nil
        autoMixRateGlideTask?.cancel()
        autoMixRateGlideTask = nil
        autoMixSpareStatusObservation?.invalidate()
        autoMixSpareStatusObservation = nil
        if let old = autoMixSpareEndObserver {
            NotificationCenter.default.removeObserver(old)
            autoMixSpareEndObserver = nil
        }
        sparePlayer.pause()
        sparePlayer.replaceCurrentItem(with: nil)
        sparePlayer.volume = 1
        sparePlayer.rate = 1
        autoMixSpareItem = nil
        autoMixSpareReady = false
        autoMixSpareHasTap = false
        autoMixSpareUnblockSource = nil
        autoMixSpareResourceLoader?.cancel()
        autoMixSpareResourceLoader = nil
        if let lease = autoMixSpareCacheLease {
            releaseAudioCacheLease(lease)
            autoMixSpareCacheLease = nil
        }
        if let lease = autoMixSpareOfflineLease {
            Task { try? await OfflineStore.shared.release(lease) }
            autoMixSpareOfflineLease = nil
        }
        autoMixSpareServedQuality = nil
        AudioSpectrum.shared.setDeckAutoMixGains(low: 0, mid: 0, high: 0)
        AudioSpectrum.shared.clearDeckAutoMixEQ()
    }

    // MARK: - Execution

    /// Called from the clock observer: when the spare is ready and the
    /// outgoing deck reaches the seam, start the transition. The tick is
    /// 0.2 s, so the start may land up to 0.2 s late — the envelope reads
    /// progress from the decks' real positions, so a late start only
    /// shortens the overlap slightly, never misaligns it.
    func maybeStartAutoMix() {
        // A gapless plan has no overlap to start: its spare deck is
        // promoted at the item end (`promoteAlbumGaplessIfReady`),
        // not from the clock tick.
        guard !albumGaplessArmed else { return }
        guard autoMixState == .prepared,
              var plan = autoMixPlan,
              autoMixSpareReady,
              let current = currentTrack,
              current.id == autoMixPlannedForTrackID
        else { return }
        // Last check before the seam: the switch is still on and
        // the spare still holds the song the queue will actually
        // advance to. Queue edits and the switch cancel the plan
        // where they happen; this catches anything that changed
        // the next song without going through those entries, so a
        // stale hand-over never starts.
        guard SettingsManager.shared.automixEnabled || manualMixRequested,
              let plannedNext = autoMixNextTrackValue,
              autoMixNextTrack()?.id == plannedNext.id
        else {
            cancelAutoMix()
            return
        }
        if manualMixRequested {
            // The blend starts when the spare is ready, not when the
            // button was tapped: re-anchor the seam to now so the
            // envelope runs its full length from here.
            if case .crossfade(let length, _, let inPoint) = plan.plan {
                plan = .plain(.crossfade(
                    duration: length, outPoint: livePlaybackTime, inPoint: inPoint))
                autoMixPlan = plan
            }
            manualMixRequested = false
        } else {
            let outPoint = autoMixOutPoint(of: plan)
            guard livePlaybackTime >= outPoint else { return }
        }
        // The outgoing deck bends too, so its pitch must hold as well.
        engine.currentItem?.audioTimePitchAlgorithm = .timeDomain
        autoMixState = .transitioning
        autoMixLastProgress = 0
        let outgoingRate = autoMixOutgoingRate(of: plan)
        let incomingRate = autoMixIncomingStartRate(of: plan)
        // Setting a nonzero rate starts playback at that rate — the
        // spare deck comes in already bent, no step at 1.0 first.
        sparePlayer.rate = incomingRate
        autoMixEnvelopeTask?.cancel()
        autoMixEnvelopeTask = Task { [weak self] in
            guard let self else { return }
            await self.autoMixEnvelopeLoop(
                plan: plan, outgoingRate: outgoingRate,
                incomingRate: incomingRate)
        }
    }

    /// The 50 ms envelope task: read both decks' real positions, work
    /// out where in the overlap they are, and apply the three curves.
    /// Progress is position-based and monotonic — a deck that runs bent
    /// is measured in the seconds it actually plays, and progress never
    /// walks backward if a position sample jitters.
    private func autoMixEnvelopeLoop(
        plan: PlannedTransition,
        outgoingRate: Float,
        incomingRate: Float
    ) async {
        let preferences = AutoMixPreferences.shared
        let outPoint = autoMixOutPoint(of: plan)
        let inPoint = autoMixInPoint(of: plan)
        let overlap = autoMixOverlapDuration(of: plan)
        let startWall = ContinuousClock.now
        while !Task.isCancelled {
            let outgoingPos = engine.currentTime().seconds
            let incomingPos = sparePlayer.currentTime().seconds
            guard outgoingPos.isFinite, incomingPos.isFinite else { break }
            let outgoingConsumed = max(outgoingPos - outPoint, 0)
            let incomingConsumed = max(incomingPos - inPoint, 0)
            let outgoingProgress = AutoMixEnvelopes.progress(
                forContentDuration: outgoingConsumed,
                wallClockDuration: overlap,
                startRate: Double(outgoingRate), endRate: 1)
            let incomingProgress = AutoMixEnvelopes.progress(
                forContentDuration: incomingConsumed,
                wallClockDuration: overlap,
                startRate: Double(incomingRate), endRate: 1)
            var progress = min(outgoingProgress, incomingProgress)
            progress = max(progress, autoMixLastProgress)
            progress = min(progress, 1)
            autoMixLastProgress = progress

            let (outGain, inGain) = AutoMixEnvelopes.fadeGains(
                at: progress, curve: preferences.fadeCurve)
            engine.volume = outGain
            // The ride trims the incoming deck for the whole overlap.
            // It rides the tap's flat gain, not the fader: the fader
            // cannot exceed 1.0, so a positive ride through it would be
            // clamped away, and a negative one would stick past the
            // hand-over. The tap gain carries both directions and is
            // released back to unity after promotion (see
            // `startRideRelease`).
            if autoMixSpareHasTap {
                sparePlayer.volume = inGain
                AudioSpectrum.shared.setDeckAutoMixGainDB(Float(plan.rideDB))
            } else {
                // No tap on this deck, so the fader is the only gain
                // stage: a cut fits, but a lift cannot exceed 1.0 and
                // is lost here. The release below still walks the
                // fader back to unity for the cut that did apply.
                let ride = Float(pow(10, plan.rideDB / 20))
                sparePlayer.volume = min(max(inGain * ride, 0), 1)
            }
            engine.rate = AutoMixEnvelopes.tempoRate(
                at: progress, startRate: Double(outgoingRate), endRate: 1)
            sparePlayer.rate = AutoMixEnvelopes.tempoRate(
                at: progress, startRate: Double(incomingRate), endRate: 1)
            let eq = AutoMixEnvelopes.equalizerAdjustments(at: progress)
            AudioSpectrum.shared.setMainAutoMixGains(
                low: eq.outgoing.low, mid: eq.outgoing.mid, high: eq.outgoing.high)
            AudioSpectrum.shared.setDeckAutoMixGains(
                low: eq.incoming.low, mid: eq.incoming.mid, high: eq.incoming.high)

            if progress >= 1 {
                self.promoteSpareDeck()
                return
            }
            // A deck that stalls mid-transition must not hang the hand-over
            // forever: past the overlap plus a margin, promote anyway.
            if startWall.duration(to: .now) > .seconds(overlap + 5) {
                self.promoteSpareDeck()
                return
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    // MARK: - Promotion

    /// The hand-over is done: the spare deck becomes `engine` and the old
    /// deck becomes the spare. Everything that hangs off the player — the
    /// clock observer, the status observation, the lock screen — moves to
    /// the new engine, and the new track is adopted the way `startPlaying`
    /// adopts one (reporting, play count, lyrics, Now Playing, persist),
    /// minus the resolve the spare already did.
    func promoteSpareDeck() {
        guard autoMixState == .transitioning,
              let plan = autoMixPlan,
              let next = autoMixNextTrackValue,
              currentTrack != nil
        else {
            cancelAutoMix()
            return
        }
        autoMixEnvelopeTask?.cancel()
        autoMixEnvelopeTask = nil

        // Any retry still in flight for the outgoing song is now stale:
        // bumping the generation makes its install a no-op instead of
        // landing the old song on the promoted engine.
        resolveGeneration += 1

        // The outgoing song's reporting ends here, not at its item end —
        // the item never ends, it is faded out and discarded.
        finishPlaybackReporting(completed: true)

        let oldEngine = engine
        engine = sparePlayer
        sparePlayer = oldEngine

        // The observers and the lock screen hang off a player, not off the
        // service, so they move to the new engine.
        installPlayerObservers(previousEngine: oldEngine)
        NowPlayingManager.shared.attach(to: self, avPlayer: engine)

        // The old deck is now the spare: stop it and clear its item. Its
        // tap state is the deck's, so the main deck's tap state becomes
        // the one the spare was using.
        sparePlayer.pause()
        sparePlayer.replaceCurrentItem(with: nil)
        sparePlayer.volume = 1
        sparePlayer.rate = 1
        AudioSpectrum.shared.promoteDeckTapState()
        AudioSpectrum.shared.setMainAutoMixGains(low: 0, mid: 0, high: 0)

        // The spare's end observer is now the main item's end observer.
        if let old = endObserver {
            NotificationCenter.default.removeObserver(old)
        }
        endObserver = autoMixSpareEndObserver
        autoMixSpareEndObserver = nil
        itemStatusObservation?.invalidate()
        itemStatusObservation = autoMixSpareStatusObservation
        autoMixSpareStatusObservation = nil

        // Adopt the new track.
        currentTrack = next
        if let index = activeQueue.firstIndex(where: { $0.id == next.id }) {
            currentIndex = index
        }
        if let playNextIndex = playNextList.firstIndex(where: { $0.id == next.id }) {
            playNextList.remove(at: playNextIndex)
        }
        duration = next.duration
        progress = engine.currentTime().seconds
        servedQuality = autoMixSpareServedQuality
        // The spare's source is the incoming track's own: its
        // pre-resolved entry (or cache entry) named it, and the
        // reporting that follows must read the track that is now
        // playing, not the one that just left. The unlock chain never
        // runs for a spare, so its source id stays nil.
        unblockSource = autoMixSpareUnblockSource
        autoMixSpareUnblockSource = nil
        currentUnblockSourceID = nil
        isResolving = false
        isPlaying = true
        lyrics = nil
        resetLyricAlignment()
        lyricsCursor.activeIndex = nil
        lastLyricsCursorTime = 0
        PlayCountStore.shared.recordPlayed(next)
        if LocalMusicStore.shared.isLocal(next.id) {
            LocalMusicStore.shared.recordPlayed(next.id)
        }
        // The observation carried over from the spare only knows how to
        // drop a hand-over; on the main deck a mid-track failure must
        // enter the normal retry chain instead of waiting for the
        // stall watchdog. Re-hang the install-time failure handling.
        if let item = engine.currentItem {
            let generation = resolveGeneration
            let remoteURL = (item.asset as? AVURLAsset)?.url
            let isLocalFile = LocalMusicStore.shared.isLocal(next.id)
            itemStatusObservation?.invalidate()
            itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
                guard item.status == .failed else { return }
                let error = item.error
                Task { @MainActor in
                    self?.handleItemFailure(
                        track: next,
                        generation: generation,
                        remoteURL: remoteURL,
                        durationMS: nil,
                        error: error,
                        isLocalFile: isLocalFile
                    )
                }
            }
        }
        maybeAutoCache(next)
        beginPlaybackReporting()
        NowPlayingManager.shared.updateMetadata(for: next, duration: next.duration, playbackRate: 1)
        NowPlayingManager.shared.updateElapsed(progress, rate: 1)
        syncLyricOutputs()
        persistState()

        // The spare's leases are now the main deck's; the outgoing
        // deck's are released, the same way a normal install releases
        // the previous track's — its loader cancelled, its cache lease
        // released, its offline lease released. Dropping them without
        // this would pin the outgoing's cache entry and leave its
        // network requests running.
        let previousResourceLoader = audioResourceLoader
        let previousCacheLease = audioCacheLease
        let previousOfflineLease = offlinePlaybackLease
        audioResourceLoader = autoMixSpareResourceLoader
        autoMixSpareResourceLoader = nil
        audioCacheLease = autoMixSpareCacheLease
        autoMixSpareCacheLease = nil
        offlinePlaybackLease = autoMixSpareOfflineLease
        autoMixSpareOfflineLease = nil
        previousResourceLoader?.cancel()
        if let previousCacheLease {
            releaseAudioCacheLease(previousCacheLease)
        }
        if let previousOfflineLease { Task { try? await OfflineStore.shared.release(previousOfflineLease) } }
        autoMixSpareItem = nil
        autoMixSpareReady = false

        autoMixPlan = nil
        autoMixNextTrackValue = nil
        manualMixRequested = false
        autoMixState = .idle
        autoMixPlannedForTrackID = nil

        // The ride releases after the hand-over, on its own slope: a
        // lift walks back down slowly, a cut climbs back faster, and
        // neither is left stuck on the new engine. With a tap the ride
        // lives in the tap's flat gain and the fader is already at
        // unity, so the fader is completed here; without a tap the
        // fader itself holds the ride and the release walks it home.
        // (On the stall path the overlap never finished, so completing
        // the fader here may step the level — the alternative is a deck
        // left quiet for the whole song.)
        let spareHasTap = autoMixSpareHasTap
        autoMixSpareHasTap = false
        if spareHasTap {
            engine.volume = 1
        }
        startRideRelease(rideDB: plan.rideDB, trackID: next.id, viaTap: spareHasTap)

        // The incoming deck arrives bent; let it back to unity over the
        // plan's release, so the next song does not start off-pitch.
        // The envelope already glided the rate to 1.0 by the end of the
        // overlap, so the glide starts from the deck's CURRENT rate and
        // is skipped entirely when it is already there — starting it
        // from `incomingRate` would step the rate back up to the bend
        // and glide down again.
        if case .beatMatched(let beatMatched) = plan.plan {
            let release = max(beatMatched.rampReleaseSeconds, 0)
            let currentRate = engine.rate
            if abs(currentRate - 1) > 0.002, release > 0 {
                autoMixRateGlideTask?.cancel()
                autoMixRateGlideTask = nil
                autoMixRateGlideTask = Task { [weak self] in
                    guard let self else { return }
                    await self.glideRateBackToUnity(from: currentRate, over: release,
                                                    generation: self.resolveGeneration)
                }
            } else {
                engine.rate = 1
            }
        } else {
            engine.rate = 1
        }

        // Lyrics for the new song. The incoming item is already
        // installed and ready, so report its real duration for the
        // lyric gate directly instead of waiting on a status change.
        let generation = resolveGeneration
        noteAudioItemReady(generation: generation)
        Task {
            await loadLyrics(for: next, generation: generation)
        }
        // Plan the next pair.
        maybePlanAutoMix()
    }

    /// Glide a deck's rate back to 1.0 over `seconds`, in 20 steps. A
    /// straight step from a bent rate would sag the pitch audibly.
    /// Clears the task slot on a clean finish, so the tick can tell a
    /// finished glide from one a pause stopped mid-flight. A cancelled
    /// glide leaves the slot to its canceller. The generation guard
    /// stops the glide when a manual source switch (or a new track)
    /// bumps the generation mid-glide, so it never bends the rate of
    /// a stream it was not started for.
    private func glideRateBackToUnity(from startRate: Float, over seconds: TimeInterval,
                                      generation: Int) async {
        let steps = 20
        for step in 1...steps {
            guard !Task.isCancelled, generation == resolveGeneration else { return }
            let fraction = Float(step) / Float(steps)
            engine.rate = startRate + (1 - startRate) * fraction
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000 / Double(steps))))
        }
        guard !Task.isCancelled, generation == resolveGeneration else { return }
        engine.rate = 1
        autoMixRateGlideTask = nil
    }

    // MARK: - Tempo-ramp lead-in

    /// The tempo-ramp lead-in, on the clock tick: while a beat-matched
    /// plan is armed or prepared, glide the OUTGOING deck's rate from
    /// 1.0 to its matched rate over the plan's lead, finishing one
    /// segment handoff (0.5 s) before the out point — so the deck
    /// arrives at the seam already at its matched rate instead of
    /// stepping onto it there. Anchored on the deck's own source
    /// position, so a pause or a seek re-reads the rate from where
    /// the deck actually is; the envelope takes over at the seam.
    /// A crossfade plan has no ramp and is left alone.
    func maybeRampOutgoingRate() {
        // A rate set on a paused player resumes it — only bend a
        // deck that is actually playing. And never fight a
        // post-promotion glide that still owns the rate: it finishes
        // within 3 s of the track's start, long before any ramp
        // window opens, and the hook takes over on the next tick.
        guard isPlaying,
              autoMixRateGlideTask == nil,
              autoMixState == .planned || autoMixState == .prepared,
              let plan = autoMixPlan,
              case .beatMatched(let beatMatched) = plan.plan,
              beatMatched.rampLeadSeconds > 0,
              abs(beatMatched.outgoingRate - 1) > 0.0005
        else { return }
        let outPoint = beatMatched.outPoint
        let handoff: TimeInterval = 0.5
        let end = outPoint - handoff
        let start = end - beatMatched.rampLeadSeconds
        let position = livePlaybackTime
        guard position >= start else {
            // Before the window — or seeked back before it — the deck
            // runs at unity.
            engine.rate = 1
            return
        }
        // The deck bends, so its pitch must hold from the first ramp
        // tick — not only from the seam, where the transition sets it.
        engine.currentItem?.audioTimePitchAlgorithm = .timeDomain
        engine.rate = AutoMixEnvelopes.rampRate(
            at: position, start: start, end: end, target: beatMatched.outgoingRate)
    }

    // MARK: - Gain-ride release

    /// Stop a post-promotion rate glide: its task is cancelled so it
    /// cannot set a non-zero rate on a paused player — that would
    /// resume playback. No restart is needed on resume: pausing zeroes
    /// the rate and playing restores 1.0, so the deck is already at the
    /// glide's destination when playback comes back. Called from pause
    /// and from the interruption handler, which silences the player the
    /// same way.
    func cancelRateGlide() {
        autoMixRateGlideTask?.cancel()
        autoMixRateGlideTask = nil
    }

    /// Let the hand-over's gain ride go after promotion, on its own
    /// slope, while the state machine is already idle. `rideDB` is the
    /// ride the overlap held; `viaTap` says whether it lives in the
    /// tap's flat gain (the promoted deck has a tap) or in the fader
    /// (no tap — only a cut could apply there). The release is
    /// time-based, not playback-based: it keeps walking while paused,
    /// which is inaudible, and any track change cancels it outright.
    private func startRideRelease(rideDB: Double, trackID: Int, viaTap: Bool) {
        autoMixRideReleaseTask?.cancel()
        autoMixRideReleaseTask = nil
        let startDB: Double
        if viaTap {
            guard rideDB != 0 else { return }
            startDB = rideDB
        } else {
            // No tap: the fader itself holds the ride (and, on the stall
            // path, an unfinished crossfade). Read the level off it.
            startDB = 20 * log10(max(Double(engine.volume), 0.001))
            guard startDB < -0.05 else { return }
        }
        // Generation guard (with the track-id check below): a manual
        // source switch bumps the generation, so a release left over
        // from the hand-over stops instead of walking the gain of the
        // new stream on the same track.
        let generation = resolveGeneration
        autoMixRideReleaseTask = Task { [weak self] in
            guard let self else { return }
            let start = Date()
            while !Task.isCancelled {
                guard self.currentTrack?.id == trackID,
                      generation == self.resolveGeneration,
                      self.engine.currentItem != nil
                else { return }
                let remaining = AutoMixEnvelopes.rideReleaseDB(
                    ride: startDB, elapsed: Date().timeIntervalSince(start))
                self.applyRideReleaseDB(remaining, viaTap: viaTap)
                if remaining == 0 { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
            guard !Task.isCancelled else { return }
            self.applyRideReleaseDB(0, viaTap: viaTap)
            self.autoMixRideReleaseTask = nil
        }
    }

    /// Apply one step of the ride release: through the tap's flat gain
    /// when the deck has one, through the fader when it does not. A
    /// lift has no fader path — the fader cannot exceed 1.0 — so a
    /// positive ride without a tap was never applied and there is
    /// nothing to release; only the cut walks home.
    private func applyRideReleaseDB(_ db: Double, viaTap: Bool) {
        if viaTap {
            AudioSpectrum.shared.setMainAutoMixGainDB(Float(db))
        } else if db < 0 {
            engine.volume = Float(pow(10, db / 20))
        } else {
            // No tap and the ride is home (or was never applied): the
            // fader is at unity.
            engine.volume = 1
        }
    }

    // MARK: - Cancel

    /// Drop everything AutoMix is doing and restore the single-deck
    /// state: the outgoing song plays on, the spare is discarded, and
    /// the advance proceeds the ordinary way. Called from pause, seek,
    /// next/previous, manual play, and interruption. The volume is
    /// always returned to unity — a volume write never resumes
    /// playback. The rate is returned only while playing: setting a
    /// non-zero rate on a paused player would resume it, so a paused
    /// hand-over leaves the rate at 0 and the next `play()` restores
    /// 1.0. The only things that ever bend either one are the ramp,
    /// the envelope and the post-promotion glide and release, and all
    /// of them belong to the hand-over being dropped. A tap gain a
    /// cancelled ride release leaves behind is returned the same way.
    /// What a manual-mix tap did, for the menu's feedback.
    enum ManualMixResult: Equatable {
        /// The blend is running.
        case started
        /// The next song is loading on the spare deck; the blend
        /// starts the moment it is ready.
        case preparing
        /// No hand-over is possible right now (paused, no plain
        /// next track, already blending, song nearly over).
        case unavailable
    }

    /// Mix into the next song now, at the listener's tap — the
    /// playlist DJ move. Works whether or not AutoMix is on: the
    /// plan is a fixed crossfade of the configured length from the
    /// current position, prepared immediately on the spare deck.
    /// An already-prepared spare (AutoMix or gapless had it loaded)
    /// starts at once from its prepared in-point. Anything that
    /// makes the pair unplannable — repeat-one, FM, a play-next
    /// item, the queue tail — reports `.unavailable` and changes
    /// nothing; the ordinary advance still owns the seam.
    func manualMixToNext() -> ManualMixResult {
        guard isPlaying, autoMixState != .transitioning,
              repeatMode != .one, !isFMMode, !usesOfflineQueue,
              sleepTimer.state != .endOfCurrentTrack,
              let current = currentTrack,
              let next = autoMixNextTrack(),
              duration > 0
        else { return .unavailable }
        let remaining = duration - livePlaybackTime
        guard remaining > 2 else { return .unavailable }

        var length = min(max(AutoMixPreferences.shared.fixedDuration, 3), 12)
        length = min(length, remaining - 0.5)
        if next.duration > 0 { length = min(length, next.duration) }
        guard length >= 2 else { return .unavailable }

        // A prepared spare already sits at its plan's in-point;
        // keep it when the overlap still fits inside the next song.
        var inPoint: TimeInterval = 0
        if autoMixState == .prepared, let plan = autoMixPlan {
            let preparedInPoint = autoMixInPoint(of: plan)
            if next.duration <= 0 || preparedInPoint + length <= next.duration {
                inPoint = preparedInPoint
            } else {
                length = max(2, next.duration - preparedInPoint)
                inPoint = preparedInPoint
            }
        }

        autoMixPlanningTask?.cancel()
        autoMixPlanningTask = nil
        autoMixPlan = .plain(.crossfade(
            duration: length, outPoint: livePlaybackTime, inPoint: inPoint))
        autoMixNextTrackValue = next
        autoMixPlannedForTrackID = current.id
        manualMixRequested = true

        if autoMixState == .prepared {
            if autoMixSpareReady {
                maybeStartAutoMix()
                return autoMixState == .transitioning ? .started : .preparing
            }
            return .preparing
        }
        autoMixState = .planned
        maybePrepareAutoMix()
        return .preparing
    }

    func cancelAutoMix() {
        autoMixPlanningTask?.cancel()
        autoMixPlanningTask = nil
        autoMixEnvelopeTask?.cancel()
        autoMixEnvelopeTask = nil
        autoMixRateGlideTask?.cancel()
        autoMixRateGlideTask = nil
        autoMixRideReleaseTask?.cancel()
        autoMixRideReleaseTask = nil
        discardSpareDeck()
        AudioSpectrum.shared.setMainAutoMixGains(low: 0, mid: 0, high: 0)
        AudioSpectrum.shared.setMainAutoMixGainDB(0)
        engine.volume = 1
        if isPlaying {
            engine.rate = 1
        }
        autoMixPlan = nil
        autoMixNextTrackValue = nil
        manualMixRequested = false
        autoMixState = .idle
        autoMixPlannedForTrackID = nil
        autoMixLastProgress = 0
    }
}
#endif
