import SwiftUI
import Combine

/// Immersive full-window now-playing page: artwork-tinted gradient backdrop,
/// large artwork on the left, big synced lyrics on the right.
struct NowPlayingView: View {
    let onOpenDestination: (Destination) -> Void

    @EnvironmentObject private var player: PlayerService
    @ObservedObject private var windowVisibility = MainWindowVisibility.shared
    @ObservedObject private var listenTogetherStore = ListenTogetherStore.shared
    @EnvironmentObject private var account: AccountStore
    @EnvironmentObject private var settings: SettingsManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// True while W-A's mini-player → full-player morph is running
    /// (key owned by IOSMainWindow; `morphVisible && morphPhase < 1 &&
    /// !reduceMotion`). While true the in-place covers below stay
    /// clear so only the morph overlay's cover is visible; the cover
    /// anchors keep publishing, so the overlay never loses the frame.
    @Environment(\.isPlayerMorphing) private var isPlayerMorphing
    #if os(macOS)
    @EnvironmentObject private var artworkStore: NowPlayingArtworkStore
    #endif
    #if os(iOS)
    @Environment(\.dismissNowPlayingAction) private var dismissNowPlayingAction
    @Environment(\.dismissNowPlayingDragAction) private var dismissNowPlayingDragAction
    #endif

    #if os(iOS)
    @State private var loadedArtwork = CachedImageState()
    @State private var loadedArtworkColors: ArtworkColors = .fallback
    /// The last cover actually shown. A track change swaps `loadedArtwork`
    /// to the new URL before its image loads, which used to drop the
    /// artwork to the grey placeholder + vivid gradient for one flash
    /// (chen 2026-12-01: tapping next flashes the player). `artworkImage`
    /// falls back to this until the new cover lands.
    @State private var lastArtworkImage: PlatformImage?
    /// The track whose cover is on screen. Only advances when that track's
    /// image has actually arrived — the cover + backdrop crossfade on this,
    /// not on `currentTrack`, so nothing moves until the new cover is ready.
    @State private var displayedArtworkTrackID: Int?
    #endif
    /// Backdrop image generation: bumps on every artwork arrival (seeded,
    /// preview, full). The backdrop crossfades on this, not on the track
    /// id — the preview and the full image arrive under the same track,
    /// and without it the preview→full swap is a hard cut on a full-screen
    /// blurred image (chen 2026-12-02: 切歌闪背景). iOS-only in effect
    /// (macOS artwork comes from the store and never bumps it), but the
    /// declaration lives outside the iOS gate because the shared backdrop
    /// call site reads it.
    @State private var artworkGeneration = 0
    @State private var showLyricsOnMobile = false
    /// Full-screen lyrics: the lyrics
    /// page swaps wholesale for the full-screen view while this is set.
    @State private var showsFullScreenLyrics = false
    /// Counts full-screen lyrics openings on iOS. The lyrics lists are
    /// pre-mounted behind the artwork, so their `onAppear` runs at
    /// player-open, not lyrics-open; bumping this when the page opens is
    /// the re-centre signal the lists listen for.
    @State private var lyricsRecenterNonce = 0
    /// While the full-screen lyrics page is up, the playback controls start
    /// hidden so the lyrics run to the bottom edge; tapping blank lyrics
    /// calls them back (the tap-to-toggle interface). Reset on every lyrics
    /// enter/exit so the next entry starts hidden.
    @State private var lyricsControlsRevealed = false
    /// The playback controls are hidden only while the lyrics page is up and
    /// the user has not called them back with a blank tap.
    private var lyricsControlsHidden: Bool {
        showLyricsOnMobile && !lyricsControlsRevealed
    }
    /// Controls auto-hide on the lyrics page, every mode but Apple
    /// (which floats its own): revealed controls fold away after 3 s
    /// without a touch while playing; a blank tap, scrolling back up,
    /// or touching the controls calls them back / keeps them; scrolling
    /// down through the lyrics folds them sooner. The generation is
    /// the idle timer's identity — bumping it restarts the 3 s.
    @State private var lyricsControlsActivityGeneration = 0
    @State private var lyricsControlsInteractionActive = false
    /// The lyrics pager's comments page is up: controls stay visible.
    @State private var lyricsPagerShowsComments = false
    /// Downward hand-scroll since the controls were last called back;
    /// 200pt of it folds them away.
    @State private var lyricsScrollAccumulator: CGFloat = 0

    private var lyricsVoiceOverEnabled: Bool {
        #if os(iOS)
        playerVoiceOverEnabled
        #else
        false
        #endif
    }

    /// Whether the current layout is a lyrics page whose controls
    /// auto-hide. Compact: every portrait mode but Apple, on its
    /// lyrics page. Wide: the landscape karaoke page always, the
    /// landscape classic page on its lyrics page. The queue and the
    /// comments page keep their controls.
    private func lyricsAutoHideActive(isCompact: Bool) -> Bool {
        guard !showQueueOnMobile, !lyricsPagerShowsComments,
              !showsFullScreenLyrics, player.lyrics?.isEmpty == false else { return false }
        if isCompact {
            return settings.nowPlayingMode != .apple && showLyricsOnMobile
        }
        switch settings.landscapeNowPlayingStyle {
        case .immersive: return true
        case .classic: return showLyricsOnMobile
        }
    }

    /// Call the controls back and restart the idle interval.
    private func registerLyricsControlsActivity() {
        lyricsControlsActivityGeneration &+= 1
        lyricsScrollAccumulator = 0
        lyricsControlsRevealed = true
    }

    /// Fold the controls away (idle timer or downward scroll). Only
    /// while playing, never under a finger or VoiceOver.
    private func hideLyricsControls() {
        guard lyricsControlsRevealed, player.isPlaying,
              !lyricsVoiceOverEnabled, !lyricsControlsInteractionActive else { return }
        lyricsControlsActivityGeneration &+= 1
        lyricsScrollAccumulator = 0
        lyricsControlsRevealed = false
    }

    /// A tap on blank lyric space toggles the controls. Hiding by
    /// hand also works while paused; VoiceOver keeps them visible.
    private func toggleLyricsControlsFromTap() {
        if lyricsControlsRevealed, !lyricsVoiceOverEnabled, !lyricsControlsInteractionActive {
            lyricsControlsActivityGeneration &+= 1
            lyricsScrollAccumulator = 0
            lyricsControlsRevealed = false
        } else {
            registerLyricsControlsActivity()
        }
    }

    /// Hand-scrolling the lyrics: down folds the controls after
    /// 200pt, any upward movement calls them back. Either way the
    /// idle interval restarts, so reading never folds mid-scroll.
    private func handleLyricsManualScroll(_ delta: CGFloat) {
        if delta < 0 {
            lyricsScrollAccumulator = 0
            registerLyricsControlsActivity()
        } else if delta > 0 {
            lyricsControlsActivityGeneration &+= 1
            lyricsScrollAccumulator += delta
            if lyricsScrollAccumulator >= 200 {
                hideLyricsControls()
            }
        }
    }

    /// Watches touches on a control stack without stealing them, so
    /// the idle timer never folds the controls under a finger.
    @ViewBuilder
    private var lyricsControlsTouchObserver: some View {
        #if os(iOS)
        NowPlayingControlsTouchObserver(isEnabled: lyricsControlsRevealed) { active in
            lyricsControlsInteractionActive = active
        }
        #else
        Color.clear
        #endif
    }

    /// One row of a collapsing control stack: rows sink and fade in
    /// stagger — the bottom row leaves first, the top row returns
    /// first — while the stack's height closes around them.
    private func lyricsControlLayer<Content: View>(
        index: Int, count: Int, hidden: Bool, rise: Bool = false,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .offset(y: hidden && !reduceMotion
                    ? CGFloat(count - index) * 14 * (rise ? -1 : 1) : 0)
            .opacity(hidden ? 0 : 1)
            .animation(
                stagedMotion(duration: hidden ? 0.24 : 0.22,
                             delay: hidden ? Double(count - 1 - index) * 0.025
                                           : Double(index) * 0.025),
                value: hidden
            )
    }
    #if os(iOS)
    /// Apple Mode portrait state: the lyrics/artwork choice persists across
    /// opens (`@AppStorage`), the rest is per-presentation. The controls
    /// float over the lyrics and fade out after 3 s of inactivity.
    @AppStorage("player.singleColumnLyricsVisible") private var showsSingleColumnLyrics = true
    @State private var portraitLyricsEntrancePresented = true
    @State private var portraitLyricsEntranceStartedAt: ContinuousClock.Instant?
    @State private var portraitLyricsExitStartedAt: ContinuousClock.Instant?
    @State private var portraitPreparedLyricsTrackID: Int?
    @State private var portraitArtworkPageFrame: CGRect = .zero
    @State private var portraitControlsCollapsed = false
    @State private var portraitControlsHeight: CGFloat = 320
    @State private var portraitControlsActivityGeneration = 0
    @State private var portraitControlsInteractionActive = false
    @Environment(\.accessibilityVoiceOverEnabled) private var playerVoiceOverEnabled
    /// The portrait panel: lyrics, queue, or comments. Only the lyrics
    /// panel shows the artwork/lyrics toggle.
    private enum ApplePanel { case lyrics, queue, comments }
    @State private var applePanel: ApplePanel = .lyrics
    /// The track being added to a playlist. While set, the content panel
    /// stays on lyrics and the controls stay visible; the add sheet itself
    /// is the root `showAddToPlaylist` sheet.
    @State private var playlistTrack: Track?
    /// The comments content for the current track, kept alive while the
    /// player is open so switching panels does not reload the comments.
    #endif
    #if os(iOS)
    /// The paged player: the immersive layout's three
    /// pages — artwork / lyrics / queue — as one value. The two booleans
    /// stay the source of truth (classic/minimal/vinyl still use them);
    /// the page is derived from them so the selector and the swipe share
    /// one target. The queue wins when both are set (they are kept
    /// mutually exclusive by the setters below).
    private var immersivePage: NowPlayingPage {
        if showQueueOnMobile { return .queue }
        if showLyricsOnMobile { return .lyrics }
        return .artwork
    }

    private func setImmersivePage(_ newPage: NowPlayingPage) {
        withAnimation(ImmersiveArtworkTransition.animation) {
            showQueueOnMobile = (newPage == .queue)
            showLyricsOnMobile = (newPage == .lyrics)
        }
    }

    /// Full-screen lyrics is one view (no TextPV branch). Exit clears
    /// the state, back to the normal lyrics page.
    private var fullScreenLyricsView: some View {
        FullScreenLyricsView(
            lyrics: player.lyrics,
            colors: colors,
            trackID: player.currentTrack?.id,
            onExit: { showsFullScreenLyrics = false }
        )
    }

    /// `onExpandLyrics`: the controls
    /// come back and the full-screen lyrics open.
    private func expandFullScreenLyrics() {
        registerLyricsControlsActivity()
        showsFullScreenLyrics = true
    }

    /// The expand action for the lyrics-page song headers: only while the
    /// lyrics page is up and there are lyrics to expand into. Nil
    /// everywhere else, so the button never appears on the artwork page
    /// or for a song with no lyrics.
    private var expandLyricsAction: (() -> Void)? {
        guard showLyricsOnMobile, player.lyrics?.isEmpty == false else { return nil }
        return { expandFullScreenLyrics() }
    }

    /// Whether the current lyrics carry translations / readings, for
    /// the lyrics utility row (shown only when at least one exists).
    private var hasLyricTranslations: Bool {
        player.lyrics?.lines.contains { $0.translation != nil } ?? false
    }

    private var hasLyricRomanizations: Bool {
        player.lyrics?.lines.contains { $0.romaji != nil } ?? false
    }

    /// Whether the full-screen lyrics view replaces the player page.
    /// iOS only: compact layouts swap
    /// on the lyrics page; landscape swaps only in the classic style,
    /// when the window is actually wider than tall and the lyrics page
    /// is up.
    private func isShowingFullScreenLyrics(isCompact: Bool, size: CGSize) -> Bool {
        #if os(iOS)
        guard showsFullScreenLyrics else { return false }
        if isCompact { return showLyricsOnMobile }
        return settings.landscapeNowPlayingStyle == .classic
            && size.width > size.height
            && immersivePage == .lyrics
        #else
        return false
        #endif
    }

