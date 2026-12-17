import SwiftUI

/// The visualizer strip in the player: one of the four modes, picked by
/// `settings.visualizerMode`. The caller only includes this view when
/// `settings.visualizerEnabled` is on; the guard here is a second layer so
/// a stray inclusion costs nothing and takes no space. When the view is
/// not in the hierarchy its TimelineView tick is gone too, so turning the
/// visualizer off really does stop its CPU.
///
/// The strip is decoration for VoiceOver: the song, its progress and the
/// transport already carry the accessible information.
struct NowPlayingVisualizerView: View {
    @EnvironmentObject private var settings: SettingsManager

    var body: some View {
        Group {
            if settings.visualizerEnabled {
                switch settings.visualizerMode {
                case .spectrum:
                    VisualizerSpectrumBarsView()
                case .waveform:
                    SpectrumWaveformView()
                case .ring:
                    SpectrumRingView()
                case .minimal:
                    SpectrumMinimalView()
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Minimal: one thin pill, centered, whose width follows the loudest band.
/// The quietest of the four modes — a pulse, not a display.
struct SpectrumMinimalView: View {
    var body: some View {
        VisualizerBandFrame { levels in
            GeometryReader { geo in
                let level = levels.max() ?? 0
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Theme.accentText)
                    .frame(width: max(24, geo.size.width * (0.2 + 0.8 * level)), height: 4)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .opacity(0.45 + 0.55 * level)
            }
        }
    }
}

/// Shared per-frame driver for the band-based visualizer views: a 30fps
/// TimelineView tick (or a single static frame under Reduce Motion), with
/// the drive state resolved from the spectrum + player. The waveform view
/// drives its own tick because it reads samples, not band levels.
///
/// Drive doctrine (same as TrackList's SpectrumBarsView tick): real levels
/// only when tapped + live + playing; the decorative sine when the source
/// is untappable and playing; flat everywhere else — preparing and idle
/// must never flash the decorative state, and a paused player holds still.
struct VisualizerBandFrame<Content: View>: View {
    @ObservedObject private var spectrum = AudioSpectrum.shared
    @EnvironmentObject private var player: PlayerService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date()
    private let content: ([CGFloat]) -> Content

    init(@ViewBuilder content: @escaping ([CGFloat]) -> Content) {
        self.content = content
    }

    var body: some View {
        if reduceMotion {
            content(levels(date: Date()))
        } else {
            // R3: the decorative drive is a slow sine drift, not audio —
            // 10 fps is plenty, and the TimelineView recreates when the
            // drive changes so the interval follows it. Live and flat
            // keep the 30 fps tick.
            TimelineView(.periodic(from: .now, by: drive() == .flat ? 1.0 : drive() == .decorative ? 0.1 : VisualizerStyle.tickInterval)) { timeline in
                content(levels(date: timeline.date))
            }
        }
    }

    private func levels(date: Date) -> [CGFloat] {
        VisualizerStyle.bands(drive: drive(), date: date, startedAt: startedAt)
    }

    private func drive() -> VisualizerDrive {
        guard player.isPlaying else { return .flat }
        switch spectrum.tapState {
        case .tapped:
            guard spectrum.isLive else { return .flat }
            return .live(levels: (0..<AudioSpectrum.bandCount).map { spectrum.level(at: $0) })
        case .untappable:
            return .decorative
        case .idle, .preparing:
            return .flat
        }
    }
}
