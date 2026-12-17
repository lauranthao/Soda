#if os(iOS)
import Foundation

/// BeatNet downbeats on iOS.
///
/// The analysis itself (`TrackAnalyzer`, `LoudnessMeter`,
/// `StructureSegmenter`, `TrackAnalysis`, `AnalysisStore`) was widened
/// from macOS-only to macOS+iOS — Accelerate/vDSP and AVAudioFile exist
/// on both platforms, and nothing in those files is macOS-only. What
/// differs on iOS is the *trigger*: macOS analyzes from
/// `PlayerService.ensureCurrentAnalysis` once a track's complete file
/// exists in `EngineAudioCache` (macOS-only), while iOS has no
/// `currentAnalysis` at all and no equivalent hook — and no existing
/// `PlayerServiceIOS*.swift` file may be edited by this leg.
///
/// So the state lives here, in `DownbeatStore`, and the trigger is the
/// backdrop's own `.task(id: imageID)` in `NowPlayingBackdropView` (a
/// track change starts the lookup). A stored `@Published` cannot live
/// in an extension, which is why this is a separate store instead of a
/// property on `PlayerService`; the extension below exposes it as the
/// read-only `PlayerService.currentDownbeats`.
///
/// Dormant, never guessed: downbeats publish only from a real analysis
/// of a complete local file (a download, or a stream the audio cache
/// has fully committed). A track still streaming has no file yet, so
/// its vignette stays off; the analysis persists in `AnalysisStore`,
/// so a later play of the same track pulses from the start.

/// Publishes one track's real downbeat times.
@MainActor
final class DownbeatStore: ObservableObject {
    static let shared = DownbeatStore()

    /// Real downbeat times (seconds) of the track the store was last
    /// asked about, or nil when there is no analysis yet (or the track
    /// has none). Nil means dormant — never a guessed beat.
    @Published private(set) var downbeats: [TimeInterval]?
    @Published private(set) var trackID: Int?

    private var inFlightTask: Task<Void, Never>?

    /// Ask for this track's downbeats: stored analysis first, else
    /// analyze the track's complete cached file. Fire-and-forget: the
    /// result arrives through `downbeats`. A repeat ask for a track
    /// that already published is a no-op; a track with nothing to
    /// analyze yet re-runs on the next ask (e.g. its file has since
    /// completed in the cache).
    func refresh(for track: Track, servedQuality: String?) {
        guard track.id != trackID || downbeats == nil else { return }
        trackID = track.id
        downbeats = nil
        inFlightTask?.cancel()
        inFlightTask = Task { [weak self] in
            await self?.loadDownbeats(for: track, servedQuality: servedQuality)
        }
    }

    private func loadDownbeats(for track: Track, servedQuality: String?) async {
        // Stored analysis first (the store itself drops stale versions).
        if let stored = await AnalysisStore.shared.loadAnalysis(forTrackID: track.id) {
            publish(stored, for: track)
            return
        }
        guard !Task.isCancelled else { return }
        // A complete local file: a download, or a stream the cache has
        // fully committed. A track still streaming has none — dormant,
        // not guessed; the analysis lands on a later play, from the
        // store, once the file exists.
        let entry = try? await AudioCache.shared.fallbackEntry(
            for: track.id, allowsUnblock: true)
        guard let entry, !Task.isCancelled else { return }
        let analysis: TrackAnalysis
        do {
            analysis = try await TrackAnalyzer.analyzeInBackground(fileAt: entry.fileURL)
        } catch {
            // Cancelled, undecodable, or an unsupported file: no data,
            // no pulse. The next ask retries.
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
            level: entry.metadata.servedQuality ?? servedQuality ?? "standard",
            source: source)
        publish(analysis, for: track)
    }

    private func publish(_ analysis: TrackAnalysis, for track: Track) {
        guard track.id == trackID else { return }
        downbeats = analysis.downbeats.isEmpty ? nil : analysis.downbeats
    }
}

@MainActor
extension PlayerService {
    /// The current track's real downbeat times, when the analysis has
    /// them — the read side of `DownbeatStore`. Nil while nothing has
    /// been analyzed (or the track has no beats): the vignette stays
    /// dormant rather than guessing.
    ///
    /// A stored `@Published` cannot live in an extension, so the state
    /// itself lives in `DownbeatStore` and this is its read-only view.
    var currentDownbeats: [TimeInterval]? { DownbeatStore.shared.downbeats }

    /// Ask for the current track's downbeats (stored analysis first,
    /// else analyze the track's complete cached file). Called from
    /// `NowPlayingBackdropView` when it mounts / the track changes —
    /// the trigger has to live there because no existing
    /// `PlayerServiceIOS*.swift` file may be edited by this leg.
    func refreshDownbeatsForCurrentTrack() {
        guard let track = currentTrack else { return }
        DownbeatStore.shared.refresh(for: track, servedQuality: servedQuality)
    }
}
#endif
