#if os(iOS)
import Foundation

// AutoMixEnvelopes.swift — the three curves a hand-over runs on.
//
// A transition is a single number, progress 0 → 1, and three curves read
// off it: how loud each deck is, how fast each deck runs, and how much
// low/mid/high each deck keeps. The curves are the design; the coordinator
// only samples them every 50 ms and applies what they say.
//
// The fade is equal-power by default: two decks at −3 dB in the middle
// would dip the room, so the gains follow cos/sin of a smoothed progress
// and the summed power stays flat. The tempo glide returns to unity
// inside the overlap — a deck that arrives bent must leave straight, or
// the next song starts off-pitch. The bass swap hands the low end from
// the outgoing deck to the incoming one across the middle of the blend
// (progress 0.24 → 0.76), so the two bass lines never stack and the
// room never doubles up; the mids and highs duck on the way in and out
// so the swap reads as one voice leaving and another arriving, not as
// two mixes fighting.

/// Which volume law a hand-over follows.
enum AutoMixFadeCurve: String, Sendable, Equatable, CaseIterable {
    /// Equal-power on a smoothed progress — the default. No dip in the middle.
    case equalPower
    /// Linear gains on a smoothed progress.
    case smooth
    /// Straight linear crossfade.
    case linear
}

/// Pure functions over transition progress. No state, no I/O — the
/// coordinator owns the clock and these own the curves.
enum AutoMixEnvelopes {

    /// Deck volumes at a progress, 0 → 1.
    static func fadeGains(
        at rawProgress: Double,
        curve: AutoMixFadeCurve
    ) -> (outgoing: Float, incoming: Float) {
        let progress = clamped(rawProgress)
        switch curve {
        case .equalPower:
            let smoothed = smoothstep(progress)
            return (
                Float(cos(smoothed * .pi / 2)),
                Float(sin(smoothed * .pi / 2))
            )
        case .smooth:
            let smoothed = smoothstep(progress)
            return (
                Float(1 - smoothed),
                Float(smoothed)
            )
        case .linear:
            return (
                Float(1 - progress),
                Float(progress)
            )
        }
    }

    /// A deck's playback rate at a progress, gliding from `startRate` to
    /// `endRate` on a smoothstep. Floored at 0.01 so a rate never reaches
    /// zero and the deck never stalls.
    static func tempoRate(
        at rawProgress: Double,
        startRate: Double,
        endRate: Double
    ) -> Float {
        let progress = smoothstep(rawProgress)
        return Float(max(startRate + (endRate - startRate) * progress, 0.01))
    }

    /// How much content a deck consumes over a wall-clock duration while
    /// its rate glides from `startRate` to `endRate` — the integral of the
    /// smoothstep rate curve, so a deck running bent is measured in the
    /// seconds it actually plays, not the seconds that pass.
    static func contentDuration(
        wallClockDuration: TimeInterval,
        startRate: Double,
        endRate: Double,
        through rawProgress: Double = 1
    ) -> TimeInterval {
        let duration = max(wallClockDuration, 0)
        let progress = clamped(rawProgress)
        let smoothstepIntegral = pow(progress, 3) - pow(progress, 4) / 2
        return duration * (
            max(startRate, 0.01) * progress
                + (max(endRate, 0.01) - max(startRate, 0.01)) * smoothstepIntegral
        )
    }

    /// The inverse of `contentDuration`: given how much content a deck has
    /// actually consumed, where in the transition is it. Binary search,
    /// 18 rounds — far past the precision a 50 ms tick can use.
    static func progress(
        forContentDuration contentDuration: TimeInterval,
        wallClockDuration: TimeInterval,
        startRate: Double,
        endRate: Double
    ) -> Double {
        let elapsedContent = max(contentDuration, 0)
        let totalContent = self.contentDuration(
            wallClockDuration: wallClockDuration,
            startRate: startRate,
            endRate: endRate
        )
        guard totalContent > 0 else { return 1 }
        guard elapsedContent < totalContent else { return 1 }

        var lowerBound = 0.0
        var upperBound = 1.0
        for _ in 0..<18 {
            let midpoint = (lowerBound + upperBound) / 2
            let consumed = self.contentDuration(
                wallClockDuration: wallClockDuration,
                startRate: startRate,
                endRate: endRate,
                through: midpoint
            )
            if consumed < elapsedContent {
                lowerBound = midpoint
            } else {
                upperBound = midpoint
            }
        }
        return (lowerBound + upperBound) / 2
    }

