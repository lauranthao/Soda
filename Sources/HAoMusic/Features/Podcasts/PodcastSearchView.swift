import SwiftUI

/// Podcast search (cloudsearch type 1009), paged. NetEase only, like
/// the rest of the vertical; the page is only reachable from the
/// podcast home, which itself is NetEase-gated.
struct PodcastSearchView: View {
    @State private var query = ""
    @State private var submittedQuery = ""
    @State private var results: [Podcast] = []
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var loadMoreError: String?
    @State private var hasMore = false
    @State private var totalCount: Int?

    private let pageSize = 30

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PodcastSearchField(placeholder: "搜索播客", text: $query)
                .padding(.horizontal, Theme.Layout.contentInset)
                .padding(.top, Theme.Spacing.small)
                .onSubmit { submit() }
            if isLoading, results.isEmpty {
                SongRowsSkeleton(rows: 8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if let errorMessage, results.isEmpty {
                ShelfErrorRow(message: errorMessage) { Task { await load(reset: true) } }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else if results.isEmpty {
                EmptyStateView(icon: "magnifyingglass",
                               title: submittedQuery.isEmpty ? "输入关键词搜索播客" : "没有找到相关播客")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if let totalCount, totalCount > 0 {
                        Text(String(localized: "共 \(totalCount) 个结果"))
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                    ForEach(results) { podcast in
                        NavigationLink(value: Destination.podcast(podcast)) {
                            PodcastListRow(podcast: podcast)
                        }
                        .listRowBackground(Color.clear)
                    }
                    if hasMore {
                        PodcastPaginationFooter(isLoading: isLoadingMore,
                                                failureMessage: loadMoreError,
                                                onRetry: { Task { await loadMore() } },
                                                onLoadMore: { await loadMore() })
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                    }
                    PlayerClearanceSpacer()
                        .listRowSeparator(.hidden)
                        .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                // List 默认是不透明底，会盖住身后的壁纸（2026-12-06，chen 实测
                // 搜索结果下面一片白）。去底 + 行透明，整页透出壁纸。
                .scrollContentBackground(.hidden)
            }
        }
        .navigationTitle("搜索播客")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }

    private func submit() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != submittedQuery else { return }
        submittedQuery = trimmed
        Task { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        guard !submittedQuery.isEmpty else { return }
        if reset { isLoading = true }
        // 加载旗标用 defer 清：取消（guard !Task.isCancelled /
        // CancellationError 的提前 return）也不能把它留在 true，否则页面的菊花一直转。
        defer { if reset { isLoading = false } }
        loadMoreError = nil
        do {
            let page = try await MusicAPI.searchPodcasts(keywords: submittedQuery,
                                                         limit: pageSize,
                                                         offset: reset ? 0 : results.count)
            guard !Task.isCancelled else { return }
            results = reset ? page.podcasts
                : PodcastPagination.appendingUnique(page.podcasts, to: results)
            hasMore = page.hasMore
            totalCount = page.totalCount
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
        guard hasMore, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        await load(reset: false)
    }
}
