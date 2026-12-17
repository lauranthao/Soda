import XCTest
@testable import HAoMusic

/// -460 (Kumone v0.4.0): the eapi User-Agent must match the profile the
/// encrypted header claims. An iPhone UA beside a desktop header is what
/// the risk control answers with -460, so the iOS-profile songURL attempt
/// and the desktop retry must each send their own UA.
final class MusicClientUserAgentTests: XCTestCase {
    func testIOSProfileUsesIPhoneUserAgent() {
        XCTAssertEqual(
            MusicClient.userAgent(forHeader: ["os": "ios", "appver": "9.0.90",
                                              "osver": "16.2", "channel": "distribution"]),
            "NeteaseMusic 9.0.90/5038 (iPhone; iOS 16.2; zh_CN)")
    }

    func testDesktopProfileUsesDesktopUserAgent() {
        XCTAssertEqual(
            MusicClient.userAgent(forHeader: ["os": "pc", "appver": "3.1.17.204416",
                                              "osver": "Microsoft-Windows-10-Professional-build-19045-64bit"]),
            "NeteaseMusic/3.1.17.204416 (Windows 10; zh_CN)")
    }

    func testOSXProfileUsesDesktopUserAgent() {
        XCTAssertEqual(
            MusicClient.userAgent(forHeader: ["os": "osx"]),
            "NeteaseMusic/3.1.17.204416 (Windows 10; zh_CN)")
    }

    func testMissingOSDefaultsToDesktopUserAgent() {
        XCTAssertEqual(
            MusicClient.userAgent(forHeader: [:]),
            "NeteaseMusic/3.1.17.204416 (Windows 10; zh_CN)")
    }
}
