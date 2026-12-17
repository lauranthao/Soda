import XCTest
@testable import HAoMusic
#if os(iOS)
import UIKit

final class AppIconTests: XCTestCase {
    func testSinglePrimaryIconOnly() {
        for dictKey in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            if let icons = Bundle.main.infoDictionary?[dictKey] as? [String: Any] {
                let alternates = icons["CFBundleAlternateIcons"] as? [String: Any]
                XCTAssertTrue(alternates?.isEmpty ?? true, "Soda ships one icon only")
            }
        }
        XCTAssertNil(UIApplication.shared.alternateIconName)
    }

    func testNoAlternateIconSetsInAssetCatalog() throws {
        let testFile = URL(fileURLWithPath: #file)
        let xcassets = testFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Sources/HAoMusic/Resources/Assets.xcassets")
        let entries = try FileManager.default.contentsOfDirectory(atPath: xcassets.path)
        let sets = entries.filter { $0.hasSuffix(".appiconset") }
        XCTAssertEqual(sets, ["AppIcon.appiconset"])
    }
}
#endif
