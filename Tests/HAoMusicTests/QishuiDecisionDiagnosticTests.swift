import Foundation
import XCTest

@testable import HAoMusic

/// Phase 7 C (0.3.0): `QishuiPassportSession.decisionDiagnostic` 的四个分支。
/// 覆盖 `url` 为字符串 / 对象 / 缺失 / 其他类型四种情况；被测函数是
/// 同步静态纯函数，不触网络、不碰单例，断言里不写 await。
final class QishuiDecisionDiagnosticTests: XCTestCase {
    func testStringURL() {
        let result = QishuiPassportSession.decisionDiagnostic([
            "url": "https://api.qishui.com/passport/web/verify",
            "verify_from": "unit-test",
        ])
        XCTAssertEqual(result["urlType"] as? String, "string")
        XCTAssertEqual(result["urlHost"] as? String, "api.qishui.com")
        XCTAssertEqual(result["urlPath"] as? String, "/passport/web/verify")
        XCTAssertEqual(result["urlAccepted"] as? Bool, true)
        XCTAssertEqual(result["verifyFrom"] as? String, "unit-test")
    }

    func testNonOfficialStringURLIsNotAccepted() {
        let result = QishuiPassportSession.decisionDiagnostic([
            "url": "https://example.com/passport/web/verify",
        ])
        XCTAssertEqual(result["urlType"] as? String, "string")
        XCTAssertEqual(result["urlAccepted"] as? Bool, false)
    }

    func testObjectURL() {
        let result = QishuiPassportSession.decisionDiagnostic([
            "url": ["host": "api.qishui.com", "path": "/passport/web/verify?x=1"],
        ])
        XCTAssertEqual(result["urlType"] as? String, "object")
        XCTAssertEqual(result["urlHost"] as? String, "api.qishui.com")
        XCTAssertEqual(result["urlPath"] as? String, "/passport/web/verify")
        XCTAssertEqual(result["urlAccepted"] as? Bool, true)
        XCTAssertEqual(result["urlKeys"] as? [String], ["host", "path"])
    }

    func testMissingURL() {
        let result = QishuiPassportSession.decisionDiagnostic(["verify_from": "unit-test"])
        XCTAssertEqual(result["urlType"] as? String, "missing")
        XCTAssertEqual(result["urlAccepted"] as? Bool, false)
    }

    func testNumberURLFallsIntoDefaultBranch() {
        // 数字既不是 String 也不是字典、不是 nil：走 default 分支。
        // 旧代码这里是 `type(of: raw!)`；新代码用 if let，不再强制解包。
        let result = QishuiPassportSession.decisionDiagnostic(["url": 42])
        XCTAssertEqual(result["urlType"] as? String, "Int")
        XCTAssertEqual(result["urlAccepted"] as? Bool, false)
    }

    func testArrayURLFallsIntoDefaultBranch() {
        let result = QishuiPassportSession.decisionDiagnostic(["url": ["a", "b"]])
        XCTAssertEqual(result["urlType"] as? String, "Array<String>")
        XCTAssertEqual(result["urlAccepted"] as? Bool, false)
    }

    func testNullURLFallsIntoDefaultBranch() {
        // NSNull 是非 nil 的对象：不命中 `case nil`，走 default 分支。
        let result = QishuiPassportSession.decisionDiagnostic(["url": NSNull()])
        XCTAssertEqual(result["urlType"] as? String, "NSNull")
        XCTAssertEqual(result["urlAccepted"] as? Bool, false)
    }
}
