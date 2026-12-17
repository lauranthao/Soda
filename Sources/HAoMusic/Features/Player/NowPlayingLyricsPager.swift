import SwiftUI

#if os(iOS)
/// The iPhone now-playing lyrics with the song's comments one page to their
/// right: swipe left for the comments, right for the lyrics again. Songs
/// without a public thread (cloud uploads), or with the swipe turned off in
/// settings (#225), show the lyrics alone.
struct NowPlayingLyricsPager<Lyrics: View>: View {
    private enum Page: Hashable {
        case lyrics, comments
    }

    /// Whether the lyrics are on screen. Hiding them returns to the lyrics
    /// page, so they open on the lyrics next time.
    let isShown: Bool
    /// The layout's horizontal margin. Pages slide edge to edge across it
    /// and keep it inside.
    let horizontalInset: CGFloat
    /// Reports whether the comments page is up, so the player keeps
    /// its controls visible there instead of folding them away.
    let onPageChange: ((Bool) -> Void)?
    private let lyrics: Lyrics

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = Page.lyrics
    /// Presented from here, outside the pager: a sheet raised from inside
    /// one of its pages closed again a moment later, when the pages refreshed.
    @State private var sharedComment: SharedComment?

    init(isShown: Bool, horizontalInset: CGFloat,
         onPageChange: ((Bool) -> Void)? = nil,
         @ViewBuilder lyrics: () -> Lyrics) {
        self.isShown = isShown
        self.horizontalInset = horizontalInset
        self.onPageChange = onPageChange
        self.lyrics = lyrics()
    }

    var body: some View {
        if settings.swipeToComments,
           let track = player.currentTrack,
           SongCommentsMenuButton.isAvailable(for: track) {
            TabView(selection: $page) {
                lyrics
                    // The pager keeps both pages mounted; while the
                    // comments page is up (or the whole pager is
                    // pre-mounted behind the artwork) the lyrics
                    // column's per-frame work stands down.
                    .environment(\.nowPlayingLyricsPresented, isShown && page == .lyrics)
                    .padding(.horizontal, horizontalInset)
                    .tag(Page.lyrics)
                // The list keeps a 16pt margin of its own.
                NowPlayingCommentsPage(track: track, isActive: isShown && page == .comments) { comment in
                    sharedComment = SharedComment(track: track, comment: comment)
                }
                    .id(track.id)
                    .padding(.horizontal, max(horizontalInset - 16, 0))
                    .tag(Page.comments)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .padding(.horizontal, -horizontalInset)
            .overlay(alignment: .bottom) {
                pageIndicator
            }
            .sheet(item: $sharedComment) { shared in
                CommentShareSheet(track: shared.track, comment: shared.comment)
            }
            .onChange(of: isShown) { shown in
                guard !shown, page != .lyrics else { return }
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { page = .lyrics }
            }
            .onChange(of: page) { newPage in
                onPageChange?(newPage == .comments)
            }
        } else {
            lyrics
                .environment(\.nowPlayingLyricsPresented, isShown)
        }
    }

    private var pageIndicator: some View {
        HStack(spacing: Theme.Spacing.small) {
            ForEach([Page.lyrics, .comments], id: \.self) { item in
                Capsule()
                    .fill(.white.opacity(item == page ? 0.9 : 0.32))
                    .frame(width: item == page ? 16 : 5, height: 5)
            }
        }
        .animation(reduceMotion ? nil : AppAnimation.spring, value: page)
        // 8pt of clearance, not 2pt: the dots sit at the bottom of the
        // lyrics middle, directly above the scrubber and transport, and at
        // 2pt they crowded that edge. Theme.Spacing.small is the app's
        // standard small gap.
        .padding(.bottom, Theme.Spacing.small)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The current song's comments on the now-playing page. They load the
/// first time the page is turned to, not with every song that plays.
private struct SharedComment: Identifiable {
    let track: Track
    let comment: SongComment
    var id: Int { comment.id }
}

private struct NowPlayingCommentsPage: View {
    let track: Track
    let isActive: Bool
    let onShare: (SongComment) -> Void

    var body: some View {
        Group {
            if isActive {
                CrossPlatformCommentsPanel(track: track, onShare: onShare)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, Theme.Spacing.control)
        .mask(edgeMask)
        .accessibilityIdentifier("nowPlayingComments")
    }

    private var edgeMask: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0),
                .init(color: .black, location: 0.12),
                .init(color: .black, location: 0.85),
                .init(color: .clear, location: 1),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
#endif
