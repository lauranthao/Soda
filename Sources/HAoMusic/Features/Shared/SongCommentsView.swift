import SwiftUI

/// "查看评论" in a song's menus. Cloud uploads have no public thread.
struct SongCommentsMenuButton: View {
    let track: Track
    var showsIcons = false
    let action: () -> Void

    /// A track's own platform decides: platform tracks carry a hashed id
    /// that is always negative, so `track.id > 0` hid comments for every
    /// non-NetEase song. All five platforms serve comments; local songs
    /// and cloud uploads have no public thread.
    static func isAvailable(for track: Track) -> Bool {
        guard !track.isCloud, !LocalMusicStore.shared.isLocal(track.id) else { return false }
        return provider(for: track).supports(.comments)
    }

    /// The track's own platform, not the current account: a QQ song stays
    /// a QQ song even if the account was switched after it was queued.
    /// `Track.provider` resolves the platform from the track's own
    /// handles (a foreign handle without a platform song still names
    /// its platform); only a track with no handle at all falls back
    /// to the current platform.
    static func provider(for track: Track) -> MusicProvider {
        track.provider ?? MusicProviderContext.shared.current
    }

    var body: some View {
        if Self.isAvailable(for: track) {
            Button(action: action) {
                if showsIcons {
                    Label("查看评论", systemImage: "text.bubble")
                } else {
                    Text("查看评论")
                }
            }
        }
    }
}

/// The comments sheet's half of the shared sheet glass spec:
/// `Radius.sheet` corners over ultra-thin material (iOS 16.4+;
/// older systems keep the system sheet). The wallpaper layer
/// inside covers the material; the corner still matches every
/// other sheet.
private struct CommentsSheetGlass: ViewModifier {
    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 16.4, *) {
            content
                .presentationCornerRadius(Theme.Radius.sheet)
                .presentationBackground(.ultraThinMaterial)
        } else {
            content
        }
        #else
        content
        #endif
    }
}

/// A song's hot and latest comments, presented as a sheet on both platforms.
/// A DJ program uses the same sheet (2026-12-06 podcast leg): its audio
/// track is the program's playback track, and only the thread differs.
struct SongCommentsView: View {
    let track: Track

    @StateObject private var content: SongCommentsContent
    @ObservedObject private var toasts = ToastCenter.shared
    @Environment(\.dismiss) private var dismiss
    #if os(iOS)
    @State private var detent: PresentationDetent = .medium
    #endif
    @State private var draft = ""
    @State private var isPosting = false
    @State private var showLogin = false
    @State private var showsVoice = false
    @FocusState private var composerFocused: Bool

    init(track: Track) {
        self.track = track
        _content = StateObject(wrappedValue: SongCommentsContent(songID: track.id, provider: SongCommentsMenuButton.provider(for: track)))
    }

