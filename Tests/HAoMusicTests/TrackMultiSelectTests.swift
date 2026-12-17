import XCTest

@testable import HAoMusic

/// The multi-select download set — the selected
/// tracks, in list order, without local imports and without duplicates.
/// Pure function, no singletons, no network.
final class TrackMultiSelectTests: XCTestCase {

    private func makeTrack(id: Int) -> Track {
        let song = ProviderSong(id: id, name: "歌\(id)", artists: "歌手",
                                album: "专辑", coverURL: nil, duration: 180, source: .netease)
        return Track(id: id, song: song, artists: [ArtistRef(id: 1, name: "歌手")],
                     album: AlbumRef(id: 1, name: "专辑", picUrl: nil))
    }

    func testDownloadTargetsKeepsListOrderSkipsLocalAndDuplicates() {
        let tracks = [makeTrack(id: 1), makeTrack(id: 2), makeTrack(id: 3), makeTrack(id: 4)]
        let targets = TrackMultiSelect.downloadTargets(
            selectedIDs: [4, 1, 2, 2], tracks: tracks, localIDs: [2])
        // List order, not selection order; the local track (2) is out;
        // the duplicate selection of 2 never reaches the list anyway.
        XCTAssertEqual(targets.map(\.id), [1, 4])
    }

    func testDownloadTargetsEmptyWhenNothingSelected() {
        let tracks = [makeTrack(id: 1), makeTrack(id: 2)]
        XCTAssertTrue(TrackMultiSelect.downloadTargets(
            selectedIDs: [], tracks: tracks, localIDs: []).isEmpty)
    }

    func testDownloadTargetsEmptyWhenAllSelectedAreLocal() {
        let tracks = [makeTrack(id: 1), makeTrack(id: 2)]
        XCTAssertTrue(TrackMultiSelect.downloadTargets(
            selectedIDs: [1, 2], tracks: tracks, localIDs: [1, 2]).isEmpty)
    }

    func testDownloadTargetsIgnoresSelectedIDsNotOnScreen() {
        let tracks = [makeTrack(id: 1)]
        // A checked id from another page (or a stale set) never
        // enqueues a track that is not in this list.
        XCTAssertEqual(TrackMultiSelect.downloadTargets(
            selectedIDs: [1, 99], tracks: tracks, localIDs: []).map(\.id), [1])
    }
}
