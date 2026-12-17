import SwiftUI

/// 私人漫游 — immersive personal FM page.
struct FMView: View {
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var account: AccountStore
    @Environment(\.openLogin) private var openLogin

    private var isPhone: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .phone
        #else
        return false
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            #if os(iOS)
            // Big title + avatar on the 24pt content edge (see
            // PageTitleHeader): the system large title's frame starts
            // at the nav bar's 16pt margin, ~4pt left of the content.
            PageTitleHeader(title: "漫游")
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.top, Theme.Layout.pageTopPadding)
            #endif
            // 场景电台 sits above 私人漫游, always reachable: it serves
            // from playlist search, so it does not need the FM login
            // the page below gates on — a platform that needs an
            // account fails its own attempt and the next one is tried.
            SceneRadioSection()
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.top, Theme.Spacing.component)
            ZStack {
                if account.hasAuthCookie {
                    content
                } else {
                    loginPrompt
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        #if os(macOS)
        .navigationTitle("漫游")
        #endif
        .compatHiddenToolbarBackground()
    }

    private var track: Track? {
        player.isFMMode ? player.currentTrack : nil
    }

    // MARK: - Content

    private var content: some View {
        GeometryReader { geo in
            let maxDim: CGFloat = isPhone ? 240 : 300
            let coverDimension = max(110, min(maxDim, min(geo.size.width - 48, geo.size.height * 0.38)))
            let spacing: CGFloat = isPhone ? Theme.Spacing.section : Theme.Spacing.group

            VStack(spacing: spacing) {
                Spacer()

                if player.isFMMode, track == nil, let fmError = player.fmErrorMessage {
                    // A failed start used to leave the skeleton up
                    // forever (the toast was the only signal): show
                    // the failure with a retry in its place.
                    fmErrorState(coverDimension: coverDimension, message: fmError)
                } else if player.isFMMode, track == nil {
                    fmLoading(coverDimension: coverDimension)
                } else {
                    ZStack {
                        // Tinted lift: a blurred accent plane under
                        // the cover, so the artwork floats on its
                        // own glow instead of a flat gray shadow.
                        RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                            .fill(Theme.accentGradient)
                            .frame(width: coverDimension * 0.92, height: coverDimension * 0.92)
                            .blur(radius: 36)
                            .opacity(player.isPlaying && player.isFMMode ? 0.42 : 0.22)
                            .offset(y: 22)
                            .animation(AppAnimation.fade,
                                       value: player.isPlaying && player.isFMMode)
                        // R5: same 1024px cover as the lock screen, so FM
                        // and the lock screen share one download.
                        if let cover = track?.album.picUrl?.resizedImageURL(1024) {
                            CachedAsyncImage(url: cover)
                                .frame(width: coverDimension, height: coverDimension)
                                .haoCoverTreatment(cornerRadius: Theme.Radius.detail)
                                .themeShadow(Theme.Shadow.heroCover)
                        } else {
                            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                                .fill(Theme.Surface.mutedFill)
                                .frame(width: coverDimension, height: coverDimension)
                                .overlay(
                                    Image(systemName: "wave.3.right.circle")
                                        .font(.system(size: 40, weight: .light))
                                        .foregroundStyle(Theme.accentText)
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                                )
                                .themeShadow(Theme.Shadow.heroCover)
                        }
                    }
                    .scaleEffect(player.isPlaying && player.isFMMode ? 1 : 0.94)
                    .animation(AppAnimation.spring, value: player.isPlaying && player.isFMMode)

                    VStack(spacing: Theme.Spacing.tight) {
                        HStack(spacing: Theme.Spacing.small) {
                            Text(track?.name ?? String(localized: "私人漫游"))
                                .font(Theme.Typography.detailTitle)
                                .tracking(-0.4)
                                .lineLimit(1)
                        }
                        if let artistNames = track?.artistNames, !artistNames.isEmpty {
                            Text(artistNames)
                                .font(Theme.Typography.body.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if player.isFMMode {
                            // Whose FM is playing, tappable to roam
                            // (Phase 4): the listener always knows the
                            // FM is not necessarily the current
                            // platform's.
                            fmProviderPicker
                        }
                    }
                    .frame(maxWidth: 420)

                    if player.isFMMode {
                        controls
                        if let fmError = player.fmErrorMessage {
                            // The advance failed under the current
                            // song: name it and offer the retry here,
                            // not only as a toast.
                            ShelfErrorRow(message: fmError) { player.fmNext() }
                                .padding(.horizontal, -Theme.Layout.contentInset)
                        }
                    } else {
                        Button {
                            player.startFM()
                        } label: {
                            Label("开始漫游", systemImage: "wave.3.right")
                        }
                        .buttonStyle(.primaryCapsule)
                        fmProviderPicker
                    }
                }

                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, Theme.Layout.contentInset)
        }
    }

    private func fmLoading(coverDimension: CGFloat) -> some View {
        VStack(spacing: Theme.Spacing.component) {
            SkeletonView(cornerRadius: Theme.Radius.detail)
                .frame(width: coverDimension, height: coverDimension)
            SkeletonView(cornerRadius: Theme.Radius.badge)
                .frame(width: 180, height: 22)
            SkeletonView(cornerRadius: Theme.Radius.badge)
                .frame(width: 120, height: 16)
            // Control discs, mirroring the loaded trio so the page
            // does not grow when the first song lands.
            HStack(spacing: Theme.Spacing.group) {
                SkeletonView(cornerRadius: Theme.Radius.panel)
                    .frame(width: 48, height: 48)
                    .clipShape(Circle())
                SkeletonView(cornerRadius: Theme.Radius.panel)
                    .frame(width: 64, height: 64)
                    .clipShape(Circle())
                SkeletonView(cornerRadius: Theme.Radius.panel)
                    .frame(width: 48, height: 48)
                    .clipShape(Circle())
            }
            .padding(.top, Theme.Spacing.small)
        }
    }

    /// Failed-start state: the cover placeholder plus the shared
    /// shelf error row with retry, in the skeleton's place.
    private func fmErrorState(coverDimension: CGFloat, message: String) -> some View {
        VStack(spacing: Theme.Spacing.component) {
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .fill(Theme.Surface.mutedFill)
                .frame(width: coverDimension, height: coverDimension)
                .overlay(
                    Image(systemName: "wave.3.right.circle")
                        .font(.system(size: 40, weight: .light))
                        .foregroundStyle(Theme.accentText)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                )
                .themeShadow(Theme.Shadow.heroCover)
            // ShelfErrorRow carries its own contentInset; the page
            // already pads by it, so cancel one copy.
            ShelfErrorRow(message: message) { player.fmNext() }
                .padding(.horizontal, -Theme.Layout.contentInset)
        }
    }

    /// The FM platform picker (Phase 4 roaming): every provider with
    /// a personal-FM feed, in the listener's order. Picking one roams
    /// FM there without switching the account. In FM mode the label
    /// names the session's platform — the listener always knows whose
    /// FM is playing — and the active platform is left out (picking
    /// it would only restart the same session).
    private var fmProviderPicker: some View {
        Menu {
            ForEach(fmProviders, id: \.self) { provider in
                Button(provider.name) {
                    player.startFM(provider: provider)
                }
            }
        } label: {
            HStack(spacing: Theme.Spacing.tight) {
                Text(fmProviderLabel)
                Image(systemName: "chevron.down")
                    .font(.system(size: 11, weight: .semibold))
            }
            .font(Theme.Typography.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, Theme.Spacing.control)
            .padding(.vertical, 7)
            .background(Theme.Surface.wash, in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .expandedHitArea(current: 32)
        }
    }

    private var fmProviders: [MusicProvider] {
        let active = player.fmProvider ?? MusicProviderContext.shared.current
        return PlatformOrderStore.orderedProviders()
            .filter { $0.supports(.personalFM) }
            .filter { !player.isFMMode || $0 != active }
    }

    private var fmProviderLabel: String {
        if player.isFMMode {
            let active = player.fmProvider ?? MusicProviderContext.shared.current
            return "\(active.shortName)私人漫游"
        }
        return String(localized: "换个平台漫游")
    }

    private var controls: some View {
        // Symmetric around the play button: trash / play / next are
        // centred as a trio, and the like button on the right is
        // balanced by an empty slot of the same width on the left —
        // without it the play button sat 36pt left of centre.
        HStack(spacing: Theme.Spacing.group) {
            if track != nil {
                Color.clear.frame(width: 48, height: 48)
            }
            Button {
                player.fmTrash()
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 48, height: 48)
                    .background(Theme.Surface.wash, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.cover)
            }
            .buttonStyle(.pressable)
            .help("不喜欢，换一首")

            Button {
                player.togglePlayPause()
            } label: {
                ZStack {
                    Circle()
                        .fill(Theme.accentGradient)
                        .frame(width: 64, height: 64)
                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .shadow(color: Theme.accent.opacity(0.42), radius: 20, x: 0, y: 10)
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundStyle(.white)
                        .contentTransition(.opacity)
                }
            }
            .buttonStyle(.pressable)

            Button {
                player.fmNext()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 48, height: 48)
                    .background(Theme.Surface.wash, in: Circle())
                    .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                    .themeShadow(Theme.Shadow.cover)
            }
            .buttonStyle(.pressable)
            .help("下一首")

            if let track {
                LikeButton(trackID: track.id, size: 16)
                    .frame(width: 48, height: 48)
            }
        }
    }

    private var loginPrompt: some View {
        VStack(spacing: Theme.Spacing.component) {
            EmptyStateDisc(icon: "wave.3.right.circle")
            Text("登录后开启私人漫游")
                .font(Theme.Typography.emptyTitle)
                .tracking(-0.3)
            Button("登录") { openLogin() }
                .buttonStyle(.primaryCapsule)
        }
    }
}