    /// A DJ program's comments (2026-12-06 podcast leg). `track` is the
    /// program's playback track — it supplies the header and the share
    /// card; the thread is the program's `A_DJ_1_` thread, not the
    /// track's song thread. The caller only offers this when the program
    /// has a playback track.
    init(program: PodcastProgram, track: Track) {
        self.track = track
        _content = StateObject(wrappedValue: SongCommentsContent(programID: program.id))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(Theme.Surface.hairline)
                .frame(height: 0.5)
            phaseContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // 本机语音评论：平台接口只有文字，语音不上传。
            VStack(spacing: 0) {
                Rectangle()
                    .fill(Theme.Surface.hairline)
                    .frame(height: 0.5)
                Button {
                    withAnimation(AppAnimation.spring) { showsVoice.toggle() }
                } label: {
                    HStack(spacing: Theme.Spacing.small) {
                        Image(systemName: "mic")
                            .foregroundStyle(Theme.accentText)
                        Text("语音评论（本机）")
                            .font(Theme.Typography.secondary.weight(.semibold))
                            .foregroundStyle(.primary)
                        Spacer(minLength: 0)
                        Image(systemName: showsVoice ? "chevron.down" : "chevron.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, Theme.Spacing.component)
                    .padding(.vertical, Theme.Spacing.small)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("voiceCommentToggle")
                if showsVoice {
                    ScrollView {
                        VoiceCommentSection(track: track)
                            .padding(.horizontal, Theme.Spacing.component)
                            .padding(.bottom, Theme.Spacing.small)
                    }
                    .frame(maxHeight: 260)
                }
            }
            .background(.ultraThinMaterial)
            // The post composer (2026-12-06 podcast leg): NetEase threads
            // only. Songs on NetEase get it too — the view is shared and
            // the endpoint is the same one. The other platforms have no
            // known post endpoint, so their sheets keep list + like only.
            if content.provider == .netease {
                composer
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, idealWidth: 520, maxWidth: 760, minHeight: 420, idealHeight: 640, maxHeight: 960)
        #else
        .presentationDetents([.medium, .large], selection: $detent)
        .presentationDragIndicator(.visible)
        // The shared sheet glass spec (round 2 leg 4, see
        // sheetChrome): stated here because the detents carry
        // the selection binding the toast placement reads.
        .modifier(CommentsSheetGlass())
        #endif
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper
        // leg). The comment list inside is a ScrollView, transparent.
        .sheetWallpaperBackground()
        // A sheet covers the window's own toast overlay (#182); errors from a
        // like must still be seen here.
        .overlay(alignment: .top) {
            if showsToastHere, let toast = toasts.current {
                ToastView(toast: toast)
                    .padding(.top, Theme.Spacing.control)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(AppAnimation.spring, value: toasts.current)
        .accessibilityIdentifier("songCommentsSheet")
        .task {
            if content.phase == .idle { await content.loadFirstPage() }
        }
        .sheet(isPresented: $showLogin) {
            UnifiedLoginSheet(initialProvider: .netease)
        }
    }

    /// On a medium-height iPhone sheet the window's toast is still in view above it.
    private var showsToastHere: Bool {
        #if os(iOS)
        return detent == .large
        #else
        return true
        #endif
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: Theme.Spacing.control) {
            CachedAsyncImage(url: track.album.picUrl?.resizedImageURL(96), animated: false)
                .frame(width: 44, height: 44)
                .haoCoverTreatment()
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                Text(track.name)
                    .font(Theme.Typography.cardTitle)
                    .tracking(-0.3)
                    .lineLimit(1)
                Text(subtitle)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            SheetCloseButton { dismiss() }
        }
        .padding(Theme.Spacing.component)
        // Glass band over the sheet wallpaper (round 2 leg 4):
        // the header floats as frosted glass, the list scrolls
        // under its hairline.
        .background(.ultraThinMaterial)
    }

    private var subtitle: String {
        var parts: [String] = []
        if !track.artistNames.isEmpty { parts.append(track.artistNames) }
        if content.phase == .loaded, content.total > 0 {
            parts.append(String(localized: "\(content.total) 条评论"))
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Composer

    private var canSend: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isPosting
    }

    private var composer: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Theme.Surface.hairline)
                .frame(height: 0.5)
            HStack(alignment: .bottom, spacing: Theme.Spacing.small) {
                TextField(String(localized: "写评论…"), text: $draft, axis: .vertical)
                    .lineLimit(1...4)
                    .font(Theme.Typography.body)
                    .focused($composerFocused)
                    .submitLabel(.send)
                    .onSubmit { send() }
                    .padding(.horizontal, Theme.Spacing.control)
                    .padding(.vertical, Theme.Spacing.small)
                    .background(Theme.Surface.wash,
                                in: RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.Radius.panel, style: .continuous)
                            .strokeBorder(composerFocused ? AnyShapeStyle(Theme.accent.opacity(0.45))
                                                          : AnyShapeStyle(Theme.Surface.glassRim),
                                          lineWidth: 0.5)
                    )
                Button(action: send) {
                    Image(systemName: "paperplane.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(canSend ? .white : .secondary)
                        .frame(width: 32, height: 32)
                        .background(canSend ? AnyShapeStyle(Theme.accentGradient) : Theme.Surface.controlFill, in: Circle())
                        .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
                        .themeShadow(canSend ? Theme.Shadow.accent : Theme.Shadow.cover)
                        .minTouchTarget()
                }
                .buttonStyle(.pressable)
                .disabled(!canSend)
                .accessibilityLabel("发送评论")
            }
            .padding(.horizontal, Theme.Spacing.component)
            .padding(.vertical, Theme.Spacing.small)
            .background(.ultraThinMaterial)
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isPosting else { return }
        // Posting needs a NetEase login (the endpoint is NetEase-only).
        // Logged out, the tap opens the login sheet; after logging in
        // the listener taps send again — no auto-post of the draft.
        guard ListenTogetherStore.isNetEaseLoggedIn else { showLogin = true; return }
        isPosting = true
        Task { @MainActor in
            do {
                try await content.post(content: text)
                draft = ""
                composerFocused = false
            } catch is CancellationError {
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
            isPosting = false
        }
    }

    // MARK: States

    private var phaseContent: some View {
        SongCommentsList(track: track, content: content)
    }
}

/// One song's comments with their loading, error and empty states: hot ones,
/// then the latest a page at a time. Shared by the comments sheet and the
/// iPhone now-playing page.
struct SongCommentsList: View {
    let track: Track
    @ObservedObject var content: SongCommentsContent
    /// Presents the share sheet for a comment. Without one the list presents
    /// it itself; the now-playing page passes its own, since a sheet raised
    /// from inside its pager closes again when the pages refresh.
    var onShare: ((SongComment) -> Void)? = nil
    @EnvironmentObject private var account: AccountStore
    @State private var sharedComment: SongComment?

    /// Comment likes are a NetEase-only operation: the other platforms
    /// serve comments but offer no like endpoint, so their rows hide the
    /// button instead of failing on tap.
    private var canLike: Bool {
        account.authenticatedAccountID != nil
            && SongCommentsMenuButton.provider(for: track).supports(.commentChanges)
    }

    /// Why a like cannot go through, said out loud on tap instead
    /// of a silently disabled button: not signed in to NetEase,
    /// or this platform has no like endpoint at all.
    private var likeUnavailableReason: String? {
        if !SongCommentsMenuButton.provider(for: track).supports(.commentChanges) {
            return String(localized: "这个平台的评论暂不支持点赞")
        }
        if account.authenticatedAccountID == nil {
            return String(localized: "登录网易云后可点赞评论")
        }
        return nil
    }

    var body: some View {
        phaseContent
            .sheet(item: $sharedComment) { comment in
                CommentShareSheet(track: track, comment: comment)
            }
    }

    @ViewBuilder
    private var phaseContent: some View {
        switch content.phase {
        case .idle, .loading:
            commentSkeleton
        case .failed(let message):
            ErrorStateView(message: message) {
                Task { await content.retry() }
            }
        case .loaded:
            if content.isEmpty {
                EmptyStateView(icon: "text.bubble", title: "还没有评论")
            } else {
                commentList
            }
        }
    }

    private var commentSkeleton: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(0..<4, id: \.self) { _ in
                    HStack(alignment: .top, spacing: Theme.Spacing.control) {
                        Circle()
                            .fill(Theme.Surface.placeholderFill)
                            .frame(width: 36, height: 36)
                        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                            SkeletonView(cornerRadius: Theme.Radius.badge)
                                .frame(width: 96, height: 12)
                            SkeletonView(cornerRadius: Theme.Radius.badge)
                                .frame(width: 220, height: 12)
                            SkeletonView(cornerRadius: Theme.Radius.badge)
                                .frame(width: 160, height: 12)
                        }
                    }
                    .padding(.vertical, Theme.Spacing.small)
                }
            }
            .padding(.horizontal, Theme.Spacing.component)
            .padding(.bottom, Theme.Spacing.control)
        }
    }

