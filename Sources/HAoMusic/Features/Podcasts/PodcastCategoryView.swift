import SwiftUI

/// One category's podcasts (`/api/djradio/hot`), paged.
struct PodcastCategoryView: View {
    let category: PodcastCategory

    @State private var podcasts: [Podcast] = []
    @State private var isLoading = false
    @State private var isLoadingMore = false
    @State private var errorMessage: String?
    @State private var loadMoreError: String?
    @State private var hasMore = false
    @State private var totalCount: Int?
    @State private var reloadToken = 0

    private let pageSize = 30

    var body: some View {
        Group {
            if podcasts.isEmpty {
                if isLoading {
                    SongRowsSkeleton(rows: 8)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if let errorMessage {
                    ShelfErrorRow(message: errorMessage) { reloadToken += 1 }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else {
                    EmptyStateView(icon: "waveform", title: "暂无播客")
                }
            } else {
                podcastList
            }
        }
        .navigationTitle(category.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .task(id: reloadToken) {
            guard podcasts.isEmpty else { return }
            await load(reset: true)
        }
    }

    private var podcastList: some View {
        List {
            if let totalCount, totalCount > 0 {
                Text(String(localized: "共 \(totalCount) 个播客"))
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
            ForEach(podcasts) { podcast in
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
        // List 默认是不透明底，会盖住身后的壁纸（2026-12-06，播客搜索同款
        // 问题）。去底 + 行透明，整页透出壁纸。
        .scrollContentBackground(.hidden)
        .refreshable {
            await load(reset: true)
        }
    }

    private func load(reset: Bool) async {
        if reset {
            isLoading = true
            errorMessage = nil
        }
        // 加载旗标用 defer 清：取消（guard !Task.isCancelled /
        // CancellationError 的提前 return）也不能把它留在 true，否则页面的菊花一直转。
        defer { if reset { isLoading = false } }
        loadMoreError = nil
        do {
            let page = try await MusicAPI.podcasts(categoryID: category.id,
                                                   offset: reset ? 0 : podcasts.count,
                                                   limit: pageSize)
            guard !Task.isCancelled else { return }
            podcasts = reset ? page.podcasts
                : PodcastPagination.appendingUnique(page.podcasts, to: podcasts)
            hasMore = page.hasMore
            totalCount = page.totalCount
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
