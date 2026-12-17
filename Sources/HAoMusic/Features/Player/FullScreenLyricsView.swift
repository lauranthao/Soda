import SwiftUI

/// Full-screen lyrics.
///
/// A `showsFullScreenLyrics` state swaps the whole lyrics page for the
/// full-screen view; the non-TextPV branch is SkylineLyricsView, which
/// takes an `onExit` back to the normal lyrics page. This view is that
/// branch:
/// - the state, the entry (the lyrics-page song header's expand button)
///   and the reset (entering the lyrics page) live in NowPlayingView;
///   the exit button here clears the state, back to the normal page;
/// - the presentation shape follows Skyline's: a dark veil over the
///   artwork-tinted backdrop with an artwork-colour glow, the sung line
///   large and centred, an exit control top-trailing that auto-hides
///   after 3 s, tap blank lyrics to call it back;
/// - the rows are HAo's own `DistanceLyricRow` (NowPlayingLyricsLayout),
///   centred and enlarged through `LyricStyle.mainSizes` — the animated
///   (Apple Music) style's 36pt becomes 44pt here. No TextPV template
///   in the full-screen view;
/// - auto-scroll reuses the shared `scrollLyricsTo` helper and the
///   `lyricsScrollTracking` hold, exactly like the normal lyrics list.
///   This view does not touch the animated-lyrics rendering pipeline
///   itself — it only reuses its row component.
/// - no wallpaper here (the player never shows the wallpaper, only the
///   pages do); no login-gated feature; nothing purple is hardcoded —
///   the glow colour comes from the cover.
struct FullScreenLyricsView: View {
    let lyrics: ParsedLyrics?
    let colors: ArtworkColors
    let trackID: Int?
    let onExit: () -> Void

    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @ObservedObject private var lyricsCursor = PlayerService.shared.lyricsCursor

    /// The exit control starts visible and hides
    /// 3 s after the last interaction; a blank tap calls it back.
    @State private var controlsVisible = true
    @State private var controlsGeneration = 0
    /// The line the list has already scrolled to. A cursor update for the
    /// line already followed must not restart the scroll animation, and a
    /// jump of more than one line is a seek or a line tap — snap straight
    /// there instead of animating across the gap (same rule as the normal
    /// lyrics list in NowPlayingView).
    @State private var followedIndex: Int?
    @State private var isUserScrolling = false

    private var activeIndex: Int? { lyricsCursor.activeIndex }

