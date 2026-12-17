import SwiftUI

/// The four visualizer styles. Persisted in SettingsManager as
/// `settings.visualizerMode`, following the `NowPlayingMode` pattern
/// (raw value in UserDefaults, `displayName` localized).
public enum VisualizerMode: String, CaseIterable, Identifiable {
    case spectrum
    case waveform
    case ring
    case minimal

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .spectrum: return String(localized: "频谱")
        case .waveform: return String(localized: "波形")
        case .ring: return String(localized: "环形")
        case .minimal: return String(localized: "简约")
        }
    }

    /// Fixed strip height in the player for this mode. The ring needs a
    /// taller strip for its circle; the minimal mode is a single hairline.
    var height: CGFloat {
        switch self {
        case .spectrum: return 64
        case .waveform: return 64
        case .ring: return 96
        case .minimal: return 28
        }
    }
}

/// Where the visualizer strip sits in the player (Phase 7, 0.2.0).
/// `.belowTitle` is the Phase 4 placement, directly under the title;
/// `.bottom` moves the strip to the foot of the player column, below
/// the transport. It applies wherever the strip renders — classic,
/// regular, immersive, minimal and vinyl all render it (0.2.0 fix: the
/// strip used to be classic/regular-only, so the default immersive mode
/// showed nothing even with the switch on).
public enum VisualizerPosition: String, CaseIterable, Identifiable {
    case belowTitle
    case bottom

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .belowTitle: return String(localized: "标题下方")
        case .bottom: return String(localized: "底部")
        }
    }
}

/// What one frame of the visualizer should show. Decided by the view from
/// `AudioSpectrum.tapState` + `isLive` + `player.isPlaying`; pure values,
/// so the frame math is unit-testable without touching the audio singleton.
/// Equatable so the view can pick its tick rate from the drive (R3).
enum VisualizerDrive: Equatable {
    /// Real measurements: the tap is feeding us and the player is playing.
    case live(levels: [Float])
    /// Untappable source, still playing: the established decorative sine
    /// (same formula as TrackList's SpectrumBarsView tick), so the view
    /// still looks alive without pretending to be the audio.
    case decorative
    /// Idle / preparing / paused / tapped-but-no-samples-yet: hold still
    /// at the baseline. Preparing must never flash the decorative state.
    case flat
}

/// One min/max bucket of raw samples for the waveform view.
struct WaveformBucket {
    let min: Float
    let max: Float
}

enum VisualizerStyle {
    /// Refresh rate of the visualizer tick: 30fps, matching TrackList's
    /// SpectrumBarsView timer.
    static let tickInterval: TimeInterval = 1.0 / 30
    /// How many raw samples the waveform view draws per frame (~0.54s at
    /// 44.1kHz). Shorter than the ring's full second: a half-second window
    /// reads as live motion rather than a static trace.
    static let waveformWindowSamples = 24_000
    /// Bars are thin and rounded (Dribbble audio-waves reference).
    static let barCornerRadius: CGFloat = 3
    /// Baseline height of a bar at silence, so the strip never reads as
    /// an empty gap while a track is preparing or paused.
    static let barMinHeight: CGFloat = 3
    /// The spectrum mirrors its 4 real bands left–right (3,2,1,0,0,1,2,3):
    /// the same 4 measurements shown symmetrically, no new values invented.
    /// Four thin bars alone would be lost on a full-width strip.
    static let mirroredBandOrder = [3, 2, 1, 0, 0, 1, 2, 3]

    /// One frame of band levels in `0...1`, following the same doctrine as
    /// TrackList's SpectrumBarsView tick: real levels when live, the old
    /// decorative sine when untappable, flat while preparing / idle /
    /// paused / tapped-but-not-live-yet.
    static func bands(drive: VisualizerDrive, date: Date, startedAt: Date) -> [CGFloat] {
        switch drive {
        case .live(let levels):
            return levels.map { CGFloat(min(max($0, 0), 1)) }
        case .decorative:
            let elapsed = date.timeIntervalSince(startedAt)
            return (0..<AudioSpectrum.bandCount).map { decorative(at: $0, elapsed: elapsed) }
        case .flat:
            return [CGFloat](repeating: 0, count: AudioSpectrum.bandCount)
        }
    }

    /// Overall level for the minimal mode: the loudest band.
    static func overallLevel(drive: VisualizerDrive, date: Date, startedAt: Date) -> CGFloat {
        bands(drive: drive, date: date, startedAt: startedAt).max() ?? 0
    }

    /// Decorative level for one band: the old sine from TrackList.
    /// Pure, deterministic, always in `0...1`.
    static func decorative(at index: Int, elapsed: TimeInterval) -> CGFloat {
        CGFloat(abs(sin(elapsed * 2.4 + Double(index) * 0.9)))
    }

    /// Reduce raw samples into per-column min/max buckets for the waveform
    /// view. Strided sampling would miss peaks and read as noise; min/max
    /// keeps the true envelope. Samples are clamped to `-1...1` first.
    /// Boundaries come from `AudioSpectrum.bucketBounds` (Phase 9) — the
    /// same function the ring reader uses — so the two bucketings agree
    /// by construction.
    static func waveformBuckets(samples: [Float], bucketCount: Int) -> [WaveformBucket] {
        guard bucketCount > 0, !samples.isEmpty else { return [] }
        let count = min(bucketCount, samples.count)
        var buckets: [WaveformBucket] = []
        buckets.reserveCapacity(count)
        for b in 0..<count {
            let (lo, hi) = AudioSpectrum.bucketBounds(
                sampleCount: samples.count, bucketCount: bucketCount, bucket: b)
            guard hi > lo else {
                buckets.append(WaveformBucket(min: 0, max: 0))
                continue
            }
            var minV: Float = 1
            var maxV: Float = -1
            for i in lo..<hi {
                let v = min(max(samples[i], -1), 1)
                if v < minV { minV = v }
                if v > maxV { maxV = v }
            }
            buckets.append(WaveformBucket(min: minV, max: maxV))
        }
        return buckets
    }

    /// Decorative buckets for an untappable source: a smooth drifting sine
    /// envelope, symmetric around the center line. Clearly not the audio —
    /// same doctrine as the decorative band levels above.
    static func decorativeBuckets(count: Int, elapsed: TimeInterval) -> [WaveformBucket] {
        guard count > 0 else { return [] }
        return (0..<count).map { i in
            let x = Double(i) / Double(count)
            let amp = 0.35 + 0.25 * sin(elapsed * 0.7 + x * 4)
            let a = Float(abs(sin(x * 9 + elapsed * 2.0)) * amp)
            return WaveformBucket(min: -a, max: a)
        }
    }
}