    private var commentList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if !content.hot.isEmpty {
                    sectionTitle("热门评论")
                    ForEach(content.hot) { comment in
                        row(comment)
                    }
                }
                if !content.latest.isEmpty {
                    sectionTitle("最新评论")
                    ForEach(content.latest) { comment in
                        row(comment)
                            .onAppear {
                                if comment.id == content.latest.last?.id {
                                    Task { await content.loadMore() }
                                }
                            }
                    }
                }
                footer
            }
            .padding(.horizontal, Theme.Spacing.component)
            .padding(.bottom, Theme.Spacing.control)
        }
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        // Eyebrow + accent bar, the section language of the
        // browsing pages (round 2 leg 4).
        HStack(spacing: Theme.Spacing.small) {
            Capsule()
                .fill(Theme.accentGradient)
                .frame(width: 3, height: 14)
            Text(title)
                .font(Theme.Typography.eyebrow)
                .tracking(0.4)
                .foregroundStyle(.secondary)
        }
        .padding(.top, Theme.Spacing.component)
        .padding(.bottom, Theme.Spacing.small)
        .accessibilityAddTraits(.isHeader)
    }

    private func row(_ comment: SongComment) -> some View {
        SongCommentRow(
            comment: comment,
            canLike: canLike,
            isPending: content.pendingLikes.contains(comment.id),
            onLike: { toggleLike(comment) },
            onShare: { share(comment) }
        )
    }

    @ViewBuilder
    private var footer: some View {
        Group {
            if content.isLoadingMore {
                ProgressView()
                    .controlSize(.small)
                    .tint(.secondary)
            } else if let error = content.loadMoreError {
                ShelfErrorRow(message: error) {
                    Task { await content.retry() }
                }
            } else if !content.hasMore, !content.latest.isEmpty {
                Text("没有更多评论了")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Theme.Spacing.component)
    }

    private func share(_ comment: SongComment) {
        if let onShare {
            onShare(comment)
        } else {
            sharedComment = comment
        }
    }

    private func toggleLike(_ comment: SongComment) {
        guard canLike else {
            if let likeUnavailableReason {
                ToastCenter.shared.show(likeUnavailableReason)
            }
            return
        }
        Task {
            do {
                try await content.toggleLike(commentID: comment.id)
            } catch is CancellationError {
                return
            } catch {
                ToastCenter.shared.show(error.localizedDescription)
            }
        }
    }
}

