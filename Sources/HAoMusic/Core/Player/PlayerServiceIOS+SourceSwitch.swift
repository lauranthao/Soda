#if os(iOS)
import Foundation

/// A pinned playback source (Phase 7, N15): the track a manual source
/// choice applies to, and the pin it chose. The player remembers it so
/// a retry re-asks the same pin and the picker can mark the current row.
/// A track change clears it.
struct PinnedPlaybackSource: Equatable {
    let trackID: Int
    let pin: CustomSourcePin
}

/// A manual source choice for the playing song (Phase 7, N15): one of
/// the track's own platform's tiers, or the built-in source. The
/// custom case stays for pins recorded by older builds; the picker
/// no longer offers it.
enum PlaybackSourceChoice: Equatable {
    case official(AudioQuality)
    case native
    case custom(CustomSourcePin)
    /// The downloaded/local copy on this device.
    case local
}

@MainActor
extension PlayerService {

    /// Switches the playing song to another source, in place, from the
    /// current position (Phase 7, N15). A manual switch clears the
    /// track's custom-source failure memory first — the same rule
    /// manual playback follows — and bumps the resolve generation so
    /// an in-flight resolve for the old choice can never install
    /// after this one. Returns true only when the new stream opened.
    ///
    /// Failure ownership follows the existing open-loop protocol: the
    /// custom branch sets `openingUnblockGeneration`, so the item
    /// failure callback defers to this function and the recovery here
    /// re-runs the automatic chain; the official branch has no such
    /// gate, so the failure callback owns its own recovery and this
    /// function only reports the failure.
    func switchSource(to choice: PlaybackSourceChoice) async -> Bool {
        guard let track = currentTrack else { return false }
        // A manual switch takes over from AutoMix: drop any in-flight
        // transition, boost or post-promotion glide/release first, so a
        // stale spare cannot promote onto the new stream and no glide
        // or ride keeps bending the deck the switch just opened.
        cancelAutoMix()
        await UnblockFailureMemory.shared.remove(source: .native, trackID: track.id)
        resolveGeneration += 1
        let generation = resolveGeneration
        reloadLyricsIfNeeded(generation: generation)
        attemptedUnblockSources.removeAll()
        isSwitchingAudioQuality = true
        defer {
            // A newer switch may already be running: only the latest
            // one clears the flag.
            if resolveGeneration == generation { isSwitchingAudioQuality = false }
        }
        let position = PlaybackPlatforms.clampedResumePosition(
            currentPosition: livePlaybackTime, currentDuration: duration, newDuration: track.duration)

        switch choice {
        case .official(let quality):
            // Remember the hand-picked tier so a failed switch can be
            // retried at the same tier; a track change clears it.
            manualOfficialQuality = quality
            guard let stream = await Self.officialStreamURL(track: track, quality: quality) else {
                ToastCenter.shared.show(String(localized: "官方音源暂无此音质"))
                return false
            }
            // The track may have changed while the stream resolved, or
            // a newer switch may have started: never install a stream
            // for a song that is no longer playing.
            guard currentTrack?.id == track.id, resolveGeneration == generation else { return false }
            pinnedSource = nil
            currentUnblockSourceID = nil
            unblockSource = nil
            servedQuality = stream.servedQuality?.rawValue ?? quality.rawValue
            isTrial = false
            let result = await loadResolvedURL(track, url: stream.url,
                                               durationMS: track.durationMS > 0 ? track.durationMS : nil,
                                               generation: generation, resumeAt: position,
                                               awaitsOpenOutcome: true)
            switch result {
            case .loaded:
                ToastCenter.shared.show(String(localized: "已切换到官方音源"))
                return true
            case .superseded:
                return false
            case .failed:
                servedQuality = nil
                ToastCenter.shared.show(String(localized: "切换失败"))
                return false
            }

        case .local:
            manualOfficialQuality = nil
            guard let lease = await acquireOfflineLease(
                for: track, generation: generation, anyQuality: true) else {
                ToastCenter.shared.show(String(localized: "本地没有这首歌"))
                return false
            }
            guard currentTrack?.id == track.id, resolveGeneration == generation else {
                releaseOfflineLease()
                return false
            }
            pinnedSource = nil
            currentUnblockSourceID = nil
            unblockSource = nil
            isTrial = false
            await playOfflineFile(lease, for: track, generation: generation, resumeAt: position)
            ToastCenter.shared.show(String(localized: "已切换到本地文件"))
            return true

        case .custom, .native:
            manualOfficialQuality = nil
            let pin: CustomSourcePin?
            if case .custom(let chosen) = choice {
                pin = chosen
            } else {
                pin = nil
            }
            let resolved: ResolvedAudioSource?
            if let pin {
                resolved = try? await CustomAudioSourceProvider.resolvePinned(track: track, pin: pin)
            } else {
                resolved = try? await NativeSourceProvider().resolve(track: track, quality: .hires)
            }
            guard let resolved else {
                ToastCenter.shared.show(String(localized: "该音源暂无法播放"))
                return false
            }
            // Same staleness check as the official branch: the resolve
            // ran async, and the song (or the switch) may have moved on.
            guard currentTrack?.id == track.id, resolveGeneration == generation else { return false }
            pinnedSource = pin.map { PinnedPlaybackSource(trackID: track.id, pin: $0) }
            currentUnblockSourceID = pin != nil ? .custom : .native
            unblockSource = resolved.displayName
            servedQuality = resolved.servedQuality?.rawValue
            isTrial = false
            openingUnblockGeneration = generation
            let result = await loadResolvedURL(track, url: resolved.url, durationMS: nil,
                                               generation: generation, resumeAt: position,
                                               awaitsOpenOutcome: true)
            openingUnblockGeneration = nil
            switch result {
            case .loaded:
                if pin != nil, let source = unblockSource {
                    ToastCenter.shared.show(String(localized: "已切换到第三方音源：\(source)"))
                } else {
                    ToastCenter.shared.show(String(localized: "已切换到内置音源"))
                }
                return true
            case .superseded:
                return false
            case .failed:
                pinnedSource = nil
                currentUnblockSourceID = nil
                unblockSource = nil
                servedQuality = nil
                ToastCenter.shared.show(String(localized: "切换失败"))
                resolveGeneration += 1
                let recoveryGeneration = resolveGeneration
                reloadLyricsIfNeeded(generation: recoveryGeneration)
                await resolveAndLoad(track, generation: recoveryGeneration, resumeAt: position)
                // The generation was bumped for the recovery above, so
                // the defer's `resolveGeneration == generation` check
                // can no longer fire: clear the flag here, but only if
                // no newer switch has started since the recovery began.
                if resolveGeneration == recoveryGeneration { isSwitchingAudioQuality = false }
                return false
            }
        }
    }

