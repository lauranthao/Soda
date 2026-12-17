#if os(iOS)
import CarPlay
import Combine
import AVFoundation
import Foundation
import OSLog
import UIKit

// PlayerServiceIOS+AssetInstall.swift — split from PlayerServiceIOS.swift (0.3.0 Phase 10 B-leg).
// Installing a resolved asset and handling item failure of the @MainActor PlayerService.
// Method bodies are verbatim from the original file; only access levels
// were widened from `private` to internal, so these extensions can be
// reached from the other PlayerServiceIOS+*.swift files. No behaviour changed.

@MainActor
extension PlayerService {
    // MARK: - Installing a resolved asset and handling item failure

    func loadResolvedURL(
        _ track: Track,
        url: URL,
        durationMS: Int?,
        generation: Int,
        resumeAt: TimeInterval = 0,
        awaitsOpenOutcome: Bool = false
    ) async -> ResolvedURLLoadResult {
        // The loader built below stamps its write with the current scope;
        // re-assert it here so the write lands under the account that is
        // playing now, even if the resolve ran long (03-F01).
        AudioCache.shared.setCurrentScope(accountScope: offlineAccountScope,
                                          provider: MusicProviderContext.shared.current.rawValue)
        // Skip a CDN host that just failed to connect (see CDNHost).
        let remote = CDNHost.preferred(for: url)

        var asset = AVURLAsset(url: remote)
        var resourceLoader: CachingAudioResourceLoader?
        if SettingsManager.shared.enableAudioCache, !isTrial {
            let cacheLimitMB = await SettingsManager.shared.effectiveAudioCacheSizeMB()
            guard generation == resolveGeneration else { return .superseded }
            let source: AudioCacheSource = unblockSource.map(AudioCacheSource.unblock) ?? .origin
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
                    return .superseded
                }
                let cachedAsset = AVURLAsset(url: loader.assetURL)
                loader.attach(to: cachedAsset)
                pendingAudioResourceLoader = loader
                resourceLoader = loader
                asset = cachedAsset
            } catch {
                Self.resolveLog.error("Audio source will play without caching: \(String(describing: error), privacy: .public)")
            }
        }

        return await installResolvedAsset(
            asset,
            for: track,
            generation: generation,
            durationMS: durationMS,
            remoteURL: remote,
            resourceLoader: resourceLoader,
            resumeAt: resumeAt,
            awaitsOpenOutcome: awaitsOpenOutcome
        )
    }

    func loadFallbackCache(
        for track: Track,
        generation: Int,
        allowsUnblock: Bool,
        resumeAt: TimeInterval = 0
    ) async -> Bool {
        do {
            guard let cached = try await AudioCache.shared.fallbackEntry(
                for: track.id,
                allowsUnblock: allowsUnblock,
                accountScope: offlineAccountScope,
                provider: MusicProviderContext.shared.current.rawValue
            ) else { return false }
            guard generation == resolveGeneration else { return true }
            let lease = await AudioCache.shared.retain(cached)
            guard generation == resolveGeneration else {
                releaseAudioCacheLease(lease)
                return true
            }
            servedQuality = cached.metadata.servedQuality
            if case .unblock(let source) = cached.metadata.source {
                unblockSource = source
            }
            _ = await installResolvedAsset(
                AVURLAsset(url: cached.fileURL),
                for: track,
                generation: generation,
                durationMS: nil,
                cacheLease: lease,
                resumeAt: resumeAt
            )
            return true
        } catch {
            Self.resolveLog.error("Audio cache fallback lookup failed: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    func installResolvedAsset(
        _ asset: AVURLAsset,
        for track: Track,
        generation: Int,
        durationMS: Int?,
        remoteURL: URL? = nil,
        resourceLoader: CachingAudioResourceLoader? = nil,
        cacheLease: UUID? = nil,
        offlineLease: OfflinePlaybackLease? = nil,
        resumeAt: TimeInterval = 0,
        awaitsOpenOutcome: Bool = false,
        isLocalFile: Bool = false
    ) async -> ResolvedURLLoadResult {
        // Resolve the audio track before the item goes live: an audio mix attached
        // after playback starts is silently ignored. The one tap now drives both
        // the spectrum and iOS equalizer, so local/cache/offline assets take the
        // same path as remote streams. Unsupported sources still play untouched.
        // The wait is capped at 0.5s: the spectrum needs no pre-play track
        // (streaming PCM sink) and its player starts at 0.3s buffered, so HAo's
        // tap metadata must not hold first sound hostage — a slow header fetch
        // used to cost up to 2s here. Within 0.5s the tap still attaches as
        // before; past it the track plays untapped and sound starts, keeping
        // tap-to-sound inside the ~1s budget (resolve + buffer included).
        let assetTrack = await loadAudioTrack(from: asset, timeout: 0.5)
        guard generation == resolveGeneration,
              resourceLoader.map({ pendingAudioResourceLoader === $0 }) ?? true else {
            resourceLoader?.cancel()
            if let cacheLease {
                releaseAudioCacheLease(cacheLease)
            }
            if let offlineLease { Task { try? await OfflineStore.shared.release(offlineLease) } }
            return .superseded
        }

        let item = AVPlayerItem(asset: asset)
        if let assetTrack,
           let mix = AudioSpectrum.shared.makeAudioMix(for: assetTrack) {
            item.audioMix = mix
        } else {
            AudioSpectrum.shared.markUntappable()
        }

        itemStatusObservation?.invalidate()
        let sourceID = currentUnblockSourceID
        itemStatusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            switch item.status {
            case .readyToPlay:
                Task { @MainActor in
                    self?.itemBecameReady(generation: generation)
                    // B11: the open loop may be waiting on this item —
                    // resume it. Outside the loop there is no waiter and
                    // this is a no-op.
                    self?.resumeOutcome(.loaded, generation: generation)
                }
            case .failed:
                let error = item.error
                Task { @MainActor in
                    // B11: resume the open loop's wait first — the
                    // handlers below early-return while the loop owns
                    // the failure, so this is the loop's only signal.
                    self?.resumeOutcome(.failed, generation: generation)
                    if let sourceID {
                        self?.handleUnblockItemFailure(track: track, generation: generation, sourceID: sourceID, error: error)
                    } else {
                        self?.handleItemFailure(
                            track: track,
                            generation: generation,
                            remoteURL: remoteURL,
                            durationMS: durationMS,
                            error: error,
                            isLocalFile: isLocalFile
                        )
                    }
                }
            default:
                break
            }
        }

        if let old = endObserver {
            NotificationCenter.default.removeObserver(old)
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.handleItemEnded()
            }
        }
        let previousResourceLoader = audioResourceLoader
        let previousCacheLease = audioCacheLease
        let previousOfflineLease = offlinePlaybackLease
        if resourceLoader != nil {
            pendingAudioResourceLoader = nil
        }
        audioResourceLoader = resourceLoader
        audioCacheLease = cacheLease
        offlinePlaybackLease = offlineLease
        engine.replaceCurrentItem(with: item)
        previousResourceLoader?.cancel()
        if let previousCacheLease {
            releaseAudioCacheLease(previousCacheLease)
        }
        if let previousOfflineLease { Task { try? await OfflineStore.shared.release(previousOfflineLease) } }
        // A seek made while this track was still resolving wins over the
        // resume position captured when playback started (01-F09).
        let effectiveResumeAt = pendingSeekPosition ?? resumeAt
        pendingSeekPosition = nil
        if effectiveResumeAt > 0 {
            // The item's own length when known; the published duration may
            // still belong to the previous song or be unknown.
            let length = durationMS.map { TimeInterval($0) / 1000 } ?? duration
            let time = CMTime(seconds: length > 0.1 ? min(effectiveResumeAt, length - 0.1) : effectiveResumeAt, preferredTimescale: 600)
            _ = await engine.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            guard generation == resolveGeneration else { return .superseded }
        }
        if isPlaying {
            #if os(iOS)
            activateAudioSession()
            #endif
            engine.play()
            beginPlaybackReporting()
            // The stream is in: only now may the lock screen claim
            // playback (05-F10). startPlaying reported rate 0 while
            // resolving; this lifts it once the asset is sounding.
            NowPlayingManager.shared.updateElapsed(progress, rate: 1)
        }

        if let durationMS, durationMS > 0 {
            duration = TimeInterval(durationMS) / 1000
            // Paused while resolving: the re-published metadata must not
            // claim playback either — startPlaying already reported rate 0.
            NowPlayingManager.shared.updateMetadata(for: track, duration: duration, playbackRate: isPlaying ? 1 : 0)
        }
        if awaitsOpenOutcome {
            // The caller is looping over third-party sources: it needs to
            // know whether this stream actually opened, not just that the
            // item was installed. Other callers keep the old behaviour —
            // their item's own failure callback owns the retry.
            return await waitForItemOutcome(item, generation: generation)
        }
        return .loaded
    }

    /// Waits for an installed item to become ready or fail, so the
    /// third-party loop knows whether the stream actually opened. The
    /// item's status callback resumes the wait (B11) instead of polling:
    /// a stream still undecided after 12 s reports failure, and a
    /// superseded generation ends the wait at once.
    func waitForItemOutcome(_ item: AVPlayerItem, generation: Int) async -> ResolvedURLLoadResult {
        // The item may already have decided before the wait starts (a fast
        // open): answer at once instead of waiting for a status callback
        // that will never fire again.
        switch item.status {
        case .readyToPlay: return .loaded
        case .failed: return .failed
        default: break
        }
        guard generation == resolveGeneration else { return .superseded }
        return await withCheckedContinuation { continuation in
            // A superseding startPlaying takes and resumes this before the
            // new resolve begins, so at most one waiter exists here.
            pendingOutcomeContinuation = continuation
            pendingOutcomeGeneration = generation
            // The 12 s ceiling the poll used to enforce: an undecided
            // stream reports failure so the open loop tries the next source.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(12))
                self.resumeOutcome(.failed, generation: generation)
            }
        }
    }

    /// B11: resumes the pending item-outcome wait, if it belongs to this
    /// generation. Take-and-clear first so a second status callback (or a
    /// superseding `startPlaying`) can never resume the same continuation
    /// twice.
    func resumeOutcome(_ result: ResolvedURLLoadResult, generation: Int) {
        guard pendingOutcomeGeneration == generation,
              let continuation = pendingOutcomeContinuation else { return }
        pendingOutcomeContinuation = nil
        pendingOutcomeGeneration = nil
        continuation.resume(returning: result)
    }

    func handleUnblockItemFailure(
        track: Track,
        generation: Int,
        sourceID: AudioSourceID,
        error: Error?
    ) {
        guard generation == resolveGeneration,
              currentTrack?.id == track.id,
              currentUnblockSourceID == sourceID,
              // The open loop is installing this stream right now: it owns
              // the failure, and this callback must not fire as well.
              openingUnblockGeneration != generation
        else { return }

        // The outgoing deck failed mid-transition: the hand-over is done
        // now, the same way an ended outgoing item promotes the spare —
        // retrying the outgoing song would reinstall it onto the engine
        // the spare is taking over.
        if autoMixState == .transitioning {
            promoteSpareDeck()
            return
        }

        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        // The third-party stream died mid-play: record why, then try
        // another source from where playback stopped.
        if let name = unblockSource {
            let reason = error.map(PlaybackFailure.describe) ?? String(localized: "没有返回播放地址")
            if playbackFailure == nil {
                playbackFailure = PlaybackFailure(platform: PlaybackFailure.platformName(for: track), official: nil)
            }
            playbackFailure?.note(source: name, reason: reason)
        }
        attemptedUnblockSources.insert(sourceID)
        currentUnblockSourceID = nil
        unblockSource = nil
        // The recovery chain below takes over with another source, so
        // a manual pin to the dead one must not survive: the picker
        // would keep marking it "当前", the auto-preference would treat
        // the song as already pinned, and a retry would re-ask the
        // dead pin. (A pin to a source that is still playing is never
        // cleared here — this only runs once the stream has died.)
        pinnedSource = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()
        AudioSpectrum.shared.beginPreparing()

        guard isPlaying else {
            return
        }

        let resumeAt = progress > 1 ? progress : 0
        openAnotherSource(track: track, generation: generation, error: error,
                          requiresActivePlayback: true, resumeAt: resumeAt)
    }

    /// The song is playing for real: the failure streak is over, and
    /// this is the first moment the play counts — a song that failed
    /// to resolve never reaches here, so a failed play is never
    /// counted (and the play-count auto-cache reads the real count).
    func itemBecameReady(generation: Int) {
        guard generation == resolveGeneration else { return }
        consecutiveFailures = 0
        // The real audio duration is readable now: re-judge the
        // lyrics against it (gate, vote, onset offset).
        noteAudioItemReady(generation: generation)
        if let track = currentTrack {
            if LocalMusicStore.shared.isLocal(track.id) {
                LocalMusicStore.shared.recordPlayed(track.id)
            }
            PlayCountStore.shared.recordPlayed(track)
            maybeAutoCache(track)
        }
    }

    /// An upstream stream or a cached file failed. The song gets one reload,
    /// resuming where it stopped: on the CDN twin when the host could not be
    /// reached (the caching loader already swaps hosts itself, so this covers
    /// streams that bypass it), otherwise from a freshly resolved URL, since a
    /// signature may have expired, the network changed, or the local file
    /// was bad. With no network at all, or when the reload fails for lack of
    /// one, a downloaded copy takes over; any other second failure goes to the
    /// third-party sources, then skips.
    func handleItemFailure(
        track: Track,
        generation: Int,
        remoteURL: URL?,
        durationMS: Int?,
        error: Error?,
        isLocalFile: Bool = false
    ) {
        guard generation == resolveGeneration,
              currentTrack?.id == track.id,
              currentUnblockSourceID == nil
        else { return }

        // The outgoing deck failed mid-transition: the hand-over is done
        // now, the same way an ended outgoing item promotes the spare —
        // retrying the outgoing song would reinstall it onto the engine
        // the spare is taking over (or onto the promoted new engine).
        if autoMixState == .transitioning {
            promoteSpareDeck()
            return
        }

        itemStatusObservation?.invalidate()
        itemStatusObservation = nil
        engine.replaceCurrentItem(with: nil)
        releaseCurrentPlaybackResources()

        // A local file that fails to play has no platform chain to fall
        // back to: report it and stop instead of re-resolving it through
        // the network sources (04-P1-7). The empty platform keeps the
        // toast to exactly the reason line (see PlaybackFailure.line).
        if isLocalFile {
            playbackFailure = PlaybackFailure(platform: "", official: String(localized: "本地文件无法播放或已被删除"))
            handleUnplayable()
            return
        }

        let connectivity = error.map(ConnectivityFailure.matches) ?? false

        guard itemRetryGeneration != generation else {
            // Second failure: the reload already failed once. The unified
            // switch-source entry takes it from here — offline copy when
            // the network is gone, otherwise a full re-resolve with the
            // official stream marked failed.
            let resumeAt = progress > 1 ? progress : 0
            openAnotherSource(track: track, generation: generation, error: error,
                              requiresActivePlayback: false, resumeAt: resumeAt)
            return
        }
        itemRetryGeneration = generation
        // A QQ vkey address that died mid-stream is dead for good: forget
        // it before re-resolving, or the next round hands back the same
        // dead address.
        if let qqMid = track.qqMid, !qqMid.isEmpty {
            // Only this song's entries go: other songs keep their
            // cached vkey addresses (02-F-06).
            QQMusicAPI.shared.discardPlaybackAddresses(songmid: qqMid)
        }
        let twin = remoteURL.flatMap { url in
            error.flatMap { CDNHost.failover(from: url, after: $0) }
        }
        // No network at all: the downloaded copy is the only way on.
        if twin == nil, connectivity, usesOfflineQueue {
            handleConnectivityItemFailure(track: track, generation: generation)
            return
        }
        AudioSpectrum.shared.beginPreparing()
        let resumeAt = progress > 1 ? progress : 0
        // A retry must not spin while paused: if the listener paused,
        // the reload stops here instead of re-resolving in the
        // background. The resolve below also carries
        // requiresActivePlayback so a pause mid-retry stops it too.
        guard isPlaying else { return }
        Task {
            if let twin {
                _ = await loadResolvedURL(track, url: twin, durationMS: durationMS, generation: generation, resumeAt: resumeAt)
            } else {
                await resolveAndLoad(track, generation: generation, skipsLocalCopies: remoteURL == nil, resumeAt: resumeAt, requiresActivePlayback: true)
            }
        }
    }

    func releaseAudioCacheLease(_ leaseID: UUID) {
        Task {
            do {
                try await AudioCache.shared.release(leaseID)
            } catch {
                Self.resolveLog.error("Audio cache could not release its playback lease: \(String(describing: error), privacy: .public)")
            }
        }
    }

    func releaseCurrentPlaybackResources() {
        let resourceLoader = audioResourceLoader
        let cacheLease = audioCacheLease
        audioResourceLoader = nil
        audioCacheLease = nil
        resourceLoader?.cancel()
        if let cacheLease {
            releaseAudioCacheLease(cacheLease)
        }
        releaseOfflineLease()
    }

    /// Resolves the asset's audio track, giving up after `timeout` so a slow or
    /// uncooperative source delays playback no longer than it would today.
    func loadAudioTrack(from asset: AVURLAsset, timeout: TimeInterval) async -> AVAssetTrack? {
        await withTaskGroup(of: AVAssetTrack?.self) { group in
            group.addTask {
                try? await asset.loadTracks(withMediaType: .audio).first
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}
#endif
