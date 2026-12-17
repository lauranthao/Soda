import SwiftUI

/// Keeps `isUserScrolling` true while the person scrolls a lyrics list by hand
/// and for a few seconds after it comes to rest, so follow-the-song auto
/// scrolling does not yank the list back mid-read.
///
/// Scroll phases see every input — touch, trackpad, mouse wheel, momentum —
/// and leave out programmatic `scrollTo` animations. A `DragGesture` only sees
/// pointer drags, which on macOS never fire for trackpad or wheel scrolling,
/// so it is kept only as the fallback for iOS 16–17.
private struct LyricsScrollTracking: ViewModifier {
    @Binding var isUserScrolling: Bool
    let onResume: () -> Void
    /// Manual scroll movement, signed: positive scrolls down through
    /// the lyrics, negative back up. Programmatic follow scrolling
    /// never reports. The player uses it to fold its controls away
    /// while reading and call them back on the way up.
    let onManualScroll: ((CGFloat) -> Void)?

    @State private var resumeTask: Task<Void, Never>?
    /// Hand-driven scroll under way (drag or momentum), for the
    /// geometry observer below. A plain flag: the phase type itself
    /// is newer than the deployment target.
    @State private var isHandScrolling = false
    @State private var lastDragHeight: CGFloat?

    private static let holdDuration: Duration = .seconds(3)

    func body(content: Content) -> some View {
        Group {
            if #available(iOS 18, macOS 15, *) {
                content.onScrollPhaseChange { _, phase in
                    isHandScrolling = phase == .interacting || phase == .decelerating
                    switch phase {
                    case .interacting, .decelerating:
                        resumeTask?.cancel()
                        isUserScrolling = true
                    case .tracking:
                        // A touch that may still turn out to be a tap on a
                        // line, so it only holds a scroll already under way.
                        if isUserScrolling { resumeTask?.cancel() }
                    case .idle, .animating:
                        if isUserScrolling { scheduleResume() }
                    @unknown default:
                        break
                    }
                }
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    geometry.contentOffset.y
                } action: { oldOffset, newOffset in
                    // Only hand-driven movement counts: the follow-the-
                    // song scrollTo runs in the animating phase.
                    guard isHandScrolling else { return }
                    onManualScroll?(newOffset - oldOffset)
                }
            } else {
                // No timer runs while the finger is still down: the old
                // version re-armed the 3 s timer on every drag change, so
                // holding the list still to read a line let it yank back
                // mid-touch. The timer starts only when the drag ends.
                content.simultaneousGesture(
                    DragGesture()
                        .onChanged { value in
                            resumeTask?.cancel()
                            isUserScrolling = true
                            // Vertical drags only: a horizontal page
                            // swipe must not read as lyrics scrolling.
                            // Finger up scrolls down through the lyrics.
                            if abs(value.translation.height) > abs(value.translation.width),
                               let lastDragHeight {
                                onManualScroll?(lastDragHeight - value.translation.height)
                            }
                            lastDragHeight = value.translation.height
                        }
                        .onEnded { _ in
                            lastDragHeight = nil
                            scheduleResume()
                        }
                )
            }
        }
        .onDisappear {
            // The flag lives in the parent, which can outlive this list (lyrics
            // reloading on a track change), so clear it with the timer or it
            // stays stuck on and the list never follows the song again.
            resumeTask?.cancel()
            isUserScrolling = false
        }
    }

    private func scheduleResume() {
        resumeTask?.cancel()
        resumeTask = Task { @MainActor in
            try? await Task.sleep(for: Self.holdDuration)
            guard !Task.isCancelled else { return }
            isUserScrolling = false
            onResume()
        }
    }
}

extension View {
    /// Tracks manual scrolling of a lyrics list; see `LyricsScrollTracking`.
    /// `onResume` runs once the hold after a manual scroll runs out.
    func lyricsScrollTracking(
        isUserScrolling: Binding<Bool>,
        onManualScroll: ((CGFloat) -> Void)? = nil,
        onResume: @escaping () -> Void = {}
    ) -> some View {
        modifier(LyricsScrollTracking(isUserScrolling: isUserScrolling, onResume: onResume,
                                      onManualScroll: onManualScroll))
    }
}