    var body: some View {
        ZStack {
            // The artwork-tinted backdrop stays mounted underneath (it is
            // rendered by NowPlayingView below this page); the veil + glow
            // darken it into the full-screen lyrics ground.
            Color.black.opacity(0.60)
                .ignoresSafeArea()
            fullscreenGlow
                .ignoresSafeArea()
                .accessibilityHidden(true)

            if let lines = lyrics?.lines, !lines.isEmpty {
                lyricsList(lines)
            } else {
                unavailableContent
            }

            exitControl
        }
        .accessibilityAction(named: "返回标准歌词") {
            onExit()
        }
        .onAppear {
            scheduleControlsToHide()
        }
        .onChange(of: voiceOverEnabled) { enabled in
            if enabled {
                controlsGeneration += 1
                controlsVisible = true
            } else {
                scheduleControlsToHide()
            }
        }
        .task(id: controlsGeneration) {
            guard controlsVisible, !voiceOverEnabled else { return }
            do {
                try await Task.sleep(for: .seconds(3))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.3)) {
                controlsVisible = false
            }
        }
    }

    /// The artwork-colour glow over the veil: the cover's primary colour,
    /// faint, pooled in the upper half — the same shape as the backdrop
    /// glow, so the ground still follows the cover (chen 2026-12-06:
    /// 背景跟封面颜色走).
    private var fullscreenGlow: some View {
        RadialGradient(
            colors: [
                colors.primary.opacity(0.20),
                .clear,
            ],
            center: UnitPoint(x: 0.5, y: 0.35),
            startRadius: 0,
            endRadius: 560
        )
        .blendMode(.plusLighter)
    }

    /// The scrolling lyric list: the normal list's shape (half a viewport
    /// of space above and below the lines, the active line centred, the
    /// top/bottom fade), centred and enlarged.
    private func lyricsList(_ lines: [LyricLine]) -> some View {
        return ScrollViewReader { proxy in
            GeometryReader { geo in
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .center, spacing: 26) {
                        Color.clear.frame(height: geo.size.height / 2)
                        ForEach(lines) { line in
                            Group {
                                if let interlude = lyrics?.interludeBefore(lineAt: line.id) {
                                    LyricInterludeRow(interlude: interlude, centered: true)
                                }
                                fullscreenLyricLine(line)
                            }
                            .id(line.id)
                        }
                        Color.clear.frame(height: geo.size.height / 2)
                    }
                    .padding(.horizontal, 32)
                }
                // Round 3 (normal list): the fade is 28pt at the top /
                // 56pt at the bottom, computed from the viewport height.
                .mask(lyricFadeMask(height: geo.size.height))
            }
            // Blank lyrics call the hidden exit control back (tap to
            // toggle); row taps still seek. Leaving the page is the exit
            // button. Waking the control restarts the 3-second timer.
            .contentShape(Rectangle())
            .onTapGesture {
                toggleControls()
            }
            // The 3 s hold hands back here — when it runs out the list
            // springs back to the sung line, like the normal list (the
            // timer itself lives in `LyricsScrollTracking`, untouched).
            .lyricsScrollTracking(isUserScrolling: $isUserScrolling) {
                guard let activeIndex else { return }
                scrollLyricsTo(proxy, activeIndex, reduceMotion: reduceMotion)
            }
            // A new track gets a fresh list: reusing the old scroll view
            // crossfaded the outgoing and incoming lines on top of each
            // other for one frame while `lyrics` reloaded (normal list).
            .id(trackID)
            .onChange(of: lyricsCursor.activeIndex) { index in
                guard !isUserScrolling, let index else { return }
                // Already following this line: restarting the scroll would
                // yank a scroll already under way back to its start.
                guard index != followedIndex else { return }
                let jump = followedIndex.map { abs(index - $0) > 1 } ?? true
                followedIndex = index
                if jump {
                    proxy.scrollTo(index, anchor: .center)
                } else {
                    scrollLyricsTo(proxy, index, reduceMotion: reduceMotion)
                }
            }
            .onAppear {
                adoptCursor(proxy: proxy)
            }
            .onChange(of: trackID) { _ in
                followedIndex = nil
                isUserScrolling = false
            }
        }
    }

    /// Jump straight to the line the song is on. Used when the view
    /// appears, where waiting for the next line change would leave the
    /// lyrics parked at the top. Scrolling is deferred a turn: the list
    /// has not laid out yet while `onAppear` runs, and `scrollTo` on an
    /// unlaid list does nothing (same rule as the normal list).
    private func adoptCursor(proxy: ScrollViewProxy) {
        guard let index = lyricsCursor.activeIndex else { return }
        followedIndex = index
        DispatchQueue.main.async {
            scrollLyricsTo(proxy, index, reduceMotion: reduceMotion)
        }
    }

    /// One lyric row, enlarged for the full screen. The sizes mirror
    /// `bigLyricLine` in NowPlayingView, +8pt: the animated style's
    /// 36pt bold becomes 44pt bold, the other styles grow by the same
    /// amount off their own sizes — and the skyline style's own
    /// multiplier still applies on top, through `mainSizes`.
    private func fullscreenLyricLine(_ line: LyricLine) -> some View {
        let isAppleMusicStyle = settings.lyricStyle == .appleMusic
        let sizes = settings.lyricStyle.mainSizes(
            active: isAppleMusicStyle ? 44 : Theme.Typography.lyricMainActiveSize + 12,
            inactive: isAppleMusicStyle ? 44 : Theme.Typography.lyricMainInactiveSize + 12)
        let fontScale = settings.lyricsFontScale
        return DistanceLyricRow(
            line: line, isActive: line.id == activeIndex,
            distance: activeIndex.map { line.id - $0 },
            isBrowsing: isUserScrolling,
            mainActiveSize: sizes.active * fontScale,
            mainInactiveSize: sizes.inactive * fontScale,
            mainActiveWeight: isAppleMusicStyle ? .bold : Theme.Typography.lyricMainActiveWeight,
            mainInactiveWeight: isAppleMusicStyle ? .bold : Theme.Typography.lyricMainInactiveWeight,
            subActiveSize: 17 * fontScale, subInactiveSize: 15 * fontScale,
            translationActiveSize: 17 * fontScale, translationInactiveSize: 15 * fontScale,
            rowSpacing: Theme.Spacing.small, centered: true
        ) {
            player.seek(to: line.time)
        }
        .equatable()
    }

    @ViewBuilder
    private var unavailableContent: some View {
        if lyrics?.isInstrumental == true {
            VStack(spacing: Theme.Spacing.control) {
                Image(systemName: "music.quarternote.3")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(Theme.OnDark.secondary)
                    .frame(width: 56, height: 56)
                    .background(Theme.Surface.onDarkGlassFill, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                Text("纯音乐，请欣赏")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(Theme.OnDark.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if lyrics == nil {
            ProgressView("歌词加载中")
                .tint(.white)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            // No ContentUnavailableView here: it needs iOS 17, the app
            // targets iOS 16 — the plain stack below is the same shape
            // as the normal list's instrumental state.
            VStack(spacing: Theme.Spacing.control) {
                Image(systemName: "quote.bubble")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(Theme.OnDark.secondary)
                    .frame(width: 56, height: 56)
                    .background(Theme.Surface.onDarkGlassFill, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                Text("暂无歌词")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(Theme.OnDark.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The exit control: the shared round button size,
    /// top-trailing, shrink glyph, glass. Auto-hides with the
    /// controls; a blank tap calls it back.
    @ViewBuilder
    private var exitControl: some View {
        if controlsVisible {
            VStack {
                HStack {
                    Spacer()

                    Button(action: onExit) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                            .font(.system(size: Theme.Layout.Player.roundGlyphSize, weight: .semibold))
                            .frame(width: Theme.Layout.Player.roundButtonSize,
                                   height: Theme.Layout.Player.roundButtonSize)
                            .compatGlass(interactive: true, in: Circle())
                            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                            .contentShape(.circle)
                            .minTouchTarget()
                    }
                    .buttonStyle(.pressable)
                    .accessibilityLabel("返回标准歌词")
                }

                Spacer()
            }
            // No safeAreaPadding here: it needs iOS 17, the app targets
            // iOS 16 — plain padding, the same 20pt top / content-inset
            // trailing the player's other top buttons use.
            .padding(.top, 20)
            .padding(.trailing, Theme.Layout.contentInset)
            .transition(.opacity)
        }
    }

    private func toggleControls() {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            controlsVisible.toggle()
        }
        if controlsVisible {
            scheduleControlsToHide()
        } else {
            controlsGeneration += 1
        }
    }

    private func scheduleControlsToHide() {
        controlsGeneration += 1
    }
}
