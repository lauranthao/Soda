import Foundation

/// Per-track automatic tuning decisions, derived from the track's own
/// analysis (`TrackAnalysis`): the spectral shape picks an EQ preset,
/// the mastered loudness picks a ReplayGain-style trim. Pure values —
/// no analysis, no decision; the caller keeps the listener's preset
/// and unity gain rather than guessing from the title.
enum PerTrackTuning {

    /// Reference loudness the trim aims at, LUFS. -14 is the common
    /// streaming normalization target; masters hotter than that are
    /// pulled down, quieter ones lifted within peak headroom.
    static let targetLoudnessLUFS = -14.0
    /// Trim bounds: beyond ±12 dB the master, not the trim, is the
    /// problem, and a bigger lift would only chase the limiter.
    static let gainRangeDB = -12.0...12.0

    /// ReplayGain-style trim for one master. Nil loudness (too short
    /// or silent to measure) means no trim. A boost never pushes the
    /// measured peak past -1 dBFS.
    static func replayGainDB(loudnessLUFS: Double?, peakDBFS: Double?) -> Double {
        guard let loudnessLUFS, loudnessLUFS.isFinite else { return 0 }
        var gain = targetLoudnessLUFS - loudnessLUFS
        gain = min(max(gain, gainRangeDB.lowerBound), gainRangeDB.upperBound)
        if gain > 0, let peakDBFS, peakDBFS.isFinite {
            gain = min(gain, max(0, -1 - peakDBFS))
        }
        return gain
    }

    /// The EQ preset this track's own spectrum and tempo ask for.
    ///
    /// `melProfile` is the level-removed 40-band log-mel shape, so a
    /// band average above zero means that region carries more than
    /// the track's own average. Low / mid / high averages plus tempo
    /// and vocal density separate the obvious cases — a bass-heavy
    /// fast track, a bright sparse one, an instrumental — and the
    /// rest land on pop, the neutral contemporary shape. An empty
    /// profile (very short input) returns nil: no data, no decision.
    static func aiPreset(for analysis: TrackAnalysis) -> SoundEffectPreset? {
        let mel = analysis.melProfile
        guard mel.count >= 30 else { return nil }
        func average(_ range: Range<Int>) -> Double {
            let slice = mel[range]
            guard !slice.isEmpty else { return 0 }
            return Double(slice.reduce(0, +)) / Double(slice.count)
        }
        let low = average(0..<10)
        let mid = average(14..<26)
        let high = average(30..<mel.count)
        let vocal = analysis.vocalActivity.isEmpty
            ? 0.5
            : Double(analysis.vocalActivity.reduce(0, +))
                / Double(analysis.vocalActivity.count)
        let bpm = analysis.bpmConfidence >= 0.3 ? analysis.bpm : 0

        if bpm >= 128, low > 0.15 {
            return low > 0.35 ? .electronic : .dance
        }
        if low > 0.45 { return .deepBass }
        if vocal < 0.15 {
            return bpm > 0 && bpm < 100 ? .classical : .lightMusic
        }
        if high > 0.35, low < 0 { return .bright }
        if vocal >= 0.55, mid >= low { return .clearVocal }
        if bpm > 0, bpm < 85, vocal >= 0.4 { return .folk }
        if low > 0.25, bpm >= 100 { return .hiphop }
        return .pop
    }
}

#if os(iOS)
/// Holds the current track's automatic tuning and republishes the EQ
/// parameters when it lands. Analysis is the downbeat path verbatim:
/// a stored analysis first, else the complete cached file analyzed in
/// the background. Playback never waits for it — a track with no
/// analysis yet plays with the listener's preset and unity trim, and
/// the tuning applies from the moment the analysis arrives (and from
/// the first sample on the next play, via the store).
@MainActor
final class PerTrackTuningStore: ObservableObject {
    static let shared = PerTrackTuningStore()

    @Published private(set) var trackID: Int?
    /// The preset the current track's analysis picked, nil while
    /// there is no analysis to pick from.
    @Published private(set) var aiPreset: SoundEffectPreset?
    /// The current track's loudness trim in dB; 0 with no analysis.
    @Published private(set) var replayGainDB: Double = 0

    private var task: Task<Void, Never>?

    /// A new track became current. Resets to the listener's own
    /// settings first, then looks for this track's analysis — but
    /// only while a feature that consumes it is switched on, so the
    /// analyzer never runs for a listener who asked for neither.
    func trackChanged(to track: Track?) {
        task?.cancel()
        trackID = track?.id
        aiPreset = nil
        replayGainDB = 0
        SettingsManager.shared.refreshSoundEffectParameters()
        guard let track, Self.isEnabled else { return }
        task = Task { [weak self] in
            await self?.load(for: track)
        }
    }

    /// A tuning switch flipped: re-run the lookup for the track that
    /// is already playing, or drop back to the listener's settings.
    func refreshForCurrentTrack() {
        trackChanged(to: PlayerService.shared.currentTrack)
    }

    private static var isEnabled: Bool {
        SettingsManager.shared.aiTuningEnabled
            || SettingsManager.shared.replayGainEnabled
    }

    private func load(for track: Track) async {
        if let stored = await AnalysisStore.shared.loadAnalysis(forTrackID: track.id) {
            publish(stored, for: track)
            return
        }
        guard !Task.isCancelled else { return }
        // A complete local file: a download, or a stream the cache
        // has fully committed. Still streaming means no file yet —
        // dormant, not guessed; the next play finds the analysis in
        // the store once the file exists.
        let entry = try? await AudioCache.shared.fallbackEntry(
            for: track.id, allowsUnblock: true)
        guard let entry, !Task.isCancelled else { return }
        let analysis: TrackAnalysis
        do {
            analysis = try await TrackAnalyzer.analyzeInBackground(fileAt: entry.fileURL)
        } catch {
            return
        }
        guard !Task.isCancelled else { return }
        let source: String
        switch entry.metadata.source {
        case .origin: source = Upstream.tag
        case .unblock(let name): source = "unblock:\(name)"
        }
        await AnalysisStore.shared.storeAnalysis(
            analysis, forTrackID: track.id,
            level: entry.metadata.servedQuality ?? "standard",
            source: source)
        publish(analysis, for: track)
    }

    private func publish(_ analysis: TrackAnalysis, for track: Track) {
        guard track.id == trackID else { return }
        aiPreset = PerTrackTuning.aiPreset(for: analysis)
        replayGainDB = PerTrackTuning.replayGainDB(
            loudnessLUFS: analysis.referenceLoudness,
            peakDBFS: analysis.peakDBFS)
        SettingsManager.shared.refreshSoundEffectParameters()
    }
}
#endif
