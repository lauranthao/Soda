import SwiftUI

/// A complete song-list page: one scroll owner, reusable desktop rows and
/// content-sized chrome. Mobile keeps the existing lazy stack and spacing.
struct TrackListScrollView<Header: View, Rows: View, Footer: View>: View {
    let trackIDs: [Int]
    var style: TrackRowStyle = .full
    var spacing: CGFloat = 20
    @ViewBuilder var header: () -> Header
    @ViewBuilder var rows: (TrackListView.Layout) -> Rows
    @ViewBuilder var footer: () -> Footer

    /// Scroll position for the pop-back jump (chen's video, 2026-12-03;
    /// same stale-offset restoration as LibrarySectionView): the list
    /// lands ~118pt too far down on pop and snaps back ~0.3s later. The
    /// `.scrollPosition` anchor (build 3) did not hold on device, so the
    /// list keeps its offset at the UIKit level instead — see
    /// ScrollOffsetKeeper. Shared by every track-list page (playlist /
    /// album / artist detail, daily songs, downloaded, search songs
    /// lane), so one fix covers them all. (The old anchor used the
    /// header as the top sentinel; the keeper needs no ids.)
    @StateObject private var offsetKeeper = ScrollOffsetKeeper()

    var body: some View {
        #if os(macOS)
        TrackTable(
            trackIDs: trackIDs,
            header: AnyView(header().padding(.bottom, spacing)),
            footer: AnyView(footer().padding(.top, spacing)),
            rowHeight: style.desktopRowHeight + 1
        ) { index in
            AnyView(rows(.singleRow(index)))
        }
        .clipped()
        #else
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) {
                header()
                if !trackIDs.isEmpty { rows(.stack) }
                footer()
            }
            .scrollOffsetKeeping(keeper: offsetKeeper)
        }
        #endif
    }
}
