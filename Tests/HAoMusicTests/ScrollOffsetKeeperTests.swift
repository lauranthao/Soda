import UIKit
import XCTest

@testable import HAoMusic

/// ScrollOffsetKeeper regression tests (0.3.0 build 9).
///
/// Build 8's keeper never restored the offset on pop-back: `attach`
/// early-returned for the same scroll view (so the restore never ran),
/// and the KVO observer saved the jumped offset as the new position
/// while the page was covered. These tests reproduce that exact
/// sequence — scroll, cover (push), the system jumps the offset while
/// covered, uncover (pop) — and assert the offset comes back to where
/// the user was.
///
/// UIKit-only: run with `xcodebuild test` (Bitrise). They cannot compile
/// on the Linux Swift toolchain.
@MainActor
final class ScrollOffsetKeeperTests: XCTestCase {

    private var window: UIWindow!
    private var scrollView: UIScrollView!
    private var keeper: ScrollOffsetKeeper!

    override func setUp() {
        super.setUp()
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        scrollView = UIScrollView(frame: window.bounds)
        scrollView.contentSize = CGSize(width: 390, height: 3000)
        window.addSubview(scrollView)
        keeper = ScrollOffsetKeeper()
        keeper.attach(scrollView)
        // Let the initial attach settle (its 0.3s guard) so the keeper
        // is idle, not restoring, before each test drives it.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
    }

    override func tearDown() {
        keeper = nil
        scrollView.removeFromSuperview()
        scrollView = nil
        window.isHidden = true
        window = nil
        super.tearDown()
    }

    /// The pop-back jump, reproduced: the offset must come back to where
    /// the user was after the page is covered and uncovered.
    func testPopBackRestoresSavedOffset() {
        // User scrolls to y=500.
        scrollView.contentOffset = CGPoint(x: 0, y: 500)
        XCTAssertEqual(keeper.savedOffset?.y, 500)
        // Push a detail: the page is covered.
        keeper.pageDisappeared()
        // While covered, the system jumps the offset (the bug: build 8
        // saved this as the new position).
        scrollView.contentOffset = CGPoint(x: 0, y: 382)
        XCTAssertEqual(keeper.savedOffset?.y, 500,
                       "offset changes while covered must not overwrite the saved position")
        // Pop back: the page reappears.
        keeper.pageAppeared()
        // Let the async restore run.
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        XCTAssertEqual(scrollView.contentOffset.y, 500)
    }

    /// Normal scrolling keeps saving the position (no false restore).
    func testUserScrollSavesOffset() {
        scrollView.contentOffset = CGPoint(x: 0, y: 120)
        XCTAssertEqual(keeper.savedOffset?.y, 120)
        scrollView.contentOffset = CGPoint(x: 0, y: 260)
        XCTAssertEqual(keeper.savedOffset?.y, 260)
        // No restore should have moved the offset.
        XCTAssertEqual(scrollView.contentOffset.y, 260)
    }

    /// A page that was never scrolled (at the top) comes back to the top.
    func testTopPageComesBackToTop() {
        keeper.pageDisappeared()
        scrollView.contentOffset = CGPoint(x: 0, y: 118)
        keeper.pageAppeared()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        XCTAssertEqual(scrollView.contentOffset.y,
                       -scrollView.adjustedContentInset.top, accuracy: 0.5)
    }

    /// Re-attaching to the same scroll view while a restore is in flight
    /// must not drop the restore (build 8 returned silently here).
    func testReattachKeepsRestore() {
        scrollView.contentOffset = CGPoint(x: 0, y: 400)
        keeper.pageDisappeared()
        scrollView.contentOffset = CGPoint(x: 0, y: 200)
        keeper.pageAppeared()
        // The probe re-lays out and re-attaches to the same scroll view.
        keeper.attach(scrollView)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.5))
        XCTAssertEqual(scrollView.contentOffset.y, 400)
    }
}
