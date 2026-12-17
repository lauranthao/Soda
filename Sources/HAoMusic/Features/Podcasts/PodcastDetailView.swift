import SwiftUI

/// One podcast: cover, description, subscribe + play-all, and the
/// paged episode list (newest / oldest, with an in-list filter).
/// Episodes play through the existing queue: the tapped episode starts
/// a queue of the loaded episodes, first playable source first.
struct PodcastDetailView: View {
    let podcastID: Int

    @State private var podcast: Podcast
    @State private var programs: [PodcastProgram] = []
    @State private var order: PodcastProgramOrder = .newest
    @State private var totalProgramCount = 0
    @State private var hasMorePrograms = false
    @State private var isLoadingMore = false
    @State private var loadMoreError: String?
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var filterText = ""
    @State private var showsFullDescription = false
    @State private var isTogglingSubscription = false
    @State private var reloadToken = 0
    @StateObject private var subscriptions = PodcastSubscriptionStore.shared

    private let player = PlayerService.shared
    private let pageSize = 30

    init(podcast: Podcast) {
        self.podcastID = podcast.id
        _podcast = State(initialValue: podcast)
    }

    private var loadKey: String { "\(order.rawValue):\(reloadToken)" }

    private var isSubscribed: Bool { subscriptions.isSubscribed(id: podcast.id) }

