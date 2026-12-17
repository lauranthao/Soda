import XCTest

@testable import HAoMusic

/// Effects parameter store: publish/load round-trip through the C
/// store, unknown-value fallback, reset, and the UserDefaults
/// preferences helpers. Pure logic — no audio hardware, no network,
/// no localized-string assertions.
final class EffectsParameterStoreTests: XCTestCase {
    override func setUp() {
        super.setUp()
        EffectsParameterStore.reset()
    }

    override func tearDown() {
        EffectsParameterStore.reset()
        super.tearDown()
    }

    func testAllOffRoundTrip() {
        XCTAssertEqual(EffectsParameterStore.load(), .allOff)
    }

    func testPublishLoadRoundTrip() {
        let parameters = EffectsParameters(
            spatial: .widener, reverb: .hall, accompanimentEnabled: true, dynamics: .night)
        EffectsParameterStore.publish(parameters)
        XCTAssertEqual(EffectsParameterStore.load(), parameters)
    }

    func testPublishLoadRoundTripEachSpatialEffect() {
        for effect in SpatialEffect.allCases {
            let parameters = EffectsParameters(
                spatial: effect, reverb: .off, accompanimentEnabled: false, dynamics: .off)
            EffectsParameterStore.publish(parameters)
            XCTAssertEqual(EffectsParameterStore.load().spatial, effect)
        }
    }

    func testPublishLoadRoundTripEachReverbScene() {
        for scene in ReverbScene.allCases {
            let parameters = EffectsParameters(
                spatial: .off, reverb: scene, accompanimentEnabled: false, dynamics: .off)
            EffectsParameterStore.publish(parameters)
            XCTAssertEqual(EffectsParameterStore.load().reverb, scene)
        }
    }

    func testPublishLoadRoundTripEachDynamicsMode() {
        for mode in DynamicsMode.allCases {
            let parameters = EffectsParameters(
                spatial: .off, reverb: .off, accompanimentEnabled: false, dynamics: mode)
            EffectsParameterStore.publish(parameters)
            XCTAssertEqual(EffectsParameterStore.load().dynamics, mode)
        }
    }

    func testResetRestoresAllOff() {
        EffectsParameterStore.publish(EffectsParameters(
            spatial: .orbit8d, reverb: .ktv, accompanimentEnabled: true, dynamics: .leveling))
        EffectsParameterStore.reset()
        XCTAssertEqual(EffectsParameterStore.load(), .allOff)
    }

    func testUnknownCValuesFallBackToOff() {
        XCTAssertEqual(SpatialEffect(cValue: 99), .off)
        XCTAssertEqual(ReverbScene(cValue: -1), .off)
        XCTAssertEqual(DynamicsMode(cValue: 7), .off)
    }

    func testCValuesAreDistinctAndOffIsZero() {
        XCTAssertEqual(SpatialEffect.off.cValue, 0)
        XCTAssertEqual(Set(SpatialEffect.allCases.map(\.cValue)).count, SpatialEffect.allCases.count)
        XCTAssertEqual(ReverbScene.off.cValue, 0)
        XCTAssertEqual(Set(ReverbScene.allCases.map(\.cValue)).count, ReverbScene.allCases.count)
        XCTAssertEqual(DynamicsMode.off.cValue, 0)
        XCTAssertEqual(Set(DynamicsMode.allCases.map(\.cValue)).count, DynamicsMode.allCases.count)
    }

    func testPreferencesRoundTripInDedicatedSuite() {
        guard let defaults = UserDefaults(suiteName: "EffectsParameterStoreTests") else {
            XCTFail("could not create a test UserDefaults suite")
            return
        }
        defaults.removePersistentDomain(forName: "EffectsParameterStoreTests")
        defaults.set(SpatialEffect.crossfeed.rawValue, forKey: "spatial")
        defaults.set(ReverbScene.bathroom.rawValue, forKey: "reverb")
        defaults.set(true, forKey: "accompaniment")
        defaults.set(DynamicsMode.leveling.rawValue, forKey: "dynamics")
        XCTAssertEqual(EffectsPreferences.spatial(from: defaults, key: "spatial"), .crossfeed)
        XCTAssertEqual(EffectsPreferences.reverb(from: defaults, key: "reverb"), .bathroom)
        XCTAssertTrue(EffectsPreferences.accompaniment(from: defaults, key: "accompaniment"))
        XCTAssertEqual(EffectsPreferences.dynamics(from: defaults, key: "dynamics"), .leveling)
        // Unknown stored values fall back to off / false.
        defaults.set("not-a-case", forKey: "spatial")
        XCTAssertEqual(EffectsPreferences.spatial(from: defaults, key: "spatial"), .off)
        defaults.removePersistentDomain(forName: "EffectsParameterStoreTests")
    }
}
