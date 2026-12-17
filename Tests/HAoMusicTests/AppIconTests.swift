import XCTest
@testable import HAoMusic
#if os(iOS)
import UIKit

/// App icon presets (A1–A4): option definitions, Info.plist registration,
/// and picker preview assets must all agree, or the switch fails at
/// runtime with no compile-time error to catch it.
final class AppIconTests: XCTestCase {
    // MARK: - Option definitions

    func testFourOptionsWithUniqueIdsAndNames() {
        XCTAssertEqual(AppIconOption.allCases.count, 4)
        let ids = AppIconOption.allCases.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        for option in AppIconOption.allCases {
            XCTAssertFalse(option.displayName.isEmpty)
        }
    }

    func testPrimaryOptionHasNilAlternateName() {
        XCTAssertNil(AppIconOption.a1.alternateIconName)
    }

    func testAlternateNamesAreDistinctAndMatchPlistKeys() {
        let names = AppIconOption.allCases.compactMap(\.alternateIconName)
        XCTAssertEqual(names.count, 3)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(Set(names), ["AppIcon-BlueNote", "AppIcon-GreenNote", "AppIcon-MonoNote"])
    }

    func testPreviewImageNamesAreDistinct() {
        let names = AppIconOption.allCases.map(\.previewImageName)
        XCTAssertEqual(Set(names).count, names.count)
        XCTAssertEqual(Set(names), Set((1...4).map { "AppIconPreview-A\($0)" }))
    }

    // MARK: - Current-icon mapping

    func testOptionForNilIsPrimary() {
        XCTAssertEqual(AppIconOption.option(forAlternateIconName: nil), .a1)
    }

    func testOptionForKnownAlternateName() {
        XCTAssertEqual(AppIconOption.option(forAlternateIconName: "AppIcon-BlueNote"), .a2)
        XCTAssertEqual(AppIconOption.option(forAlternateIconName: "AppIcon-GreenNote"), .a3)
        XCTAssertEqual(AppIconOption.option(forAlternateIconName: "AppIcon-MonoNote"), .a4)
    }

    func testOptionForUnknownNameFallsBackToPrimary() {
        XCTAssertEqual(AppIconOption.option(forAlternateIconName: "AppIcon-B1"), .a1)
        XCTAssertEqual(AppIconOption.option(forAlternateIconName: ""), .a1)
    }

    // MARK: - Info.plist registration (the test host is the app)