    /// The track's own platform's stream at exactly one tier (Phase 7,
    /// N15): no fallback to standard, no trial-only tiers. Mirrors the
    /// official branches of the resolve chain, so the picker offers
    /// exactly the tiers the player itself would serve. Returns the
    /// stream and the tier the server actually returned for it.
    static func officialStreamURL(track: Track, quality: AudioQuality) async -> (url: URL, servedQuality: AudioQuality?)? {
        // QQ: the vkey flow, straight from the songmid. A refusal
        // (VIP-only over anonymous auth) is nil, not an error — the
        // picker simply does not offer the tier.
        if let qqMid = track.qqMid, !qqMid.isEmpty {
            do {
                let resolved = try await QQMusicAPI.shared.playback(
                    songmid: qqMid, mediaMid: track.qqMediaMid,
                    quality: ProviderAudioQuality(rawValue: quality.rawValue) ?? .current)
                if let urlString = resolved.result?.url,
                   let url = track.remotePlaybackURL(urlString) {
                    return (url, resolved.result?.quality)
                }
            } catch {
                if error is CancellationError { return nil }
            }
            return nil
        }
        // KuGou / Qishui / Bodian: the platform's own endpoint.
        // Same route-by-owner scope as resolveAndLoad: the catalog
        // guard only opens for the track's own platform.
        if let song = track.platformSong, song.source != .qq, song.source != .netease {
            do {
                let platform = MusicProvider(rawValue: song.source.rawValue) ?? .netease
                let urls = try await MusicProviderContext.scope(platform) {
                    try await PlatformMusicAPI.shared.songURLs(ids: [track.id], level: quality.rawValue)
                }
                if let data = urls.first,
                   data.freeTrialInfo == nil,
                   let urlString = data.url, !urlString.isEmpty,
                   let url = track.remotePlaybackURL(urlString) {
                    return (url, data.level.flatMap(AudioQuality.init(rawValue:)) ?? quality)
                }
            } catch {
                if error is CancellationError { return nil }
            }
            return nil
        }
        // NetEase (or a legacy track with no platform handle): the
        // per-tier request, never the standard-falling-back one.
        guard track.isNetEaseResolvable else { return nil }
        do {
            guard let data = try await MusicAPI.songURLRetrying(ids: [track.id], level: quality.rawValue).first,
                  data.freeTrialInfo == nil,
                  let urlString = data.url, !urlString.isEmpty,
                  let url = track.remotePlaybackURL(urlString) else { return nil }
            return (url, data.level.flatMap(AudioQuality.init(rawValue:)) ?? quality)
        } catch {
            return nil
        }
    }
}
#endif
