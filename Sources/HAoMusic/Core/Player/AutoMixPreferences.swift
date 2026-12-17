#if os(iOS)
import Foundation

// AutoMixPreferences.swift — the AutoMix dials, and only those.
//
// The master switch lives where it always has, `SettingsManager
// .automixEnabled` (off by default). Everything below is the detail:
// how long a blend runs, how much tail is cut, which fade law, how far
// a tempo may bend, and what happens when a pair cannot be beat-matched.
// Stored in UserDefaults under `autoMix.*` keys so a value survives an
// upgrade and the coordinator can read it without a settings screen
// ever having opened.

/// Smart plans a beat-matched hand-over; fixed crossfades on a clock.
enum AutoMixMode: String, Sendable, Equatable, CaseIterable {
    case smart
    case fixed
}

/// What the player does when a pair cannot be beat-matched.
enum AutoMixFallbackBehavior: String, Sendable, Equatable, CaseIterable {
    /// A fixed-length crossfade.
    case crossfade
    /// A short 3-second crossfade.
    case shortCrossfade
    /// No transition — the outgoing song plays to its end.
    case normal
}

/// The AutoMix dials. One shared instance; the settings screen binds
/// to it and the coordinator reads it.
@MainActor
final class AutoMixPreferences: ObservableObject {
    static let shared = AutoMixPreferences()

    private enum Keys {
        static let mode = "autoMix.mode"
        static let transitionBars = "autoMix.transitionBars"
        static let fixedDuration = "autoMix.fixedDuration"
        static let preloadLeadTime = "autoMix.preloadLeadTime"
        static let fadeCurve = "autoMix.fadeCurve"
        static let tempoMatchingEnabled = "autoMix.tempoMatchingEnabled"
        static let maximumTempoAdjustmentPercent = "autoMix.maximumTempoAdjustmentPercent"
        static let skipQuietOpening = "autoMix.skipQuietOpening"
        static let minimumAnalysisConfidence = "autoMix.minimumAnalysisConfidence"
        static let analyzesStreamingTracks = "autoMix.analyzesStreamingTracks"
        static let fallbackBehavior = "autoMix.fallbackBehavior"
    }

    @Published var mode: AutoMixMode {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: Keys.mode) }
    }
    /// How many bars the blend spans, in smart mode. Tried first in
    /// the planner's bar ladder (16 → 8, then the 4-bar floor); the
    /// default 16 is the ladder's own top rung, so a listener who
    /// never touches the dial hears exactly what the planner always
    /// chose. A shorter ask still falls back when the gates refuse it.
    @Published var transitionBars: Int {
        didSet { UserDefaults.standard.set(transitionBars, forKey: Keys.transitionBars) }
    }
    /// Fixed crossfade length in seconds, in fixed mode (3–20).
    @Published var fixedDuration: TimeInterval {
        didSet { UserDefaults.standard.set(fixedDuration, forKey: Keys.fixedDuration) }
    }
    /// How far ahead of a hand-over the next deck is prepared, in seconds.
    /// The default 15 is the coordinator's prep window: long enough for
    /// a resolve + install + seek, short enough that the spare does not
    /// sit loaded holding a lease for a whole song.
    @Published var preloadLeadTime: TimeInterval {
        didSet { UserDefaults.standard.set(preloadLeadTime, forKey: Keys.preloadLeadTime) }
    }
    @Published var fadeCurve: AutoMixFadeCurve {
        didSet { UserDefaults.standard.set(fadeCurve.rawValue, forKey: Keys.fadeCurve) }
    }
    @Published var tempoMatchingEnabled: Bool {
        didSet { UserDefaults.standard.set(tempoMatchingEnabled, forKey: Keys.tempoMatchingEnabled) }
    }
    /// The widest tempo bend, in percent (1–8). Past it, the pair is not
    /// tempo-matched at all.
    @Published var maximumTempoAdjustmentPercent: Double {
        didSet { UserDefaults.standard.set(maximumTempoAdjustmentPercent, forKey: Keys.maximumTempoAdjustmentPercent) }
    }
    /// Start the incoming deck past its quiet opening when one is found.
    @Published var skipQuietOpening: Bool {
        didSet { UserDefaults.standard.set(skipQuietOpening, forKey: Keys.skipQuietOpening) }
    }
    /// The lowest analysis confidence a beat-matched plan is built on.
    @Published var minimumAnalysisConfidence: Double {
        didSet { UserDefaults.standard.set(minimumAnalysisConfidence, forKey: Keys.minimumAnalysisConfidence) }
    }
    /// Analyze streaming tracks too (they are staged to a file first).
    /// Off means only downloaded tracks are analyzed.
    @Published var analyzesStreamingTracks: Bool {
        didSet { UserDefaults.standard.set(analyzesStreamingTracks, forKey: Keys.analyzesStreamingTracks) }
    }
    @Published var fallbackBehavior: AutoMixFallbackBehavior {
        didSet { UserDefaults.standard.set(fallbackBehavior.rawValue, forKey: Keys.fallbackBehavior) }
    }

    private init() {
        let defaults = UserDefaults.standard
        mode = AutoMixMode(rawValue: defaults.string(forKey: Keys.mode) ?? "") ?? .smart
        transitionBars = defaults.object(forKey: Keys.transitionBars) as? Int ?? 16
        fixedDuration = defaults.object(forKey: Keys.fixedDuration) as? TimeInterval ?? 8
        preloadLeadTime = defaults.object(forKey: Keys.preloadLeadTime) as? TimeInterval ?? 15
        fadeCurve = AutoMixFadeCurve(rawValue: defaults.string(forKey: Keys.fadeCurve) ?? "") ?? .equalPower
        tempoMatchingEnabled = defaults.object(forKey: Keys.tempoMatchingEnabled) as? Bool ?? true
        maximumTempoAdjustmentPercent = defaults.object(forKey: Keys.maximumTempoAdjustmentPercent) as? Double ?? 5
        skipQuietOpening = defaults.object(forKey: Keys.skipQuietOpening) as? Bool ?? true
        minimumAnalysisConfidence = defaults.object(forKey: Keys.minimumAnalysisConfidence) as? Double ?? 0.42
        analyzesStreamingTracks = defaults.object(forKey: Keys.analyzesStreamingTracks) as? Bool ?? true
        fallbackBehavior = AutoMixFallbackBehavior(rawValue: defaults.string(forKey: Keys.fallbackBehavior) ?? "") ?? .crossfade
    }
}
#endif
