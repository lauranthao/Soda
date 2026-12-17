import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Cover flight (leg 4, item 1): tapping a playlist / album cover
/// flies that cover to the detail header, where it settles as the
/// hero artwork while the page pushes in underneath.
///
/// How it stays out of the way:
/// - The flying cover is one overlay at the app root, under the
///   landscape Cover Flow overlay, so rotating mid-flight hands the
///   screen to Cover Flow and the flight simply finishes beneath it.
/// - It never touches the status bar, the tab bar or the mini player;
///   it is hit-testing-transparent from start to finish.
/// - Reduce Motion, iPad and macOS never start a flight: the push is
///   the ordinary one.
/// - Source and hero are matched by the cover image itself (the URL
///   with its size query stripped), so every card that shows the same
///   cover agrees on the flight without threading ids through the
///   navigation value.
@MainActor
final class CoverFlightStore: ObservableObject {
    /// The app-root store, held by plain reference at the root so a
    /// flight starting or ending never re-evaluates the root body;
    /// the overlay observes it directly.
    static let shared = CoverFlightStore()

    struct Flight: Equatable {
        /// Normalized cover identity (see `CoverFlightKey`).
        var key: String
        var coverURL: URL?
        var sourceFrame: CGRect
        /// Where the hero artwork sits, once the detail page reports
        /// it. Nil until then: the cover holds at the source frame.
        var targetFrame: CGRect?
        var circular: Bool
    }

    @Published private(set) var flight: Flight?
    private var finishTask: Task<Void, Never>?
    private var generation = 0
    /// Last frame each cover card reported, by cover key and card.
    /// The same cover can sit in several places at once (home shelf,
    /// library row, a hidden tab kept mounted): each card keeps its
    /// own entry instead of overwriting the others, and the hero
    /// picks the visible tab's on-screen card. Sources register
    /// passively as they lay out — no tap gesture anywhere near the
    /// NavigationLink: on iOS 26 a simultaneous TapGesture inside a
    /// link label swallows the push, which left playlist / album /
    /// toplist cards unopenable (build 60).
    private struct Source {
        var frame: CGRect
        var coverURL: URL?
        var circular: Bool
        var seenAt: Date
        var isVisibleTab: Bool
    }
    private var sources: [String: [UUID: Source]] = [:]
    /// When each cover last flew. The source card keeps reporting
    /// frames while the push carries it off; those reports must not
    /// refresh `seenAt`, or the hero — which reports on every
    /// scroll frame — starts a second flight once the first ends.
    private var consumedAt: [String: Date] = [:]
    private static let consumedWindow: TimeInterval = 2

    /// How long the whole flight may live. The push runs ~0.35s and
    /// the cover spring settles inside it; the margin covers a slow
    /// first layout of the detail page. A flight whose hero never
    /// reports (the tap did not push, the page failed) still clears
    /// here instead of stranding a cover over the page.
    static let lifetime: Duration = .milliseconds(720)

    func registerSource(key: String, coverURL: URL?, frame: CGRect, circular: Bool,
                        sourceID: UUID = UUID(), isVisibleTab: Bool = true) {
        guard frame.width > 8, frame.height > 8 else { return }
        let now = Date()
        // Inside the consumed window a report only moves the frame;
        // its freshness stays whatever it was before the flight, so
        // no second flight can start from it. Popping back after
        // the window reports afresh and the next tap flies again.
        let justFlew = consumedAt[key].map { now.timeIntervalSince($0) < Self.consumedWindow } ?? false
        let previous = sources[key]?[sourceID]
        let seenAt = justFlew ? (previous?.seenAt ?? .distantPast) : now
        var entries = sources[key] ?? [:]
        entries[sourceID] = Source(frame: frame, coverURL: coverURL,
                                   circular: circular, seenAt: seenAt,
                                   isVisibleTab: isVisibleTab)
        // Cards that scrolled away long ago never fly; drop them so
        // a long session does not accumulate one entry per card.
        entries = entries.filter { now.timeIntervalSince($0.value.seenAt) < 10 || $0.key == sourceID }
        sources[key] = entries
    }

    /// The detail hero landed: if a card showing this cover was on
    /// screen moments ago, fly its cover from there to the hero.
    /// Stale or off-screen registrations never start a flight, so
    /// entering by search rows or deep links stays an ordinary push.
    func beginFromHero(key: String, coverURL: URL?, targetFrame: CGRect) {
        let now = Date()
        guard flight == nil,
              targetFrame.width > 8, targetFrame.height > 8,
              consumedAt[key].map({ now.timeIntervalSince($0) >= Self.consumedWindow }) ?? true,
              let entries = sources[key] else { return }
        // Visible tab first, on screen next, freshest last: a card
        // in a hidden tab or scrolled off must never win over the
        // one the listener actually tapped.
        func rank(_ source: Source) -> (Int, TimeInterval) {
            var score = source.isVisibleTab ? 2 : 0
            #if os(iOS)
            if source.frame.intersects(UIScreen.main.bounds) { score += 1 }
            #endif
            return (score, source.seenAt.timeIntervalSince1970)
        }
        guard let source = entries.values
                .filter({ now.timeIntervalSince($0.seenAt) < 1.5 })
                .max(by: { rank($0) < rank($1) }) else { return }
        #if os(iOS)
        guard source.frame.intersects(UIScreen.main.bounds) else { return }
        #endif
        sources[key] = nil
        consumedAt[key] = now
        begin(key: key, coverURL: source.coverURL ?? coverURL,
              sourceFrame: source.frame, circular: source.circular)
        reportTarget(key: key, frame: targetFrame)
    }

