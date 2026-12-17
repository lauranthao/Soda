import SwiftUI

/// Spectrum bars: the 4 real bands mirrored left–right (see
/// `VisualizerStyle.mirroredBandOrder`), thin rounded bars in the HAo
/// accent gradient. Driven by a 30fps TimelineView tick; the view leaves
/// the hierarchy entirely when the visualizer is off, so the tick — and
/// its CPU — stops with it.
///
/// Named `VisualizerSpectrumBarsView`, not `SpectrumBarsView`: TrackList
/// already has a UIKit `SpectrumBarsView` (the row-level mini bars) in
/// this module, and a second type with that name would not compile.
struct VisualizerSpectrumBarsView: View {
    var body: some View {
        VisualizerBandFrame { levels in
            GeometryReader { geo in
                let order = VisualizerStyle.mirroredBandOrder
                let barCount = order.count
                let spacing: CGFloat = 10
                let totalSpacing = spacing * CGFloat(barCount - 1)
                let barWidth = max(4, (geo.size.width - totalSpacing) / CGFloat(barCount))
                HStack(alignment: .bottom, spacing: spacing) {
                    ForEach(order.indices, id: \.self) { slot in
                        let band = order[slot]
                        let level = band < levels.count ? levels[band] : 0
                        RoundedRectangle(cornerRadius: VisualizerStyle.barCornerRadius)
                            .fill(Theme.accentText)
                            .frame(
                                width: barWidth,
                                height: max(
                                    VisualizerStyle.barMinHeight,
                                    geo.size.height * level
                                )
                            )
                            .opacity(0.65 + 0.35 * level)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            }
        }
    }
}

/// Ring: the 4 real bands as arcs around a circle. Each arc's sweep grows
/// with its band level; untappable sources drift decoratively, everything
/// else holds a faint still ring.
struct SpectrumRingView: View {
    var body: some View {
        VisualizerBandFrame { levels in
            GeometryReader { geo in
                let diameter = min(geo.size.width, geo.size.height) - 8
                ZStack {
                    Circle()
                        .stroke(Color.white.opacity(0.18), lineWidth: 5)
                        .frame(width: diameter, height: diameter)
                    ForEach(0..<AudioSpectrum.bandCount, id: \.self) { band in
                        let level = band < levels.count ? levels[band] : 0
                        let segment = 1.0 / CGFloat(AudioSpectrum.bandCount)
                        let gap: CGFloat = 0.03
                        let start = CGFloat(band) * segment + gap
                        // Even at silence the arc keeps a short stub, so
                        // the ring never collapses to an empty circle.
                        let sweep = max(0.02, (segment - gap * 2) * (0.25 + 0.75 * level))
                        Circle()
                            .trim(from: start, to: start + sweep)
                            .stroke(
                                Theme.accentText,
                                style: StrokeStyle(lineWidth: 6, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                            .frame(width: diameter, height: diameter)
                            .opacity(0.6 + 0.4 * level)
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
    }
}
