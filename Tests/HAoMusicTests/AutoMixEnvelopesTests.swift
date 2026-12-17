import Foundation
import XCTest

@testable import HAoMusic

/// The two pure curve helpers the AutoMix execution layer runs on:
/// the pre-seam tempo-ramp rate and the post-promotion gain-ride release.
/// Both are pure functions over numbers — no player, no tap, no device —
/// so they are pinned here instead of on a phone.
///
/// Xcode-only: the helpers live in an iOS-gated file, so these tests
/// cannot compile on Linux. Run them with `xcodebuild test`.
final class AutoMixEnvelopesTests: XCTestCase {

    // MARK: - Tempo-ramp rate

    func testRampRateBeforeWindowIsUnity() {
        XCTAssertEqual(AutoMixEnvelopes.rampRate(at: 10, start: 20, end: 33, target: 1.06),
                       1, accuracy: 0.0001)
    }

    func testRampRateAtStartIsUnity() {
        XCTAssertEqual(AutoMixEnvelopes.rampRate(at: 20, start: 20, end: 33, target: 1.06),
                       1, accuracy: 0.0001)
    }

    func testRampRateMidpointIsHalfway() {
        XCTAssertEqual(AutoMixEnvelopes.rampRate(at: 26.5, start: 20, end: 33, target: 1.06),
                       1.03, accuracy: 0.0001)
    }

    func testRampRateAtEndIsTarget() {
        XCTAssertEqual(AutoMixEnvelopes.rampRate(at: 33, start: 20, end: 33, target: 1.06),
                       1.06, accuracy: 0.0001)
    }

    func testRampRatePastEndHoldsTarget() {
        XCTAssertEqual(AutoMixEnvelopes.rampRate(at: 40, start: 20, end: 33, target: 0.94),
                       0.94, accuracy: 0.0001)
    }

    func testRampRateSlowingDeck() {
        XCTAssertEqual(AutoMixEnvelopes.rampRate(at: 26.5, start: 20, end: 33, target: 0.94),
                       0.97, accuracy: 0.0001)
    }

    func testRampRateDegenerateWindow() {
        XCTAssertEqual(AutoMixEnvelopes.rampRate(at: 10, start: 20, end: 20, target: 1.06),
                       1, accuracy: 0.0001)
        XCTAssertEqual(AutoMixEnvelopes.rampRate(at: 20, start: 20, end: 20, target: 1.06),
                       1.06, accuracy: 0.0001)
    }

    // MARK: - Gain-ride release

    func testRideReleaseBoostStartsAtRide() {
        XCTAssertEqual(AutoMixEnvelopes.rideReleaseDB(ride: 4, elapsed: 0),
                       4, accuracy: 0.0001)
    }

    func testRideReleaseBoostWalksDownSlowly() {
        // +4 dB at 0.3 dB/s: 10 s in, 1 dB remains.
        XCTAssertEqual(AutoMixEnvelopes.rideReleaseDB(ride: 4, elapsed: 10),
                       1, accuracy: 0.0001)
    }

    func testRideReleaseBoostReachesUnity() {
        XCTAssertEqual(AutoMixEnvelopes.rideReleaseDB(ride: 4, elapsed: 14),
                       0, accuracy: 0.0001)
    }

    func testRideReleaseCutWalksUpFaster() {
        // −4 dB at 1.2 dB/s: home in ~3.3 s.
        XCTAssertEqual(AutoMixEnvelopes.rideReleaseDB(ride: -4, elapsed: 2),
                       -1.6, accuracy: 0.0001)
        XCTAssertEqual(AutoMixEnvelopes.rideReleaseDB(ride: -4, elapsed: 4),
                       0, accuracy: 0.0001)
    }

    func testRideReleaseNeverOvershoots() {
        XCTAssertEqual(AutoMixEnvelopes.rideReleaseDB(ride: 2, elapsed: 100),
                       0, accuracy: 0.0001)
        XCTAssertEqual(AutoMixEnvelopes.rideReleaseDB(ride: -2, elapsed: 100),
                       0, accuracy: 0.0001)
    }

    func testRideReleaseZeroRideStaysZero() {
        XCTAssertEqual(AutoMixEnvelopes.rideReleaseDB(ride: 0, elapsed: 5),
                       0, accuracy: 0.0001)
    }

    func testRideReleaseNegativeElapsedHoldsRide() {
        XCTAssertEqual(AutoMixEnvelopes.rideReleaseDB(ride: 4, elapsed: -2),
                       4, accuracy: 0.0001)
        XCTAssertEqual(AutoMixEnvelopes.rideReleaseDB(ride: -4, elapsed: -2),
                       -4, accuracy: 0.0001)
    }
}
