import SwiftUI
#if os(iOS)
import UIKit
#endif

#if os(iOS)
/// The landscape bar and back button are the main window's, drawn above
/// Cover Flow so they stay put while it is pushed in and out. While a row
/// is up they act through it.
@MainActor
final class CoverFlowControls {
    static let shared = CoverFlowControls()
    private(set) var select: ((LandscapeShortcut) -> Void)?
    private(set) var back: (() -> Void)?
    private var owner: UUID?

    func attach(_ owner: UUID, select: @escaping (LandscapeShortcut) -> Void, back: (() -> Void)?) {
        self.owner = owner
        self.select = select
        self.back = back
    }

    func detach(_ owner: UUID) {
        guard self.owner == owner else { return }
        self.owner = nil
        select = nil
        back = nil
    }
}
#endif

private struct CoverFlowDestinationKey: EnvironmentKey {
    static let defaultValue: Destination? = nil
}

extension EnvironmentValues {
    /// The navigation entry a pushed page belongs to, even after it shows
    /// another platform's page.
    var coverFlowDestination: Destination? {
        get { self[CoverFlowDestinationKey.self] }
        set { self[CoverFlowDestinationKey.self] = newValue }
    }
}

extension View {
    /// Offers a page's songs to Cover Flow, for when the phone is turned.
    /// iPhone only: iPad shows Cover Flow from its own toggle in
    /// collections, so it never publishes here. A page shown outside a
    /// navigation stack (no destination) publishes nothing.
    @ViewBuilder
    func phoneCoverFlow(title: String, tracks: [Track], isLoading: Bool, cover: String?,
                        source: PlaySource, context: PlayContext?) -> some View {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone {
            modifier(PhoneFlowPublisher(
                songs: PhoneFlowSongs(title: title, tracks: tracks, isLoading: isLoading,
                                      cover: cover, source: source, context: context)))
        } else {
            self
        }
        #else
        self
        #endif
    }
}

#if os(iOS)
/// Publishes the page's queue under its pushed destination, whenever the
/// queue changes. The center ignores an unchanged value and only rebuilds
/// the cards when the tracks or the cover change. The fresh value arrives
/// as the change's argument, never re-read from a captured struct — the
/// first publish went out with the appear-time value while the landed
/// queue never reached the center.
private struct PhoneFlowPublisher: ViewModifier {
    let songs: PhoneFlowSongs
    @Environment(\.coverFlowDestination) private var destination

    func body(content: Content) -> some View {
        content
            .onAppear { publish(songs) }
            .onChange(of: songs, perform: publish)
    }

    private func publish(_ songs: PhoneFlowSongs) {
        guard let destination else { return }
        CoverFlowQueueCenter.shared.publish(songs, for: destination)
    }
}

/// Turning the phone lays the current page out as Cover Flow over the whole screen:
/// the playlists of 我的, the albums of 我的收藏, or the songs of a playlist, an album,
/// 最近播放 or 音乐云盘.
///
/// The main window mounts this view whenever the stack's top page has a row —
/// portrait and landscape — and the row itself gates on the laid-out size, so
/// the row survives rotations and page pushes instead of being rebuilt at every
/// rotation. `shown` + settle/enter/handOver carry the row across pushes;
/// waitForCards waits briefly for a slow platform's queue — 0.5s with no
/// queue yet, 2s while a queue loads empty — instead of holding the turn
/// behind a spinner; the row fills in when the publish lands.
struct PhoneCoverFlow: View {
    enum Page: Hashable {
        case playlists, albums
        case songs(Destination)

