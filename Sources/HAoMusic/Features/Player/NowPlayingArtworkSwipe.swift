import Foundation
#if os(iOS)
import SwiftUI
import UIKit
#endif

/// A cover swipe is horizontal only: left is next, right is
/// previous. Vertical drags never skip tracks.
enum ArtworkSwipeAxis: Equatable, Sendable {
    case horizontal

    static func decide(velocityX: CGFloat, velocityY: CGFloat) -> ArtworkSwipeAxis? {
        abs(velocityX) > abs(velocityY) * 1.2 ? .horizontal : nil
    }
}

/// Whether a finished cover swipe commits to a track change, and in
/// which direction. Pure values so the thresholds are testable
/// without a gesture recognizer.
enum ArtworkSwipeDecision: Equatable, Sendable {
    case next
    case previous
    case none

    /// Left is next, right is previous.
    static func decide(translation: CGFloat,
                       velocity: CGFloat, cardWidth: CGFloat,
                       canGoPrevious: Bool) -> ArtworkSwipeDecision {
        let projected = translation + velocity * 0.2
        let threshold = min(110, cardWidth * 0.3)
        let commits = translation != 0
            && (abs(translation) > threshold
                || (abs(projected) > cardWidth * 0.55
                    && (velocity < 0) == (translation < 0)))
        guard commits else { return .none }
        if translation < 0 { return .next }
        return canGoPrevious ? .previous : .none
    }
}

#if os(iOS)
/// The now-playing artwork card that skips tracks with a swipe: left
/// for the next song, right for the previous one. A tap
/// still opens the album / lyrics (whatever the caller passes as
/// `onOpen`). The card follows the finger, flies out on a committed
/// swipe and the new song's card slides in from the other side.
///
/// The gestures are UIKit recognizers rather than a SwiftUI
/// `DragGesture` — the pan only begins when the drag is mostly one
/// axis, so a diagonal edge swipe (the iOS back-style drag from the
/// left edge) never becomes a song skip, and the axis locks at the
/// start. `isSettling` blocks re-entry while the card flies out, so
/// one swipe can only ever skip one song.
struct NowPlayingArtworkSwipe<Content: View>: View {
    let cardWidth: CGFloat
    let canGoPrevious: Bool
    let onOpen: (() -> Void)?
    let onPrevious: () -> Void
    let onNext: () -> Void
    @ViewBuilder let content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offsetX: CGFloat = 0
    @State private var isSettling = false

    var body: some View {
        content()
            .overlay {
                ArtworkSwipeGestureSurface(
                    isEnabled: !isSettling,
                    onTap: onOpen,
                    onChanged: dragChanged,
                    onEnded: dragEnded
                )
                .accessibilityHidden(true)
            }
            .scaleEffect(1 - min(0.06, dragDistance / max(cardWidth, 1) * 0.08))
            .opacity(Double(max(0, 1 - dragDistance / max(cardWidth * 1.15, 1))))
            .offset(x: offsetX)
            .accessibilityElement(children: .ignore)
            .accessibilityAddTraits(onOpen == nil ? [] : .isButton)
            .accessibilityAction { onOpen?() }
            .accessibilityAction(named: Text("下一首")) { onNext() }
            .accessibilityAction(named: Text("上一首")) { if canGoPrevious { onPrevious() } }
    }

    private var dragDistance: CGFloat { abs(offsetX) }
    private var travel: CGFloat { cardWidth + 80 }

    private func dragChanged(axis: ArtworkSwipeAxis, translation: CGFloat) {
        guard !isSettling else { return }
        // No previous song: resist like a scroll view at its edge.
        offsetX = translation > 0 && !canGoPrevious ? translation * 0.3 : translation
    }

    private func dragEnded(axis: ArtworkSwipeAxis, translation: CGFloat, velocity: CGFloat) {
        guard !isSettling else { return }
        let decision = ArtworkSwipeDecision.decide(
            translation: translation, velocity: velocity,
            cardWidth: cardWidth, canGoPrevious: canGoPrevious)
        guard decision != .none else {
            withAnimation(.spring(response: 0.38, dampingFraction: 0.78)) {
                offsetX = 0
            }
            return
        }
        let direction: CGFloat = decision == .next ? -1 : 1
        let action = decision == .next ? onNext : onPrevious
        Haptics.trackChange()
        isSettling = true
        if reduceMotion {
            action()
            withAnimation(.easeOut(duration: 0.2)) {
                offsetX = 0
            }
            isSettling = false
            return
        }
        let outDuration = 0.18
        withAnimation(.easeIn(duration: outDuration)) { offsetX = direction * travel }
        DispatchQueue.main.asyncAfter(deadline: .now() + outDuration) {
            action()
            var jump = Transaction()
            jump.disablesAnimations = true
            withTransaction(jump) { offsetX = -direction * travel }
            DispatchQueue.main.async {
                withAnimation(.spring(response: 0.46, dampingFraction: 0.86)) {
                    offsetX = 0
                }
                isSettling = false
            }
        }
    }

}

/// Tap and axis-locked pan recognizers over the artwork card.
private struct ArtworkSwipeGestureSurface: UIViewRepresentable {
    var isEnabled: Bool
    var onTap: (() -> Void)?
    var onChanged: (ArtworkSwipeAxis, CGFloat) -> Void
    var onEnded: (ArtworkSwipeAxis, CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        view.accessibilityElementsHidden = true
        let pan = UIPanGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handlePan(_:)))
        pan.delegate = context.coordinator
        let tap = UITapGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handleTap(_:)))
        tap.require(toFail: pan)
        view.addGestureRecognizer(pan)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var parent: ArtworkSwipeGestureSurface
        /// The axis this pan locked onto in `gestureRecognizerShouldBegin`.
        private var axis: ArtworkSwipeAxis = .horizontal

        init(parent: ArtworkSwipeGestureSurface) { self.parent = parent }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard gesture.state == .ended, parent.isEnabled else { return }
            parent.onTap?()
        }

        @objc func handlePan(_ gesture: UIPanGestureRecognizer) {
            // Window coordinates: the card itself moves with the finger.
            let translation = gesture.translation(in: nil)
            let velocity = gesture.velocity(in: nil)
            let value = translation.x
            let speed = velocity.x
            switch gesture.state {
            case .changed:
                parent.onChanged(axis, value)
            case .ended:
                parent.onEnded(axis, value, speed)
            case .cancelled, .failed:
                parent.onEnded(axis, 0, 0)
            default:
                break
            }
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer else { return true }
            guard parent.isEnabled else { return false }
            let velocity = pan.velocity(in: nil)
            guard let decided = ArtworkSwipeAxis.decide(
                velocityX: velocity.x, velocityY: velocity.y) else { return false }
            axis = decided
            return true
        }
    }
}
#endif
