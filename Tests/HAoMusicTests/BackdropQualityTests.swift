import XCTest
@testable import HAoMusic

/// The two pure functions behind the
/// player backdrop — tier resolution (setting × Low Power Mode × thermal
/// state) and the downbeat vignette pulse. No UI, no singletons, no
/// network; the backdrop view itself is only verifiable on device.
final class BackdropQualityTests: XCTestCase {
    // MARK: - Tier resolution (opt 1)

    func testAutoResolvesToHighWhenIdle() {
        XCTAssertEqual(
            BackdropRenderQuality.resolved(setting: .auto, lowPowerMode: false, thermalState: .nominal),
            .high)
    }

    func testAutoAndHighDropOneTierUnderLoad() {
        XCTAssertEqual(
            BackdropRenderQuality.resolved(setting: .auto, lowPowerMode: true, thermalState: .nominal),
            .standard)
        XCTAssertEqual(
            BackdropRenderQuality.resolved(setting: .high, lowPowerMode: false, thermalState: .serious),
            .standard)
        XCTAssertEqual(
            BackdropRenderQuality.resolved(setting: .high, lowPowerMode: false, thermalState: .critical),
            .standard)
    }

    func testFairThermalDoesNotDropATier() {
        XCTAssertEqual(
            BackdropRenderQuality.resolved(setting: .high, lowPowerMode: false, thermalState: .fair),
            .high)
    }

    func testStandardAndLowNeverMove() {
        XCTAssertEqual(
            BackdropRenderQuality.resolved(setting: .standard, lowPowerMode: true, thermalState: .critical),
            .standard)
        XCTAssertEqual(
            BackdropRenderQuality.resolved(setting: .low, lowPowerMode: true, thermalState: .critical),
            .low)
    }

    func testRenderParameters() {
        XCTAssertEqual(BackdropRenderQuality.renderParameters(for: .high).downsample, 4)
        XCTAssertEqual(BackdropRenderQuality.renderParameters(for: .high).blurRadius, 20)
        XCTAssertEqual(BackdropRenderQuality.renderParameters(for: .standard).blurRadius, 12)
        XCTAssertEqual(BackdropRenderQuality.renderParameters(for: .low).downsample, 8)
        XCTAssertEqual(BackdropRenderQuality.renderParameters(for: .low).blurRadius, 10)
    }

    // MARK: - Downbeat vignette pulse (beaut 6)

    func testNoDownbeatsIsRest() {
        XCTAssertEqual(DownbeatVignette.opacity(downbeats: [], position: 10), 0.10, accuracy: 0.001)
    }

    func testBeforeFirstDownbeatIsRest() {
        XCTAssertEqual(DownbeatVignette.opacity(downbeats: [5, 10], position: 2), 0.10, accuracy: 0.001)
    }

    func testOnTheDownbeatIsPeak() {
        XCTAssertEqual(DownbeatVignette.opacity(downbeats: [5, 10], position: 5), 0.28, accuracy: 0.001)
    }

    func testPulseDecaysBackToRest() {
        // Halfway through the 0.4s decay the swell is a quarter of peak.
        let mid = DownbeatVignette.opacity(downbeats: [5, 10], position: 5.2)
        XCTAssertEqual(mid, 0.10 + 0.18 * 0.25, accuracy: 0.001)
        XCTAssertEqual(DownbeatVignette.opacity(downbeats: [5, 10], position: 5.5), 0.10, accuracy: 0.001)
    }

    func testAfterLastDownbeatIsRest() {
        XCTAssertEqual(DownbeatVignette.opacity(downbeats: [5, 10], position: 60), 0.10, accuracy: 0.001)
    }
}