        /// A song page resolves to its row BEFORE its queue arrives:
        /// the row mounts showing a loading state until the center
        /// publishes the queue — a page whose queue loads slowly
        /// (every non-NetEase platform) still gets its row.
        init?(tab: IOSTab, path: [Destination]) {
            switch path.last {
            case nil:
                guard tab == .library else { return nil }
                self = .playlists
            case .collections?:
                self = .albums
            case .playlist?, .radarPlaylist?, .album?, .daily?, .recents?, .cloud?, .downloaded?,
                 .likedSongs?, .trending?:
                self = .songs(path[path.count - 1])
            case .aggregateHomeSection(let section)? where section.hasSongRows:
                self = .songs(path[path.count - 1])
            default:
                return nil
            }
        }
    }

    let page: Page
    /// The page below this one, when it has a row of its own.
    let previous: Page?
    let onBack: (() -> Void)?
    /// The shortcut matching what is shown, drawn highlighted.
    var current: LandscapeShortcut? = nil
    /// Applies a shortcut whose row this view pushes in itself.
    var onShortcut: (LandscapeShortcut) -> Void = { _ in }
    /// Applies a shortcut that leads off Cover Flow: the whole view is pushed away with the page.
    var onLeaveShortcut: (LandscapeShortcut) -> Void = { _ in }
    /// The row a shortcut would lead to, if any.
    var pageAfter: (LandscapeShortcut) -> Page? = { _ in nil }

    /// The landscape chrome bar lives in this view (HAo's tab interface
    /// has no separate host-level bar): it needs the selected tab, the
    /// path's top, and the plain navigation push for a card's page.
    let selectedTab: IOSTab
    let path: Binding<[Destination]>
    let openDestination: (Destination) -> Void

    @ObservedObject private var center = CoverFlowQueueCenter.shared
    @ObservedObject private var mode = AggregateMode.shared
    @ObservedObject private var player = PlayerService.shared
    @EnvironmentObject private var account: AccountStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    /// The page whose row is mounted.
    @State private var shown: Page?
    @State private var flip = CoverFlowFlip()
    @State private var size = CGSize.zero
    @State private var isTurning = false
    @State private var isWaiting = false
    @State private var turn: Task<Void, Never>?
    /// The turn a flip task belongs to: `settle` and every new turn bump
    /// it, and a task that wakes to a different number stands down
    /// instead of touching `flip` or `shown` — cancelling alone does not
    /// stop a task that already passed its last suspension point.
    @State private var turnGeneration = 0
    /// The row being left, while its picture slides away.
    @State private var hidesRow = false
    /// Being pushed in over an ordinary page: Core Animation draws the floor too.
    @State private var hidesFloor = false
    @State private var controlsOwner = UUID()

    private static let barHeight = LandscapeChromeBar.height
    private static let barInset = LandscapeChromeBar.bottomInset

    private var displayed: Page { shown ?? page }

    private var topDestination: Destination? { path.wrappedValue.last }

