import XCTest

@testable import HAoMusic

/// Phase 5 (0.3.0): Kugou search-suggestion mapping — the pure step
/// behind KugouMusicAPI.searchSuggestions. The live endpoint
/// (searchtip.kugou.com/getSearchTip) was verified 2026-12-03: a bare
/// GET returns status 1 with data[].RecordDatas[].HintInfo rows. These
/// tests drive the mapping from canned JSON in that exact shape; no
/// network, no singletons.
final class KugouSearchSuggestionsTests: XCTestCase {
    /// The live response shape, trimmed to the fields the mapping reads.
    private var liveSample: [String: Any] {
        [
            "status": 1,
            "error_code": 0,
            "data": [
                ["LableName": "", "RecordCount": 5, "RecordDatas": [
                    ["HintInfo": "周杰伦"],
                    ["HintInfo": "周杰伦 告白气球"],
                    ["HintInfo": "周杰伦 发如雪"],
                    ["HintInfo": "周杰伦 告白气球"],
                    ["HintInfo": "   "],
                ]],
                ["LableName": "MV", "RecordCount": 2, "RecordDatas": [
                    ["HintInfo": "周杰伦 - 晴天"],
                    ["HintInfo": "周杰伦 - 稻香"],
                ]],
                ["LableName": "专辑", "RecordCount": 2, "RecordDatas": [
                    ["HintInfo": "周杰伦 - 魔杰座"],
                    ["HintInfo": "周杰伦 - 我很忙"],
                ]],
            ],
        ]
    }

    func testLiveShapeFlattensAllGroupsInOrder() {
        XCTAssertEqual(KugouMusicAPI.suggestionKeywords(from: liveSample), [
            "周杰伦", "周杰伦 告白气球", "周杰伦 发如雪",
            "周杰伦 - 晴天", "周杰伦 - 稻香",
            "周杰伦 - 魔杰座", "周杰伦 - 我很忙",
        ])
    }

    func testDuplicatesAndBlanksAreDropped() {
        // The live sample repeats one keyword and carries one blank row;
        // the flattened list has 7 entries, not 9.
        XCTAssertEqual(KugouMusicAPI.suggestionKeywords(from: liveSample).count, 7)
    }

    func testNonSuccessStatusReturnsEmpty() {
        var json = liveSample
        json["status"] = 0
        XCTAssertEqual(KugouMusicAPI.suggestionKeywords(from: json), [])
    }

    func testMissingDataReturnsEmpty() {
        XCTAssertEqual(KugouMusicAPI.suggestionKeywords(from: ["status": 1]), [])
    }

    func testEmptyGroupsReturnEmpty() {
        XCTAssertEqual(KugouMusicAPI.suggestionKeywords(from: ["status": 1, "data": []]), [])
    }

    func testRecordsWithoutHintInfoAreSkipped() {
        let json: [String: Any] = ["status": 1, "data": [
            ["RecordDatas": [["Other": "x"], ["HintInfo": "ok"]]],
        ]]
        XCTAssertEqual(KugouMusicAPI.suggestionKeywords(from: json), ["ok"])
    }
}