    func begin(key: String, coverURL: URL?, sourceFrame: CGRect, circular: Bool) {
        guard sourceFrame.width > 8, sourceFrame.height > 8 else { return }
        generation += 1
        let generation = generation
        finishTask?.cancel()
        flight = Flight(key: key, coverURL: coverURL,
                        sourceFrame: sourceFrame, targetFrame: nil,
                        circular: circular)
        finishTask = Task { [weak self] in
            try? await Task.sleep(for: Self.lifetime)
            guard !Task.isCancelled, let self, self.generation == generation else { return }
            self.flight = nil
        }
    }

    /// The detail hero reporting where its artwork landed. Only the
    /// first report counts: the hero keeps moving with the scroll
    /// afterwards, and the flight must land where the header was when
    /// the page arrived, not chase it.
    func reportTarget(key: String, frame: CGRect) {
        guard var current = flight, current.key == key,
              current.targetFrame == nil,
              frame.width > 8, frame.height > 8 else { return }
        current.targetFrame = frame
        flight = current
    }

    func isFlying(key: String?) -> Bool {
        guard let key else { return false }
        return flight?.key == key
    }

    func cancel() {
        generation += 1
        finishTask?.cancel()
        finishTask = nil
        flight = nil
    }
}

/// Cover identity for flight matching: scheme + host + path, with the
/// size query (`?param=384y384` and friends) stripped, so the 384px
/// card cover and the 1536px hero cover of the same image match.
enum CoverFlightKey {
    static func key(for url: URL?) -> String? {
        guard let url else { return nil }
        return key(for: url.absoluteString)
    }

    static func key(for urlString: String?) -> String? {
        guard let urlString, !urlString.isEmpty,
              var components = URLComponents(string: urlString),
              components.host != nil else { return nil }
        components.query = nil
        components.fragment = nil
        let key = components.string ?? urlString
        return key.isEmpty ? nil : key
    }
}

private struct CoverFlightStoreKey: EnvironmentKey {
    static let defaultValue: CoverFlightStore? = nil
}

extension EnvironmentValues {
    /// The root flight store (iOS phone root only; nil elsewhere, and
    /// every flight call site treats nil as "ordinary push").
    var coverFlightStore: CoverFlightStore? {
        get { self[CoverFlightStoreKey.self] }
        set { self[CoverFlightStoreKey.self] = newValue }
    }
}

/// Marks a cover as a flight source: passively registers its
/// on-screen frame as it lays out. No gesture of any kind — the
/// enclosing NavigationLink owns the tap outright, and the flight
/// starts from the detail hero landing (see `beginFromHero`).
struct CoverFlightSource: ViewModifier {
    let coverURL: URL?
    var circular = false

    @Environment(\.coverFlightStore) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSelectedTab) private var isSelectedTab
    @State private var frame: CGRect = .zero
    @State private var sourceID = UUID()

    func body(content: Content) -> some View {
        content
            .background {
                GeometryReader { geometry in
                    Color.clear
                        .onAppear { register(geometry.frame(in: .global)) }
                        .onChange(of: geometry.frame(in: .global)) { register($0) }
                        // A tab kept mounted behind another reports no
                        // new frame when it becomes the visible one;
                        // re-register so its priority is current.
                        .onChange(of: isSelectedTab) { _ in
                            register(geometry.frame(in: .global))
                        }
                }
            }
            .opacity(isSourceHidden ? 0 : 1)
    }

    private func register(_ newFrame: CGRect) {
        frame = newFrame
        guard !reduceMotion, let store,
              let key = CoverFlightKey.key(for: coverURL) else { return }
        #if os(iOS)
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        #endif
        store.registerSource(key: key, coverURL: coverURL,
                             frame: newFrame, circular: circular,
                             sourceID: sourceID, isVisibleTab: isSelectedTab)
    }

    /// While its cover is flying, the card's own copy hides — the
    /// overlay is the cover now, and two copies would double it.
    private var isSourceHidden: Bool {
        guard store?.flight != nil else { return false }
        return store?.isFlying(key: CoverFlightKey.key(for: coverURL)) ?? false
    }

}

extension View {
    /// This cover flies to the detail header when tapped (see
    /// `CoverFlightSource`). A no-op without a root flight store.
    func coverFlightSource(coverURL: URL?, circular: Bool = false) -> some View {
        modifier(CoverFlightSource(coverURL: coverURL, circular: circular))
    }
}

/// The flying cover itself, hosted once at the app root below the
/// Cover Flow overlay. It springs from the card frame to the hero
/// frame the detail page reports, then fades as the hero artwork
/// (hidden until now) takes its place at the same frame.
struct CoverFlightOverlay: View {
    @ObservedObject var store: CoverFlightStore

    var body: some View {
        GeometryReader { _ in
            if let flight = store.flight {
                let frame = flight.targetFrame ?? flight.sourceFrame
                CachedAsyncImage(url: flight.coverURL, animated: false)
                    .frame(width: frame.width, height: frame.height)
                    .clipShape(RoundedRectangle(
                        cornerRadius: flight.circular
                            ? frame.width / 2
                            : (flight.targetFrame == nil
                                ? Theme.Radius.cover : Theme.Radius.detail),
                        style: .continuous))
                    .themeShadow(Theme.Shadow.heroCover)
                    .position(x: frame.midX, y: frame.midY)
                    .animation(.spring(response: 0.46, dampingFraction: 0.86),
                               value: flight.targetFrame)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}
