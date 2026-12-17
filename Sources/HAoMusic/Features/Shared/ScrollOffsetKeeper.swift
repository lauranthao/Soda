import SwiftUI
import UIKit

/// Keeps a ScrollView's scroll position across a navigation push / pop.
///
/// SwiftUI's `.scrollPosition` anchor proved unreliable on device: the
/// page still landed ~118pt too far down on pop-back and snapped back
/// ~0.3s later. This reaches the underlying UIKit UIScrollView directly
/// instead — a probe finds the scroll view, watches its contentOffset,
/// saves it, and restores it (without animation) when the page comes
/// back, guarding the restore while the layout settles.
///
/// How the restore is triggered — this is the part build 8 got wrong:
/// the page's `.onAppear` / `.onDisappear`, wired by
/// `scrollOffsetKeeping(keeper:)`, tell the keeper when the page is
/// covered by a pushed detail and when it comes back. `pageDisappeared`
/// captures the offset authoritatively; `pageAppeared` restores it.
/// While the page is covered, offset changes are system-driven, never
/// the user's, so the KVO observer must NOT save them. Build 8 had two
/// holes here: (1) `attach` early-returned for the same scroll view, so
/// the restore never ran on pop-back at all; (2) the observer saved
/// whatever offset it saw while the page was covered, overwriting the
/// good position with the jumped one. Both are closed here, and
/// `ScrollOffsetKeeperTests` reproduces the exact sequence.
///
/// Usage: give the page a `@StateObject private var keeper =
/// ScrollOffsetKeeper()`, and put `.scrollOffsetKeeping(keeper: keeper)`
/// on the ScrollView's content (the direct child stack). One keeper per
/// page; the saved offset lives as long as the page's view identity
/// does, which survives a push / pop inside the same NavigationStack.
final class ScrollOffsetKeeper: NSObject, ObservableObject {
    /// The last user-driven content offset, in the scroll view's own
    /// coordinate space (includes the content inset, i.e. the value
    /// `contentOffset` itself holds). Nil until the user first scrolls.
    var savedOffset: CGPoint?
    /// True while we are actively holding the saved position after the
    /// page came back, so a layout pass that would move the offset gets
    /// corrected back instead of being saved as the new position.
    fileprivate var restoring = false
    /// Set when the page is at the very top (no saved offset yet) so a
    /// restore goes to the top inset instead of to a stale point.
    fileprivate var startsAtTop = true
    /// True while the app is backgrounded; offsets read during a snapshot
    /// layout are not trustworthy, so we stop saving then.
    fileprivate var suspended = false
    /// True while the page is covered by a pushed detail (between
    /// `pageDisappeared` and `pageAppeared`). While covered, offset
    /// changes are system-driven, never the user's, so they must not be
    /// saved as the new position.
    fileprivate var covered = false
    /// The offset captured when the page was covered. This is the
    /// authoritative "where the user was" — the KVO observer never
    /// writes it, only `pageDisappeared` does.
    fileprivate var coveredOffset: CGPoint?
    fileprivate weak var scrollView: UIScrollView?
    fileprivate var observations: [NSKeyValueObservation] = []
    fileprivate var settleWork: DispatchWorkItem?
    fileprivate var restoreScheduled = false
    fileprivate var applying = false