    /// Episodes shown (the in-list filter only narrows what is loaded).
    private var displayedPrograms: [PodcastProgram] {
        let query = filterText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return programs }
        return programs.filter { program in
            program.name.localizedCaseInsensitiveContains(query)
                || (program.programDescription?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    private var playbackTracks: [Track] { programs.playbackTracks }

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                hero
                if let description = podcast.podcastDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !description.isEmpty {
                    descriptionSection(description)
                        .padding(.bottom, Theme.Layout.sectionSpacing)
                }
                programSection
                PlayerClearanceSpacer()
            }
        }
        .scrollIndicators(.hidden)
        .navigationTitle(podcast.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("节目顺序", selection: $order) {
                        ForEach(PodcastProgramOrder.allCases) { item in
                            Text(item.title).tag(item)
                        }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("节目顺序")
            }
        }
        .task(id: loadKey) {
            await load(reset: true)
        }
        .refreshable {
            await load(reset: true)
        }
    }

    // MARK: - Hero

    /// Detail-hero cover: the playlist hero's floor value (233pt) as a
    /// fixed centered cover, so the hero sizes itself naturally instead
    /// of needing a guessed container height.
    private let heroCoverSize: CGFloat = 233

    private var hero: some View {
        VStack(spacing: 0) {
            CachedAsyncImage(url: podcast.artworkURL, animated: false)
                .frame(width: heroCoverSize, height: heroCoverSize)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                        .strokeBorder(Theme.Surface.hairlineStrong, lineWidth: 0.5)
                )
                .themeShadow(Theme.Shadow.heroCover)
            Text(podcast.name)
                .font(Theme.Typography.detailHeroTitle)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.top, Theme.Spacing.group)
                .padding(.horizontal, Theme.Layout.contentInset)
            if let hostName = podcast.host?.nickname, !hostName.isEmpty {
                Text(hostName)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, Theme.Spacing.small)
            }
            if !metadataText.isEmpty {
                Text(metadataText)
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.top, Theme.Spacing.tight)
            }
            HStack(spacing: Theme.Spacing.component) {
                Button(action: playFirst) {
                    Label("播放", systemImage: "play.fill")
                        .font(Theme.Typography.cardTitle)
                        .frame(minWidth: 116)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.accentText)
                .controlSize(.large)
                .disabled(playbackTracks.isEmpty)
                Button {
                    Task {
                        isTogglingSubscription = true
                        defer { isTogglingSubscription = false }
                        await subscriptions.toggle(podcast)
                    }
                } label: {
                    Group {
                        if isTogglingSubscription {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: isSubscribed ? "checkmark" : "plus")
                                .font(.system(size: 20, weight: .semibold))
                        }
                    }
                    .frame(width: 30, height: 30)
                }
                .buttonStyle(.bordered)
                // iOS 16: `.buttonBorderShape(.circle)` is iOS 17+; a square
                // frame + clip gives the same circular bordered button.
                .frame(width: 44, height: 44)
                .clipShape(Circle())
                .controlSize(.large)
                .disabled(isTogglingSubscription)
                .accessibilityLabel(isSubscribed ? "取消订阅" : "订阅")
            }
            .padding(.top, Theme.Spacing.component)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, Theme.Spacing.group)
        .padding(.bottom, Theme.Spacing.group)
    }

    private var metadataText: String {
        var parts: [String] = []
        if podcast.programCount > 0 {
            parts.append(String(localized: "共 \(podcast.programCount) 期"))
        }
        if podcast.subscriberCount > 0 {
            parts.append(String(localized: "订阅 \(Formatters.playCount(podcast.subscriberCount))"))
        }
        if podcast.playCount > 0 {
            parts.append(String(localized: "播放 \(Formatters.playCount(podcast.playCount))"))
        }
        return parts.joined(separator: " · ")
    }

    private func descriptionSection(_ description: String) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.small) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showsFullDescription.toggle() }
            } label: {
                Text(description)
                    .font(Theme.Typography.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(showsFullDescription ? nil : 3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            Button(showsFullDescription ? "收起" : "更多") {
                withAnimation(.easeInOut(duration: 0.2)) { showsFullDescription.toggle() }
            }
            .font(Theme.Typography.secondary)
            .foregroundStyle(Theme.accentText)
            .buttonStyle(.plain)
        }
        .padding(.horizontal, Theme.Layout.contentInset)
    }

    // MARK: - Programs

    private var programSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("节目")
                    .font(Theme.Typography.sectionTitle)
                Spacer()
                let count = max(totalProgramCount, podcast.programCount, programs.count)
                if count > 0 {
                    Text(String(localized: "共 \(count) 期"))
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, Theme.Layout.contentInset)
            .padding(.vertical, Theme.Spacing.small)

            if !programs.isEmpty {
                PodcastSearchField(placeholder: "搜索节目", text: $filterText)
                    .padding(.horizontal, Theme.Layout.contentInset)
                    .padding(.bottom, Theme.Spacing.small)
            }

            if isLoading, programs.isEmpty {
                SongRowsSkeleton(rows: 4)
                    .frame(maxWidth: .infinity, minHeight: 180, alignment: .top)
            } else if let errorMessage, programs.isEmpty {
                ShelfErrorRow(message: errorMessage) { reloadToken += 1 }
                    .frame(maxWidth: .infinity, minHeight: 180, alignment: .top)
            } else if displayedPrograms.isEmpty {
                EmptyStateView(icon: "waveform",
                               title: filterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                ? "暂无节目" : "没有匹配的节目")
                    .frame(minHeight: 180)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(displayedPrograms) { program in
                        PodcastProgramRow(program: program,
                                          isCurrent: isCurrent(program),
                                          isPlaying: player.isPlaying,
                                          onPlay: { play(program) })
                            .padding(.leading, Theme.Layout.contentInset)
                            .padding(.trailing, Theme.Spacing.small)
                            .padding(.vertical, Theme.Spacing.small)
                            .background(isCurrent(program) ? Theme.accent.opacity(0.08) : .clear)
                        if program.id != displayedPrograms.last?.id {
                            Divider()
                                .overlay(Theme.Surface.hairlineStrong)
                                // Divider starts under the row text: leading
                                // inset + artwork + gap (24 + 56 + 12).
                                .padding(.leading, Theme.Layout.contentInset + Theme.Layout.avatarSize + Theme.Spacing.control)
                                .padding(.trailing, Theme.Layout.contentInset)
                        }
                    }
                    if hasMorePrograms, filterText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        PodcastPaginationFooter(isLoading: isLoadingMore,
                                                failureMessage: loadMoreError,
                                                onRetry: { Task { await loadMore() } },
                                                onLoadMore: { await loadMore() })
                            .padding(.horizontal, Theme.Layout.contentInset)
                    }
                }
            }
        }
    }

    // MARK: - Playback

    private func isCurrent(_ program: PodcastProgram) -> Bool {
        guard let track = program.playbackTrack else { return false }
        return player.currentTrack?.id == track.id
    }

    private func playFirst() {
        guard let first = playbackTracks.first else { return }
        player.play(tracks: playbackTracks, source: .none, startAt: first)
    }

    private func play(_ program: PodcastProgram) {
        guard let track = program.playbackTrack else { return }
        if player.currentTrack?.id == track.id {
            player.togglePlayPause()
            return
        }
        player.play(tracks: playbackTracks, source: .none, startAt: track)
    }

    // MARK: - Loading

    private func load(reset: Bool) async {
        if reset { isLoading = true }
        // 加载旗标用 defer 清：取消（guard !Task.isCancelled /
        // CancellationError 的提前 return）也不能把它留在 true，否则页面的菊花一直转。
        defer { if reset { isLoading = false } }
        loadMoreError = nil
        do {
            let refreshedTask: Task<Podcast?, Never>? = reset
                ? Task { try? await MusicAPI.podcast(id: podcastID) } : nil
            let page = try await MusicAPI.podcastPrograms(radioID: podcastID,
                                                           offset: reset ? 0 : programs.count,
                                                           limit: pageSize,
                                                           ascending: order.ascending)
            let refreshedPodcast = await refreshedTask?.value
            guard !Task.isCancelled else { return }
            if let refreshedPodcast { podcast = refreshedPodcast }
            if reset {
                programs = page.programs
            } else {
                programs = PodcastPagination.appendingUnique(page.programs, to: programs)
            }
            totalProgramCount = page.totalCount
            hasMorePrograms = page.hasMore
            errorMessage = nil
        } catch is CancellationError {
            return
        } catch {
            if reset {
                errorMessage = error.localizedDescription
            } else {
                loadMoreError = error.localizedDescription
            }
        }
    }

    private func loadMore() async {
        guard hasMorePrograms, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        await load(reset: false)
    }
}