    /// The page swipe: a horizontal drag across the middle of the player
    /// moves one page (artwork ↔ lyrics ↔ queue). The lyrics page itself
    /// is excluded — its lyrics↔comments pager owns horizontal swipes
    /// there, and the TabView claims them first. Attached to the middle
    /// ZStack of the immersive, vinyl and landscape layouts.
    private var pageSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 24)
            .onEnded { value in
                let translation = value.translation
                guard abs(translation.width) > 60,
                      abs(translation.width) > abs(translation.height) * 1.5 else { return }
                let current = immersivePage
                guard current != .lyrics else { return }
                if translation.width < 0 {
                    // Swipe left: artwork → lyrics, queue → lyrics.
                    setImmersivePage(.lyrics)
                } else if current == .queue {
                    // Swipe right from the queue: back to the lyrics.
                    setImmersivePage(.lyrics)
                }
            }
    }
    #endif

    @State private var showQueueOnMobile = false
    /// Lyrics or comments in the regular page's right column (macOS, iPad).
    @State private var regularColumnPage = RegularColumnPage.lyrics
    #if os(iOS)
    @State private var showSoundEffects = false
    @State private var showSourcePicker = false
    /// The "…" menus' sheets, owned here so at most one of them is up
    /// at a time (see `dismissPlayerSheets`): TrackMoreMenu and
    /// MinimalTrackInfoRow only flip these through callbacks.
    @State private var showAddToPlaylist = false
    @State private var commentsSheetTrack: Track?
    @State private var showsRecognition = false
    @State private var songWikiTrack: Track?
    #endif

    var body: some View {
        GeometryReader { geo in
            let isCompact = geo.size.width < 720
            ZStack {
                backdrop
                #if os(iOS)
                // 播放器皮肤层（声光 / 信笺）：只叠背景装饰，
                // 不碰布局与歌词渲染。
                if settings.nowPlayingMode == .soundLight {
                    SoundLightSkinLayer(colors: colors, isPlaying: player.isPlaying)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                } else if settings.nowPlayingMode == .letter {
                    LetterSkinLayer()
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }
                #endif

                #if os(iOS)
                // The player dims its background behind the lyrics
                // page: the lyrics read over a darker veil.
                Color.black
                    .opacity(showLyricsOnMobile ? 0.30 : 0)
                    .ignoresSafeArea()
                    .animation(reduceMotion ? nil : AppAnimation.quick, value: showLyricsOnMobile)
                #endif

                if isCompact {
                    // Cap the compact layout at the screen height. The
                    // lyrics middle is a ScrollView (inside the pager's
                    // TabView) whose ideal height is its full content, so
                    // without a cap the VStack sizes taller than the screen
                    // in the lyrics state and shoves the scrubber, transport
                    // and secondary row off the bottom edge (#18). A max cap
                    // only binds when the content overflows: the artwork
                    // state is shorter than the screen and stays exactly as
                    // it is; the lyrics state flexes the middle and the
                    // lyrics scroll inside it.
                    #if os(iOS)
                    // Lyrics page +
                    // full-screen state swaps the whole page.
                    if isShowingFullScreenLyrics(isCompact: isCompact, size: geo.size) {
                        fullScreenLyricsView
                    } else {
                        compactLayout(size: geo.size)
                            .frame(maxHeight: geo.size.height)
                    }
                    #else
                    compactLayout(size: geo.size)
                        .frame(maxHeight: geo.size.height)
                    #endif
                } else {
                    #if os(iOS)
                    switch settings.landscapeNowPlayingStyle {
                    case .classic:
                        // Landscape player:
                        // artwork left, paged right panel. Only when the
                        // window is actually wider than tall — an iPad in
                        // portrait keeps the two-column regular page with
                        // its lyrics/comments column.
                        if geo.size.width > geo.size.height {
                            if isShowingFullScreenLyrics(isCompact: isCompact, size: geo.size) {
                                fullScreenLyricsView
                            } else {
                                landscapePlayerLayout(size: geo.size)
                            }
                        } else {
                            regularLayout(size: geo.size)
                        }
                    case .immersive:
                        landscapeImmersiveLayout(size: geo.size)
                    }
                    #else
                    regularLayout(size: geo.size)
                    #endif
                }
            }
            // Pin to the screen width so an intrinsically-wide child can never
            // stretch the ZStack and push the corner overlays off-screen.
            .frame(width: geo.size.width)
            #if os(macOS)
            .overlay(alignment: .topTrailing) {
                // Toward the top-trailing corner, level with the window
                // buttons (#128): a 36pt bubble whose center matches the 14pt
                // traffic lights (y 19…33 inside the 52pt titlebar). Clear of
                // the leading corner, where the sidebar toggle sits on the
                // page below.
                collapseButton(diameter: 36, glyphSize: 14)
                    .padding(.top, 8)
                    .padding(.trailing, 24)
            }
            #else
            .overlay(alignment: .topLeading) {
                if showsClassicChrome(isCompact: isCompact) {
                    collapseButton(diameter: Theme.Layout.Player.roundButtonSize, glyphSize: Theme.Layout.Player.roundGlyphSize)
                        .padding(.top, 20)
                        // Same inset as the page content (2026-12-06
                        // visual leg: the old 20pt sat 4pt inboard of
                        // the 24pt contentInset). Top stays 20pt: it is
                        // the vertical placement under the status bar,
                        // not a content inset.
                        .padding(.leading, Theme.Layout.contentInset)
                }
            }
            #endif
            .overlay(alignment: .topTrailing) {
                if isCompact, showsClassicChrome(isCompact: isCompact) {
                    HStack(spacing: Theme.Spacing.small) {
                        #if os(iOS)
                        // The EQ button used to sit here; the reference design
                        // moved it into the "..." menu instead. Hidden while
                        // the full-screen lyrics page is up: its title row
                        // carries its own "..." menu, and this one would sit
                        // on top of the title row's buttons.
                        if !showLyricsOnMobile {
                            soundEffectsMenu()
                        }
                        #endif

                        // No lyrics matched this song: there is no lyrics
                        // page to open, so hide the toggle. While loading
                        // (lyrics == nil) it stays, and while the lyrics
                        // page is open it stays so the user can go back.
                        if player.lyrics?.isEmpty != true || showLyricsOnMobile {
                            Button {
                                // Plain set: the staged lyrics motion is
                                // driven by the `showLyricsOnMobile` value,
                                // and a spring transaction here would
                                // override its timing.
                                showLyricsOnMobile.toggle()
                            } label: {
                                PlayerRoundButtonLabel(
                                    systemImage: showLyricsOnMobile ? "music.note" : "quote.bubble",
                                    foreground: showLyricsOnMobile ? Theme.accentText : nil)
                                    .minTouchTarget()
                            }
                            .buttonStyle(.pressable)
                        }
                    }
                    .padding(.top, 20)
                    .padding(.trailing, Theme.Layout.contentInset)
                }
            }
            #if os(iOS)
            .overlay(alignment: .topTrailing) {
                // The non-compact two-column page (iPad split-screen,
                // iPhone landscape classic style) has no "..." menu
                // anywhere else, so the equalizer gets one here. The
                // landscape immersive page keeps its own utility row.
                if !isCompact, settings.landscapeNowPlayingStyle == .classic {
                    soundEffectsMenu()
                        .padding(.top, 20)
                        .padding(.trailing, Theme.Layout.contentInset)
                }
            }
            #endif
            #if os(iOS)
            .overlay {
                if settings.nowPlayingMode == .minimal && showQueueOnMobile {
                    Color.clear
                        .contentShape(Rectangle())
                        .onTapGesture { showQueueOnMobile = false }
                        .accessibilityLabel("关闭播放列表")
                        .accessibilityAddTraits(.isButton)
                }
            }
            // Lyrics-page controls auto-hide: the 3 s idle timer and
            // everything that counts as activity. Apple Mode floats
            // its own controls and is excluded by the active check.
            .task(id: lyricsControlsActivityGeneration) {
                guard lyricsAutoHideActive(isCompact: isCompact), lyricsControlsRevealed,
                      player.isPlaying, !playerVoiceOverEnabled,
                      !lyricsControlsInteractionActive else { return }
                do { try await Task.sleep(for: .seconds(3)) }
                catch { return }
                guard !Task.isCancelled, lyricsAutoHideActive(isCompact: isCompact) else { return }
                hideLyricsControls()
            }
            .onAppear { registerLyricsControlsActivity() }
            .onChange(of: player.showNowPlaying) { shown in
                if shown { registerLyricsControlsActivity() }
            }
            .onChange(of: player.isPlaying) { _ in registerLyricsControlsActivity() }
            .onChange(of: player.currentTrack?.id) { _ in
                // A track change restarts the idle interval without
                // calling folded controls back.
                lyricsControlsActivityGeneration &+= 1
                lyricsScrollAccumulator = 0
            }
            .onChange(of: showQueueOnMobile) { _ in registerLyricsControlsActivity() }
            .onChange(of: lyricsPagerShowsComments) { _ in registerLyricsControlsActivity() }
            .onChange(of: playerVoiceOverEnabled) { _ in registerLyricsControlsActivity() }
            .onChange(of: lyricsControlsInteractionActive) { _ in
                // Touch-down cancels the pending fold; release starts
                // a fresh idle interval, even after a long hold.
                registerLyricsControlsActivity()
            }
            .onChange(of: isCompact) { _ in registerLyricsControlsActivity() }
            .onChange(of: settings.nowPlayingMode) { _ in registerLyricsControlsActivity() }
            .onChange(of: settings.landscapeNowPlayingStyle) { _ in registerLyricsControlsActivity() }
            #endif
        }
        #if os(macOS)
        // The window toolbar is hidden while this page is up, but SwiftUI keeps
        // reserving its safe area, which pushed the whole immersive layout —
        // close button included — a toolbar's height down from the window top.
        // iOS keeps its safe area: there the inset is the status bar / notch.
        .ignoresSafeArea()
        #endif
        .preferredColorScheme(.dark)
        .onChange(of: windowVisibility.isVisible) { visible in
            Task { @MainActor in LyricBlurGate.shared.setWindowActive(visible) }
        }
        #if os(iOS)
        .soundEffectsPresentation(
            isPresented: $showSoundEffects,
            settings: settings
        )
        .sheet(isPresented: $showSourcePicker) {
            if let track = player.currentTrack {
                PlaybackSourcePicker(track: track)
            }
        }
        // The "…" menus' sheets live here at the root — never inside the
        // menus themselves: two menus presenting at once fight over the
        // hierarchy on a rotation rebuild. One flag is ever true:
        // every opener below dismisses the rest first.
        .sheet(isPresented: $showAddToPlaylist) {
            if let track = player.currentTrack {
                AddToPlaylistSheet(track: track)
            }
        }
        .sheet(item: $commentsSheetTrack) { track in
            SongCommentsView(track: track)
        }
        .sheet(isPresented: $showsRecognition) {
            SongRecognitionView()
        }
        .sheet(item: $songWikiTrack) { track in
            SongWikiView(track: track)
        }
        // 一起听：the room / login sheets live here at the
        // root — never inside the "…" menus (a `.sheet` attached inside
        // a `Menu` never presents on iOS, so the menu button only flips
        // the store's flags; 2026-12-06, chen: 一起听点了也没反应).
        .sheet(isPresented: $listenTogetherStore.showRoom) {
            ListenTogetherView()
        }
        .sheet(isPresented: $listenTogetherStore.showLogin) {
            UnifiedLoginSheet(
                initialProvider: .netease,
                onDone: { ListenTogetherStore.shared.loginDidFinish() }
            )
        }
        .modifier(OfflinePlaybackAlert(player: player, onDownloads: { onOpenDestination(.downloaded) },
            enabled: player.showNowPlaying && !(settings.nowPlayingMode == .minimal && showQueueOnMobile)))
        .modifier(MeteredDownloadAlert(enabled: player.showNowPlaying && !(settings.nowPlayingMode == .minimal && showQueueOnMobile)))
        #endif
        #if os(iOS)
        .task(id: currentArtworkURL) {
            await loadArtwork()
        }
        .task(id: player.currentTrack?.id) {
            // Prefetch the other platforms' copies of the playing song
            // so the 「播放平台」 menu is ready when opened. A
            // prefetch skips on a metered connection; opening the menu
            // always looks up (PlaybackPlatforms.prepare).
            if let track = player.currentTrack {
                PlaybackPlatforms.shared.prepare(for: track, prefetch: true)
            }
        }
        #endif
        #if os(iOS)
        .onAppear {
            // The paged player remembers the last page:
            // reopen on it instead of always forcing the artwork page.
            let page = settings.rememberedNowPlayingPage
            showLyricsOnMobile = (page == .lyrics)
            showQueueOnMobile = (page == .queue)
        }
        .onChange(of: immersivePage) { page in
            // On page change: any page
            // change drops the full-screen state.
            showsFullScreenLyrics = false
            // Persist the page for the next open.
            settings.rememberedNowPlayingPage = page
        }
        .onChange(of: player.currentTrack?.id) { _ in
            if settings.nowPlayingMode == .minimal || settings.nowPlayingMode == .vinyl {
                showLyricsOnMobile = false
            }
        }
        .onChange(of: showLyricsOnMobile) { isShown in
            // On page change: entering or
            // leaving the lyrics page drops the full-screen state — the
            // next entry always starts on the normal lyrics page.
            showsFullScreenLyrics = false
            // Entering or leaving lyrics resets the in-lyrics controls
            // toggle, so the controls always start hidden on entry.
            lyricsControlsRevealed = false
            Task { @MainActor in LyricBlurGate.shared.beginTransition() }
            // The lyrics lists are pre-mounted behind the artwork, so
            // their onAppear ran at player-open and never re-centres on
            // the sung line: opening the page is the re-centre signal.
            if isShown {
                lyricsRecenterNonce += 1
            }
        }
        .onChange(of: player.showNowPlaying) { _ in
            Task { @MainActor in LyricBlurGate.shared.beginTransition() }
        }
        #endif
        #if os(macOS)
        .onExitCommand {
            close()
        }
        #endif
    }

    private var hasLyricsColumn: Bool {
        if let lyrics = player.lyrics, !lyrics.isEmpty { return true }
        return player.lyrics == nil // still loading — keep layout stable
    }

    private func close() {
        #if os(iOS)
        if let dismissNowPlayingAction {
            dismissNowPlayingAction()
        } else {
            withAnimation(NowPlayingPresentationMetrics.presentationAnimation) {
                player.showNowPlaying = false
            }
        }
        #else
        player.showNowPlaying = false
        #endif
    }

    private func showsClassicChrome(isCompact: Bool) -> Bool {
        #if os(iOS)
        return !isCompact || settings.nowPlayingMode == .classic
        #else
        return true
        #endif
    }

    #if os(iOS)
    /// Only one of the player sheets may be up at a time: opening one
    /// dismisses the others, so a rotation rebuild never finds two
    /// presentations alive in the same hierarchy. Every opener below
    /// goes through here; the sound-effects sheet is a different
    /// presentation (`.soundEffectsPresentation`) and is untouched.
    private func dismissPlayerSheets() {
        showAddToPlaylist = false
        commentsSheetTrack = nil
        showSourcePicker = false
        showsRecognition = false
        songWikiTrack = nil
    }

    private func openAddToPlaylist() { dismissPlayerSheets(); showAddToPlaylist = true }
    private func openComments(for track: Track) { dismissPlayerSheets(); commentsSheetTrack = track }
    private func openSourcePicker() { dismissPlayerSheets(); showSourcePicker = true }
    private func openRecognition() { dismissPlayerSheets(); showsRecognition = true }
    private func openSongWiki(for track: Track) { dismissPlayerSheets(); songWikiTrack = track }

    /// The "..." menu for the classic and regular layouts: the equalizer
    /// lives here (chen 2026-11-26), opening the same sound-effects sheet
    /// as the immersive/vinyl/minimal menus. Styled like the other chrome
    /// buttons (the shared round button). macOS has no in-player
    /// sheet — its EQ lives in Settings → 音效 — so this menu is iOS-only.
    private func soundEffectsMenu() -> some View {
        Menu {
            // Cross-platform versions of the playing song (Phase 4,
            // N6): switch in place, or see that a platform has none.
            // The source picker (Phase 7, N15) sits beside it: the
            // current platform's official tiers and every probed custom
            // source for the song playing now. This picks the SOURCE;
            // the menu above picks the PLATFORM (a different song
            // version).
            if let track = player.currentTrack {
                PlaybackPlatformMenuContent(track: track)
                Button {
                    openSourcePicker()
                } label: {
                    Label("音源优选", systemImage: "arrow.up.arrow.down")
                }
            }
            Button {
                showSoundEffects = true
            } label: {
                Label("音效", systemImage: "waveform")
            }
            // 一起听：网易登录门控在按钮内部（未登录时
            // 走统一登录 sheet），所以这里永远有反应，没有死按钮。
            ListenTogetherMenuButton()
            // 悬浮窗歌词（画中画）：与设置里的开关
            // 双向同步（controller 的委托回调回写 settings.floatingLyrics）。
            // 没在播歌时禁用——controller 里也有同样的第二道锁。
            Button {
                FloatingLyricsController.shared.toggle()
            } label: {
                Label(FloatingLyricsController.shared.isActive ? "关闭悬浮窗歌词" : "悬浮窗歌词",
                      systemImage: "pip")
            }
            .disabled(player.currentTrack == nil)
        } label: {
            PlayerRoundButtonLabel(systemImage: "ellipsis")
                .minTouchTarget()
        }
        .buttonStyle(.pressable)
        .accessibilityLabel("更多操作")
        .accessibilityIdentifier("playerMoreMenu")
    }
    #endif

    /// Collapse back to the browse UI. Shared by both platforms so the macOS
    /// layout can park it beside the window buttons (#128).
    private func collapseButton(diameter: CGFloat, glyphSize: CGFloat) -> some View {
        Button {
            close()
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: glyphSize, weight: .semibold))
                .foregroundStyle(Theme.OnDark.primary)
                .frame(width: diameter, height: diameter)
                .background(Theme.Surface.onDarkGlassFill, in: Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                .themeShadow(Theme.Shadow.cover)
                .minTouchTarget()
        }
        .buttonStyle(.pressable)
    }

    // MARK: - Backdrop

    private var artworkImage: PlatformImage? {
        #if os(macOS)
        artworkStore.artwork
        #else
        // Only the held image: `loadedArtwork.image(for:)` flips to the
        // new cover the moment `loadArtwork` seeds it, one state update
        // BEFORE `applyArtwork` advances `displayedArtworkTrackID` /
        // `artworkGeneration` — so the cover's content changed while its
        // `.id()` was still the old track, and the crossfade had nothing
        // to fade between: the cover snapped, the backdrop lagged, and
        // the page flashed (chen 2026-12-03 video). `lastArtworkImage`
        // is written inside `applyArtwork`, in the same block as the
        // ids, so image + identity always change atomically and the
        // cover + backdrop crossfade together.
        lastArtworkImage
        #endif
    }

    private var colors: ArtworkColors {
        #if os(macOS)
        artworkStore.colors
        #else
        loadedArtworkColors
        #endif
    }

    private var backdrop: some View {
        // No wallpaper here: chen 2026-11-26 — the player never shows the
        // wallpaper, only the pages do.
        NowPlayingBackdropView(image: artworkImage, colors: colors, imageID: artworkGeneration)
            .ignoresSafeArea()
            // The palette must move on the same `quick` (0.15s) beat as
            // the cover and the blurred image: it used to ride `spring`
            // (0.35s response), so on a tap-next the new cover landed in
            // 0.15s while the backdrop's base colour was still the old
            // track's for another ~0.2s — the whole page flashed
            // (chen 2026-12-03 video, third report after 12-01 and
            // 12-02 "切歌闪背景"). Reduce Motion: instant, not a dissolve.
            .animation(reduceMotion ? nil : AppAnimation.quick, value: colors)
            .animation(reduceMotion ? nil : AppAnimation.quick, value: displayedArtworkTrackID)
            .animation(reduceMotion ? nil : AppAnimation.quick, value: artworkGeneration)
    }

    #if os(iOS)
    // R5: the player and the lock screen fetch the same 1024px cover, so
    // ImageCache downloads it once — a 768px player fetch would be a
    // second download, a second disk file and a second memory entry
    // (the cache keys and fetches per size; see ImageCache.swift).
    private var currentArtworkURL: URL? {
        player.currentTrack?.album.picUrl?.resizedImageURL(1024)
    }

    private func loadArtwork() async {
        guard let urlString = player.currentTrack?.album.picUrl,
              let url = currentArtworkURL else {
            loadedArtwork = CachedImageState()
            // A track with no artwork at all is the only case that
            // clears the palette; a track change keeps the previous
            // palette until the new cover's loads (no flash to fallback).
            loadedArtworkColors = .fallback
            // No cover coming: drop the held image too, or the old
            // cover would sit on a track that has none.
            lastArtworkImage = nil
            displayedArtworkTrackID = nil
            return
        }
        // Seed from the in-memory cache (the CachedAsyncImage trick): a
        // track change to an already-decoded cover swaps instantly instead
        // of flashing the placeholder while the new image loads.
        loadedArtwork = CachedImageState(url: url, image: ImageCache.shared.cachedImage(for: url))
        if let seeded = loadedArtwork.image(for: url) {
            applyArtwork(seeded, for: url, cacheKey: urlString)
        }
        let image = await ImageCache.shared.image(for: url) { preview in
            applyArtwork(preview, for: url, cacheKey: urlString)
        }
        if let image { applyArtwork(image, for: url, cacheKey: urlString) }
    }

    private func applyArtwork(_ image: PlatformImage, for url: URL, cacheKey: String) {
        guard !Task.isCancelled, currentArtworkURL == url else { return }
        loadedArtwork.finish(image, for: url)
        // Colours sample off the main thread and land a beat later;
        // the cover itself is already on screen, and the previous
        // palette holds until then instead of blocking this frame.
        if let cached = ArtworkPalette.cachedColors(forKey: cacheKey) {
            loadedArtworkColors = cached
        } else {
            Task { @MainActor in
                let colors = await ArtworkPalette.extractAsync(from: image, cacheKey: cacheKey)
                guard currentArtworkURL == url else { return }
                loadedArtworkColors = colors
            }
        }
        lastArtworkImage = image
        // The new cover is in: advance the on-screen identity so the
        // cover + backdrop crossfade to it now (not at tap time).
        // R2: only the first arrival per track bumps the backdrop
        // generation — seeded, preview and full used to bump it three
        // times, re-rendering the blurred backdrop three times for one
        // cover. Later arrivals still update the cover and palette, so a
        // failed full image leaves the preview backdrop instead of a
        // stale one from the previous track.
        let isFirstArrival = displayedArtworkTrackID != player.currentTrack?.id
        displayedArtworkTrackID = player.currentTrack?.id
        if isFirstArrival {
            artworkGeneration += 1
        }
    }
    #endif

    // MARK: - Layouts

    private func regularLayout(size: CGSize) -> some View {
        // Everything below the artwork needs ~300pt; shrink the artwork on
        // short displays (iPhone landscape) instead of clipping it.
        let artworkSize = max(120, min(340, size.width * 0.32, size.height - 300))
        // Cap the two-column band and centre it. Spreading each column to
        // `.infinity` across an ultra-wide display (iPad landscape, ~1368pt)
        // left the left column's content floating in an oversized half and a
        // wide blank gutter on the right (#62).
        let maxBandWidth: CGFloat = hasRegularRightColumn ? 1040 : 560
        return HStack(spacing: 0) {
            leftColumn(artworkSize: artworkSize)
                .frame(maxWidth: .infinity)
            if hasRegularRightColumn {
                regularRightColumn
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(maxWidth: maxBandWidth)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Theme.Layout.Player.horizontalInset)
        .padding(.vertical, size.height < 500 ? 24 : 40)
    }

    #if os(iOS)
    /// Full-screen karaoke page for iPhone landscape / iPad. The scrubber is
    /// deliberately absent: the sung line and its wipe own the middle of the
    /// screen, the track sits at the bottom-left and the transport at the
    /// bottom-right, over a slowly drifting artwork backdrop.
    private func landscapeImmersiveLayout(size: CGSize) -> some View {
        // The karaoke page is always the lyrics page, so its top and
        // bottom rows fold like the portrait modes; the queue page
        // keeps them.
        let controlsHidden = !lyricsControlsRevealed && !showQueueOnMobile
        return ZStack {
            StaticKaraokeBackdrop(image: artworkImage, colors: colors)

            VStack(spacing: 0) {
                lyricsControlLayer(index: 0, count: 2, hidden: controlsHidden, rise: true) {
                    landscapeUtilityRow
                        .padding(.top, Theme.Spacing.component)
                        .padding(.trailing, Theme.Spacing.group)
                }
                .frame(height: controlsHidden ? 0 : nil, alignment: .top)
                .clipped()
                .animation(
                    stagedMotion(duration: controlsHidden ? 0.24 : 0.22,
                                 delay: controlsHidden ? 0 : 0.07),
                    value: controlsHidden
                )
                .allowsHitTesting(!controlsHidden)
                .accessibilityHidden(controlsHidden)

                Group {
                    if showQueueOnMobile {
                        CompactQueueContent()
                            .transition(.opacity)
                    } else {
                        VStack(spacing: 0) {
                            // The karaoke lyrics page had no utility row:
                            // translation / romanization toggles and the
                            // lyric share button were unreachable here.
                            if hasLyricTranslations || hasLyricRomanizations {
                                NowPlayingLyricsUtilityControls(
                                    hasTranslations: hasLyricTranslations,
                                    hasRomanizations: hasLyricRomanizations
                                )
                            }
                            NowPlayingLyricsScroll(
                                horizontalPadding: 60,
                                karaoke: true,
                                recenterNonce: lyricsRecenterNonce,
                                onManualScroll: handleLyricsManualScroll
                            )
                            .transition(.opacity)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { toggleLyricsControlsFromTap() }
                    }
                }
                .frame(maxWidth: 1000)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .animation(AppAnimation.quick, value: showQueueOnMobile)

                lyricsControlLayer(index: 1, count: 2, hidden: controlsHidden) {
                    HStack(alignment: .center, spacing: Theme.Spacing.control) {
                        landscapeNowPlayingMetadata
                        Spacer(minLength: 12)
                        landscapeTransportRow
                    }
                    .padding(.horizontal, Theme.Layout.Player.horizontalInset)
                    .padding(.bottom, max(16, size.height * 0.03))
                }
                .background { lyricsControlsTouchObserver }
                .frame(height: controlsHidden ? 0 : nil, alignment: .bottom)
                .clipped()
                .animation(
                    stagedMotion(duration: controlsHidden ? 0.24 : 0.22,
                                 delay: controlsHidden ? 0 : 0.07),
                    value: controlsHidden
                )
                .allowsHitTesting(!controlsHidden)
                .accessibilityHidden(controlsHidden)
            }
        }
    }

    /// Landscape player: artwork on the left,
    /// right panel with the song header, the paged content (artwork
    /// controls / lyrics / queue) and the page selector. The karaoke
    /// `.immersive` landscape style is untouched; this is the `.classic`
    /// style's landscape form. The landscape Cover Flow (playlist page)
    /// is a different screen and is untouched.
    private func landscapePlayerLayout(size: CGSize) -> some View {
        let artworkSide = min(size.height, size.width * 0.43, 460)
        return VStack(spacing: 0) {
            // 收起手柄：38×5 白 0.52
            // 胶囊、28pt 高，点按收起播放器（原来横屏 classic 没有收起手柄，
            // 只能下拉标题行或旋转回去才能退出）。
            Button(action: close) {
                Capsule()
                    .fill(.white.opacity(0.52))
                    .frame(width: 38, height: 5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .frame(height: 28)
            .accessibilityLabel("收起播放器")

            HStack(spacing: min(max(size.width * 0.035, 18), 38)) {
            NowPlayingArtworkView(
                size: artworkSide,
                image: artworkImage,
                displayedTrackID: displayedArtworkTrackID,
                isPlaying: player.isPlaying,
                onTapArtwork: { setImmersivePage(.lyrics) },
                onOpenDestination: onOpenDestination,
                // 横屏暂停缩放 0.9、
                // 阴影播放 0.36/26/14、暂停 0.20/14/7（竖屏默认值 0.82 与
                // 0.42/30/18、0.22/16/8）。
                pausedScale: 0.9,
                playingShadowOpacity: 0.36,
                playingShadowRadius: 26,
                playingShadowY: 14,
                pausedShadowOpacity: 0.20,
                pausedShadowRadius: 14,
                pausedShadowY: 7,
                glowColor: colors.primary
            )
            .frame(width: artworkSide, height: artworkSide)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                        HStack(spacing: Theme.Spacing.small) {
                            Text(player.currentTrack?.name ?? "")
                                .font(Theme.Typography.playerTitle)
                                .tracking(-0.3)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            NowPlayingQualityBadge()
                        }
                        if let track = player.currentTrack {
                            NowPlayingTrackDestinationLinks(
                                track: track,
                                font: Theme.Typography.playerArtist,
                                color: Theme.OnDark.tertiary,
                                onOpenDestination: onOpenDestination
                            )
                            .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    // Like button + "…" menu: the landscape classic
                    // header had neither, so a landscape listener could
                    // not like the song or reach sleep timer / download /
                    // comments without rotating back.
                    if let track = player.currentTrack {
                        TrackFavoriteButton(track: track)
                        TrackMoreMenu(track: track, onOpenSoundEffects: { showSoundEffects = true },
                                      onOpenSourcePicker: { openSourcePicker() },
                                      onOpenRecognition: { openRecognition() },
                                      onOpenSongWiki: { openSongWiki(for: $0) })
                    }

                    // Full-screen lyrics entry for the landscape header:
                    // only on the lyrics page with lyrics (the action is
                    // nil everywhere else), trailing after the title
                    // block, same button as the title rows.
                    if let onExpandLyrics = expandLyricsAction {
                        Button(action: onExpandLyrics) {
                            PlayerRoundButtonLabel(
                                systemImage: "arrow.up.left.and.arrow.down.right")
                        }
                        .buttonStyle(.pressable)
                        .accessibilityLabel("全屏歌词")
                    }
                }

                ZStack {
                    if immersivePage == .queue {
                        CompactQueueContent()
                            .transition(.opacity)
                            .gesture(pageSwipeGesture)
                    } else if immersivePage == .lyrics {
                        VStack(spacing: 0) {
                            if hasLyricTranslations || hasLyricRomanizations {
                                NowPlayingLyricsUtilityControls(
                                    hasTranslations: hasLyricTranslations,
                                    hasRomanizations: hasLyricRomanizations
                                )
                            }
                            NowPlayingLyricsScroll(horizontalPadding: 60, recenterNonce: lyricsRecenterNonce,
                                                   onManualScroll: handleLyricsManualScroll)
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { toggleLyricsControlsFromTap() }
                        .transition(.opacity)
                        .gesture(pageSwipeGesture)
                    } else {
                        // No page swipe here: the artwork branch IS the
                        // controls (scrubber / transport / volume). A
                        // DragGesture on the ancestor ZStack cancels the
                        // UIKit volume slider's tracking once it
                        // recognizes (24pt), so the thumb barely moves
                        // before the drag dies — the scrubber survives
                        // only because its own SwiftUI gesture wins by
                        // precedence, which a UIKit control cannot do.
                        // There is no player drag gesture here, and
                        // the vinyl/immersive layouts already keep the
                        // controls outside the swipe view. Swipe left to
                        // lyrics from this page is the page selector /
                        // cover tap instead.
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            NowPlayingScrubber()
                            CompactTransportControls()
                            NowPlayingVolumeRow(showsAirPlay: true)
                            Spacer(minLength: 0)
                        }
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // Transport on the lyrics / queue pages: the artwork page
                // carries the scrubber and transport, but the lyrics and
                // queue pages had nothing — a landscape listener on those
                // pages could not pause, seek or skip without going back.
                if immersivePage != .artwork {
                    // On the lyrics page this bar folds like the
                    // portrait modes; the queue page and the page
                    // selector below keep theirs.
                    let barHidden = immersivePage == .lyrics && !lyricsControlsRevealed
                    VStack(spacing: Theme.Spacing.tight) {
                        lyricsControlLayer(index: 0, count: 2, hidden: barHidden) {
                            NowPlayingScrubber()
                        }
                        lyricsControlLayer(index: 1, count: 2, hidden: barHidden) {
                            CompactTransportControls()
                        }
                    }
                    .padding(.horizontal, Theme.Layout.Player.horizontalInset)
                    .padding(.bottom, Theme.Spacing.tight)
                    .background { lyricsControlsTouchObserver }
                    .frame(height: barHidden ? 0 : nil, alignment: .bottom)
                    .clipped()
                    .animation(
                        stagedMotion(duration: barHidden ? 0.24 : 0.22,
                                     delay: barHidden ? 0 : 0.07),
                        value: barHidden
                    )
                    .allowsHitTesting(!barHidden)
                    .accessibilityHidden(barHidden)
                }

                NowPlayingPageSelector(page: Binding(
                    get: { immersivePage },
                    set: { setImmersivePage($0) }
                ))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: 1100, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    private var landscapeUtilityRow: some View {
        HStack(spacing: Theme.Spacing.control) {
            Spacer(minLength: 0)

            NowPlayingCircleButton(
                icon: "list.bullet", size: 15,
                tint: showQueueOnMobile ? Theme.accentText : nil
            ) {
                withAnimation(AppAnimation.spring) {
                    showQueueOnMobile.toggle()
                }
            }
            .accessibilityLabel(showQueueOnMobile ? "关闭播放队列" : "显示播放队列")

            RoutePickerButton(diameter: 44, glyphSize: 18)

            // The EQ button used to sit in this row; the reference design moved
            // it into the "..." menu instead (chen 2026-11-26). 44pt to
            // match the row's other round buttons.
            soundEffectsMenu()
        }
    }

    private var landscapeNowPlayingMetadata: some View {
        HStack(spacing: Theme.Spacing.control) {
            NowPlayingArtworkView(size: 52, cornerRadius: Theme.Radius.large, image: artworkImage, displayedTrackID: displayedArtworkTrackID, isPlaying: player.isPlaying, onOpenDestination: onOpenDestination)

            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                HStack(spacing: Theme.Spacing.small) {
                    Text(player.currentTrack?.name ?? "")
                        .font(Theme.Typography.playerTitle)
                        .tracking(-0.3)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    NowPlayingQualityBadge()
                }
                if let track = player.currentTrack {
                    NowPlayingTrackDestinationLinks(
                        track: track,
                        font: Theme.Typography.playerArtist,
                        color: Theme.OnDark.tertiary,
                        onOpenDestination: onOpenDestination
                    )
                    .lineLimit(1)
                }
            }
            // The title block fades as one unit on a track change, like the
            // other title rows.
            .id(player.currentTrack?.id)
            .transition(.opacity)
            .animation(reduceMotion ? nil : AppAnimation.quick, value: player.currentTrack?.id)
        }
        .frame(maxWidth: 360, alignment: .leading)
    }

    private var landscapeTransportRow: some View {
        HStack(spacing: Theme.Spacing.component) {
            // The one transport: bare triangles, no circles.
            CompactTransportControls()
                .frame(width: 200)

            if let track = player.currentTrack {
                let liked = account.isLiked(track.id)
                Button {
                    Task { await account.toggleLike(trackID: track.id) }
                } label: {
                    // 收藏按钮：共享圆钮，字形仍是 HAo 的 heart
                    // （见 TrackFavoriteButton）。
                    PlayerRoundButtonLabel(
                        systemImage: liked ? "heart.fill" : "heart",
                        foreground: liked ? Theme.accentText : nil)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel(liked ? "取消喜欢" : "喜欢")
            } else {
                // Keep the trailing slot so the transport never shifts.
                Color.clear.frame(width: Theme.Layout.Player.roundButtonSize,
                                  height: Theme.Layout.Player.roundButtonSize)
            }
        }
        .accessibilityIdentifier("landscapeTransportRow")
    }

    #endif

    @ViewBuilder
    private func compactLayout(size: CGSize) -> some View {
        #if os(iOS)
        switch settings.nowPlayingMode {
        case .vinyl:
            vinylCompactLayout(size: size)
        case .classic:
            classicCompactLayout(size: size)
        case .immersive, .soundLight, .letter:
            immersiveCompactLayout(size: size)
        case .apple:
            appleCompactLayout(size: size)
        case .minimal:
            minimalCompactLayout(size: size)
        }
        #else
        switch settings.nowPlayingMode {
        case .vinyl:
            vinylCompactLayout(size: size)
        default:
            classicCompactLayout(size: size)
        }
        #endif
    }

    private func vinylCompactLayout(size: CGSize) -> some View {
        // Round 2: the 320 cap bound on every tall phone (390×844 was
        // 320). Cap 360: 390 → 337.6 (+17.6, height-bound), 402 → 349.6
        // (+29.6), 430 → 360 (+40); SE 375×667 stays 266.8 (height-bound,
        // unchanged).
        // Vinyl overflow fix (2026-12-09): the disc had no height
        // reservation, so on tall phones the fixed column overflowed and
        // the bottom page selector was pushed off-screen (iPhone Air
        // 420×912: selector row at ~890–940pt, screen ends 912pt).
        // (height − 561) / 1.2584 reserves the ~561pt the rest of the
        // stack needs — 50 top inset + 72 header + 12 gap + 4 + 48
        // spacers + 80 mini-lyrics max + 261 bottom controls + 34 bottom
        // safe area — divided by the turntable stage factor (stage =
        // disc × 1.2584: arm 0.68 × disc, stage = disc + arm × 0.38),
        // mirroring classic's height − 416 approach. Air → disc ~279,
        // 390×844 → ~225, 430×932 → ~295; SE shrinks to ~84, but its
        // column finally fits instead of hiding the selector.
        // The visualizer strip sits outside the 561 reserve (immersive and
        // minimal both subtract its height from their cover formulas):
        // without this term the strip pushes the page selector off-screen
        // by exactly its height whenever it is enabled.
        let visualizerHeight: CGFloat = settings.visualizerEnabled ? settings.visualizerMode.height : 0
        let discDimension = min(size.width - Theme.Layout.Player.horizontalInset * 2, size.height * 0.40, (size.height - 561 - visualizerHeight) / 1.2584, 360)
        let showsVinyl = !showLyricsOnMobile && !showQueueOnMobile

        return VStack(spacing: 0) {
            #if os(iOS)
            Color.clear.frame(
                height: NowPlayingPresentationMetrics.immersiveHeaderTopInset
            )

            CompactTrackHeader(
                showsExpandedArtwork: showsVinyl,
                onOpenDestination: onOpenDestination,
                onExpandLyrics: expandLyricsAction,
                onOpenSoundEffects: { showSoundEffects = true },
                onOpenSourcePicker: { openSourcePicker() },
                onOpenRecognition: { openRecognition() },
                onOpenSongWiki: { openSongWiki(for: $0) }
            )
                // Same header-to-content gap as the immersive layout
                // (12pt): the vinyl header used a literal 10pt.
                .padding(.bottom, Theme.Spacing.control)
            #else
            Spacer().frame(height: 30)
            // macOS never renders the "…" menu (it is `#if os(iOS)` inside
            // the meta view), so these callbacks are dead here — inert
            // closures, not the root openers, which only exist on iOS.
            NowPlayingTrackMetaView(width: discDimension, onOpenDestination: onOpenDestination, onOpenSoundEffects: { showSoundEffects = true }, onOpenSourcePicker: {}, onOpenRecognition: {}, onOpenSongWiki: { _ in })
                .padding(.bottom, Theme.Spacing.small)
            #endif

            // Audio visualizer, below-title placement (0.2.0 fix: the
            // strip used to render only in classic/regular).
            if settings.visualizerPosition == .belowTitle {
                visualizerStrip
            }

            ZStack {
                if showsVinyl {
                    VStack(spacing: Theme.Spacing.component) {
                        Spacer(minLength: 4)

                        VinylTurntableView(
                            artworkImage: artworkImage,
                            isPlaying: player.isPlaying,
                            trackId: player.currentTrack?.id,
                            track: player.currentTrack,
                            size: discDimension,
                            onTap: {
                                // No lyrics matched this song: there is no
                                // lyrics page to open.
                                guard player.lyrics?.isEmpty != true else { return }
                                withAnimation(AppAnimation.spring) {
                                    showLyricsOnMobile = true
                                }
                            },
                            onNextTrack: {
                                player.next()
                            },
                            onPreviousTrack: {
                                player.previous()
                            }
                        )
                        .background {
                            // Artwork light pooled under the disc
                            // (round 2 leg 4), matching the other
                            // modes' cover glow.
                            Circle()
                                .fill(colors.primary.opacity(player.isPlaying ? 0.40 : 0.22))
                                .scaleEffect(0.88)
                                .offset(y: 16)
                                .blur(radius: 36)
                        }
                        .accessibilityIdentifier("vinylTurntable")

                        MiniLyricsView(onOpen: {
                            withAnimation(AppAnimation.spring) {
                                showLyricsOnMobile = true
                            }
                        })
                        .frame(maxWidth: .infinity, maxHeight: 80)

                        Spacer(minLength: 0)
                    }
                    .transition(.opacity)
                } else if showQueueOnMobile {
                    #if os(iOS)
                    CompactQueueContent()
                        .transition(.opacity)
                    #else
                    lyricsColumn()
                        .transition(.opacity)
                    #endif
                } else {
                    #if os(iOS)
                    NowPlayingLyricsPager(isShown: true, horizontalInset: 32,
                                          onPageChange: { lyricsPagerShowsComments = $0 }) {
                        IOSImmersiveLyricsColumn(recenterNonce: lyricsRecenterNonce,
                                                 onManualScroll: handleLyricsManualScroll)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                // Blank lyrics toggle the folded controls,
                                // like the other modes; leaving the page
                                // is the page selector once they are back.
                                toggleLyricsControlsFromTap()
                            }
                    }
                    .transition(.opacity)
                    #else
                    lyricsColumn()
                        .contentShape(Rectangle())
                        .onTapGesture {
                            withAnimation(AppAnimation.spring) {
                                showLyricsOnMobile = false
                            }
                        }
                        .transition(.opacity)
                    #endif
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The paged player: swipe across the middle
            // to move between the artwork / lyrics / queue pages.
            .gesture(pageSwipeGesture)

            #if os(iOS)
            // Same fold as the immersive layout: on the lyrics page
            // the stack height closes and its rows sink in stagger;
            // the turntable state keeps the controls.
            immersiveControls
                .frame(height: lyricsControlsHidden ? 0 : nil, alignment: .bottom)
                .clipped()
                .animation(
                    stagedMotion(duration: lyricsControlsHidden ? 0.24 : 0.22,
                                 delay: lyricsControlsHidden ? 0 : 0.07),
                    value: lyricsControlsHidden
                )
                .allowsHitTesting(!lyricsControlsHidden)
                .accessibilityHidden(lyricsControlsHidden)
            #else
            VStack(spacing: Theme.Spacing.component) {
                NowPlayingScrubber()
                    .padding(.horizontal, Theme.Layout.Player.horizontalInset)
                NowPlayingControlsView()
            }
            .padding(.bottom, Theme.Spacing.component)
            #endif

            // Audio visualizer, bottom placement: foot of the column.
            if settings.visualizerPosition == .bottom {
                visualizerStrip
            }
        }
        .padding(.horizontal, Theme.Layout.Player.horizontalInset)
    }

    /// The staged-motion curve for the full-screen lyrics page: the
    /// system's smooth spring where available, the matching timing curve
    /// below iOS 17 / macOS 14. Nil under Reduce Motion — the page swaps
    /// instantly instead.
    private func stagedMotion(duration: Double, delay: Double = 0) -> Animation? {
        guard !reduceMotion else { return nil }
        if #available(iOS 17, macOS 14, *) {
            return .smooth(duration: duration).delay(delay)
        }
        return .timingCurve(0.4, 0, 0.2, 1, duration: duration).delay(delay)
    }

    /// The lyrics panel's entrance spring (stiffness 350 / damping 40).
    /// The interpolating spring needs iOS 17 / macOS 14; older systems
    /// fall back to the app spring.
    private var lyricsPanelSpring: Animation {
        if #available(iOS 17, macOS 14, *) {
            return .interpolatingSpring(mass: 1, stiffness: 350, damping: 40)
        }
        return AppAnimation.spring
    }

    /// The visualizer strip, or nothing when off (no gap). One helper so
    /// all placement sites never drift apart (Phase 7, 0.2.0; extended
    /// to immersive/minimal/vinyl in the 0.2.0 fix — twelve sites total:
    /// classic iOS/macOS, regular, immersive, minimal, vinyl × two
    /// positions each).
    @ViewBuilder
    private var visualizerStrip: some View {
        if settings.visualizerEnabled {
            NowPlayingVisualizerView()
                .frame(height: settings.visualizerMode.height)
        }
    }

    private func classicCompactLayout(size: CGSize) -> some View {
        // Cover, round 2: width-driven, not height-capped. The round-1
        // formula min(width × 0.78, height × 0.42, 340) only grew the
        // 390pt cover 300 → 304.2pt — the 340 cap and the 0.78 factor
        // both bound before the width did. Now the cover takes the full
        // column (width − 2× the player inset) up to a 398 cap,
        // and the height term only guards short screens: height − 416
        // is the ~416pt the rest of the stack needs (44 header spacer +
        // title/artist + MiniLyrics strip + scrubber + transport +
        // paddings), while the old height × 0.42 stays as a floor so a
        // short screen never shrinks below today's cover.
        // 390×844 → 358 (+53.8); 402×874 → 370 (+56.4);
        // 430×932 → 398 (+62.6 vs round 1); SE 375×667 → 280.1 (unchanged).
        let artworkDim = min(size.width - Theme.Layout.Player.horizontalInset * 2, max(size.height * 0.42, size.height - 416), 398)
        #if os(iOS)
        // Full-screen lyrics: the classic page is three layers. The lyrics
        // page stays mounted behind the artwork — its text hosts are never
        // rebuilt across the transition, so the first frames don't stall.
        // While the lyrics page is up, the scrubber and transport collapse
        // (fade + slide down) so the lyrics run to the bottom edge;
        // tapping blank lyrics calls them back. Tapping the cover, the
        // mini lyrics or the lyrics button opens the lyrics page with the
        // staged motion below; the animation lives on the
        // `showLyricsOnMobile` value, so the toggles set it plainly,
        // with no `withAnimation` wrapper that would override the staging.
        // The outer spacing is 0 and the 16pt above the scrubber lives on
        // the controls block itself, so collapsing it to zero height hands
        // the whole column to the lyrics instead of leaving a gap.
        return VStack(spacing: 0) {
            ZStack {
                if showQueueOnMobile {
                    // The queue page: the third page of the classic
                    // player, the same CompactQueueContent the other
                    // modes show. It wins over artwork/lyrics, like the
                    // immersive layout's queue layer.
                    CompactQueueContent()
                        .transition(.opacity)
                } else {
                    classicLyricsLayer()
                        .allowsHitTesting(showLyricsOnMobile)
                        .accessibilityHidden(!showLyricsOnMobile)

                    classicArtworkLayer(artworkDim: artworkDim)
                        .offset(y: showLyricsOnMobile && !reduceMotion ? -300 : 0)
                        .opacity(showLyricsOnMobile ? 0 : 1)
                        .animation(
                            stagedMotion(duration: showLyricsOnMobile ? 0.24 : 0.22,
                                         delay: showLyricsOnMobile ? 0 : 0.07),
                            value: showLyricsOnMobile
                        )
                        .allowsHitTesting(!showLyricsOnMobile)
                        .accessibilityHidden(showLyricsOnMobile)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // The scrubber sits on the same 16pt column line as the cover,
            // the title and the transport — like the immersive mode. The
            // extra 24pt inset left it narrower than the cover.
            VStack(spacing: Theme.Spacing.component) {
                lyricsControlLayer(index: 0, count: 2, hidden: lyricsControlsHidden) {
                    NowPlayingScrubber()
                }
                lyricsControlLayer(index: 1, count: 2, hidden: lyricsControlsHidden) {
                    NowPlayingControlsView()
                }
            }
            .padding(.top, Theme.Spacing.component)
            .padding(.bottom, Theme.Spacing.component)
            .background { lyricsControlsTouchObserver }
            .frame(height: lyricsControlsHidden ? 0 : nil, alignment: .bottom)
            .clipped()
            .animation(
                stagedMotion(duration: lyricsControlsHidden ? 0.24 : 0.22,
                             delay: lyricsControlsHidden ? 0 : 0.07),
                value: lyricsControlsHidden
            )
            .allowsHitTesting(!lyricsControlsHidden)
            .accessibilityHidden(lyricsControlsHidden)

            // Audio visualizer, bottom placement (Phase 7): the foot of
            // the player column, below the transport. It stays visible
            // while the lyrics page is up; the artwork layer flexes above
            // it. Only when the position setting says so.
            if settings.visualizerPosition == .bottom {
                visualizerStrip
            }

            // The page selector (lyrics / floating lyrics / queue): the
            // classic player's way onto the queue page. The same
            // immersive page binding the other modes use.
            NowPlayingPageSelector(page: Binding(
                get: { immersivePage },
                set: { setImmersivePage($0) }
            ))
        }
        .padding(.horizontal, Theme.Layout.Player.horizontalInset)
        #else
        return VStack(spacing: Theme.Spacing.component) {
            Spacer().frame(height: 44)
            if showLyricsOnMobile {
                lyricsColumn()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            } else {
                VStack(spacing: Theme.Spacing.component) {
                    NowPlayingArtworkView(size: artworkDim, image: artworkImage, displayedTrackID: displayedArtworkTrackID, isPlaying: player.isPlaying, onTapArtwork: { withAnimation(AppAnimation.spring) { showLyricsOnMobile = true } }, onOpenDestination: onOpenDestination, glowColor: colors.primary)
                    NowPlayingTrackMetaView(width: artworkDim, onOpenDestination: onOpenDestination, onOpenSoundEffects: { showSoundEffects = true }, onOpenSourcePicker: { openSourcePicker() }, onOpenRecognition: { openRecognition() }, onOpenSongWiki: { openSongWiki(for: $0) })
                    // Audio visualizer (Phase 4, 0.2.0; position Phase 7):
                    // below the title by default; the bottom placement
                    // lives after the transport, below.
                    if settings.visualizerPosition == .belowTitle {
                        visualizerStrip
                    }
                    MiniLyricsView {
                        withAnimation(AppAnimation.spring) {
                            showLyricsOnMobile = true
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .transition(.asymmetric(
                    insertion: .opacity,
                    removal: reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity)
                ))
            }
            // The scrubber sits on the same 16pt column line as the cover,
            // the title and the transport — like the immersive mode. The
            // extra 24pt inset left it narrower than the cover.
            VStack(spacing: Theme.Spacing.component) {
                NowPlayingScrubber()
                NowPlayingControlsView()
            }
            .padding(.bottom, Theme.Spacing.component)

            // Audio visualizer, bottom placement (Phase 7): the foot of
            // the player column, below the transport. Only when the
            // position setting says so.
            if settings.visualizerPosition == .bottom {
                visualizerStrip
            }
        }
        .padding(.horizontal, Theme.Layout.Player.horizontalInset)
        #endif
    }

    #if os(iOS)
    /// The full-screen lyrics page: a compact title row up top, the lyrics
    /// list in the middle. Pre-mounted (its rows sit at opacity 0 while
    /// closed) so the lyrics viewport is never rebuilt across the
    /// transition. The scrubber and transport collapse while this page is
    /// up, so the lyrics run to the bottom edge; tapping blank lyrics
    /// calls them back, and the title-row cover or the top lyrics button
    /// leaves the page — the user is never trapped without controls.
    private func classicLyricsLayer() -> some View {
        VStack(spacing: Theme.Spacing.component) {
            // 44pt of header clearance, plus 20pt so the title row's
            // trailing buttons clear the top-trailing lyrics toggle.
            Spacer().frame(height: 64)
            HStack(spacing: Theme.Spacing.control) {
                NowPlayingArtworkView(size: 72, cornerRadius: Theme.Radius.large, image: artworkImage, displayedTrackID: displayedArtworkTrackID, isPlaying: player.isPlaying, onTapArtwork: { showLyricsOnMobile = false }, onOpenDestination: onOpenDestination)
                MinimalTrackInfoRow(
                    onOpenAddToPlaylist: { openAddToPlaylist() },
                    onOpenComments: { openComments(for: $0) },
                    onOpenDestination: onOpenDestination,
                    onOpenSoundEffects: { showSoundEffects = true },
                    onExpandLyrics: expandLyricsAction
                )
            }
            // Round 3: pulling down on this title row dismisses the
            // player through the same interactive drag path the minimal
            // layout already uses (`minimalDismissGesture` → the
            // presentation's drag action). The row's taps keep working:
            // the gesture is simultaneous, and a tap never travels the
            // gesture's 3pt minimum. The scrollable list below is
            // untouched, so reading lyrics never drags the player.
            // (Classic mode has no follow-finger offset — the
            // presentation only drives it for non-classic modes — and
            // dismisses past 110pt / a fast flick; see
            // `NowPlayingPresentationMetrics.shouldDismiss`.)
            .contentShape(Rectangle())
            .simultaneousGesture(minimalDismissGesture)
            .offset(y: showLyricsOnMobile || reduceMotion ? 0 : 40)
            .opacity(showLyricsOnMobile ? 1 : 0)
            .animation(
                stagedMotion(duration: showLyricsOnMobile ? 0.40 : 0.24,
                             delay: showLyricsOnMobile ? 0.08 : 0),
                value: showLyricsOnMobile
            )

            // Scale and opacity sit on separate containers so neither
            // animation overrides the other.
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    NowPlayingLyricsPager(isShown: showLyricsOnMobile, horizontalInset: 32,
                                          onPageChange: { lyricsPagerShowsComments = $0 }) {
                        lyricsColumn(onManualScroll: handleLyricsManualScroll)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // Blank lyrics call the hidden controls back (tap
                        // to toggle); leaving the page is the title-row
                        // cover or the top lyrics button.
                        toggleLyricsControlsFromTap()
                    }
                }
                .scaleEffect(!showLyricsOnMobile && !reduceMotion ? 0.90 : 1)
                .animation(reduceMotion ? nil : lyricsPanelSpring, value: showLyricsOnMobile)
            }
            .opacity(showLyricsOnMobile ? 1 : 0)
            .animation(
                reduceMotion ? nil : .timingCurve(0.33, 0, 0.2, 0.1, duration: 0.18),
                value: showLyricsOnMobile
            )
        }
    }

    /// The artwork state of the classic page: cover, title and mini
    /// lyrics. Slides up and fades when the lyrics page comes in.
    /// Round 3: while the morph runs (`isPlayerMorphing`) the in-place
    /// cover is a clear placeholder of the same size — the morph
    /// overlay owns the only visible cover, so the paused 0.8 → 0.95
    /// scale step never shows as a landing zoom. The cover anchor
    /// stays on the wrapper either way, so the overlay keeps its
    /// frame; the cover tap stays inside `artworkView`, untouched.
    private func classicArtworkLayer(artworkDim: CGFloat) -> some View {
        VStack(spacing: Theme.Spacing.component) {
            Spacer().frame(height: 44)
            VStack(spacing: Theme.Spacing.component) {
                Group {
                    if isPlayerMorphing {
                        Color.clear
                    } else {
                        NowPlayingArtworkView(size: artworkDim, image: artworkImage, displayedTrackID: displayedArtworkTrackID, isPlaying: player.isPlaying, onTapArtwork: { showLyricsOnMobile = true }, onOpenDestination: onOpenDestination, glowColor: colors.primary)
                    }
                }
                .frame(width: artworkDim, height: artworkDim)
                .anchorPreference(key: PlayerCoverAnchorKey.self, value: .bounds) { $0 }
                NowPlayingTrackMetaView(width: artworkDim, onOpenDestination: onOpenDestination, onOpenSoundEffects: { showSoundEffects = true }, onOpenSourcePicker: { openSourcePicker() }, onOpenRecognition: { openRecognition() }, onOpenSongWiki: { openSongWiki(for: $0) })
                // Audio visualizer (Phase 4, 0.2.0; position Phase 7):
                // below the title by default; the bottom placement lives
                // after the transport, below. The strip leaves with the
                // artwork layer when the lyrics page opens, and MiniLyrics
                // flexes around it; when the visualizer is off there is
                // no child and no gap. (On very short screens + ring mode
                // MiniLyrics can shrink toward zero — graceful, the lyrics
                // page is one tap away.)
                if settings.visualizerPosition == .belowTitle {
                    visualizerStrip
                }
                MiniLyricsView {
                    showLyricsOnMobile = true
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
    #endif

    #if os(iOS)
    /// The immersive compact layout: header with the compact cover
    /// thumb, the floating artwork card in the middle, lyrics pager and
    /// queue pages, controls below. 苹果模式 has its own layout
    /// (`appleCompactLayout`) — it does not share this one.
    private func immersiveCompactLayout(size: CGSize) -> some View {
        // Full-width cover: as wide as the column allows, and as tall as
        // the space between the header and the controls allows. The
        // MiniLyrics strip (80: three lines, ~79pt of content) plus its
        // spacing is reserved, so the cover can never push the transport /
        // utility row off-screen.
        let visualizerHeight: CGFloat = settings.visualizerEnabled ? settings.visualizerMode.height : 0
        let middleHeight = size.height
            - NowPlayingPresentationMetrics.immersiveHeaderTopInset
            - ImmersiveArtworkTransition.compactArtworkDimension
            - 12 // header bottom padding
            - 212 // scrubber + transport + utility row + paddings.
                  // Round 2: the controls actually grew to 222 (transport
                  // 80 + secondary row 52), but the reserve stays 212 —
                  // raising it would shrink the SE cover 213 → 203. The
                  // 10pt is absorbed by the middle region's flexible
                  // spacers (SE: cover stays 213, MiniLyrics ±5.5pt soft
                  // overflow inside the 12/16pt gaps, controls on-screen).
            - visualizerHeight // visualizer strip when enabled (0.2.0 fix).
        // Round 2: the 340 cap bound on every tall phone. Cap 398:
        // 390×844 → 358 (+18, width-bound), 402×874 → 370 (+30),
        // 430×932 → 398 (+18 vs the old 380 cap); SE 375×667 stays 213 (height-bound).
        // The max(0, …) keeps a short landscape screen from proposing a
        // negative cover (pre-existing: the old formula went negative
        // there too); the header, lyrics and controls still lay out.
        let artworkDimension = max(0, min(size.width - Theme.Layout.Player.horizontalInset * 2, middleHeight - 80 - 12 - 16, 398))
        let showsExpandedArtwork = !showLyricsOnMobile && !showQueueOnMobile

        return VStack(spacing: 0) {
            Color.clear.frame(
                height: NowPlayingPresentationMetrics.immersiveHeaderTopInset
            )

            CompactTrackHeader(
                showsExpandedArtwork: showsExpandedArtwork,
                onOpenDestination: onOpenDestination,
                onTapArtwork: collapseImmersiveArtwork,
                onExpandLyrics: expandLyricsAction,
                onOpenSoundEffects: { showSoundEffects = true },
                onOpenSourcePicker: { openSourcePicker() },
                onOpenRecognition: { openRecognition() },
                onOpenSongWiki: { openSongWiki(for: $0) }
            )
            // Round 3: while the lyrics/queue page is up, this header is
            // the top of that page — pulling down on it dismisses the
            // player through the existing interactive drag path. Gated
            // to the lyrics/queue state so a pull on the artwork page's
            // header does nothing new; the compact cover tap still
            // collapses back to the artwork.
            .simultaneousGesture(
                minimalDismissGesture,
                including: showLyricsOnMobile || showQueueOnMobile ? .all : .none
            )
            .padding(.bottom, Theme.Spacing.control)

            // Audio visualizer, below-title placement (0.2.0 fix: the
            // strip used to render only in classic/regular — the default
            // immersive mode showed nothing even with the switch on).
            if settings.visualizerPosition == .belowTitle {
                visualizerStrip
            }

            ZStack {
                immersiveArtworkContent(artworkDimension: artworkDimension)
                    .opacity(showsExpandedArtwork ? 1 : 0)
                    .allowsHitTesting(showsExpandedArtwork)
                    .accessibilityHidden(!showsExpandedArtwork)

                if showQueueOnMobile {
                    CompactQueueContent()
                        .transition(.opacity)
                } else {
                    NowPlayingLyricsPager(isShown: showLyricsOnMobile, horizontalInset: 32,
                                          onPageChange: { lyricsPagerShowsComments = $0 }) {
                        IOSImmersiveLyricsColumn(recenterNonce: lyricsRecenterNonce,
                                                 onManualScroll: handleLyricsManualScroll)
                    }
                        // Blank lyrics call the hidden controls back (tap
                        // to toggle); row taps still seek. Leaving the
                        // page is the header cover or the lyrics toggle
                        // in the controls row.
                        .contentShape(Rectangle())
                        .onTapGesture { toggleLyricsControlsFromTap() }
                        .opacity(showLyricsOnMobile ? 1 : 0)
                        .scaleEffect(showLyricsOnMobile || reduceMotion ? 1 : 0.9)
                        .allowsHitTesting(showLyricsOnMobile)
                        .accessibilityHidden(!showLyricsOnMobile)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The paged player: swipe across the middle
            // to move between the artwork / lyrics / queue pages.
            .gesture(pageSwipeGesture)

            // While the lyrics page is up, the controls collapse so
            // the lyrics run to the bottom edge: rows sink in stagger
            // (inside `immersiveControls`) while the stack height
            // closes here. A blank tap on the lyrics calls them back;
            // 3 s idle while playing folds them again.
            immersiveControls
                .frame(height: lyricsControlsHidden ? 0 : nil, alignment: .bottom)
                .clipped()
                .animation(
                    stagedMotion(duration: lyricsControlsHidden ? 0.24 : 0.22,
                                 delay: lyricsControlsHidden ? 0 : 0.07),
                    value: lyricsControlsHidden
                )
                .allowsHitTesting(!lyricsControlsHidden)
                .accessibilityHidden(lyricsControlsHidden)

            // Audio visualizer, bottom placement: foot of the column,
            // below the transport. Stays visible while the lyrics page
            // is up; the artwork layer flexes above it.
            if settings.visualizerPosition == .bottom {
                visualizerStrip
            }
        }
        // 竖屏横向边距 32（原来是 Theme.Spacing.component = 16）。
        .padding(.horizontal, Theme.Layout.Player.horizontalInset)
        .overlayPreferenceValue(ImmersiveArtworkFramePreferenceKey.self) { frames in
            GeometryReader { proxy in
                if let compactAnchor = frames[.compact],
                   let expandedAnchor = frames[.expanded] {
                    let compactFrame = proxy[compactAnchor]
                    let expandedFrame = proxy[expandedAnchor]
                    let targetFrame = showsExpandedArtwork ? expandedFrame : compactFrame
                    let targetCenterX = showsExpandedArtwork
                        ? size.width / 2
                        : compactFrame.midX

                    // Round 3: while the morph runs the in-place surface
                    // is clear — the morph overlay owns the only visible
                    // cover, so the paused 0.8 → 0.95 scale step never
                    // shows as a landing zoom. The anchor above (on the
                    // placeholder) keeps publishing either way.
                    Group {
                        if isPlayerMorphing {
                            Color.clear
                        } else {
                            immersiveArtworkSurface(isExpanded: showsExpandedArtwork)
                        }
                    }
                    .frame(width: targetFrame.width, height: targetFrame.height)
                    .position(x: targetCenterX, y: targetFrame.midY)
                    .accessibilityIdentifier("immersiveArtwork")
                }
            }
            .allowsHitTesting(false)
        }
    }

    /// 苹果模式 portrait layout: one column, lyrics and artwork in the
    /// same page (no swipe). The lyrics column floats over the controls;
    /// the controls fade out after 3 s of inactivity while playing.
    private func appleCompactLayout(size: CGSize) -> some View {
        portraitControlsAutoHide(applePortraitLayoutContent(size: size), showsArtwork: portraitShowsArtwork)
    }

    private var portraitShowsArtwork: Bool {
        !showsSingleColumnLyrics && applePanel == .lyrics && playlistTrack == nil
    }

    /// The playback controls float over the lyrics and fade out after 3s of
    /// inactivity while playing.
    private func portraitControlsAutoHide<Content: View>(_ content: Content, showsArtwork: Bool) -> some View {
        content
            .onPreferenceChange(PortraitControlsHeightKey.self) { height in
                if height > 0 { portraitControlsHeight = height }
            }
            // Rotation swaps the layout subtree; keep the remembered collapse
            // state and only restart the idle timer. Artwork mode always shows them.
            .onAppear {
                if showsArtwork { registerPortraitControlsActivity() } else { restartPortraitControlsIdleTimer() }
            }
            .onChange(of: player.showNowPlaying) { shown in
                if shown { registerPortraitControlsActivity() }
            }
            .onChange(of: applePanel) { _ in registerPortraitControlsActivity() }
            .onChange(of: playlistTrack?.id) { _ in registerPortraitControlsActivity() }
            .onChange(of: usesPortraitLyricsInterface) { usesLyrics in
                // A track change clears lyrics while the next ones load; keep
                // collapsed controls hidden then. Reveal only for a song without lyrics.
                if usesLyrics || player.lyrics == nil {
                    restartPortraitControlsIdleTimer()
                } else {
                    registerPortraitControlsActivity()
                }
            }
            .onChange(of: player.currentTrack?.id) { _ in restartPortraitControlsIdleTimer() }
            .onChange(of: player.isPlaying) { _ in registerPortraitControlsActivity() }
            .onChange(of: playerVoiceOverEnabled) { _ in registerPortraitControlsActivity() }
            .onChange(of: showAddToPlaylist) { shown in
                if !shown { playlistTrack = nil }
            }
            .task(id: portraitControlsActivityGeneration) {
                guard !showsArtwork, player.isPlaying, usesPortraitLyricsInterface, !portraitControlsCollapsed,
                      !playerVoiceOverEnabled, !portraitControlsInteractionActive else { return }
                do { try await Task.sleep(for: .seconds(3)) }
                catch { return }
                guard !Task.isCancelled, usesPortraitLyricsInterface else { return }
                setPortraitControlsVisible(false)
            }
    }

    private func applePortraitLayoutContent(size: CGSize) -> some View {
        let isNarrow = size.width < 600
        let inset: CGFloat = isNarrow ? Theme.Layout.Player.horizontalInset : min(72, size.width * 0.06)
        let width = max(0, min(size.width - inset * 2, 960))
        // The header and panels share the progress bar's width, as on Mac.
        let contentWidth = portraitControlsWidth(availableWidth: width)
        let showsFullControls = applePanel == .lyrics && playlistTrack == nil
        let showsArtwork = !showsSingleColumnLyrics && showsFullControls
        let lyricsVisible = !showsArtwork && portraitLyricsEntrancePresented
        let trackID = player.currentTrack?.id
        let lyricsPrepared = player.lyrics?.isEmpty != false || portraitPreparedLyricsTrackID == trackID
        return ZStack(alignment: .bottom) {
            // Keep the lyric viewport alive across artwork toggles. Recreating
            // its native text hosts during the transition stalls the first frames.
            VStack(spacing: isNarrow ? Theme.Spacing.small : Theme.Spacing.component) {
                singleColumnTrackHeader(width: contentWidth)
                    .offset(y: showsArtwork && !reduceMotion ? 40 : 0)
                    .opacity(showsArtwork ? 0 : 1)
                    .animation(PortraitPageMotion.header(presented: !showsArtwork, reduced: reduceMotion),
                               value: showsArtwork)

                playbackContentPanel
                    .environment(\.nowPlayingLyricsPresented, !showsArtwork)
                    .environment(\.nowPlayingLyricsInitialFocusPrepared, {
                        guard player.currentTrack?.id == trackID else { return }
                        portraitPreparedLyricsTrackID = trackID
                    })
                    .environment(\.nowPlayingLyricsInterface, usesPortraitLyricsInterface ? NowPlayingLyricsInterface(
                        isVisible: !portraitControlsCollapsed,
                        bottomOverlayHeight: portraitControlsHeight,
                        onVisibilityChange: { setPortraitControlsVisible($0) },
                        onInteraction: togglePortraitControlsFromTap
                    ) : nil)
                    .padding(.bottom, usesPortraitLyricsInterface ? 0 : portraitControlsHeight)
                    // Lyrics, comments, queue and playlist panels start at
                    // the header's leading edge with no own gutter.
                    .environment(\.nowPlayingFlushPanelEdges, true)
                    .overlay(alignment: .bottomTrailing) {
                        if applePanel == .lyrics && playlistTrack == nil {
                            appleLyricsAnnotationButtons
                                .offset(y: portraitControlsCollapsed ? 64 : -portraitControlsHeight)
                                .scaleEffect(portraitControlsCollapsed ? 0.82 : 1)
                                .opacity(portraitControlsCollapsed ? 0 : 1)
                                .allowsHitTesting(!portraitControlsCollapsed)
                                .accessibilityHidden(portraitControlsCollapsed)
                                .animation(portraitInterfaceAnimation(duration: 0.24,
                                    delay: portraitControlsCollapsed ? 0.10 : 0), value: portraitControlsCollapsed)
                        }
                    }
                    .layoutPriority(-1)
                    .scaleEffect(!lyricsVisible && !reduceMotion ? 0.90 : 1)
                    .animation(PortraitPageMotion.lyricsSpatial(reduced: reduceMotion), value: lyricsVisible)
                    .opacity(lyricsVisible ? 1 : 0)
                    .animation(PortraitPageMotion.opacity(reduced: reduceMotion), value: lyricsVisible)
            }
            .frame(width: contentWidth)
            .allowsHitTesting(!showsArtwork)
            .accessibilityHidden(showsArtwork)

            portraitArtworkContent(width: width)
                .offset(y: showsArtwork || reduceMotion ? 0 : -300)
                .opacity(showsArtwork ? 1 : 0)
                .allowsHitTesting(showsArtwork)
                .accessibilityHidden(!showsArtwork)
                .animation(reduceMotion ? nil : PortraitPageMotion.smooth(
                    duration: showsArtwork ? 0.22 : 0.24).delay(showsArtwork ? 0.07 : 0), value: showsArtwork)

            // One controls tree remains in place for both content presentations.
            Group {
                if showsFullControls {
                    portraitPlaybackControls(width: width, allowsArtwork: true)
                } else {
                    portraitUtilityBar(allowsArtwork: true)
                        .frame(width: portraitControlsWidth(availableWidth: width),
                               height: AppleControlMetrics(width: portraitControlsWidth(availableWidth: width)).utilityHeight)
                }
            }
            .background {
                GeometryReader { controls in
                    Color.clear.preference(key: PortraitControlsHeightKey.self, value: controls.size.height)
                }
            }
            .allowsHitTesting(!showsFullControls || !portraitControlsCollapsed)
            .accessibilityHidden(showsFullControls && portraitControlsCollapsed)
        }
        .frame(width: width)
        .background {
            portraitArtworkContent(width: width, measuresArtwork: true)
                .hidden()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .overlay {
            portraitSharedArtwork(expanded: showsArtwork, headerLeading: (width - contentWidth) / 2)
        }
        .coordinateSpace(name: "NowPlayingPortraitArtwork")
        .onPreferenceChange(PortraitArtworkFrameKey.self) { frame in
            guard frame.width > 0, frame.height > 0,
                  frame.minX.isFinite, frame.minY.isFinite,
                  frame.width.isFinite, frame.height.isFinite else { return }
            if abs(frame.minX - portraitArtworkPageFrame.minX) > 0.5
                || abs(frame.minY - portraitArtworkPageFrame.minY) > 0.5
                || abs(frame.width - portraitArtworkPageFrame.width) > 0.5
                || abs(frame.height - portraitArtworkPageFrame.height) > 0.5 {
                portraitArtworkPageFrame = frame
            }
        }
        .padding(.top, UIDevice.current.userInterfaceIdiom == .pad ? 64 : 34)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onChange(of: showsArtwork) { expanded in
            registerPortraitControlsActivity()
            if expanded {
                portraitLyricsExitStartedAt = .now
                portraitLyricsEntrancePresented = false
                portraitLyricsEntranceStartedAt = nil
            } else {
                // Reversing an unfinished exit continues immediately.
                let reversesExit = portraitLyricsExitStartedAt.map {
                    $0.duration(to: .now) < .seconds(0.18)
                } ?? false
                portraitLyricsEntrancePresented = reversesExit || reduceMotion
                portraitLyricsEntranceStartedAt = .now
            }
        }
        .task(id: PortraitLyricsEntranceID(expanded: showsArtwork, trackID: trackID, prepared: lyricsPrepared)) {
            guard !showsArtwork, !portraitLyricsEntrancePresented else { return }
            await Task.yield()
            let start = portraitLyricsEntranceStartedAt ?? .now
            let deadline = start.advanced(by: .seconds(reduceMotion ? 0 : lyricsPrepared ? 0.07 : 0.35))
            do {
                let remaining = ContinuousClock.now.duration(to: deadline)
                if remaining > .zero { try await Task.sleep(for: remaining) }
                try Task.checkCancellation()
            } catch { return }
            portraitLyricsEntrancePresented = true
        }
        .accessibilityIdentifier("portraitNowPlaying")
    }

    /// 苹果模式歌词态标题行：72pt 小封面 + 标题/歌手行。封面是共享
    /// 图层的落点（歌词态时封面缩到这里），点小封面打开专辑页。
    private func singleColumnTrackHeader(width: CGFloat) -> some View {
        HStack(spacing: 12) {
            portraitArtworkLink(size: 72, expanded: false)
            appleTitleRow
                .frame(maxWidth: .infinity)
        }
        .frame(width: width)
        .frame(minHeight: 72)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// Artwork occupies the space above metadata and the same playback controls.
    /// Its size follows the available height so small phones keep every control reachable.
    private func portraitArtworkContent(width: CGFloat, measuresArtwork: Bool = false) -> some View {
        GeometryReader { available in
            let controlsWidth = portraitControlsWidth(availableWidth: width)
            let metrics = AppleControlMetrics(width: controlsWidth)
            let controlsHeight = metrics.progressHeight + metrics.progressGap
                + metrics.transportHeight + metrics.transportGap
                + metrics.volumeHeight + metrics.utilityGap + metrics.utilityHeight
            let coverSize = max(0, min(width,
                available.size.height - controlsHeight - 56 - 32))
            VStack(spacing: 0) {
                portraitArtworkLink(size: coverSize, expanded: true)
                    .background {
                        if measuresArtwork {
                            GeometryReader { geometry in
                                Color.clear
                                    .preference(key: PortraitArtworkFrameKey.self,
                                        value: geometry.frame(in: .named("NowPlayingPortraitArtwork")))
                                    // The open/close morph reads the expanded
                                    // artwork frame from the measurement layer,
                                    // which never moves with the page switch.
                                    .anchorPreference(
                                        key: ImmersiveArtworkFramePreferenceKey.self,
                                        value: .bounds
                                    ) { [.expanded: $0] }
                                    .anchorPreference(key: PlayerCoverAnchorKey.self, value: .bounds) { $0 }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                appleTitleRow
                    .frame(width: controlsWidth, alignment: .leading)
                    .frame(minHeight: 56)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 20)
                    .padding(.bottom, 12)
                Color.clear.frame(height: controlsHeight)
                    .accessibilityHidden(true)
            }
            .frame(width: width, height: available.size.height)
        }
    }

    /// One overlay travels between the stationary artwork-page measurement and
    /// the 72pt song header; page details animate independently underneath it.
    @ViewBuilder
    private func portraitSharedArtwork(expanded: Bool, headerLeading: CGFloat) -> some View {
        if portraitArtworkPageFrame.width > 0 {
            let frame = expanded ? portraitArtworkPageFrame : CGRect(x: headerLeading, y: 0, width: 72, height: 72)
            let pausedInset = expanded && !player.isPlaying ? frame.width * (1 - 0.74) / 2 : 0
            let displayedFrame = frame.insetBy(dx: pausedInset, dy: pausedInset)
            CodaPortraitArtwork(image: artworkImage, displayedTrackID: displayedArtworkTrackID, isPlaying: player.isPlaying, isArtworkPage: expanded, glowColor: colors.primary)
                .frame(width: displayedFrame.width, height: displayedFrame.height)
                .position(x: displayedFrame.midX, y: displayedFrame.midY)
                .animation(PortraitPageMotion.artwork(reduced: reduceMotion), value: expanded)
                .animation(reduceMotion ? nil : PortraitPageMotion.smooth(duration: 0.48),
                           value: player.isPlaying)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The artwork tap target: a clear button over the cover. With
    /// "点封面打开专辑" on it opens the album page; with it off it
    /// flips between the artwork and the lyrics, like the immersive
    /// layout does. The shared artwork overlay draws the cover itself
    /// and never takes taps.
    @ViewBuilder
    private func portraitArtworkLink(size: CGFloat, expanded: Bool) -> some View {
        if let album = player.currentTrack?.album, album.id != 0, !album.name.isEmpty {
            Button {
                if !expanded && settings.openAlbumOnArtworkClick {
                    onOpenDestination(.album(album.id, nil))
                } else {
                    // Only the resident page layers animate. Do not propagate
                    // a layout animation into the lyric glyphs or volume slider.
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        portraitControlsCollapsed = false
                    }
                    showsSingleColumnLyrics = applePanel == .lyrics && playlistTrack == nil
                        ? !showsSingleColumnLyrics : true
                    playlistTrack = nil
                    applePanel = .lyrics
                }
            } label: {
                Color.clear
                    .frame(width: size, height: size)
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(!expanded && settings.openAlbumOnArtworkClick
                ? "打开专辑：\(album.name)"
                : (expanded ? "显示歌词" : "显示大封面"))
            .accessibilityIdentifier(expanded ? "portraitLargeArtwork" : "portraitSmallArtwork")
        } else {
            Color.clear.frame(width: size, height: size)
                .contentShape(Rectangle())
                .allowsHitTesting(expanded)
                .accessibilityHidden(true)
        }
    }

    private var usesPortraitLyricsInterface: Bool {
        applePanel == .lyrics && playlistTrack == nil && player.lyrics?.isEmpty == false
    }

    private func portraitControlsWidth(availableWidth: CGFloat) -> CGFloat {
        UIDevice.current.userInterfaceIdiom == .pad
            ? max(0, availableWidth) : max(0, min(availableWidth - 16, 420))
    }

    /// 苹果模式 controls (Coda rhythm): scrubber (52pt), 5-button
    /// transport (82pt), volume (32pt), utility row — gaps 24 / 36 / 4
    /// from ControlMetrics. Each layer fades and slides on its own
    /// stagger when the controls collapse over the lyrics.
    private func portraitPlaybackControls(width: CGFloat, allowsArtwork: Bool) -> some View {
        let controlsWidth = portraitControlsWidth(availableWidth: width)
        let metrics = AppleControlMetrics(width: controlsWidth)
        return VStack(spacing: 0) {
            portraitControlLayer(offset: 180, showDelay: 0.025, hideDelay: 0.075) {
                CodaScrubber(
                    showsRemainingTime: true,
                    rowHeight: metrics.progressHeight,
                    trackHeight: metrics.trackHeight,
                    centerAccessory: { AnyView(appleQualityBadge) }
                )
            }
            Color.clear.frame(height: metrics.progressGap)
            portraitControlLayer(offset: 165, showDelay: 0.05, hideDelay: 0.05) {
                AppleTransportControls(width: controlsWidth, height: metrics.transportHeight)
            }
            Color.clear.frame(height: metrics.transportGap)
            portraitControlLayer(offset: 148, showDelay: 0.075, hideDelay: 0.025) {
                NowPlayingVolumeRow(appleStyle: true)
            }
            Color.clear.frame(height: metrics.utilityGap)
            portraitControlLayer(offset: 128, showDelay: 0.10, hideDelay: 0) {
                portraitUtilityBar(allowsArtwork: allowsArtwork)
                    .frame(height: metrics.utilityHeight)
            }
        }
        .frame(width: controlsWidth)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            Color.clear.contentShape(Rectangle()).onTapGesture {}
        }
        .background {
            NowPlayingControlsTouchObserver(isEnabled: !portraitControlsCollapsed) { active in
                portraitControlsInteractionActive = active
            }
        }
        .onChange(of: portraitControlsInteractionActive) { _ in
            // Cancel the pending hide on touch-down; start a fresh idle interval
            // on release (including gesture cancellation), even after a long hold.
            registerPortraitControlsActivity()
        }
        .accessibilityIdentifier("appleControls")
    }

    private func portraitControlLayer<Content: View>(
        offset: CGFloat, showDelay: Double, hideDelay: Double,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .offset(y: portraitControlsCollapsed && !reduceMotion ? offset : 0)
            .opacity(portraitControlsCollapsed ? 0 : 1)
            .animation(portraitInterfaceAnimation(duration: 0.24,
                delay: portraitControlsCollapsed ? hideDelay : showDelay), value: portraitControlsCollapsed)
    }

    private func portraitInterfaceAnimation(duration: Double, delay: Double = 0) -> Animation? {
        guard !reduceMotion else { return nil }
        if #available(iOS 17, *) {
            return .smooth(duration: duration).delay(delay)
        }
        return .timingCurve(0.4, 0, 0.2, 1, duration: duration).delay(delay)
    }

    private func registerPortraitControlsActivity() {
        portraitControlsActivityGeneration &+= 1
        withAnimation(portraitInterfaceAnimation(duration: 0.34)) {
            portraitControlsCollapsed = false
        }
    }

    /// Restarts the 3s idle interval without revealing collapsed controls.
    private func restartPortraitControlsIdleTimer() {
        portraitControlsActivityGeneration &+= 1
    }

    /// A tap on blank lyric space toggles the controls. Hiding by hand also
    /// works while paused; VoiceOver keeps them visible.
    private func togglePortraitControlsFromTap() {
        guard !portraitControlsCollapsed, usesPortraitLyricsInterface, !playerVoiceOverEnabled,
              !portraitControlsInteractionActive else {
            registerPortraitControlsActivity()
            return
        }
        portraitControlsActivityGeneration &+= 1
        withAnimation(portraitInterfaceAnimation(duration: 0.34)) {
            portraitControlsCollapsed = true
        }
    }

    private func setPortraitControlsVisible(_ visible: Bool) {
        if visible {
            registerPortraitControlsActivity()
        } else {
            guard player.isPlaying, usesPortraitLyricsInterface, !playerVoiceOverEnabled,
                  !portraitControlsCollapsed, !portraitControlsInteractionActive else { return }
            portraitControlsActivityGeneration &+= 1
            withAnimation(portraitInterfaceAnimation(duration: 0.34)) {
                portraitControlsCollapsed = true
            }
        }
    }

    /// 苹果模式 utility row: output device left, comments / queue /
    /// lyrics right. The lyrics button is the only artwork/lyrics
    /// toggle; the cover itself always opens the album.
    private func portraitUtilityBar(allowsArtwork: Bool) -> some View {
        HStack(spacing: 0) {
            BareRoutePicker()
                .frame(width: 44, height: 44)
                .accessibilityLabel("隔空播放")
                .layoutPriority(-1)
            Spacer(minLength: 12)
            HStack(spacing: Theme.Spacing.small) {
                applePanelButton("歌曲评论", selected: applePanel == .comments && playlistTrack == nil) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 20, weight: .medium))
                } action: {
                    applePanel = applePanel == .comments && playlistTrack == nil ? .lyrics : .comments
                    playlistTrack = nil
                }
                .disabled(player.currentTrack == nil)
                applePanelButton("待播清单", selected: applePanel == .queue && playlistTrack == nil) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 20, weight: .medium))
                } action: {
                    applePanel = applePanel == .queue && playlistTrack == nil ? .lyrics : .queue
                    playlistTrack = nil
                }
                applePanelButton("歌词", selected: applePanel == .lyrics && playlistTrack == nil
                    && (!allowsArtwork || showsSingleColumnLyrics)) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 20, weight: .medium))
                } action: {
                    // Only the resident page layers animate. Do not propagate
                    // a layout animation into the lyric glyphs or volume slider.
                    var transaction = Transaction(animation: nil)
                    transaction.disablesAnimations = true
                    withTransaction(transaction) {
                        portraitControlsCollapsed = false
                    }
                    if allowsArtwork {
                        showsSingleColumnLyrics = applePanel == .lyrics && playlistTrack == nil
                            ? !showsSingleColumnLyrics : true
                    }
                    playlistTrack = nil
                    applePanel = .lyrics
                }
                .accessibilityValue(applePanel == .lyrics && playlistTrack == nil
                    && (!allowsArtwork || showsSingleColumnLyrics) ? "已显示" : "已收起")
                .accessibilityHint(allowsArtwork ? "切换歌词与大封面" : "显示歌词")
                .accessibilityIdentifier("portraitLyricsToggle")
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func applePanelButton<Icon: View>(_ label: String, selected: Bool,
                                              @ViewBuilder icon: () -> Icon,
                                              action: @escaping () -> Void) -> some View {
        Button(action: action) {
            icon()
                .foregroundStyle(selected ? .white : Theme.OnDark.tertiary)
                .frame(width: Theme.Layout.Player.actionSize,
                       height: Theme.Layout.Player.actionSize)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                            .fill(Theme.Surface.onDarkGlassFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .continuous)
                                    .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                            )
                            .padding(Theme.Spacing.tight)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.pressable)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: selected)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    /// The panel behind the controls: comments, queue, or the lyrics
    /// column (with the no-lyrics empty state). The add-to-playlist
    /// sheet covers the panel, so no add column is needed here.
    private var playbackContentPanel: some View {
        ZStack {
            if applePanel == .comments, let track = player.currentTrack {
                CrossPlatformCommentsPanel(track: track)
                    .id(track.id)
                    .transition(.opacity)
            } else if applePanel == .queue {
                CompactQueueContent()
                    .transition(.opacity)
            } else if hasLyricsColumn || player.lyrics?.isInstrumental == true {
                appleLyricsColumn
                    .transition(.opacity)
            } else {
                VStack(spacing: Theme.Spacing.control) {
                    Image(systemName: "quote.bubble")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(Theme.OnDark.secondary)
                        .frame(width: 56, height: 56)
                        .background(Theme.Surface.onDarkGlassFill, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    Text("暂无歌词")
                        .font(.subheadline)
                        .foregroundStyle(Theme.OnDark.quaternary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.24), value: applePanel)
    }

    /// 苹果模式歌词态：有歌词用新歌词列，纯音乐 / 空歌词 / 加载中各有空态。
    /// Kept as two small properties: the four-branch body in one
    /// `some View` made the type checker give up (CI run 47: "failed to
    /// produce diagnostic for expression" at the `if let`). The two
    /// branches return different view types, so this needs @ViewBuilder
    /// (run 48: "branches have mismatching types").
    @ViewBuilder
    private var appleLyricsColumn: some View {
        if let lyrics = player.lyrics, !lyrics.isEmpty {
            AppleMusicLyricsColumn(lyrics: lyrics)
                .id(player.currentTrack?.id)
        } else {
            appleLyricsEmptyState
        }
    }

    private var appleLyricsEmptyState: some View {
        Group {
            if player.lyrics?.isInstrumental == true {
                VStack(spacing: Theme.Spacing.control) {
                    Image(systemName: "music.quarternote.3")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(Theme.OnDark.secondary)
                        .frame(width: 56, height: 56)
                        .background(Theme.Surface.onDarkGlassFill, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    Text("纯音乐，请欣赏")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.OnDark.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if player.lyrics != nil {
                Text("暂无歌词")
                    .foregroundStyle(Theme.OnDark.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: Theme.Spacing.control) {
                    ProgressView().controlSize(.small).tint(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    /// Romaji and translation toggles, stacked at the lyrics panel's
    /// lower right and floating with the controls.
    private var appleLyricsAnnotationButtons: some View {
        VStack(spacing: Theme.Spacing.small) {
            applePanelButton("简繁转换", selected: settings.lyricScript != .original) {
                Text(settings.lyricScript == .traditional ? "繁" : "简")
                    .font(.system(size: 20, weight: .bold))
            } action: {
                settings.lyricScript = settings.lyricScript.next
            }
            .accessibilityValue(settings.lyricScript.displayName)
            .accessibilityHint("切换歌词简繁体")
            .accessibilityIdentifier("appleLyricsScriptButton")
            if hasLyricRomanizations {
                applePanelButton("罗马音", selected: settings.lyricsAnnotation == .romaji) {
                    Text("あ")
                        .font(.system(size: 20, weight: .bold))
                } action: {
                    settings.lyricsAnnotation = settings.lyricsAnnotation == .romaji ? .off : .romaji
                }
                .accessibilityValue(settings.lyricsAnnotation == .romaji ? "已显示" : "已隐藏")
                .accessibilityHint("切换罗马音的显示")
                .accessibilityIdentifier("appleLyricsRomajiButton")
            }
            if hasLyricTranslations {
                applePanelButton("歌词翻译", selected: settings.showLyricsTranslation) {
                    Image(systemName: "translate")
                        .font(.system(size: 20, weight: .medium))
                } action: {
                    settings.showLyricsTranslation.toggle()
                }
                .accessibilityValue(settings.showLyricsTranslation ? "已显示" : "已隐藏")
                .accessibilityHint("切换歌词翻译的显示")
                .accessibilityIdentifier("appleLyricsTranslationButton")
            }
        }
    }

    /// 苹果模式 metadata row: the shared player title/artist
    /// tokens (same sizes as every other mode), add-to-playlist +
    /// favorite + … in plain action slots — the
    /// … menu keeps HAoMusic's entries (sound effects, source picker,
    /// recognition, song wiki). The add button opens the root sheet
    /// (`openAddToPlaylist`), never a sheet of its own.
    private var appleTitleRow: some View {
        HStack(spacing: Theme.Spacing.small) {
            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                Text(player.currentTrack?.name ?? "")
                    .font(Theme.Typography.playerTitle)
                    .tracking(-0.3)
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let track = player.currentTrack {
                    NowPlayingTrackDestinationLinks(
                        track: track,
                        font: Theme.Typography.playerArtist,
                        color: Theme.OnDark.tertiary,
                        onOpenDestination: onOpenDestination
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(player.currentTrack?.id)
            .transition(.opacity)
            .animation(reduceMotion ? nil : AppAnimation.quick, value: player.currentTrack?.id)

            if let track = player.currentTrack {
                Button(action: {
                    // The portrait state machine reads this while the
                    // add sheet is open: the panel stays on lyrics and
                    // the controls stay visible under the sheet.
                    playlistTrack = track
                    openAddToPlaylist()
                }) {
                    PlayerPlainActionLabel(systemImage: "text.badge.plus",
                                           isSelected: showAddToPlaylist)
                }
                .buttonStyle(.pressable)
                .accessibilityLabel("添加到歌单")
                TrackFavoriteStar(track: track)
                TrackMoreMenu(track: track, onOpenSoundEffects: { showSoundEffects = true },
                              onOpenSourcePicker: { openSourcePicker() },
                              onOpenRecognition: { openRecognition() },
                              onOpenSongWiki: { openSongWiki(for: $0) },
                              plainLabel: true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("immersiveTrackMetadata")
    }

    /// 苹果模式 quality badge: the reference's small dark pill. It rides
    /// centered on the scrubber's time row (passed as the scrubber's
    /// center accessory), so it carries no centering of its own; with no
    /// quality info it renders nothing and the time row is just the two
    /// times. Text comes from the same source as NowPlayingQualityBadge.
    private var appleQualityBadge: some View {
        Group {
            if let level = player.servedQuality, let quality = AudioQuality(rawValue: level) {
                Label(quality.badge, systemImage: "waveform")
                    .font(Theme.Typography.badge.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                    )
            } else if player.unblockSource != nil {
                Text(String(localized: "音源"))
                    .font(Theme.Typography.badge.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.black.opacity(0.35), in: RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.small, style: .continuous)
                            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                    )
            }
        }
    }

    /// 苹果模式 transport: the reference's glyphs are smaller and the
    /// row shorter than the shared transport (44pt pause, 80pt row) —
    /// pause ~32pt, skips ~24pt, 60pt row — so the control cluster sits
    /// as low as the reference. Actions, press styles and the resolve
    /// spinner are the shared ones; only the sizes differ.
    private var immersiveControls: some View {
        // 控制栈的间距
        // 不是均分的 16——进度条后 19、播放控制后 24、音量后 3，页选择器
        // 贴着音量行（原来是 VStack 均分 16）。
        // Rows fold in stagger on the lyrics page (see
        // lyricsControlLayer); the layer count follows the rows
        // actually present so the stagger stays even.
        let showsUtility = immersivePage == .lyrics
            && (hasLyricTranslations || hasLyricRomanizations)
        #if os(iOS)
        let layerCount = (showsUtility ? 1 : 0) + 4
        #else
        let layerCount = (showsUtility ? 1 : 0) + 3
        #endif
        let utilityIndex = 0
        let scrubberIndex = showsUtility ? 1 : 0
        return VStack(spacing: 0) {
            // Bottom-controls order: progress →
            // transport → volume → page selector, with the lyrics
            // utility row on top while the lyrics page is up.
            if showsUtility {
                lyricsControlLayer(index: utilityIndex, count: layerCount, hidden: lyricsControlsHidden) {
                    NowPlayingLyricsUtilityControls(
                        hasTranslations: hasLyricTranslations,
                        hasRomanizations: hasLyricRomanizations
                    )
                }
            }
            lyricsControlLayer(index: scrubberIndex, count: layerCount, hidden: lyricsControlsHidden) {
                NowPlayingScrubber()
            }
            Color.clear.frame(height: 19)
            lyricsControlLayer(index: scrubberIndex + 1, count: layerCount, hidden: lyricsControlsHidden) {
                CompactTransportControls()
            }
            Color.clear.frame(height: 24)
            #if os(iOS)
            // Phase 2: volume is back on the now-playing page (chen
            // 2026-12-03, per the task book) — under the transport,
            // where Apple Music puts it. The vinyl layout shares this
            // block, so it gets the row too. AirPlay rides in the volume
            // row, like the volume control — the old secondary row
            // (lyrics / AirPlay / queue) is the page selector now.
            lyricsControlLayer(index: scrubberIndex + 2, count: layerCount, hidden: lyricsControlsHidden) {
                NowPlayingVolumeRow(showsAirPlay: true)
            }
            #endif
            Color.clear.frame(height: 3)
            lyricsControlLayer(index: layerCount - 1, count: layerCount, hidden: lyricsControlsHidden) {
                NowPlayingPageSelector(page: Binding(
                    get: { immersivePage },
                    set: { setImmersivePage($0) }
                ))
            }
        }
        .padding(.top, Theme.Spacing.component)
        .padding(.bottom, Theme.Spacing.component)
        .background { lyricsControlsTouchObserver }
        .accessibilityIdentifier("immersiveControls")
    }

    private func immersiveArtworkContent(artworkDimension: CGFloat, showsMiniLyrics: Bool = true) -> some View {
        VStack(spacing: Theme.Spacing.control) {
            Spacer(minLength: 8)
            Color.clear
                .frame(width: artworkDimension, height: artworkDimension)
                .contentShape(Rectangle())
                .onTapGesture(perform: onTapImmersiveArtwork)
                .anchorPreference(
                    key: ImmersiveArtworkFramePreferenceKey.self,
                    value: .bounds
                ) { [.expanded: $0] }
                // Round 3: the morph handoff anchor — W-A's overlay
                // reads this frame. It lives on the placeholder (never
                // the floating surface), so it publishes in every state,
                // including while the surface below is clear mid-morph.
                .anchorPreference(key: PlayerCoverAnchorKey.self, value: .bounds) { $0 }
            // 苹果模式: on the full-screen cover page the middle stays
            // pure cover — no lyric strip over the artwork. The lyrics
            // are still one tap away: the cover itself (the placeholder
            // above) opens them, as do the page selector and the bottom
            // lyrics button.
            if showsMiniLyrics {
                MiniLyricsView(onOpen: showImmersiveLyrics)
                    // A cap, not a fixed height: three lyric lines are ~79pt,
                    // and with no lyrics the band collapses to nothing instead
                    // of holding 96pt of empty space under the cover.
                    .frame(maxWidth: .infinity, maxHeight: 80)
            }
            Spacer(minLength: 0)
        }
    }

    private func immersiveArtworkSurface(isExpanded: Bool) -> some View {
        Group {
            if let artworkImage {
                Image(platformImage: artworkImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    // The cover crossfades on `displayedArtworkTrackID`,
                    // which only advances when the new cover has arrived
                    // (see `applyArtwork`): the old cover holds until
                    // then instead of flashing the placeholder.
                    .id(displayedArtworkTrackID)
                    .transition(.opacity)
            } else {
                Rectangle()
                    .fill(AppDesignTokens.Surface.onDarkHairline)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: isExpanded ? 48 : 18, weight: .light))
                            .foregroundStyle(Theme.OnDark.quaternary)
                    }
            }
            #if os(iOS)
            // Immersive / sound-light / letter share this surface:
            // same motion cover as classic and apple modes. The
            // overlay never takes touches, so the tap placeholder
            // underneath still opens the lyrics.
            if isExpanded {
                MotionCoverOverlay(track: player.currentTrack, isPlaying: player.isPlaying, coverImage: artworkImage)
            }
            #endif
        }
        .clipShape(
            RoundedRectangle(
                cornerRadius: isExpanded ? Theme.Radius.detail : Theme.Radius.large,
                style: .continuous
            )
        )
        .overlay {
            RoundedRectangle(
                cornerRadius: isExpanded ? Theme.Radius.detail : Theme.Radius.large,
                style: .continuous
            )
            .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        }
        .background {
            // Pooled artwork light under the expanded cover, the
            // same glow the other modes get (round 2 leg 4); the
            // collapsed header instance stays shadow-only.
            if isExpanded {
                RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                    .fill(colors.primary.opacity(player.isPlaying ? 0.45 : 0.25))
                    .scaleEffect(0.92)
                    .offset(y: 18)
                    .blur(radius: 36)
            }
        }
        .themeShadow(Theme.Shadow.heroCover)
        // Paused artwork rests at 95% and grows to full size on play — the
        // one paused shrink, shared with `artworkSurface`. The header
        // (collapsed) cover never shrinks.
        .scaleEffect(isExpanded && !player.isPlaying ? 0.95 : 1)
        .animation(reduceMotion ? nil : AppAnimation.spring, value: player.isPlaying)
        .animation(reduceMotion ? nil : AppAnimation.quick, value: displayedArtworkTrackID)
        .modifier(PlayingArtworkBounce(isPlaying: player.isPlaying, enabled: isExpanded))
    }

    private func showImmersiveLyrics() {
        withAnimation(ImmersiveArtworkTransition.animation) {
            showQueueOnMobile = false
            showLyricsOnMobile = true
        }
    }

    /// Tapping the top-left cover while lyrics/queue are up returns to the
    /// expanded artwork — the Apple Music gesture requested in #50. Idempotent,
    /// so a tap while already expanded is a harmless no-op.
    private func collapseImmersiveArtwork() {
        guard showLyricsOnMobile || showQueueOnMobile else { return }
        withAnimation(ImmersiveArtworkTransition.animation) {
            showLyricsOnMobile = false
            showQueueOnMobile = false
        }
    }

    /// Tapping the expanded cover: with "点封面打开专辑" on it opens the
    /// album (as the reference artwork link does); otherwise it flips to the full
    /// lyrics page. Lyrics and MiniLyrics stay reachable from the utility
    /// row either way.
    private func onTapImmersiveArtwork() {
        showImmersiveLyrics()
    }

    private func minimalCompactLayout(size: CGSize) -> some View {
        let contentWidth = max(size.width - Theme.Layout.Player.horizontalInset * 2, 0)
        // Visualizer strip height when enabled (0.2.0 fix: the strip
        // used to render only in classic/regular); the artwork cap is
        // taken off the remaining height so the strip never pushes the
        // artwork into the controls. On tall phones the artwork is
        // width-bound, so this changes nothing there.
        let visualizerHeight: CGFloat = settings.visualizerEnabled ? settings.visualizerMode.height : 0
        // Round 2: cap 378 → 398. 390/402 were already width-bound
        // (358/370, unchanged); 430×932 → 398 (+20, full column);
        // SE 375×667 stays 320.2 (height-bound, unchanged).
        let artworkDimension = min(contentWidth, (size.height - visualizerHeight) * 0.48, 398)

        return VStack(spacing: 0) {
            ZStack(alignment: .top) {
                Color.clear
                MinimalTrackInfoRow(
                    onOpenAddToPlaylist: { openAddToPlaylist() },
                    onOpenComments: { openComments(for: $0) },
                    onOpenDestination: onOpenDestination,
                    onOpenSoundEffects: { showSoundEffects = true },
                    metadataOnly: true
                )
                    .padding(.top, NowPlayingPresentationMetrics.immersiveHeaderTopInset)
                    .opacity(showLyricsOnMobile ? 1 : 0)
                    .accessibilityHidden(!showLyricsOnMobile)
            }
            .frame(height: 90)
            // Round 3: this header is the top of the minimal lyrics page
            // (the middle list's own dismiss gesture is switched off
            // while lyrics are up, so it never fights the scroll) —
            // pulling down here dismisses the player through the same
            // interactive drag path.
            .contentShape(Rectangle())
            .simultaneousGesture(minimalDismissGesture)

            // Audio visualizer, below-title placement (0.2.0 fix).
            if settings.visualizerPosition == .belowTitle {
                visualizerStrip
            }

            ZStack(alignment: .top) {
                Color.clear
                    .contentShape(Rectangle())
                    .onTapGesture(perform: toggleMinimalLyrics)

                NowPlayingArtworkView(size: artworkDimension, image: artworkImage, displayedTrackID: displayedArtworkTrackID, isPlaying: player.isPlaying, onTapArtwork: toggleMinimalLyrics, onOpenDestination: onOpenDestination, glowColor: colors.primary)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: toggleMinimalLyrics)
                    .accessibilityIdentifier("immersiveArtwork")
                    .accessibilityLabel("显示歌词")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { toggleMinimalLyrics() }
                    .opacity(showLyricsOnMobile ? 0 : 1)
                    .allowsHitTesting(!showLyricsOnMobile)

                NowPlayingLyricsPager(isShown: showLyricsOnMobile, horizontalInset: 32,
                                      onPageChange: { lyricsPagerShowsComments = $0 }) {
                    IOSMinimalLyricsColumn(recenterNonce: lyricsRecenterNonce,
                                           onManualScroll: handleLyricsManualScroll) {
                        // Blank lyrics toggle the folded controls; the
                        // lyrics button in the action row leaves.
                        toggleLyricsControlsFromTap()
                    }
                }
                .opacity(showLyricsOnMobile ? 1 : 0)
                .allowsHitTesting(showLyricsOnMobile)
                .accessibilityHidden(!showLyricsOnMobile)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .simultaneousGesture(
                minimalDismissGesture,
                including: showLyricsOnMobile ? .none : .all
            )
            .padding(.bottom, Theme.Spacing.section)

            // On the lyrics page the stack folds like the other
            // modes: height closes here, rows sink in stagger inside.
            minimalControls
                .frame(height: lyricsControlsHidden ? 0 : nil, alignment: .bottom)
                .clipped()
                .animation(
                    stagedMotion(duration: lyricsControlsHidden ? 0.24 : 0.22,
                                 delay: lyricsControlsHidden ? 0 : 0.07),
                    value: lyricsControlsHidden
                )
                .allowsHitTesting(!lyricsControlsHidden)
                .accessibilityHidden(lyricsControlsHidden)

            // Audio visualizer, bottom placement: foot of the column,
            // below the transport.
            if settings.visualizerPosition == .bottom {
                visualizerStrip
            }
        }
        .frame(width: contentWidth)
        .padding(.horizontal, Theme.Layout.Player.horizontalInset)
        .padding(.bottom, Theme.Spacing.component)
        .animation(AppAnimation.quick, value: showLyricsOnMobile)
    }

    private var minimalControls: some View {
        VStack(spacing: Theme.Spacing.component) {
            lyricsControlLayer(index: 0, count: 3, hidden: lyricsControlsHidden) {
                ZStack {
                    MinimalTrackInfoRow(
                        onOpenAddToPlaylist: { openAddToPlaylist() },
                        onOpenComments: { openComments(for: $0) },
                        onOpenDestination: onOpenDestination,
                        onOpenSoundEffects: { showSoundEffects = true }
                    )
                        .opacity(showLyricsOnMobile ? 0 : 1)
                        .allowsHitTesting(!showLyricsOnMobile)
                        .accessibilityHidden(showLyricsOnMobile)
                    MinimalTrackInfoRow(
                        onOpenAddToPlaylist: { openAddToPlaylist() },
                        onOpenComments: { openComments(for: $0) },
                        onOpenDestination: onOpenDestination,
                        onOpenSoundEffects: { showSoundEffects = true },
                        onExpandLyrics: expandLyricsAction,
                        onToggleLyrics: { showLyricsOnMobile = false },
                        actionsOnly: true
                    )
                        .opacity(showLyricsOnMobile ? 1 : 0)
                        .allowsHitTesting(showLyricsOnMobile)
                        .accessibilityHidden(!showLyricsOnMobile)
                }
                .frame(height: 44)
            }
            // No extra inset: the scrubber and the transport sit on the
            // same 16pt column line as the cover, like the classic and
            // immersive modes.
            lyricsControlLayer(index: 1, count: 3, hidden: lyricsControlsHidden) {
                NowPlayingScrubber()
                    .padding(.top, Theme.Spacing.section)
            }
            lyricsControlLayer(index: 2, count: 3, hidden: lyricsControlsHidden) {
                MinimalTransportControls(
                    backdrop: colors,
                    showQueue: $showQueueOnMobile,
                    onOpenDestination: onOpenDestination
                )
            }
        }
        .background { lyricsControlsTouchObserver }
        .accessibilityIdentifier("immersiveControls")
    }

    private func toggleMinimalLyrics() {
        guard showLyricsOnMobile || player.lyrics?.isEmpty == false else { return }
        showLyricsOnMobile.toggle()
    }

    private var minimalDismissGesture: some Gesture {
        DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in
                guard let dismissNowPlayingDragAction else { return }
                let translation = value.translation
                let isDownward = translation.height > 0
                    && abs(translation.height) > abs(translation.width)
                dismissNowPlayingDragAction.onChanged(isDownward ? translation.height : 0)
            }
            .onEnded { value in
                guard let dismissNowPlayingDragAction else { return }
                let translation = value.translation
                let isDownward = translation.height > 0
                    && abs(translation.height) > abs(translation.width)
                dismissNowPlayingDragAction.onEnded(
                    isDownward ? translation.height : 0,
                    isDownward ? value.predictedEndTranslation.height : 0
                )
            }
    }
    #endif

    private func leftColumn(artworkSize: CGFloat) -> some View {
        VStack(spacing: Theme.Spacing.component) {
            Spacer()

            if settings.nowPlayingMode == .vinyl {
                VinylTurntableView(
                    artworkImage: artworkImage,
                    isPlaying: player.isPlaying,
                    trackId: player.currentTrack?.id,
                    track: player.currentTrack,
                    size: artworkSize,
                    onTap: {
                        player.togglePlayPause()
                    },
                    onNextTrack: {
                        player.next()
                    },
                    onPreviousTrack: {
                        player.previous()
                    }
                )
            } else {
                NowPlayingArtworkView(size: artworkSize, image: artworkImage, displayedTrackID: displayedArtworkTrackID, isPlaying: player.isPlaying, onOpenDestination: onOpenDestination, glowColor: colors.primary)
            }
            NowPlayingTrackMetaView(width: artworkSize, onOpenDestination: onOpenDestination, onOpenSoundEffects: { showSoundEffects = true }, onOpenSourcePicker: { openSourcePicker() }, onOpenRecognition: { openRecognition() }, onOpenSongWiki: { openSongWiki(for: $0) })

            // Audio visualizer (Phase 4, 0.2.0; position Phase 7): below
            // the title by default; the bottom placement lives after the
            // transport, below. The Spacers above and below absorb it.
            if settings.visualizerPosition == .belowTitle {
                visualizerStrip
            }

            VStack(spacing: Theme.Spacing.component) {
                NowPlayingScrubber()
                    .frame(maxWidth: 400)
                NowPlayingControlsView()
            }

            // Audio visualizer, bottom placement (Phase 7): the foot of
            // the left column, below the transport. Only when the
            // position setting says so.
            if settings.visualizerPosition == .bottom {
                visualizerStrip
            }

            Spacer()
        }
        .padding(.trailing, hasLyricsColumn ? Theme.Spacing.group : 0)
    }

    /// The queue-order button's three platform-dependent values. macOS cycles
    /// `listed → shuffled → autoMix`; iOS has no AutoMix and toggles shuffle.

    // MARK: - Lyrics column

    @ViewBuilder
    private func lyricsColumn(onManualScroll: ((CGFloat) -> Void)? = nil) -> some View {
        NowPlayingLyricsScroll(horizontalPadding: Theme.Spacing.group, recenterNonce: lyricsRecenterNonce,
                               onManualScroll: onManualScroll)
    }

    // MARK: - Regular right column

    /// The song's comments sit beside its lyrics, one switch away, so a song
    /// without lyrics still has a right column when it has comments.
    private var hasRegularRightColumn: Bool {
        hasLyricsColumn || commentsTrack != nil
    }

    private var commentsTrack: Track? {
        guard let track = player.currentTrack,
              SongCommentsMenuButton.isAvailable(for: track) else { return nil }
        return track
    }

    private var regularRightColumn: some View {
        ZStack(alignment: .top) {
            Group {
                if regularColumnPage == .comments, let track = commentsTrack {
                    RegularCommentsPanel(track: track)
                        .id(track.id)
                        .padding(.top, 52)
                        .transition(.opacity)
                } else if hasLyricsColumn {
                    lyricsColumn()
                        .transition(.opacity)
                } else {
                    // No lyrics matched this song: show nothing.
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if commentsTrack != nil {
                RegularColumnSwitch(selection: $regularColumnPage)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Theme.Layout.Player.horizontalInset)
            }
        }
        .animation(AppAnimation.quick, value: regularColumnPage)
    }
}

#if os(iOS)
/// The artwork/lyrics page transition. Every animation is nil when
/// reduce motion is on; the iOS 16 fallbacks match the reference timing.
enum PortraitPageMotion {
    static func artwork(reduced: Bool) -> Animation? {
        guard !reduced else { return nil }
        return smooth(duration: 0.30)
    }

    static func lyricsSpatial(reduced: Bool) -> Animation? {
        guard !reduced else { return nil }
        if #available(iOS 17, *) {
            return .interpolatingSpring(mass: 1, stiffness: 350, damping: 40, initialVelocity: 0)
        }
        return .spring(response: 0.4, dampingFraction: 0.8)
    }

    static func opacity(reduced: Bool) -> Animation? {
        reduced ? nil : .timingCurve(0.42, 0, 0.58, 1, duration: 0.18)
    }

    static func header(presented: Bool, reduced: Bool) -> Animation? {
        guard !reduced else { return nil }
        return smooth(duration: presented ? 0.40 : 0.24).delay(presented ? 0.08 : 0)
    }

    static func smooth(duration: Double) -> Animation {
        if #available(iOS 17, *) { return .smooth(duration: duration) }
        return .spring(response: duration, dampingFraction: 1)
    }
}

struct PortraitControlsHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 320
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

struct PortraitArtworkFrameKey: PreferenceKey {
    static let defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        let next = nextValue()
        if next.width > 0, next.height > 0 { value = next }
    }
}

struct PortraitLyricsEntranceID: Equatable {
    let expanded: Bool
    let trackID: Int?
    let prepared: Bool
}

/// Observe control touches without letting a SwiftUI drag cancel UIKit buttons.
struct NowPlayingControlsTouchObserver: UIViewRepresentable {
    /// Collapsed controls keep their frame; ignore touches there so taps on
    /// the lyrics underneath do not count as control activity.
    var isEnabled = true
    let onInteractionChange: (Bool) -> Void

    final class ObserverView: UIView, UIGestureRecognizerDelegate {
        var onInteractionChange: ((Bool) -> Void)?
        var isEnabled = true
        private(set) var isTracking = false
        private weak var observedWindow: UIWindow?
        private lazy var observer: UILongPressGestureRecognizer = {
            let gesture = UILongPressGestureRecognizer(target: self, action: #selector(touchChanged(_:)))
            gesture.minimumPressDuration = 0
            gesture.allowableMovement = .greatestFiniteMagnitude
            gesture.cancelsTouchesInView = false
            gesture.delaysTouchesBegan = false
            gesture.delaysTouchesEnded = false
            gesture.delegate = self
            return gesture
        }()

        override func didMoveToWindow() {
            super.didMoveToWindow()
            detach()
            if let window {
                window.addGestureRecognizer(observer)
                observedWindow = window
            }
        }

        func detach() {
            observedWindow?.removeGestureRecognizer(observer)
            observedWindow = nil
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            guard isEnabled, !isHidden, window != nil else { return false }
            return bounds.contains(touch.location(in: self))
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc private func touchChanged(_ gesture: UILongPressGestureRecognizer) {
            switch gesture.state {
            case .began:
                isTracking = true
                onInteractionChange?(true)
            case .ended, .cancelled, .failed:
                guard isTracking else { break }
                isTracking = false
                onInteractionChange?(false)
            default: break
            }
        }
    }

    func makeUIView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.isUserInteractionEnabled = false
        view.onInteractionChange = onInteractionChange
        view.isEnabled = isEnabled
        return view
    }

    func updateUIView(_ view: ObserverView, context: Context) {
        view.onInteractionChange = onInteractionChange
        view.isEnabled = isEnabled
    }

    static func dismantleUIView(_ view: ObserverView, coordinator: ()) {
        // A control can remove this view mid-touch (e.g. switching to the
        // queue panel). Report the release so the interaction never sticks.
        if view.isTracking, let onInteractionChange = view.onInteractionChange {
            DispatchQueue.main.async { onInteractionChange(false) }
        }
        view.onInteractionChange = nil
        view.detach()
    }
}
#endif
