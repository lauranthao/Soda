#if os(iOS)
import CarPlay
import Combine
import AVFoundation
import Foundation
import OSLog
import UIKit

// PlayerServiceIOS+Lyrics.swift — split from PlayerServiceIOS.swift (0.3.0 Phase 10 B-leg).
// Lyrics (cursor + loading) of the @MainActor PlayerService.
// Method bodies are verbatim from the original file; only access levels
// were widened from `private` to internal, so these extensions can be
// reached from the other PlayerServiceIOS+*.swift files. No behaviour changed.

@MainActor
extension PlayerService {
    // MARK: - Lyrics (cursor + loading)

    /// Recomputes the current lyric line, publishing only on a change.
    /// The cursor reads the lyric clock — live time plus
    /// `lyricTimeOffset` — the same clock the karaoke wipe reads
    /// (`lyricPlaybackTime`), so the two never drift apart.
    ///
    /// The periodic observer's time jitters by a few tens of milliseconds,
    /// and a line boundary crossed on jitter alone used to flip the
    /// highlight back and forth. A one-line step backwards is therefore held
    /// unless the clock itself jumped backwards with it — a real seek — or
    /// the jump spans more than one line. This is a hold, not a re-anchored
    /// clock: there is no slew here, and a backwards seek smaller than the
    /// threshold only shows the earlier line once playback crosses back
    /// into it. The hold is only for the 0.2 s timer's jitter: a seek
    /// passes `bypassingHold`, because the seek target is the truth.
    func updateLyricsCursor(at seconds: TimeInterval, bypassingHold: Bool = false) {
        let index = lyrics?.activeIndex(at: seconds + lyricTimeOffset)
        defer { lastLyricsCursorTime = seconds }
        if !bypassingHold, let index, let current = lyricsCursor.activeIndex, index == current - 1,
           seconds > lastLyricsCursorTime - 0.5 {
            return
        }
        if index != lyricsCursor.activeIndex {
            lyricsCursor.activeIndex = index
            // The line changed — push it to the
            // Live Activity and the notification (both deduped there;
            // progress ticks do not push).
            syncLyricOutputs()
        }
    }

    /// Push the current line to every lyric
    /// output (Live Activity + notification lyrics + the lock-screen
    /// Now Playing title). Called on line change, track change, and
    /// play-state change.
    func syncLyricOutputs() {
        syncWidgetSnapshot()
        syncLiveActivity()
        syncNotificationLyrics()
        syncNowPlayingLyric()
    }

    /// End every lyric output (queue drained).
    func endLyricOutputs() {
        endLiveActivity()
        removeLyricsNotification()
    }