    var body: some View {
        GeometryReader { proxy in
            let isLandscape = proxy.size.width > proxy.size.height
            ZStack {
                if isLandscape {
                    let items = items(of: displayed)
                    // Empty and loading rows stay in Cover Flow; only 我的收藏's other tabs have none.
                    if hasRow(displayed, albumsOf: topDestination) || isTurning {
                        flow(items)
                    }
                    // The chrome bar and the back button stay put above the
                    // row while it is pushed in and out — and stay up when
                    // there is no row, so landscape never strands the user
                    // without a way back.
                    chrome(proxy: proxy)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onAppear { size = proxy.size }
            .onChange(of: proxy.size) { next in
                // A turned phone lays everything out anew.
                size = next
                settle(on: displayed)
                updateControls()
            }
        }
        .ignoresSafeArea()
        .statusBar(hidden: size.width > size.height)
        .onAppear {
            settle(on: page)
            enter()
            updateControls()
        }
        .onChange(of: page) { next in
            // During a turn this is the page it leads to; its row mounts behind the turning cover.
            if isTurning { mount(next) } else { settle(on: next) }
            updateControls()
        }
        .onChange(of: hasRow(displayed, albumsOf: topDestination)) { _ in updateControls() }
        .onChange(of: isTurning) { _ in updateControls() }
        .onDisappear {
            // Pushed away by its own picture, which goes with this view; the push's
            // task lets go of the transition once it is over.
            guard CoverFlowPush.drawnByLayer != controlsOwner else { return }
            turn?.cancel()
            turnGeneration += 1
            CoverFlowControls.shared.detach(controlsOwner)
            flip.end()
        }
    }

    private func flow(_ items: [CoverFlowItem]) -> some View {
        flowContent(items)
            .clipped()
            .statusBarHidden()
            .persistentSystemOverlays(.hidden)
            .transition(.opacity)
            .onAppear { dismissKeyboard() }
            .onDisappear { CoverFlowControls.shared.detach(controlsOwner) }
    }

    /// Hands the main window's bar and back button what they do while this row is up.
    /// Every update hands over this view as it is now: a stale view handed
    /// over from before would go back without the row below, and without the turn.
    private func attachControls() {
        CoverFlowControls.shared.attach(controlsOwner, select: select, back: onBack.map { back in { leave(back) } })
    }

    /// The bar and back button act through this row only while it is up.
    /// A side effect, so it runs from the lifecycle hooks — never from
    /// `body`, where it re-attached on every render.
    private func updateControls() {
        let isLandscape = size.width > size.height
        if isLandscape, hasRow(displayed, albumsOf: topDestination) || isTurning {
            attachControls()
        } else {
            CoverFlowControls.shared.detach(controlsOwner)
        }
    }

    /// The floor and the row: what moves when Cover Flow comes or goes.
    /// No wallpaper in the landscape row (2026-12-06, chen: 用了壁纸之后专辑流就不显示了):
    /// the row uses the old solid floor, and the flip and the covers render on it exactly
    /// as before the wallpaper leg.
    private func flowContent(_ items: [CoverFlowItem]) -> some View {
        ZStack {
            Color(white: CoverFlowReflection.floor(colorScheme)).opacity(hidesFloor ? 0 : 1)
            ZStack {
                if hidesRow {
                    Color.clear
                } else if !items.isEmpty {
                    CoverFlowView(items: items, initial: initial(of: displayed), bottomInset: Self.barHeight + Self.barInset,
                                  showsControls: !isTurning, onFocus: focus, onPlay: play, onOpen: open)
                        .allowsHitTesting(!isTurning)
                } else if !isTurning {
                    emptyState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .id(displayed)
            .transition(.opacity)
            // iOS 16 gives touches to the hosted view's container even when the view declines
            // them; the row below ignores its own while it turns.
            CoverFlowFlipHost(flip: flip).allowsHitTesting(false)
            if isWaiting { ProgressView().controlSize(.large) }
        }
    }

    /// The title and the landscape bar, drawn above the row so they stay
    /// put while it is pushed in and out.
    private func chrome(proxy: GeometryProxy) -> some View {
        VStack(spacing: 0) {
            titleBar
            Spacer(minLength: 0)
            LandscapeChromeBar(
                selectedTab: selectedTab,
                topDestination: topDestination,
                hasCurrentTrack: player.hasCurrentTrack,
                onSelect: { select($0) })
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // The layer ignores the safe area so the row spans the full
        // width; the chrome keeps its insets from the proxy, so the back
        // button and the bar sit exactly where they did, clear of the
        // Island and the home indicator.
        .padding(.leading, proxy.safeAreaInsets.leading)
        .padding(.trailing, proxy.safeAreaInsets.trailing)
        .padding(.bottom, proxy.safeAreaInsets.bottom)
    }

    /// Back, top-leading, only while the stack has somewhere to go back
    /// to, with the page's name centered above the row. It acts through
    /// the row: the exit choreography runs first, then the pop — so the
    /// turn covers the pop instead of the page vanishing.
    private var titleBar: some View {
        ZStack(alignment: .top) {
            // The title only names a row that is up; without one there is
            // nothing to name.
            if hasRow(displayed, albumsOf: topDestination) || isTurning {
                Text(title(of: displayed))
                    .font(.system(size: 15, weight: .semibold))
                    // Floor-aware ink (2026-12-06, batch leg A item 0):
                    // the floor is white in light mode, so the old
                    // hardcoded white title was invisible on it; the
                    // captions already use the floor-aware ink.
                    .foregroundStyle(Color(white: Double(1 - CoverFlowReflection.floor(colorScheme))).opacity(0.75))
                    .lineLimit(1)
                    .frame(maxWidth: 420)
                    .padding(.top, 14)
            }
            HStack {
                if !path.wrappedValue.isEmpty {
                    Button {
                        CoverFlowControls.shared.back?() ?? pop()
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            // Same floor-aware ink as the title (2026-12-06,
                            // batch leg A item 0): the old hardcoded white
                            // chevron was invisible on the white light-mode floor.
                            .foregroundStyle(Color(white: Double(1 - CoverFlowReflection.floor(colorScheme))))
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回")
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 8)
        }
    }

    private func title(of page: Page) -> String {
        switch page {
        case .playlists: return String(localized: "音乐库")
        case .albums: return String(localized: "我的收藏")
        case .songs: return songs(of: page)?.title ?? ""
        }
    }

    // MARK: - Switching

    /// A shortcut pushes the row off to one side and the next in from the other,
    /// following the buttons' order, as switching tabs does. Core Animation draws both,
    /// so the page being opened underneath cannot hold the motion up.
    private func select(_ item: LandscapeShortcut) {
        // A flip in progress owns the row: a shortcut tap mid-flip
        // returns without firing, instead of racing the turn's task
        // through `onShortcut`. The waiting state is the cover at
        // rest, so it still answers.
        guard !isTurning || isWaiting else { return }
        guard item != current else { return onShortcut(item) }
        // 云盘 asks for a login first and opens nothing.
        if item == .destination(.cloud) && !account.hasAuthCookie { return onShortcut(item) }
        // 推荐 and 探索 usually have no row: Cover Flow is pushed away whole, the page in with it.
        // `pageAfter` is evaluated once: the page it names is the one
        // the turn below opens, and the row check reads that page's
        // destination, not the one on top right now.
        let next = pageAfter(item)
        guard let next, hasRow(next, albumsOf: destination(of: next)) else {
            // Leading off Cover Flow altogether: its picture is pushed away by Core Animation.
            return next == nil ? exit { onLeaveShortcut(item) } : onLeaveShortcut(item)
        }
        let order = LandscapeChromeBar.leading + LandscapeChromeBar.trailing
        let to = order.firstIndex(of: item) ?? 0
        let from = current.flatMap { order.firstIndex(of: $0) } ?? 0
        slide(forward: to >= from, to: next) { onShortcut(item) }
    }

    private func slide(forward: Bool, to next: Page, navigate: @escaping () -> Void) {
        turn?.cancel()
        turnGeneration += 1
        let generation = turnGeneration
        isWaiting = false
        let row = items(of: displayed)
        let index = row.firstIndex { $0.id == lastFocus(on: displayed) } ?? 0
        guard size.width > size.height, !reduceMotion else {
            flip.end()
            return navigate()
        }
        // The row stays as it is until the next one is ready, then both move together.
        flip.holdOut(row: row, index: index, forward: forward, size: size,
                     bottomInset: Self.barHeight + Self.barInset, scale: displayScale,
                     floor: CoverFlowReflection.floor(colorScheme))
        isTurning = true
        hidesRow = true
        turn = Task { @MainActor in
            // The page opens at once, behind the leaving picture.
            guard await pause(0.02), generation == turnGeneration else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still, navigate)
            guard await pause(0.02), generation == turnGeneration else { return }
            await arrive(at: next, generation: generation)
        }
    }

    /// Cover Flow brought up over an ordinary page, as a tab or a page pushed on: the floor
    /// and row come in from the side the page does. The live row is hidden meanwhile and
    /// takes over, at the same place, once the picture is in.
    private func enter() {
        guard !reduceMotion, UIDevice.current.userInterfaceIdiom == .phone else { return }
        isTurning = true
        hidesRow = true
        hidesFloor = true
        turnGeneration += 1
        let generation = turnGeneration
        turn = Task { @MainActor in
            // The size is known once laid out.
            guard await pause(0), generation == turnGeneration else { return }
            guard size.width > size.height else { return await handOver(generation: generation) }
            let cards = items(of: displayed)
            flip.enter(row: cards, index: cards.isEmpty ? 0 : start(of: displayed, in: cards),
                       forward: PageSlideDirection.forward, size: size,
                       bottomInset: Self.barHeight + Self.barInset, scale: displayScale,
                       floor: CoverFlowReflection.floor(colorScheme))
            guard await pause(CoverFlowFlip.Timing.slide + 0.02), generation == turnGeneration else { return }
            await handOver(generation: generation)
        }
    }

    /// Hands over from the picture to the live row. The live row, with its caption and
    /// play button, is drawn under the picture first, and the picture, drawn to match it,
    /// then goes. Cutting straight over would leave a frame without the row; hiding the
    /// caption and button until the end would show them coming back.
    private func handOver(generation: Int) async {
        guard generation == turnGeneration else { return }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            hidesFloor = false
            hidesRow = false
            isTurning = false
        }
        guard flip.isActive, await pause(0.05), generation == turnGeneration else { return }
        flip.fadeOut(duration: 0.1)
        guard await pause(0.11), generation == turnGeneration else { return }
        flip.end()
    }

    /// Mounts the row behind the floor, pushes its picture in, then hands over to it.
    private func arrive(at next: Page, generation: Int) async {
        guard generation == turnGeneration else { return }
        hidesRow = false
        guard await waitForCards(of: next), generation == turnGeneration else { return }
        isWaiting = false
        let cards = items(of: next)
        if !cards.isEmpty {
            let index = start(of: next, in: cards)
            guard await loadCovers(of: cards, around: index, within: 0.15), generation == turnGeneration else { return }
            isWaiting = false
            flip.pushOut(fades: false)
            let rest = flip.slideIn(row: cards, index: index)
            guard await pause(rest + 0.03), generation == turnGeneration else { return }
        } else {
            // An empty row shows once the last one is out of the way.
            flip.pushOut(fades: true)
            guard await pause(CoverFlowFlip.Timing.slide), generation == turnGeneration else { return }
        }
        await handOver(generation: generation)
    }

    /// The covers the pushed picture will show, loaded first so it does not come in gray
    /// and then change. Whatever is still on its way after `within` fills in later.
    /// False when the push was called off.
    private func loadCovers(of cards: [CoverFlowItem], around index: Int, within seconds: Double) async -> Bool {
        let urls = cards[max(0, index - 6)..<min(cards.count, index + 7)].compactMap(\.coverURL)
            .filter { ImageCache.shared.cachedImage(for: $0) == nil }
        guard !urls.isEmpty else { return true }
        for url in urls {
            Task { _ = await ImageCache.shared.image(for: url) }
        }
        let deadline = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < deadline {
            if urls.allSatisfy({ ImageCache.shared.cachedImage(for: $0) != nil }) { return true }
            guard await pause(0.02) else { return false }
        }
        return !Task.isCancelled
    }

    private func hasRow(_ page: Page, albumsOf destination: Destination?) -> Bool {
        // HAo has no CollectionsPage: the center only holds albums for
        // the collections destination while its albums tab is showing,
        // so the key's presence is the row's existence — an empty array
        // is an empty row, shown as 暂无收藏的专辑, not as no row.
        // The destination is the target page's, not the one on top right
        // now: `select` asks about the page it is about to open, whose
        // destination differs from the current top's while the turn is
        // still in flight.
        guard case .albums = page else { return true }
        return destination.flatMap { center.albums[$0] } != nil
    }

    /// The destination a page's row is published under: its own for a
    /// song page, `.collections` for the albums row.
    private func destination(of page: Page) -> Destination? {
        switch page {
        case .songs(let destination): return destination
        case .albums: return .collections(.albums)
        case .playlists: return nil
        }
    }

    /// Songs not yet published, or still on their way.
    private var isLoadingRow: Bool {
        guard case .songs = displayed else { return false }
        return songs?.isLoading ?? true
    }

    @ViewBuilder
    private var emptyState: some View {
        if isLoadingRow {
            ProgressView().controlSize(.large)
        } else {
            VStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(.secondary)
                Text(emptyMessage)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.bottom, Self.barHeight + Self.barInset)
            .accessibilityElement(children: .combine)
        }
    }

    private var emptyMessage: String {
        switch displayed {
        case .playlists: return String(localized: "暂无歌单")
        case .albums: return String(localized: "暂无收藏的专辑")
        case .songs: return String(localized: "暂无歌曲")
        }
    }

    // MARK: - Turning

    /// The iPod's way into an album: the centered cover turns over while the rest move
    /// aside, and the next row gathers around its back. Going back turns it the other way.
    private func go(to next: Page, forward: Bool, navigate: @escaping () -> Void) {
        // While songs are awaited the cover rests, and may turn back.
        guard !isTurning || isWaiting else { return }
        turn?.cancel()
        turnGeneration += 1
        let generation = turnGeneration
        isWaiting = false
        var row = items(of: displayed)
        var index = row.firstIndex { $0.id == lastFocus(on: displayed) } ?? 0
        if flip.isActive, let resting = flip.resting {
            row = [resting]
            index = 0
        }
        guard size.width > size.height, row.indices.contains(index) else { return navigate() }
        let known = items(of: next)
        let back = known.isEmpty ? row[index] : known[start(of: next, in: known)]
        if !reduceMotion {
            flip.begin(row: row, index: index, back: back, forward: forward, size: size,
                       bottomInset: Self.barHeight + Self.barInset, scale: displayScale,
                       floor: CoverFlowReflection.floor(colorScheme))
        }
        isTurning = true
        turn = Task { @MainActor in
            // The turn is under way before the page below starts to open.
            guard await pause(0.02), generation == turnGeneration else { return }
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still, navigate)
            guard await pause(reduceMotion ? 0.05 : CoverFlowFlip.Timing.leave - 0.06),
                  await waitForCards(of: next),
                  generation == turnGeneration else { return }
            isWaiting = false
            let cards = items(of: next)
            if flip.isActive {
                var rest = flip.startedAt + CoverFlowFlip.Timing.flip - CACurrentMediaTime()
                if !cards.isEmpty {
                    flip.arrive(row: cards, index: start(of: next, in: cards))
                    rest = max(rest, CoverFlowFlip.Timing.arrive)
                }
                guard await pause(max(0, rest) + 0.03), generation == turnGeneration else { return }
            }
            flip.end()
            // Without cards the row shows that it is empty, or still loading.
            withAnimation(.easeOut(duration: 0.22)) { isTurning = false }
        }
    }

    private func leave(_ navigate: @escaping () -> Void) {
        if let previous { go(to: previous, forward: false, navigate: navigate) } else { exit(navigate) }
    }

    /// Cover Flow going away over an ordinary page, as going back to 推荐 from 每日推荐.
    /// The page coming back is rebuilt on the main thread meanwhile; pushed by SwiftUI,
    /// the live row would stutter with it. Its picture, floor and all, is pushed off by
    /// Core Animation instead, while the live view, emptied, stays until it is removed.
    private func exit(_ navigate: @escaping () -> Void) {
        guard !isTurning || isWaiting else { return }
        turn?.cancel()
        turnGeneration += 1
        let generation = turnGeneration
        isWaiting = false
        guard size.width > size.height, !reduceMotion else {
            flip.end()
            return navigate()
        }
        let row = items(of: displayed)
        let index = row.firstIndex { $0.id == lastFocus(on: displayed) } ?? 0
        flip.holdOut(row: row, index: index, forward: true, size: size,
                     bottomInset: Self.barHeight + Self.barInset, scale: displayScale,
                     floor: CoverFlowReflection.floor(colorScheme))
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            isTurning = true
            hidesRow = true
            hidesFloor = true
        }
        let owner = controlsOwner
        CoverFlowPush.drawnByLayer = owner
        func release() {
            if CoverFlowPush.drawnByLayer == owner { CoverFlowPush.drawnByLayer = nil }
        }
        turn = Task { @MainActor in
            // The live row is hidden under its picture before the page below comes back.
            guard await pause(0.02), generation == turnGeneration else { return release() }
            navigate()
            // `navigate` has set the push's direction.
            flip.slideAway(forward: PageSlideDirection.leavingForward)
            // Not cancelled by the removal, so the transition is always let go of.
            try? await Task.sleep(for: .seconds(CoverFlowFlip.Timing.slide + 1))
            release()
            // The page may have moved on while the picture slid away:
            // only settle back onto the page this exit started from,
            // and only while this turn is still the current one.
            guard !Task.isCancelled, generation == turnGeneration else { return }
            guard shown == nil || shown == page else { return }
            settle(on: page)
        }
    }

    private func mount(_ page: Page) {
        var still = Transaction()
        still.disablesAnimations = !reduceMotion
        if reduceMotion { still.animation = .easeInOut(duration: 0.25) }
        withTransaction(still) { shown = page }
    }

    private func settle(on page: Page) {
        turn?.cancel()
        // A new turn starts here: any task still in flight stands down
        // at its next generation check instead of touching `flip`.
        turnGeneration += 1
        flip.end()
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) {
            shown = page
            hidesFloor = false
            hidesRow = false
            isTurning = false
            isWaiting = false
        }
    }

    private func pause(_ seconds: Double) async -> Bool {
        (try? await Task.sleep(for: .seconds(seconds))) != nil
    }

    /// Songs just opened may still be on their way. False when the turn was called off.
    ///
    /// The caps are short on purpose: a slow queue must not hold the turn
    /// behind a spinner. Once any tracks exist, or loading has finished,
    /// the wait ends at once and the spinner closes; otherwise the row
    /// mounts after at most 0.5s with no queue yet, or 2s while a queue
    /// is still loading empty, and fills in when the publish lands.
    private func waitForCards(of next: Page) async -> Bool {
        guard case .songs(let destination) = next else { return true }
        let start = Date()
        while !Task.isCancelled {
            let waited = Date().timeIntervalSince(start)
            if let songs = CoverFlowQueueCenter.shared.songs[destination] {
                if !songs.tracks.isEmpty || !songs.isLoading {
                    isWaiting = false
                    return true
                }
            } else if waited > 0.5 {
                return true
            }
            if waited > 2 { return true }
            if waited > 0.4 { isWaiting = true }
            guard await pause(0.03) else { return false }
        }
        return false
    }

    // MARK: - Cards

    private var songs: PhoneFlowSongs? { songs(of: displayed) }

    private func songs(of page: Page) -> PhoneFlowSongs? {
        guard case .songs(let destination) = page else { return nil }
        return center.songs[destination]
    }

    private func items(of page: Page) -> [CoverFlowItem] {
        switch page {
        case .playlists: return playlists.map { entry in
            CoverFlowItem(id: "\(entry.provider.rawValue):\(entry.playlist.id)", cover: entry.playlist.coverURL,
                          playlistID: entry.playlist.id, title: entry.playlist.name,
                          subtitle: "\(entry.provider.name) · \(String(localized: "\(entry.playlist.trackCount) 首歌"))",
                          providers: [entry.provider],
                          target: .playlist(entry.provider, entry.playlist.id, name: entry.playlist.name))
        }
        case .albums: return topDestination.flatMap { center.albums[$0] } ?? []
        case .songs(let destination): return center.cards(of: destination)
        }
    }

    /// The lists of 我的, in its order: every platform's 「我喜欢」, the user's own, then saved ones.
    private var playlists: [(playlist: PlaylistSummary, provider: MusicProvider)] {
        let all = mode.providers.flatMap { provider in mode.playlists(of: provider).map { (playlist: $0, provider: provider) } }
        func rank(_ entry: (playlist: PlaylistSummary, provider: MusicProvider)) -> Int {
            if entry.playlist.isLikedSongsList || entry.playlist.id == account.likedSongsPlaylist?.id { return 0 }
            return mode.isCreated(entry.playlist, on: entry.provider) ? 1 : 2
        }
        let ranked = all.map { (entry: $0, rank: rank($0)) }
        let ordered = (0...2).flatMap { value in ranked.filter { $0.rank == value }.map(\.entry) }
        // Capped at 40 cards: the row only ever shows a handful, and
        // laying out every list on a large library stalls the turn.
        return Array(ordered.prefix(40))
    }

    private func initial(of page: Page) -> String? {
        // What is playing from here comes first, then where the row was left.
        if let songs = songs(of: page), PlayerService.shared.source == songs.source,
           let current = PlayerService.shared.currentTrack,
           songs.tracks.contains(where: { $0.id == current.id }) { return String(current.id) }
        return lastFocus(on: page)
    }

    private func lastFocus(on page: Page) -> String? {
        center.focus[page]
    }

    private func start(of page: Page, in cards: [CoverFlowItem]) -> Int {
        let id = initial(of: page)
        return cards.firstIndex { $0.id == id } ?? 0
    }

    private func focus(_ id: String) {
        center.focus[displayed] = id
    }

    // MARK: - Actions

    private func play(_ item: CoverFlowItem) {
        switch item.target {
        case .track:
            guard let songs else { return }
            playTrackCard(item, in: songs)
        case .album, .playlist:
            CoverFlowPlayback.shared.play(item.target)
        }
    }

    /// Plays the row's queue from the tapped card's place in it. A song
    /// listed twice keeps two cards, so the repeat suffix picks which
    /// occurrence starts.
    private func playTrackCard(_ item: CoverFlowItem, in songs: PhoneFlowSongs) {
        let parts = item.id.split(separator: "#")
        guard let id = Int(parts.first ?? "") else { return }
        let occurrence = parts.count > 1 ? (Int(parts[1]) ?? 0) : 0
        let matches = songs.tracks.enumerated().filter { $0.element.id == id }
        guard matches.indices.contains(occurrence) else { return }
        PlayerService.shared.play(tracks: songs.tracks, source: songs.source,
                                  startAt: matches[occurrence].element, context: songs.context)
    }

    /// A song card has no detail page of its own: opening it plays from
    /// its place in the row. An album or playlist card opens its page.
    private func open(_ item: CoverFlowItem) {
        switch item.target {
        case .playlist(let provider, let id, _):
            go(to: .songs(.playlist(id, provider)), forward: true) { openDestination(.playlist(id, provider)) }
        case .album(let ids, _):
            guard let id = ids.first else { return }
            go(to: .songs(.album(id.id, id.provider)), forward: true) { openDestination(.album(id.id, id.provider)) }
        case .track(let id):
            // The song already playing opens the player instead of starting over.
            if PlayerService.shared.currentTrack?.id == id { PlayerService.shared.showNowPlaying = true } else { play(item) }
        }
    }

    private func pop() {
        guard !path.wrappedValue.isEmpty else { return }
        path.wrappedValue.removeLast()
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
    }
}
#endif