private struct SongCommentRow: View {
    let comment: SongComment
    let canLike: Bool
    let isPending: Bool
    let onLike: () -> Void
    let onShare: () -> Void

    private static let nameFont = Theme.Typography.trackTitle
    private static let metaFont = Theme.Typography.caption
    private static let bodyFont = Theme.Typography.body
    private static let replyFont = Theme.Typography.secondary
    #if os(macOS)
    private static let avatarSize: CGFloat = 34
    #else
    private static let avatarSize: CGFloat = 36
    #endif

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.control) {
            CachedAsyncImage(url: comment.avatarURL?.resizedImageURL(96), animated: false) {
                ZStack {
                    Circle().fill(Theme.Surface.placeholderFill)
                    Image(systemName: "person.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: Self.avatarSize, height: Self.avatarSize)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
            .themeShadow(Theme.Shadow.cover)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: Theme.Spacing.small) {
                HStack(alignment: .top, spacing: Theme.Spacing.small) {
                    VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                        Text(comment.nickname.isEmpty ? String(localized: "匿名用户") : comment.nickname)
                            .font(Self.nameFont)
                            .tracking(-0.2)
                            .lineLimit(1)
                        if !metadata.isEmpty {
                            Text(metadata)
                                .font(Self.metaFont)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    likeButton
                }

                Text(comment.content)
                    .font(Self.bodyFont)
                    .lineSpacing(3)
                    .foregroundStyle(.primary)
                    .textSelectionOnMac()
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if let reply = comment.reply {
                    Text(replyText(reply))
                        .font(Self.replyFont)
                        .foregroundStyle(.secondary)
                        .textSelectionOnMac()
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .lineSpacing(2)
                        .padding(.horizontal, Theme.Spacing.control)
                        .padding(.vertical, Theme.Spacing.small)
                        .background(Theme.Surface.cardFill,
                                    in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                        )
                }
            }
        }
        .padding(.vertical, Theme.Spacing.control)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Theme.Surface.hairline)
                .frame(height: 0.5)
                .padding(.leading, Self.avatarSize + Theme.Spacing.control)
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button(action: onShare) {
                Label("分享评论", systemImage: "square.and.arrow.up")
            }
            Button {
                Platform.copyToPasteboard(string: comment.content)
                ToastCenter.shared.show(String(localized: "评论已复制"))
            } label: {
                Label("复制评论", systemImage: "doc.on.doc")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("songCommentRow")
        .accessibilityAction(named: Text("分享评论"), onShare)
    }

    private var metadata: String {
        var parts: [String] = []
        if let time = comment.time {
            parts.append(time.formatted(.relative(presentation: .named)))
        }
        if let location = comment.ipLocation {
            parts.append(String(localized: "来自 \(location)"))
        }
        return parts.joined(separator: " · ")
    }

    private func replyText(_ reply: SongComment.Reply) -> String {
        if let content = reply.content {
            return String(localized: "回复 @\(reply.nickname)：\(content)")
        }
        return String(localized: "回复 @\(reply.nickname)")
    }

    private var likeButton: some View {
        Button(action: onLike) {
            HStack(spacing: Theme.Spacing.micro) {
                Image(systemName: comment.liked ? "hand.thumbsup.fill" : "hand.thumbsup")
                if comment.likedCount > 0 {
                    Text(Formatters.playCount(comment.likedCount))
                        .monospacedDigit()
                }
            }
            .font(Theme.Typography.badge)
            .foregroundStyle(comment.liked ? AnyShapeStyle(Theme.accentText) : AnyShapeStyle(.secondary))
            .padding(.vertical, Theme.Spacing.tight)
            .padding(.horizontal, Theme.Spacing.small)
            .background(comment.liked ? AnyShapeStyle(Theme.accent.opacity(0.12))
                                      : AnyShapeStyle(Theme.Surface.wash), in: Capsule())
            .overlay(Capsule().strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
            .minTouchTarget()
        }
        .buttonStyle(.pressable)
        // Not disabled when liking is unavailable: the tap explains
        // why (toast) instead of doing nothing.
        .disabled(isPending)
        .opacity(canLike ? 1 : 0.7)
        .accessibilityLabel(comment.liked ? "取消点赞" : "点赞")
        .accessibilityValue(Text(verbatim: String(comment.likedCount)))
        .accessibilityIdentifier("songCommentLikeButton")
    }
}

private extension View {
    /// Selectable text on macOS. On iOS a long press on selectable text
    /// opens the text's own menu, which would hide the row's share and copy
    /// menu; 复制评论 there copies the comment instead.
    @ViewBuilder
    func textSelectionOnMac() -> some View {
        #if os(macOS)
        textSelection(.enabled)
        #else
        self
        #endif
    }
}


/// Comments with a cross-platform switch bar: the same recording is
/// matched on the chosen platform by normalized title + artist
/// overlap + duration within 3 seconds (the lyric fallback rule);
/// no match shows an honest empty state, never another song's thread.
struct CrossPlatformCommentsPanel: View {
    let track: Track
    var onShare: ((SongComment) -> Void)? = nil

    @State private var selected: MusicProvider
    @State private var contents: [MusicProvider: SongCommentsContent] = [:]
    @State private var resolving: Set<MusicProvider> = []
    @State private var noMatch: Set<MusicProvider> = []
    @State private var resolveError: [MusicProvider: String] = [:]

    init(track: Track, onShare: ((SongComment) -> Void)? = nil) {
        self.track = track
        self.onShare = onShare
        _selected = State(initialValue: SongCommentsMenuButton.provider(for: track))
    }

    private var ownProvider: MusicProvider { SongCommentsMenuButton.provider(for: track) }
    private var providers: [MusicProvider] {
        MusicProvider.allCases.filter { $0.supports(.comments) }
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.small) {
            switchBar
            contentArea
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .task { await ensureContent(for: selected) }
        .onChange(of: selected) { provider in
            Task { await ensureContent(for: provider) }
        }
    }

    private var switchBar: some View {
        // Horizontally scrolling, so five platform capsules never
        // overflow a narrow column; the track carries the shared
        // hairline stroke and the selected capsule the shared
        // on-dark selection tokens.
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Theme.Spacing.micro) {
                ForEach(providers) { provider in
                    Button {
                        selected = provider
                    } label: {
                        Text(provider.shortName)
                            .font(Theme.Typography.caption.weight(.semibold))
                            .foregroundStyle(selected == provider
                                ? Theme.OnDarkSelection.foreground
                                : Theme.OnDark.tertiary)
                            .padding(.horizontal, Theme.Spacing.control)
                            .padding(.vertical, Theme.Spacing.small)
                            .background {
                                if selected == provider {
                                    Capsule().fill(Theme.OnDarkSelection.fill)
                                        .themeShadow(Theme.Shadow.cover)
                                }
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.pressable)
                    .accessibilityAddTraits(selected == provider ? .isSelected : [])
                }
            }
            .padding(Theme.Spacing.tight)
        }
        .background(Theme.Surface.onDarkGlassFill, in: Capsule())
        .overlay(Capsule().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        .accessibilityIdentifier("commentsPlatformSwitch")
    }

    @ViewBuilder
    private var contentArea: some View {
        if let content = contents[selected] {
            SongCommentsList(track: track, content: content, onShare: onShare)
                .onAppear {
                    if content.phase == .idle { Task { await content.loadFirstPage() } }
                }
        } else if resolving.contains(selected) {
            SongRowsSkeleton(rows: 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        } else if let message = resolveError[selected] {
            ErrorStateView(message: message) {
                Task { await ensureContent(for: selected, force: true) }
            }
        } else if noMatch.contains(selected) {
            EmptyStateView(icon: "text.bubble", title: "该平台未找到同一首歌")
        } else {
            Color.clear
        }
    }

    private func ensureContent(for provider: MusicProvider, force: Bool = false) async {
        if contents[provider] != nil || resolving.contains(provider) { return }
        if !force, noMatch.contains(provider) { return }
        resolving.insert(provider)
        defer { resolving.remove(provider) }
        resolveError[provider] = nil
        if provider == ownProvider {
            contents[provider] = SongCommentsContent(songID: track.id, provider: provider)
            return
        }
        do {
            let keywords = track.name + " " + track.artistNames
            let result = try await MusicProviderContext.scope(provider) {
                try await PlatformMusicAPI.shared.search(
                    provider: provider, keyword: keywords, type: .songs, limit: 20, offset: 0)
            }
            guard let matched = LyricsFallbackMatcher.match(
                track: track, candidates: result.songs ?? []) else {
                noMatch.insert(provider)
                return
            }
            contents[provider] = SongCommentsContent(songID: matched.id, provider: provider)
        } catch is CancellationError {
            return
        } catch {
            resolveError[provider] = error.localizedDescription
        }
    }
}