    /// Push the current song + line + play state
    /// to the lyrics Live Activity (iOS 16.2+; no-op below that, or
    /// when the setting is off — the controller decides). The next
    /// line rides along for the expanded island's "下一句".
    func syncLiveActivity(force: Bool = false) {
        if #available(iOS 16.2, *) {
            let (line, next) = lyricLines()
            LyricsLiveActivityController.shared.sync(
                track: currentTrack, lyricLine: line, isPlaying: isPlaying,
                progress: progress, duration: duration, nextLyric: next, force: force)
        }
    }

    /// The active lyric line ("") and the line after it (nil when
    /// there is none — end of the lyrics, or no lyrics at all).
    /// 小组件快照带当前歌词行与下一行：歌词行切换时
    /// syncLyricOutputs 调用本方法更新；系统刷新频率受限，
    /// 小组件歌词可能慢几秒，如实如此。
    func syncWidgetSnapshot(force: Bool = false) {
        let (line, next) = lyricLines()
        let platform: String?
        if let song = currentTrack?.platformSong {
            platform = MusicProvider(rawValue: song.source.rawValue)?.shortName
        } else if let mid = currentTrack?.qqMid, !mid.isEmpty {
            platform = MusicProvider.qq.shortName
        } else {
            platform = currentTrack == nil ? nil : MusicProvider.netease.shortName
        }
        WidgetBridge.publish(track: currentTrack, isPlaying: isPlaying,
                             lyricLine: line.isEmpty ? nil : line,
                             nextLyric: next,
                             progress: progress,
                             duration: duration > 0 ? duration : currentTrack?.duration,
                             quality: servedQuality, platform: platform,
                             cues: widgetCues(), force: force)
    }

    /// 后续歌词行的时间线：从当前行往后排 40 行，触发时刻
    /// 按当前进度推算。小组件到点自动切行，不靠逐行 reload。
    /// 暂停时不排（时刻会漂），恢复播放重新发布。
    private func widgetCues() -> [WidgetBridge.Snapshot.Cue]? {
        guard isPlaying, let lines = lyrics?.lines,
              let active = lyricsCursor.activeIndex,
              lines.indices.contains(active) else { return nil }
        let now = Date()
        var cues: [WidgetBridge.Snapshot.Cue] = []
        for index in active..<min(lines.count, active + 40) {
            let delta = lines[index].time - lyricTimeOffset - progress
            let next = lines.indices.contains(index + 1)
                ? lines[index + 1].displayText : nil
            cues.append(WidgetBridge.Snapshot.Cue(
                line: lines[index].displayText, next: next,
                fireAt: now.addingTimeInterval(max(delta, 0)),
                progress: max(progress + delta, 0)))
        }
        return cues.isEmpty ? nil : cues
    }

    private func lyricLines() -> (line: String, next: String?) {
        guard let activeIndex = lyricsCursor.activeIndex,
              let lines = lyrics?.lines,
              lines.indices.contains(activeIndex) else { return ("", nil) }
        let next = lines.indices.contains(activeIndex + 1) ? lines[activeIndex + 1].displayText : nil
        return (lines[activeIndex].displayText, next)
    }

    /// Lock-screen lyrics (2026-12-06, chen: 锁屏和灵动岛还是不显示歌词):
    /// the lock screen's Now Playing title is the current lyric
    /// (NowPlayingManager.updateCurrentLyric). Same single toggle as
    /// the island — Settings "锁屏与灵动岛显示歌词" promises both.
    private func syncNowPlayingLyric() {
        guard let track = currentTrack else { return }
        // Switch off: write the song title back over the lyric
        // title. Returning early here left the last lyric line as
        // the lock-screen title until the next track.
        guard SettingsManager.shared.liveActivityLyrics else {
            NowPlayingManager.shared.updateCurrentLyric(nil, for: track)
            return
        }
        let (line, _) = lyricLines()
        NowPlayingManager.shared.updateCurrentLyric(line.isEmpty ? nil : line, for: track)
    }

    /// End the Live Activity (queue drained).
    func endLiveActivity() {
        if #available(iOS 16.2, *) {
            LyricsLiveActivityController.shared.end()
        }
    }

    /// Push the current line to the notification
    /// (background only; the controller decides).
    func syncNotificationLyrics() {
        let line: String
        if let activeIndex = lyricsCursor.activeIndex,
           let lines = lyrics?.lines, lines.indices.contains(activeIndex) {
            line = lines[activeIndex].displayText
        } else {
            line = ""
        }
        LyricsNotificationController.shared.sync(
            track: currentTrack, lyricLine: line, isPlaying: isPlaying)
    }

    /// Remove the lyric notification.
    func removeLyricsNotification() {
        LyricsNotificationController.shared.remove()
    }

    /// A generation bump (source switch, recovery) voids an in-flight
    /// lyrics load; if no lyrics landed yet, restart the load under
    /// the new generation instead of leaving the skeleton up. When
    /// lyrics did land, the new audio may be a different recording:
    /// re-run the vote and gate against its real duration once the
    /// item reports ready (`noteAudioItemReady`).
    func reloadLyricsIfNeeded(generation: Int) {
        guard lyrics == nil, let track = currentTrack else { return }
        Task { await loadLyrics(for: track, generation: generation) }
    }

    /// Clear every alignment input for a new track (or no track):
    /// candidates, measured duration and offset all belong to the
    /// outgoing song and must never judge the incoming one.
    func resetLyricAlignment() {
        lyricCandidates = []
        actualAudioDuration = nil
        appliedLyricSource = nil
        autoLyricOffset = 0
        lyricOnsetKey = nil
        lyricVoteMismatched = false
        lyricWinnerWordTimed = false
        lyricGateNormal = true
        lyricOnsetTask?.cancel()
        lyricOnsetTask = nil
    }

    /// The alignment identity of the showing lyrics: song + audio
    /// source + lyric source + duration. The onset offset cache and
    /// the recognition timeline cache share it, so a repeat play of
    /// the same recording with the same lyric sheet aligns from the
    /// first frame, and any change re-measures.
    private func lyricAlignmentKey(for track: Track) -> String {
        let audioSource = unblockSource ?? Self.ownLyricSource(for: track).rawValue
        let durationKey = Int((actualAudioDuration ?? track.duration).rounded())
        return "\(track.id)|\(audioSource)|\(appliedLyricSource?.rawValue ?? "?")|\(durationKey)"
    }

    /// The installed item is ready: read the audio's real duration
    /// from its asset and re-judge the lyrics against it. This is
    /// the measurement the duration gate and the vote were waiting
    /// for; playback never waits on it.
    func noteAudioItemReady(generation: Int) {
        guard generation == resolveGeneration,
              let item = engine.currentItem,
              let track = currentTrack else { return }
        Task { [weak self] in
            guard let self else { return }
            let duration = try? await item.asset.load(.duration)
            guard generation == self.resolveGeneration,
                  self.currentTrack?.id == track.id,
                  self.engine.currentItem === item,
                  let seconds = duration?.seconds,
                  seconds.isFinite, seconds > 0 else { return }
            self.actualAudioDuration = seconds
            // Always re-judge on item ready, not only on a duration
            // change: a source switch to a same-length different
            // recording keeps the duration and changes everything
            // else. Re-applying is idempotent when nothing changed
            // (the onset key guards re-measurement).
            if !self.lyricCandidates.isEmpty {
                self.applyBestLyrics(for: track, generation: generation)
            }
        }
    }

    /// Lyrics load, automatic alignment edition. Cached lyrics show
    /// at once; then every applicable source is fetched in parallel
    /// — TTML, the track's own platform, and same-song matches from
    /// NetEase / QQ / KuGou — and the vote (`LyricsAlignment.best`)
    /// picks by duration fit against the real audio, then measured
    /// word timing, then source quality. No source wins by arriving
    /// first or by being tried first. A failed fetch is logged and
    /// simply absent from the vote; the rest still decide. Playback
    /// is never blocked on any of this.
    func loadLyrics(for track: Track, generation: Int) async {
        // A song imported on this device has no lyrics page on any service:
        // mark it as having no lyrics so the UI shows nothing instead of
        // waiting on a load that will never come.
        if LocalMusicStore.shared.isLocal(track.id) {
            lyrics = ParsedLyrics()
            return
        }
        if let saved = await OfflineMetadataStore.shared.lyrics(trackID: track.id, scope: DownloadManager.scope) {
            guard generation == resolveGeneration else { return }
            let parsed = LyricsParser.parse(saved)
            if !parsed.lines.isEmpty || parsed.isInstrumental {
                lyricCandidates = [LyricCandidate(
                    source: .cache, lyrics: parsed,
                    nominalDuration: track.duration,
                    hasWordTiming: !(saved.yrc?.lyric ?? "").isEmpty)]
                applyBestLyrics(for: track, generation: generation)
            }
        }
        // Offline with nothing cached: no fetch is possible. Only mark
        // empty when nothing was cached above; cached lyrics stay.
        guard !usesOfflineQueue else {
            if lyrics == nil { lyrics = ParsedLyrics() }
            return
        }

        let reference = actualAudioDuration ?? track.duration
        let ownSource = Self.ownLyricSource(for: track)
        var fetched: [LyricCandidate] = []
        await withTaskGroup(of: LyricCandidate?.self) { group in
            group.addTask { await Self.ttmlCandidate(for: track) }
            group.addTask { await Self.ownCandidate(for: track, source: ownSource) }
            if ownSource != .netease {
                group.addTask {
                    await Self.neteaseMatchCandidate(for: track, reference: reference)
                }
            }
            if ownSource != .qq {
                group.addTask {
                    await Self.qqMatchCandidate(for: track, reference: reference)
                }
            }
            if track.platformSong?.source != .kugou {
                group.addTask {
                    await Self.kugouMatchCandidate(for: track, reference: reference)
                }
            }
            for await candidate in group {
                if let candidate { fetched.append(candidate) }
            }
        }
        guard generation == resolveGeneration,
              currentTrack?.id == track.id else { return }
        // The cache candidate is provisional only: its source and
        // nominal duration were not persisted, so letting it vote
        // let a stale cross-platform sheet beat the track's own
        // lyrics forever. Any network candidate replaces it.
        lyricCandidates = fetched.isEmpty
            ? lyricCandidates.filter { $0.source == .cache } : fetched
        if lyricCandidates.isEmpty {
            if lyrics == nil { lyrics = ParsedLyrics() }
            Self.resolveLog.notice(
                "Lyrics for \(track.id, privacy: .public): no source answered")
            return
        }
        applyBestLyrics(for: track, generation: generation)
    }

    /// Which catalog the track itself belongs to, for lyrics.
    private static func ownLyricSource(for track: Track) -> LyricSourceKind {
        if let qqMid = track.qqMid, !qqMid.isEmpty { return .qq }
        if let song = track.platformSong,
           song.source != .qq, song.source != .netease {
            return .platform
        }
        return .netease
    }

    /// Judge the candidates against the real audio duration (the
    /// catalog duration until the item reports), show the winner —
    /// scaled when the gate says the recording is the same song at a
    /// different length — and start the vocal-onset measurement.
    func applyBestLyrics(for track: Track, generation: Int) {
        guard generation == resolveGeneration,
              currentTrack?.id == track.id else { return }
        let reference = actualAudioDuration ?? track.duration
        guard let winner = LyricsAlignment.best(
            of: lyricCandidates, referenceDuration: reference) else {
            if lyrics == nil { lyrics = ParsedLyrics() }
            return
        }
        var aligned = winner.lyrics
        var gateNote = "normal"
        lyricVoteMismatched = false
        lyricGateNormal = true
        lyricWinnerWordTimed = winner.hasWordTiming
        if let actual = actualAudioDuration, winner.nominalDuration > 0 {
            switch LyricsAlignment.gate(
                actualDuration: actual, nominalDuration: winner.nominalDuration) {
            case .normal:
                break
            case .scaled(let factor):
                // No scaling on duration evidence alone: a total
                // length difference is usually intro/outro, and
                // scaling turned aligned lyrics into progressive
                // drift. The onset offset and recognition pass
                // align against the audio itself instead.
                gateNote = "duration differs, unscaled \(factor)"
                lyricGateNormal = false
            case .mismatched:
                gateNote = "mismatched, unscaled"
                lyricGateNormal = false
                lyricVoteMismatched = true
            }
        }
        appliedLyricSource = winner.source
        // A recognition timeline measured on an earlier play of
        // this recording beats every estimate above: show it from
        // the first frame and skip the onset measurement, whose
        // offset the absolute timeline makes meaningless.
        if let retimed = LyricForcedAlignmentCache.retimed(
            aligned, for: lyricAlignmentKey(for: track)) {
            lyrics = retimed
            autoLyricOffset = 0
            lyricOnsetKey = lyricAlignmentKey(for: track)
            Self.resolveLog.notice(
                "Lyrics for \(track.id, privacy: .public): recognition timeline from cache")
            updateLyricsCursor(at: progress, bypassingHold: true)
            if winner.source != .cache, let response = winner.response {
                Task {
                    await OfflineMetadataStore.shared.keepPlaybackData(
                        track: track, lyrics: response, scope: DownloadManager.scope)
                }
            }
            return
        }
        lyrics = aligned
        Self.resolveLog.notice(
            "Lyrics for \(track.id, privacy: .public): source=\(winner.source.rawValue, privacy: .public) gate=\(gateNote, privacy: .public) actual=\(self.actualAudioDuration ?? -1, privacy: .public) nominal=\(winner.nominalDuration, privacy: .public)")
        updateLyricsCursor(at: progress, bypassingHold: true)
        if winner.source != .cache, let response = winner.response {
            Task {
                await OfflineMetadataStore.shared.keepPlaybackData(
                    track: track, lyrics: response, scope: DownloadManager.scope)
            }
        }
        startLyricOnsetAlignment(for: track, generation: generation)
    }

    // MARK: - Candidate fetches (each logs its own failure)

    private static func ttmlCandidate(for track: Track) async -> LyricCandidate? {
        guard let parsed = await TTMLLyricsSource.fetch(track: track) else {
            return nil
        }
        return LyricCandidate(
            source: .ttml, lyrics: parsed,
            // The database sheet carries no verified duration for
            // this recording; claiming the catalog duration made
            // the vote blind to a different intro.
            nominalDuration: 0, hasWordTiming: true)
    }

    private static func ownCandidate(for track: Track,
                                     source: LyricSourceKind) async -> LyricCandidate? {
        switch source {
        case .qq:
            guard let qqMid = track.qqMid, !qqMid.isEmpty else { return nil }
            do {
                let qqLyrics = try await QQMusicAPI.shared.lyric(songmid: qqMid)
                guard let original = qqLyrics.original, !original.isEmpty else {
                    return nil
                }
                let response = LyricResponse(
                    lrc: .init(lyric: original),
                    tlyric: qqLyrics.translation.map { LyricResponse.LyricBody(lyric: $0) },
                    romalrc: nil, yrc: nil, ytlrc: nil, yromalrc: nil,
                    lyricUser: nil, transUser: nil, nolyric: nil, uncollected: nil)
                return candidate(source: .qq, response: response,
                                 nominalDuration: track.duration)
            } catch {
                resolveLog.error(
                    "QQ lyrics failed for \(track.id, privacy: .public): \(String(describing: error), privacy: .public)")
                return nil
            }
        case .platform:
            guard let song = track.platformSong else { return nil }
            // Route by the track's own platform, whatever the base
            // platform is: the catalog guard in song(id:) only opens
            // for the owner.
            let platform = MusicProvider(rawValue: song.source.rawValue) ?? .netease
            do {
                let response = try await MusicProviderContext.scope(platform) {
                    try await PlatformMusicAPI.shared.lyric(id: track.id)
                }
                guard hasLyricContent(response) else { return nil }
                return candidate(source: .platform, response: response,
                                 nominalDuration: track.duration)
            } catch {
                resolveLog.error(
                    "Platform lyrics failed for \(track.id, privacy: .public): \(String(describing: error), privacy: .public)")
                return nil
            }
        default:
            do {
                let response = try await MusicAPI.lyric(id: track.id)
                guard hasLyricContent(response) else { return nil }
                return candidate(source: .netease, response: response,
                                 nominalDuration: track.duration)
            } catch {
                resolveLog.error(
                    "NetEase lyrics failed for \(track.id, privacy: .public): \(String(describing: error), privacy: .public)")
                return nil
            }
        }
    }

    /// Same-song lyrics from NetEase for a foreign track. Matches are
    /// title + artist (never title alone), tried in duration-fit
    /// order against the reference, so a version whose length matches
    /// the audio that is actually playing is preferred.
    private static func neteaseMatchCandidate(for track: Track,
                                              reference: TimeInterval) async -> LyricCandidate? {
        let keywords = track.name + " " + track.artistNames
        do {
            let result = try await MusicProviderContext.scope(.netease) {
                try await MusicAPI.searchNetease(keywords, type: .songs, limit: 20)
            }
            let matches = (result.songs ?? []).filter {
                LyricsAlignment.titleArtistMatches(
                    trackName: track.name,
                    trackArtists: track.artists.map(\.name),
                    candidateName: $0.name, candidateArtistsText: $0.artistNames)
            }.sorted {
                abs($0.duration - reference) < abs($1.duration - reference)
            }
            for matched in matches.prefix(3) where matched.id != 0 {
                let response = try? await MusicProviderContext.scope(.netease) {
                    try await MusicAPI.lyric(id: matched.id)
                }
                if let response, hasLyricContent(response) {
                    return candidate(source: .netease, response: response,
                                     nominalDuration: matched.duration)
                }
            }
            return nil
        } catch {
            resolveLog.error(
                "NetEase lyric match failed for \(track.id, privacy: .public): \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private static func qqMatchCandidate(for track: Track,
                                         reference: TimeInterval) async -> LyricCandidate? {
        do {
            let songs = try await QQMusicAPI.shared.searchSongs(
                keyword: track.name + " " + track.artistNames, limit: 20)
            let matches = songs.filter {
                LyricsAlignment.titleArtistMatches(
                    trackName: track.name,
                    trackArtists: track.artists.map(\.name),
                    candidateName: $0.name, candidateArtistsText: $0.artists)
            }.sorted {
                abs($0.duration - reference) < abs($1.duration - reference)
            }
            for matched in matches.prefix(3) {
                guard let mid = matched.qqMid, !mid.isEmpty else { continue }
                guard let qqLyrics = try? await QQMusicAPI.shared.lyric(songmid: mid),
                      let original = qqLyrics.original, !original.isEmpty
                else { continue }
                let response = LyricResponse(
                    lrc: .init(lyric: original),
                    tlyric: qqLyrics.translation.map { LyricResponse.LyricBody(lyric: $0) },
                    romalrc: nil, yrc: nil, ytlrc: nil, yromalrc: nil,
                    lyricUser: nil, transUser: nil, nolyric: nil, uncollected: nil)
                return candidate(source: .qq, response: response,
                                 nominalDuration: matched.duration)
            }
            return nil
        } catch {
            resolveLog.error(
                "QQ lyric match failed for \(track.id, privacy: .public): \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private static func kugouMatchCandidate(for track: Track,
                                            reference: TimeInterval) async -> LyricCandidate? {
        do {
            let songs = try await KugouMusicAPI.shared.searchSongs(
                keyword: track.name + " " + track.artistNames, limit: 20)
            let matches = songs.filter {
                LyricsAlignment.titleArtistMatches(
                    trackName: track.name,
                    trackArtists: track.artists.map(\.name),
                    candidateName: $0.name, candidateArtistsText: $0.artists)
            }.sorted {
                abs($0.duration - reference) < abs($1.duration - reference)
            }
            for matched in matches.prefix(3) {
                let raw = await KugouMusicAPI.shared.lyric(song: matched)
                guard !raw.isEmpty else { continue }
                let response = LyricResponse(
                    lrc: .init(lyric: raw), tlyric: nil, romalrc: nil,
                    yrc: nil, ytlrc: nil, yromalrc: nil, lyricUser: nil,
                    transUser: nil, nolyric: nil, uncollected: nil)
                return candidate(source: .kugou, response: response,
                                 nominalDuration: matched.duration)
            }
            return nil
        } catch {
            resolveLog.error(
                "KuGou lyric match failed for \(track.id, privacy: .public): \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private static func candidate(source: LyricSourceKind,
                                  response: LyricResponse,
                                  nominalDuration: TimeInterval) -> LyricCandidate? {
        let parsed = LyricsParser.parse(response)
        guard !parsed.lines.isEmpty || parsed.isInstrumental else { return nil }
        return LyricCandidate(
            source: source, lyrics: parsed, nominalDuration: nominalDuration,
            hasWordTiming: !(response.yrc?.lyric ?? "").isEmpty,
            response: response)
    }

    static func hasLyricContent(_ response: LyricResponse) -> Bool {
        if response.nolyric == true { return false }
        let lrc = response.lrc?.lyric ?? ""
        let yrc = response.yrc?.lyric ?? ""
        return !lrc.isEmpty || !yrc.isEmpty
    }

    // MARK: - Vocal-onset offset

    /// Measure (or recall) the whole-song offset for the showing
    /// lyrics: first vocal onset in the real audio against the first
    /// sung line. Cached per song + audio source + lyric source +
    /// duration, so a repeat play aligns from the first frame.
    func startLyricOnsetAlignment(for track: Track, generation: Int) {
        guard let lyrics, let firstLine = LyricsAlignment.firstSungLine(in: lyrics)
        else { return }
        let key = lyricAlignmentKey(for: track)
        guard key != lyricOnsetKey else { return }
        lyricOnsetKey = key
        if let cached = LyricOffsetCache.value(for: key) {
            autoLyricOffset = cached
            updateLyricsCursor(at: progress, bypassingHold: true)
            Self.resolveLog.notice(
                "Lyric offset for \(track.id, privacy: .public): cached \(cached, privacy: .public)s")
            // A confident offset fixes a shift, not a different
            // take: a mismatched vote still earns the recognition
            // pass, which retimes every line against the audio.
            guard lyricVoteMismatched else { return }
            lyricOnsetTask?.cancel()
            let expected = firstLine.time
            lyricOnsetTask = Task { [weak self] in
                await self?.measureLyricOffset(
                    for: track, generation: generation, key: key,
                    expected: expected, onsetConfident: true)
            }
            return
        }
        // A new key with no cached measurement: the old offset
        // belonged to another recording or lyric sheet.
        autoLyricOffset = 0
        lyricOnsetTask?.cancel()
        let expected = firstLine.time
        lyricOnsetTask = Task { [weak self] in
            await self?.measureLyricOffset(
                for: track, generation: generation, key: key,
                expected: expected, onsetConfident: false)
        }
    }

    /// Wait for a complete local file of the recording actually
    /// playing — the downloaded copy under its lease, or the stream
    /// the audio cache has fully committed — then measure the onset
    /// from its prefix. A cached copy from another source (an
    /// unlock file while the origin plays, or the reverse) is a
    /// different recording: measuring it aligns the lyrics to a
    /// version nobody is hearing, so the cache candidate must match
    /// the current audio source and the playing duration within
    /// half a second. A still-streaming track has no complete file
    /// yet; the partial cache file is sparse (holes read as silence)
    /// and is never analyzed, so this polls for the commit instead
    /// of guessing. Giving up is logged and leaves the offset at
    /// zero; the next play retries, by then usually from the cache.
    private func measureLyricOffset(for track: Track, generation: Int,
                                    key: String, expected: TimeInterval,
                                    onsetConfident: Bool) async {
        let currentSource: AudioCacheSource =
            unblockSource.map(AudioCacheSource.unblock) ?? .origin
        func durationMatches(_ fileDuration: TimeInterval) -> Bool {
            let reference = actualAudioDuration ?? track.duration
            guard reference > 0 else { return true }
            return fileDuration.isFinite && fileDuration > 0
                && abs(fileDuration - reference) <= 0.5
        }
        var fileURL: URL?
        var rejected = "no complete audio file yet"
        for attempt in 0..<72 {
            guard !Task.isCancelled, generation == resolveGeneration,
                  currentTrack?.id == track.id, lyricOnsetKey == key else { return }
            // The downloaded copy being played, under its lease: it
            // is the playing recording by construction, and its
            // descriptor carries the duration to check.
            if let lease = offlinePlaybackLease,
               lease.descriptor.identity.trackID == track.id {
                if durationMatches(lease.descriptor.duration) {
                    fileURL = lease.url
                    break
                }
                rejected = "downloaded copy duration differs from the playing audio"
            }
            if let entry = try? await AudioCache.shared.fallbackEntry(
                for: track.id, allowsUnblock: true,
                accountScope: offlineAccountScope,
                provider: MusicProviderContext.shared.current.rawValue) {
                if entry.metadata.source != currentSource {
                    rejected = "cached copy is from a different audio source"
                } else {
                    let assetDuration = try? await AVURLAsset(url: entry.fileURL)
                        .load(.duration)
                    if let fileDuration = assetDuration?.seconds,
                       durationMatches(fileDuration) {
                        fileURL = entry.fileURL
                        break
                    }
                    rejected = "cached copy duration differs from the playing audio"
                }
            }
            if attempt < 71 {
                try? await Task.sleep(for: .seconds(5))
            }
        }
        guard let fileURL else {
            Self.resolveLog.notice(
                "Lyric alignment for \(track.id, privacy: .public): \(rejected, privacy: .public), not measured")
            // Allow a later apply (source switch, next play) to retry.
            if lyricOnsetKey == key { lyricOnsetKey = nil }
            return
        }
        var confident = onsetConfident
        if !confident {
            let prefixSeconds = min(max(expected + 12, 25), 150)
            do {
                let analysis = try await Task.detached(priority: .utility) {
                    try TrackAnalyzer.vocalFrameScores(
                        fileAt: fileURL, seconds: prefixSeconds)
                }.value
                guard !Task.isCancelled, generation == resolveGeneration,
                      currentTrack?.id == track.id, lyricOnsetKey == key else { return }
                if let onset = LyricsAlignment.vocalOnset(
                    scores: analysis.scores, fps: analysis.fps, expected: expected),
                   let offset = LyricsAlignment.autoOffset(
                    firstLineTime: expected, detectedOnset: onset.time,
                    confidence: onset.confidence) {
                    autoLyricOffset = offset
                    LyricOffsetCache.store(offset, for: key)
                    updateLyricsCursor(at: progress, bypassingHold: true)
                    confident = true
                    Self.resolveLog.notice(
                        "Lyric offset for \(track.id, privacy: .public): onset \(onset.time, privacy: .public)s vs first line \(expected, privacy: .public)s, offset \(offset, privacy: .public)s, confidence \(onset.confidence, privacy: .public)")
                } else {
                    Self.resolveLog.notice(
                        "Lyric offset for \(track.id, privacy: .public): onset not confident, offset left at zero")
                }
            } catch {
                // Logged, not hidden; the recognition pass below
                // is exactly the fallback for an unmeasured onset.
                Self.resolveLog.error(
                    "Lyric offset analysis failed for \(track.id, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
        guard !Task.isCancelled, generation == resolveGeneration,
              currentTrack?.id == track.id, lyricOnsetKey == key else { return }
        await runForcedAlignmentIfNeeded(
            for: track, generation: generation, key: key,
            fileURL: fileURL, onsetConfident: confident)
    }

    // MARK: - Recognition forced alignment (last resort)

    /// The pass behind the other three layers: when the vote only
    /// had different-length recordings to choose from, or the
    /// vocal onset was not confident, recognize the complete file
    /// on-device and retime the known lyric lines against the
    /// transcript. Background work at utility priority; playback
    /// and the showing lyrics are untouched until a retiming
    /// clears the coverage gates. Every failure is logged and
    /// leaves the original timeline showing.
    private func runForcedAlignmentIfNeeded(for track: Track, generation: Int,
                                            key: String, fileURL: URL,
                                            onsetConfident: Bool) async {
        guard let showing = lyrics else { return }
        let sungCount = showing.lines.filter {
            $0.text.count >= 2 && !ChorusDetector.isCreditLine($0.text)
        }.count
        guard LyricsForcedAlignment.shouldRun(
            voteMismatched: lyricVoteMismatched,
            onsetConfident: onsetConfident,
            winnerHasWordTiming: lyricWinnerWordTimed,
            gateNormal: lyricGateNormal,
            sungLineCount: sungCount) else { return }
        if LyricForcedAlignmentCache.recentlyFailed(for: key) {
            Self.resolveLog.notice(
                "Lyric recognition for \(track.id, privacy: .public): skipped, failed recently for this recording")
            return
        }
        let duration = actualAudioDuration ?? track.duration
        guard duration > 0, duration <= 900 else {
            Self.resolveLog.notice(
                "Lyric recognition for \(track.id, privacy: .public): duration \(duration, privacy: .public)s out of range, skipped")
            return
        }
        let locale = LyricsForcedAlignment.localeIdentifier(
            forTexts: showing.lines.map(\.text))
        let contextual = showing.lines
            .filter { !ChorusDetector.isCreditLine($0.text) }
            .map { String($0.text.prefix(50)) }
        Self.resolveLog.notice(
            "Lyric recognition for \(track.id, privacy: .public): starting, mismatched=\(self.lyricVoteMismatched, privacy: .public) onsetConfident=\(onsetConfident, privacy: .public) locale=\(locale, privacy: .public)")
        let started = Date()
        let segments: [RecognizedSegment]
        do {
            segments = try await LyricSpeechAligner.transcribe(
                fileURL: fileURL, duration: duration,
                localeIdentifier: locale, contextualStrings: contextual)
        } catch is CancellationError {
            return
        } catch let error as LyricSpeechError {
            // A refusal is the listener's decision, not a failure
            // to retry on a timer: no failure record, and the
            // status check keeps later songs from prompting again.
            // If they enable it in Settings, the next play runs.
            if case .notAuthorized = error {
                Self.resolveLog.notice(
                    "Lyric recognition for \(track.id, privacy: .public): \(error.description, privacy: .public), original lyrics kept")
            } else {
                Self.resolveLog.error(
                    "Lyric recognition for \(track.id, privacy: .public): \(error.description, privacy: .public), original lyrics kept")
                LyricForcedAlignmentCache.storeFailure(for: key)
            }
            return
        } catch {
            Self.resolveLog.error(
                "Lyric recognition for \(track.id, privacy: .public): \(String(describing: error), privacy: .public), original lyrics kept")
            LyricForcedAlignmentCache.storeFailure(for: key)
            return
        }
        guard !Task.isCancelled, generation == resolveGeneration,
              currentTrack?.id == track.id, lyricOnsetKey == key,
              lyrics == showing else { return }
        let inputLines = showing.lines.map {
            ForcedAlignmentLine(
                text: $0.text, time: $0.time, end: $0.end,
                isSung: $0.text.count >= 2
                    && !ChorusDetector.isCreditLine($0.text))
        }
        let result = await Task.detached(priority: .utility) {
            LyricsForcedAlignment.retime(
                lines: inputLines, segments: segments,
                audioDuration: duration)
        }.value
        guard let result else {
            Self.resolveLog.notice(
                "Lyric recognition for \(track.id, privacy: .public): transcript matched too little of the lyrics (\(segments.count, privacy: .public) segments), original lyrics kept")
            LyricForcedAlignmentCache.storeFailure(for: key)
            return
        }
        let elapsed = Date().timeIntervalSince(started)
        // The transcript agrees with the showing timeline: keep
        // it, and remember the verdict so the pass does not run
        // again for this recording.
        if abs(result.medianShift) < 0.4 {
            // The transcript proved the sheet itself right, so any
            // onset offset still applied is the error: clear it and
            // its cache instead of locking the wrong shift in.
            autoLyricOffset = 0
            LyricOffsetCache.remove(for: key)
            updateLyricsCursor(at: progress, bypassingHold: true)
            Self.resolveLog.notice(
                "Lyric recognition for \(track.id, privacy: .public): timeline already agrees (shift \(result.medianShift, privacy: .public)s, coverage \(result.coverage, privacy: .public), \(elapsed, privacy: .public)s), original lyrics kept")
            LyricForcedAlignmentCache.storeVerified(for: key)
            return
        }
        guard !Task.isCancelled, generation == resolveGeneration,
              currentTrack?.id == track.id, lyricOnsetKey == key,
              lyrics == showing else { return }
        lyrics = Self.retimed(showing, result: result)
        autoLyricOffset = 0
        LyricForcedAlignmentCache.store(result, lyrics: showing, for: key)
        updateLyricsCursor(at: progress, bypassingHold: true)
        Self.resolveLog.notice(
            "Lyric recognition for \(track.id, privacy: .public): retimed \(result.anchoredLineCount, privacy: .public)/\(result.sungLineCount, privacy: .public) lines, coverage \(result.coverage, privacy: .public), median shift \(result.medianShift, privacy: .public)s, \(elapsed, privacy: .public)s")
    }

    /// The showing lyrics on the recognized timeline. Text,
    /// translation and readings are untouched; word timings scale
    /// proportionally inside their line so the karaoke wipe keeps
    /// its shape on the new span.
    nonisolated static func retimed(_ lyrics: ParsedLyrics,
                                    result: ForcedAlignmentResult) -> ParsedLyrics {
        var out = lyrics
        out.lines = lyrics.lines.enumerated().map { index, line in
            let start = result.lineTimes[index]
            let end = result.lineEnds[index]
            let oldSpan = max(line.end - line.time, 0.1)
            let newSpan = max(end - start, 0.1)
            return LyricLine(
                id: line.id, time: start, end: end, text: line.text,
                translation: line.translation, romaji: line.romaji,
                furigana: line.furigana,
                words: line.words?.map {
                    LyricWord(
                        text: $0.text,
                        start: start + ($0.start - line.time) / oldSpan * newSpan,
                        duration: $0.duration / oldSpan * newSpan)
                },
                isBackground: line.isBackground)
        }
        return out
    }
}

/// Measured lyric offsets, persisted per song + audio source + lyric
/// source + duration. Only confident measurements are stored; a
/// missing entry means "measure again", never "offset is zero".
enum LyricOffsetCache {
    private static let defaultsKey = "lyrics.autoOffsets.v2"
    private static let limit = 500

    static func value(for key: String) -> TimeInterval? {
        let stored = UserDefaults.standard.dictionary(forKey: defaultsKey)
        return (stored?[key] as? NSNumber)?.doubleValue
    }

    static func remove(for key: String) {
        var stored = UserDefaults.standard.dictionary(forKey: defaultsKey) ?? [:]
        stored.removeValue(forKey: key)
        UserDefaults.standard.set(stored, forKey: defaultsKey)
    }

    static func store(_ offset: TimeInterval, for key: String) {
        var stored = UserDefaults.standard.dictionary(forKey: defaultsKey) ?? [:]
        stored[key] = offset
        if stored.count > limit {
            // No recency order is kept; drop arbitrary entries rather
            // than grow without bound. A dropped entry re-measures.
            for stale in Array(stored.keys.prefix(stored.count - limit)) {
                stored.removeValue(forKey: stale)
            }
        }
        UserDefaults.standard.set(stored, forKey: defaultsKey)
    }
}

/// Recognition timelines, persisted under the same song + audio
/// source + lyric source + duration key as the offset cache. An
/// entry is one of: a retiming (line starts/ends plus a fingerprint
/// of the lyric text it was measured against, so a changed lyric
/// sheet never inherits another sheet's timeline), a verified
/// verdict (the transcript agreed with the showing timeline), or a
/// failure with its date — failures cool down for a week instead
/// of re-recognizing the same song on every play and spending the
/// battery on a transcript that will not match. Authorization
/// refusals are not stored here; the system status is the record.
enum LyricForcedAlignmentCache {
    private static let defaultsKey = "lyrics.forcedAlignment.v2"
    private static let limit = 200
    private static let failureCooldown: TimeInterval = 7 * 24 * 3600

    /// The cached retiming applied to `lyrics`, or nil when there
    /// is none or the lyric text changed since it was measured.
    static func retimed(_ lyrics: ParsedLyrics, for key: String) -> ParsedLyrics? {
        guard let entry = entry(for: key),
              entry["verdict"] as? String == "retimed",
              entry["fingerprint"] as? String == fingerprint(of: lyrics),
              let starts = (entry["starts"] as? [NSNumber])?.map(\.doubleValue),
              let ends = (entry["ends"] as? [NSNumber])?.map(\.doubleValue),
              starts.count == lyrics.lines.count,
              ends.count == lyrics.lines.count else { return nil }
        let result = ForcedAlignmentResult(
            lineTimes: starts, lineEnds: ends,
            anchoredLineCount: 0, sungLineCount: 0,
            matchedCharacterCount: 0, lyricCharacterCount: 0,
            coverage: 0, medianShift: 0)
        return PlayerService.retimed(lyrics, result: result)
    }

    static func recentlyFailed(for key: String) -> Bool {
        guard let entry = entry(for: key) else { return false }
        switch entry["verdict"] as? String {
        case "verified", "retimed":
            return true
        case "failed":
            guard let date = (entry["date"] as? NSNumber)?.doubleValue
            else { return false }
            return Date().timeIntervalSince1970 - date < failureCooldown
        default:
            return false
        }
    }

    static func store(_ result: ForcedAlignmentResult,
                      lyrics: ParsedLyrics, for key: String) {
        store(entry: [
            "verdict": "retimed",
            "fingerprint": fingerprint(of: lyrics),
            "starts": result.lineTimes,
            "ends": result.lineEnds,
            "date": Date().timeIntervalSince1970,
        ], for: key)
    }

    static func storeVerified(for key: String) {
        store(entry: [
            "verdict": "verified",
            "date": Date().timeIntervalSince1970,
        ], for: key)
    }

    static func storeFailure(for key: String) {
        store(entry: [
            "verdict": "failed",
            "date": Date().timeIntervalSince1970,
        ], for: key)
    }

    /// FNV-1a over the line texts: enough to tell one lyric sheet
    /// from another under the same key, nothing more.
    private static func fingerprint(of lyrics: ParsedLyrics) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        for line in lyrics.lines {
            for byte in line.text.utf8 {
                hash ^= UInt64(byte)
                hash &*= 0x100000001b3
            }
            hash ^= 0x0a
            hash &*= 0x100000001b3
        }
        return String(hash, radix: 16)
    }

    private static func entry(for key: String) -> [String: Any]? {
        let stored = UserDefaults.standard.dictionary(forKey: defaultsKey)
        return stored?[key] as? [String: Any]
    }

    private static func store(entry: [String: Any], for key: String) {
        var stored = UserDefaults.standard.dictionary(forKey: defaultsKey) ?? [:]
        stored[key] = entry
        if stored.count > limit {
            for stale in Array(stored.keys.prefix(stored.count - limit)) {
                stored.removeValue(forKey: stale)
            }
        }
        UserDefaults.standard.set(stored, forKey: defaultsKey)
    }
}
#endif
