import XCTest
@testable import HAoMusic

final class SodaTests: XCTestCase {
    func testSongDurationText() {
        let song = Song(name: "a", artist: "b", durationMS: 185000, platform: .local, handle: "1")
        XCTAssertEqual(song.durationText, "3:05")
    }
    func testSongDecodesMissingFields() throws {
        let data = Data(#"{"name":"a","artist":"b","platform":"local","handle":"1"}"#.utf8)
        let song = try JSONDecoder().decode(Song.self, from: data)
        XCTAssertEqual(song.album, "")
        XCTAssertEqual(song.durationMS, 0)
    }
    func testLocalFileUsesFileNameOnly() {
        let song = Song(name: "a", artist: "b", platform: .local, handle: "1", localFile: "/etc/passwd")
        XCTAssertEqual(song.localFileURL?.lastPathComponent, "passwd")
        XCTAssertFalse(song.localFileURL?.path.hasPrefix("/etc") ?? true)
    }
    func testQualityNames() {
        XCTAssertEqual(Quality.allCases.count, 5)
        XCTAssertEqual(Quality.master.name, "母带")
    }
}