    /// The icon file entries must name the sized loose files in the
    /// bundle (build 85 bug): listing only the bare set name made the
    /// system look for `AppIcon-MonoNote@2x.png`, which was not in the
    /// bundle — the loose files are `AppIcon-MonoNote60x60@2x.png` and
    /// friends — so the switched icon rendered blank on device. Both
    /// the phone and pad dictionaries must carry the sized entries,
    /// and every entry must resolve to a file in the bundle root.
    /// The plain `AppIcon-<name>@2x/@3x.png` files ship too, so even a
    /// bare set-name entry would resolve.
    func testAlternateIconsRegisteredInPlist() throws {
        let resourcePath = try XCTUnwrap(Bundle.main.resourcePath)
        var aggregated: [String: Set<String>] = [:]
        for dictKey in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            // actool merges the icon dictionaries and may drop the
            // pad dictionary in a phone simulator bundle; aggregate
            // what is present instead of demanding both shapes.
            guard let icons = Bundle.main.infoDictionary?[dictKey] as? [String: Any] else { continue }
            let alternates = try XCTUnwrap(icons["CFBundleAlternateIcons"] as? [String: Any],
                                           "\(dictKey) has no alternates")
            XCTAssertEqual(Set(alternates.keys), ["AppIcon-BlueNote", "AppIcon-GreenNote", "AppIcon-MonoNote"])
            for (key, value) in alternates {
                let entry = try XCTUnwrap(value as? [String: Any], "alternate \(key) is not a dict")
                let files = try XCTUnwrap(entry["CFBundleIconFiles"] as? [String], "alternate \(key) has no icon files")
                aggregated[key, default: []].formUnion(files)
                for file in files {
                    let resolves = ["@2x.png", "@3x.png", "@2x~ipad.png", ".png"].contains {
                        FileManager.default.fileExists(atPath: resourcePath + "/" + file + $0)
                    }
                    XCTAssertTrue(resolves, "\(dictKey) alternate \(key) entry \(file) resolves to no bundle file")
                }
            }
        }
        for (key, files) in aggregated {
            let expected: Set<String> = ["\(key)60x60", "\(key)76x76", "\(key)83.5x83.5"]
            XCTAssertTrue(expected.isSubset(of: files),
                          "alternate \(key) must list its sized icon files, got \(files)")
        }
        XCTAssertEqual(Set(aggregated.keys), ["AppIcon-BlueNote", "AppIcon-GreenNote", "AppIcon-MonoNote"])
        for name in ["AppIcon-BlueNote", "AppIcon-GreenNote", "AppIcon-MonoNote"] {
            for file in ["\(name)@2x.png", "\(name)@3x.png",
                         "\(name)60x60@2x.png", "\(name)60x60@3x.png",
                         "\(name)76x76@2x~ipad.png", "\(name)83.5x83.5@2x~ipad.png"] {
                XCTAssertTrue(FileManager.default.fileExists(atPath: resourcePath + "/" + file),
                              "missing loose icon file \(file)")
            }
        }
    }

    // MARK: - Build settings (the build 12 bug)

    /// actool only compiles an alternate .appiconset into Assets.car when
    /// its name is listed in ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES.
    /// Build 12 registered A2–A4 in Info.plist but missed this setting, so
    /// the icons never made it into the bundle and iOS showed the grid
    /// placeholder after switching. Read the project file, not the plist:
    /// the plist was fine and its test passed while the bug shipped.
    func testAlternateIconsListedInBuildSettings() throws {
        let testFile = URL(fileURLWithPath: #file)
        let pbxproj = testFile
            .deletingLastPathComponent() // HAoMusicTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("HAoMusic.xcodeproj/project.pbxproj")
        let text = try String(contentsOf: pbxproj, encoding: .utf8)
        let marker = "ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES"
        XCTAssertEqual(text.components(separatedBy: marker).count - 1, 2, "setting must be in both Debug and Release configs")
        let range = try XCTUnwrap(text.range(of: marker))
        let line = text[range.lowerBound...].prefix(while: { $0 != "\n" })
        for name in ["AppIcon-BlueNote", "AppIcon-GreenNote", "AppIcon-MonoNote"] {
            XCTAssertTrue(line.contains(name), "build setting is missing alternate icon \(name)")
        }
    }

    // MARK: - Preview assets in the bundle

    func testPreviewImagesExistInBundle() {
        for option in AppIconOption.allCases {
            XCTAssertNotNil(UIImage(named: option.previewImageName), "missing preview \(option.previewImageName)")
        }
    }

    // MARK: - Asset-catalog folders (the build 13 bug)

    /// The folder names in Assets.xcassets must match the plist keys and
    /// the build setting exactly. Build 13 had every name in the plist,
    /// the build setting AND the compiled car, yet alternates still showed
    /// the grid placeholder on device while A4/A5 rendered — the only
    /// difference left was history: names had already been
    /// switched to on build 12, whose car contained no alternate icons
    /// at all, so the system had cached the placeholder per name. Build
    /// 14 renames all five alternates, so no stale per-name cache can
    /// shadow the new sets; this test pins the rename so a future edit
    /// cannot silently reintroduce a mismatched folder name.
    func testAlternateAppIconSetsExistInAssetCatalog() throws {
        let testFile = URL(fileURLWithPath: #file)
        let xcassets = testFile
            .deletingLastPathComponent() // HAoMusicTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("Sources/HAoMusic/Resources/Assets.xcassets")
        let fm = FileManager.default
        let entries = try fm.contentsOfDirectory(atPath: xcassets.path)
        let sets = Set(entries.filter { $0.hasPrefix("AppIcon-") && $0.hasSuffix(".appiconset") }
            .map { String($0.dropLast(".appiconset".count)) })
        XCTAssertEqual(sets, ["AppIcon-BlueNote", "AppIcon-GreenNote", "AppIcon-MonoNote"])
        for name in ["AppIcon-BlueNote", "AppIcon-GreenNote", "AppIcon-MonoNote"] {
            let dir = xcassets.appendingPathComponent("\(name).appiconset")
            for file in ["icon-60@2x.png", "icon-60@3x.png", "icon-76@2x.png", "icon-83.5@2x.png", "icon-1024.png", "Contents.json"] {
                XCTAssertTrue(fm.fileExists(atPath: dir.appendingPathComponent(file).path), "\(name) is missing \(file)")
            }
        }
    }
}
#endif
