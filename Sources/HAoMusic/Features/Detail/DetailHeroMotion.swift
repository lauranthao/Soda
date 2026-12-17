import SwiftUI

/// Detail-header scroll motion (leg 4, item 2): as a playlist / album
/// / artist page scrolls, the hero cover lags behind the scroll
/// (parallax), shrinks and blurs away, the hero title fades, and the
/// title shrinks into the navigation bar as its inline title.
/// Pulling down past the top stretches the cover instead.
///
/// The hero measures its own frame and writes a single collapse
/// progress (0 = expanded, 1 = title in the bar) into this store.
/// Only the hero and the small navigation-title view observe it, so
/// a scroll frame never re-renders the track list underneath.
@MainActor
final class DetailHeroMotionStore: ObservableObject {
    /// 0 expanded … 1 collapsed into the navigation bar.
    @Published private(set) var progress: CGFloat = 0

    func update(progress newValue: CGFloat) {
        let clamped = min(max(newValue, 0), 1)
        // Quantized: sub-step scroll frames must not republish.
        let quantized = (clamped * 200).rounded() / 200
        if quantized != progress { progress = quantized }
    }
}

/// Pure scroll math for the hero, kept apart from the views so tests
/// pin the curves without a scroll view.
enum DetailHeroMotionMath {
    /// Collapse progress from how far the hero has scrolled up
    /// (`delta` > 0 scrolling up) over the distance the collapse
    /// takes (roughly the cover height plus the title block).
    static func progress(delta: CGFloat, collapseDistance: CGFloat) -> CGFloat {
        guard collapseDistance > 0 else { return 0 }
        return min(max(delta / collapseDistance, 0), 1)
    }

    /// Parallax lag: the cover trails the scroll by this much, so it
    /// appears to sit behind the page. Capped so it never slides
    /// down over the title block.
    static func parallaxOffset(delta: CGFloat, collapseDistance: CGFloat) -> CGFloat {
        let travelled = min(max(delta, 0), max(collapseDistance, 0))
        return travelled * 0.28
    }

    /// Cover scale: shrinks to 0.82 collapsed; overscroll
    /// (`delta` < 0) stretches it up to 1.18.
    static func coverScale(delta: CGFloat, collapseDistance: CGFloat) -> CGFloat {
        if delta < 0 {
            return 1 + min(-delta, 140) / 140 * 0.18
        }
        return 1 - progress(delta: delta, collapseDistance: collapseDistance) * 0.18
    }

    /// Cover blur radius while collapsing: clear expanded, soft by
    /// the time the title reaches the bar. Overscroll stays clear.
    static func coverBlur(delta: CGFloat, collapseDistance: CGFloat) -> CGFloat {
        let p = progress(delta: delta, collapseDistance: collapseDistance)
        return p * p * 12
    }

    /// Cover opacity while collapsing: never fully gone before the
    /// header itself leaves the screen.
    static func coverOpacity(delta: CGFloat, collapseDistance: CGFloat) -> CGFloat {
        1 - progress(delta: delta, collapseDistance: collapseDistance) * 0.45
    }

    /// Hero title opacity: fades out over the last stretch, as the
    /// navigation title fades in over the same stretch.
    static func heroTitleOpacity(progress: CGFloat) -> CGFloat {
        1 - smoothstep((progress - 0.45) / 0.45)
    }

    /// Navigation-bar title opacity: the mirror of the hero title.
    static func navigationTitleOpacity(progress: CGFloat) -> CGFloat {
        smoothstep((progress - 0.55) / 0.4)
    }

    static func smoothstep(_ x: CGFloat) -> CGFloat {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

private struct DetailHeroMotionStoreKey: EnvironmentKey {
    static let defaultValue: DetailHeroMotionStore? = nil
}

extension EnvironmentValues {
    /// The page's hero-motion store, set by
    /// `detailHeroCollapsingTitle(_:)`; nil on pages without the
    /// collapsing header (macOS, iPad wide headers).
    var detailHeroMotion: DetailHeroMotionStore? {
        get { self[DetailHeroMotionStoreKey.self] }
        set { self[DetailHeroMotionStoreKey.self] = newValue }
    }
}

/// Wires a detail page for the collapsing header: owns the motion
/// store, hands it to the hero through the environment, and puts the
/// title in the navigation bar's principal slot, where it fades and
/// settles in as the hero collapses. iOS only — macOS keeps its
/// window title, and the wide iPad header has no collapse.
struct DetailHeroCollapsingTitle: ViewModifier {
    let title: String
    @StateObject private var store = DetailHeroMotionStore()

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .environment(\.detailHeroMotion, store)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    CollapsingNavigationTitle(title: title, store: store)
                }
            }
        #else
        content
        #endif
    }
}

/// The inline navigation title. It observes the motion store alone,
/// so scroll frames re-render this one label, nothing else.
private struct CollapsingNavigationTitle: View {
    let title: String
    @ObservedObject var store: DetailHeroMotionStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let opacity = DetailHeroMotionMath.navigationTitleOpacity(progress: store.progress)
        Text(title)
            .font(Theme.Typography.body.weight(.semibold))
            .lineLimit(1)
            .opacity(opacity)
            // Settles up into the bar as it appears; under Reduce
            // Motion it only cross-fades, in place.
            .offset(y: reduceMotion ? 0 : (1 - opacity) * 8)
            .scaleEffect(reduceMotion ? 1 : 0.94 + opacity * 0.06)
            .accessibilityHidden(opacity < 0.5)
    }
}

extension View {
    /// Collapsing detail header (see `DetailHeroCollapsingTitle`).
    /// Apply on the detail page with its display title; empty titles
    /// (still loading) simply show nothing in the bar.
    func detailHeroCollapsingTitle(_ title: String) -> some View {
        modifier(DetailHeroCollapsingTitle(title: title))
    }
}
