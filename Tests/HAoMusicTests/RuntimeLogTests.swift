import XCTest
@testable import HAoMusic

/// Runtime log privacy and filtering: credentials and links must
/// never reach an export, categories filter, export carries a header.
@MainActor
final class RuntimeLogTests: XCTestCase {
    func testSanitizeStripsLinksAndCredentials() {
        let cleaned = RuntimeLog.sanitize(
            "open https://example.com/a?x=1 cookie=abc123 token: xyz password=hunter2")
        XCTAssertFalse(cleaned.contains("example.com"))
        XCTAssertFalse(cleaned.contains("abc123"))
        XCTAssertFalse(cleaned.contains("xyz"))
        XCTAssertFalse(cleaned.contains("hunter2"))
    }

    func testFilterAndExportHeader() {
        let log = RuntimeLog.shared
        log.clear()
        log.log(RuntimeLog.Category.launch, "boot")
        log.log(RuntimeLog.Category.download, "done track=1")
        XCTAssertEqual(log.filtered(RuntimeLog.Category.download).count, 1)
        XCTAssertEqual(log.filtered("全部").count, 2)
        let text = log.exportText(category: RuntimeLog.Category.launch)
        XCTAssertTrue(text.contains("boot"))
        XCTAssertFalse(text.contains("done track=1"))
        log.clear()
    }

    func testCategoriesCoverRequiredAreas() {
        XCTAssertEqual(RuntimeLog.Category.all.count, 8)
    }
}
