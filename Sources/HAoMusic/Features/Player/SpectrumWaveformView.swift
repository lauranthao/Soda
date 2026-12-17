import SwiftUI

/// Waveform: the last ~half second of real mono samples from
/// `AudioSpectrum.waveformBucketRanges`, reduced to per-column min/max buckets
/// and drawn as a smooth filled wave in the HAo accent. Rounded and
/// organic (Dribbble audio-waves reference) — never a sharp zigzag.
///
/// The wave is real audio, never the band values: when the source can't
/// be tapped the view falls back to the decorative sine (same doctrine as
/// the band views), and while preparing / idle / paused it holds a still
/// hairline.
struct SpectrumWaveformView: View {
    @ObservedObject private var spectrum = AudioSpectrum.shared
    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date()

    private enum WaveState: Equatable {
        case flat
        case decorative
        case live
    }

    var body: some View {
        GeometryReader { geo in
            if reduceMotion {
                waveFrame(size: geo.size, date: Date())
            } else {
                // R3 (Phase 9): the decorative drive is a slow sine drift,
                // not audio — 10 fps is plenty, same as VisualizerBandFrame.
                // Live keeps the 30 fps tick; flat keeps it too (a still
                // hairline — the tick is the same one the band views use).
                // The TimelineView recreates when the state changes, so the
                // interval follows the drive.
                TimelineView(.periodic(from: .now, by: waveState() == .flat ? 1.0 : waveState() == .decorative ? 0.1 : VisualizerStyle.tickInterval)) { timeline in
                    waveFrame(size: geo.size, date: timeline.date)
                }
            }
        }
    }

    private func waveState() -> WaveState {
        guard player.isPlaying else { return .flat }
        switch spectrum.tapState {
        case .tapped:
            return spectrum.isLive ? .live : .flat
        case .untappable:
            return .decorative
        case .idle, .preparing:
            return .flat
        }
    }

    @ViewBuilder
    private func waveFrame(size: CGSize, date: Date) -> some View {
        let bucketCount = max(24, min(160, Int(size.width / 3)))
        switch waveState() {
        case .flat:
            // A still hairline: paused / preparing / idle / tapped but no
            // samples yet. Never a flashing placeholder.
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.white.opacity(0.35))
                .frame(width: size.width, height: 2)
                .frame(width: size.width, height: size.height)
        case .decorative:
            let elapsed = date.timeIntervalSince(startedAt)
            wavePath(
                size: size,
                buckets: VisualizerStyle.decorativeBuckets(count: bucketCount, elapsed: elapsed)
            )
        case .live:
            // R1: bucket straight out of the ring — no 24k snapshot
            // array per frame. The ranges are the same values
            // `waveformBuckets` computed from the snapshot.
            let ranges = spectrum.waveformBucketRanges(
                sampleCount: VisualizerStyle.waveformWindowSamples,
                bucketCount: bucketCount)
            wavePath(
                size: size,
                buckets: ranges.map { WaveformBucket(min: $0.min, max: $0.max) }
            )
        }
    }

    private func wavePath(size: CGSize, buckets: [WaveformBucket]) -> some View {
        let midY = size.height / 2
        let halfHeight = size.height / 2 - 2
        func x(_ i: Int) -> CGFloat {
            guard buckets.count > 1 else { return size.width / 2 }
            return size.width * CGFloat(i) / CGFloat(buckets.count - 1)
        }
        let top = buckets.enumerated().map { i, b in
            CGPoint(x: x(i), y: midY - CGFloat(b.max) * halfHeight)
        }
        let bottom = buckets.enumerated().map { i, b in
            CGPoint(x: x(i), y: midY - CGFloat(b.min) * halfHeight)
        }
        let center = buckets.enumerated().map { i, b in
            CGPoint(x: x(i), y: midY - CGFloat((b.max + b.min) / 2) * halfHeight)
        }
        // Fill: top edge left→right, right edge down, bottom edge
        // right→left, close on the left edge.
        var fill = smoothedPath(through: top)
        if let bottomRight = bottom.last {
            fill.addLine(to: bottomRight)
        }
        fill.addPath(smoothedPath(through: Array(bottom.reversed())))
        fill.closeSubpath()
        return ZStack {
            fill.fill(Theme.accentText.opacity(0.22))
            smoothedPath(through: center)
                .stroke(Theme.accentText, lineWidth: 2.5)
        }
        .frame(width: size.width, height: size.height)
    }

    /// Smooth a polyline with midpoint quadratics: each segment curves
    /// through the midpoint of its neighbors, so the wave reads as one
    /// organic line instead of straight chords between samples.
    private func smoothedPath(through points: [CGPoint]) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: first)
        guard points.count > 1 else { return path }
        for i in 1..<points.count {
            let mid = CGPoint(
                x: (points[i - 1].x + points[i].x) / 2,
                y: (points[i - 1].y + points[i].y) / 2
            )
            path.addQuadCurve(to: mid, control: points[i - 1])
        }
        path.addLine(to: points[points.count - 1])
        return path
    }
}