    override init() {
        super.init()
        suspended = UIApplication.shared.applicationState != .active
        NotificationCenter.default.addObserver(
            self, selector: #selector(suspend),
            name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(
            self, selector: #selector(resume),
            name: UIApplication.didBecomeActiveNotification, object: nil)
    }

    deinit {
        settleWork?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func suspend() {
        settleWork?.cancel()
        suspended = true
        restoring = false
    }

    @objc private func resume() {
        guard suspended else { return }
        suspended = false
        // If the page is covered, its reappearance restores it; restoring
        // a covered page now would fight the detail on top of it.
        if !covered { beginRestoring() }
    }

    /// Called by the page's `.onDisappear` (via `scrollOffsetKeeping`):
    /// the page is being covered by a pushed detail. Capture the offset
    /// authoritatively — this is where the user was.
    func pageDisappeared() {
        covered = true
        restoring = false
        settleWork?.cancel()
        if let scroll = scrollView {
            coveredOffset = scroll.contentOffset
            if !startsAtTop { savedOffset = scroll.contentOffset }
        }
    }

    /// Called by the page's `.onAppear` (via `scrollOffsetKeeping`):
    /// the page is visible again — first load, or back from a pushed
    /// detail. If it was covered, restore the offset captured at cover
    /// time. On first load there is no covered offset and this is a
    /// no-op.
    func pageAppeared() {
        guard covered else { return }
        covered = false
        if let offset = coveredOffset {
            savedOffset = offset
            startsAtTop = false
        }
        beginRestoring()
    }

    /// Called by the probe when it finds (or re-finds) the scroll view.
    func attach(_ scroll: UIScrollView) {
        if scrollView === scroll {
            // Same scroll view (the page came back after a pop, or the
            // probe re-laid out). If a restore is in flight, make sure
            // it is scheduled — build 8 returned here silently, which
            // is why the restore never ran on pop-back.
            if restoring { scheduleRestore() }
            return
        }
        if let old = scrollView {
            old.panGestureRecognizer.removeTarget(
                self, action: #selector(userDidScroll))
        }
        observations.removeAll()
        scrollView = scroll
        scroll.panGestureRecognizer.addTarget(
            self, action: #selector(userDidScroll))
        if savedOffset == nil { startsAtTop = true }
        observations = [
            scroll.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
                guard let self, !self.applying else { return }
                if self.restoring { self.scheduleRestore() }
                else if self.covered { return }
                else if !self.suspended && !self.startsAtTop {
                    self.savedOffset = scroll.contentOffset
                }
            },
            scroll.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
                if self?.restoring == true { self?.scheduleRestore() }
            },
            scroll.observe(\.bounds, options: [.new]) { [weak self] _, _ in
                if self?.restoring == true { self?.scheduleRestore() }
            }
        ]
        if !suspended { beginRestoring() }
    }

    /// Called when the user starts a drag: the saved position is whatever
    /// the finger leaves behind, not a restore target.
    @objc fileprivate func userDidScroll() {
        guard let scroll = scrollView,
              scroll.panGestureRecognizer.state == .began
                || scroll.panGestureRecognizer.state == .changed else { return }
        settleWork?.cancel()
        restoring = false
        startsAtTop = false
        savedOffset = scroll.contentOffset
    }

    private func beginRestoring() {
        restoring = true
        scheduleRestore()
    }

    private func scheduleRestore() {
        guard !restoreScheduled, !suspended else { return }
        restoreScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.restoreScheduled = false
            guard self.restoring, !self.suspended,
                  let scroll = self.scrollView, scroll.window != nil else { return }
            self.applying = true
            scroll.layoutIfNeeded()
            let offset = self.startsAtTop
                ? CGPoint(x: -scroll.adjustedContentInset.left,
                          y: -scroll.adjustedContentInset.top)
                : (self.savedOffset ?? scroll.contentOffset)
            if scroll.contentOffset != offset {
                UIView.performWithoutAnimation {
                    scroll.setContentOffset(offset, animated: false)
                }
            }
            self.applying = false
            // A pop-back can lay out more than once. Keep protecting the
            // saved position until those passes have settled.
            self.settleWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.startsAtTop = false
                if let scroll = self.scrollView {
                    self.savedOffset = scroll.contentOffset
                }
                self.restoring = false
            }
            self.settleWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
        }
    }
}

/// A transparent probe that finds the enclosing UIScrollView and hands it
/// to a ScrollOffsetKeeper. Put it as a `.background(...)` on the
/// ScrollView's content stack.
struct ScrollOffsetProbe: UIViewRepresentable {
    let keeper: ScrollOffsetKeeper

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.isUserInteractionEnabled = false
        view.keeper = keeper
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        view.keeper = keeper
        view.connect()
    }

    final class ProbeView: UIView {
        var keeper: ScrollOffsetKeeper?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            connect()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            connect()
        }

        func connect() {
            guard window != nil, let keeper else { return }
            var ancestor = superview
            while let view = ancestor {
                if let scroll = view as? UIScrollView {
                    keeper.attach(scroll)
                    return
                }
                ancestor = view.superview
            }
        }
    }
}

extension View {
    /// Attaches a `ScrollOffsetKeeper` to this page's root ScrollView and
    /// wires the page's appear / disappear lifecycle to it, so a push /
    /// pop keeps the scroll position. Put it on the ScrollView's content
    /// (the direct child stack), replacing a bare
    /// `.background(ScrollOffsetProbe(keeper:))`.
    func scrollOffsetKeeping(keeper: ScrollOffsetKeeper) -> some View {
        background(ScrollOffsetProbe(keeper: keeper))
            .onDisappear { keeper.pageDisappeared() }
            .onAppear { keeper.pageAppeared() }
    }
}