    /// Low/mid/high trims (dB) for each deck at a progress. The bass swap
    /// runs progress 0.24 → 0.76, centred on 0.5: the outgoing low falls
    /// to −12 dB as the incoming low rises from −12 dB to 0. The mids and
    /// highs duck on entry and exit so the hand-over never stacks two
    /// full mixes on top of each other.
    static func equalizerAdjustments(
        at rawProgress: Double
    ) -> (
        outgoing: (low: Float, mid: Float, high: Float),
        incoming: (low: Float, mid: Float, high: Float)
    ) {
        let progress = clamped(rawProgress)
        let bassSwap = smoothstep((progress - 0.24) / 0.52)
        let outgoingExit = smoothstep((progress - 0.5) / 0.5)
        let incomingEntry = smoothstep(progress / 0.48)

        return (
            outgoing: (
                low: Float(-12 * bassSwap),
                mid: Float(-3.5 * outgoingExit),
                high: Float(-1.5 * outgoingExit)
            ),
            incoming: (
                low: Float(-12 * (1 - bassSwap)),
                mid: Float(-2.5 * (1 - incomingEntry)),
                high: Float(-1 * (1 - incomingEntry))
            )
        )
    }

    /// S-curve: 0 at 0, 1 at 1, flat at both ends so a gain or rate
    /// arrives and leaves without a step.
    private static func smoothstep(_ rawValue: Double) -> Double {
        let value = clamped(rawValue)
        return value * value * (3 - 2 * value)
    }

    // MARK: - Tempo-ramp lead-in

    /// The outgoing deck's pre-seam tempo glide, as a rate at a source
    /// position: linear 1.0 → `target` over `[start, end]`, 1.0 before
    /// the window and `target` past it. Linear, not smoothed: what a
    /// listener detects is the rate of rate change, and a constant
    /// slope disappears into the music where a smoothstep's mid-curve
    /// slope (1.5× the mean) would announce itself. The window ends
    /// one segment handoff (0.5 s) before the out point, so the deck
    /// arrives at the seam already at its matched rate.
    static func rampRate(
        at position: TimeInterval,
        start: TimeInterval,
        end: TimeInterval,
        target: Float
    ) -> Float {
        guard end > start else { return position >= end ? target : 1 }
        let u = Float(min(1, max(0, (position - start) / (end - start))))
        return 1 + (target - 1) * u
    }

    // MARK: - Gain-ride release

    /// How fast a transition gain ride is let go of once the overlap
    /// is over, in dB per second. A lift walks back down slowly — a
    /// sag is what 0.3 dB/s exists to hide — while a cut climbs back
    /// faster, 1.2 dB/s, so the new track is home inside its first
    /// phrase instead of sounding muffled for a verse. These are the
    /// release slopes the hand-over is tuned against; keep them in
    /// step with the planner's ride caps (±4 dB).
    static let rideReleaseBoostDBPerSecond: Double = 0.3
    static let rideReleaseCutDBPerSecond: Double = 1.2

    /// The ride level, in dB, `elapsed` seconds after the overlap
    /// ended: a linear-in-dB walk back to 0 at the slope for the
    /// ride's sign. Never overshoots, never changes sign.
    static func rideReleaseDB(ride: Double, elapsed: TimeInterval) -> Double {
        guard ride != 0, ride.isFinite else { return 0 }
        let slope = ride < 0 ? rideReleaseCutDBPerSecond : rideReleaseBoostDBPerSecond
        let released = slope * max(0, elapsed)
        return ride > 0 ? max(0, ride - released) : min(0, ride + released)
    }

    private static func clamped(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}
#endif
