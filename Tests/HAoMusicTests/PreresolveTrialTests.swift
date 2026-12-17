import Foundation
import XCTest

@testable import HAoMusic

/// Phase 8 A (0.3.0): B3 pre-resolve must never carry a trial fragment —
/// §9.3 invariant 5 ("试听片段永不缓存"). The normal resolve chain treats
/// trial data specially (fallback cache, unlock chain, trial toast, and
/// `loadResolvedURL` skips the caching loader while `isTrial` is set), but
/// a pre-resolved entry carries no trial flag: installed with `isTrial`
/// still false, a trial clip would be cached as the whole song and labelled
/// with the requested tier. `isPreresolvableNetEaseData` is the gate —
/// pure model tests: no singleton, no network, no audio.
final class PreresolveTrialTests: XCTestCase {

    private func decodeSongURLData(json: String) throws -> SongURLData {
        try JSONDecoder().decode(SongURLData.self, from: Data(json.utf8))
    }

    private func fullSongJSON() -> String {
        """
        {"id": 123456, "url": "https://example.com/song.mp3", "br": 320000, \
        "size": 12345678, "type": "mp3", "level": "hires", "fee": 0, \
        "time": 180000, "code": 200}
        """
    }

    private func trialSongJSON() -> String {
        """
        {"id": 123456, "url": "https://example.com/song.mp3", "br": 320000, \
        "size": 12345678, "type": "mp3", "level": "hires", "fee": 0, \
        "freeTrialInfo": {"start": 0, "end": 30}, "time": 180000, "code": 200}
        """
    }

    func testFullSongIsPreresolvable() throws {
        let data = try decodeSongURLData(json: fullSongJSON())
        XCTAssertTrue(PlayerService.isPreresolvableNetEaseData(data))
    }

    func testTrialFragmentIsRefused() throws {
        let data = try decodeSongURLData(json: trialSongJSON())
        XCTAssertNotNil(data.freeTrialInfo)
        XCTAssertFalse(PlayerService.isPreresolvableNetEaseData(data))
    }

    func testEmptyURLIsRefused() throws {
        let data = try decodeSongURLData(json: """
            {"id": 123456, "url": "", "br": 320000, "size": 0, "type": "mp3", \
            "level": "hires", "fee": 0, "time": 180000, "code": 200}
            """)
        XCTAssertFalse(PlayerService.isPreresolvableNetEaseData(data))
    }

    func testMissingURLIsRefused() throws {
        let data = try decodeSongURLData(json: """
            {"id": 123456, "br": 320000, "size": 0, "type": "mp3", \
            "level": "hires", "fee": 0, "time": 180000, "code": 200}
            """)
        XCTAssertNil(data.url)
        XCTAssertFalse(PlayerService.isPreresolvableNetEaseData(data))
    }

    func testTrialWithEmptyURLIsRefused() throws {
        let data = try decodeSongURLData(json: """
            {"id": 123456, "url": "", "br": 320000, "size": 0, "type": "mp3", \
            "level": "hires", "fee": 0, "freeTrialInfo": {"start": 0, "end": 30}, \
            "time": 180000, "code": 200}
            """)
        XCTAssertNotNil(data.freeTrialInfo)
        XCTAssertFalse(PlayerService.isPreresolvableNetEaseData(data))
    }
}
