import SwiftUI

// MARK: - Podcast shared rows
//
// Built from the app's own pieces only: CoverCardBody for cards,
// CachedAsyncImage for artwork, Theme tokens for every size and font.
// No purple anywhere; the accent is the app-wide Theme.accent.

// MARK: Explore entry row

/// The podcast entry on the 精选 page (NetEase only): one row, no extra
/// fetch — the home page behind it carries the content.
struct PodcastExploreEntryRow: View {
    var body: some View {
        HStack(spacing: Theme.Spacing.component) {
            Image(systemName: "mic.fill")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .frame(width: 44, height: 44)
                .background(Theme.accentGradient,
                            in: RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.large, style: .continuous)
                        .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
                )
                .themeShadow(Theme.Shadow.accent)
            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                Text("播客")
                    .font(Theme.Typography.cardTitle)
                    .tracking(-0.2)
                Text("精选电台 · 订阅收听")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Theme.Surface.wash, in: Circle())
                .overlay(Circle().strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5))
        }
        .padding(Theme.Spacing.component)
        .background(Theme.Surface.cardFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .strokeBorder(Theme.Surface.glassRim, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.card)
        .contentShape(.rect)
    }
}

// MARK: List rows

/// One podcast in a vertical list (category page, search results).
struct PodcastListRow: View {
    let podcast: Podcast

    var body: some View {
        HStack(spacing: Theme.Spacing.control) {
            CachedAsyncImage(url: podcast.artworkURL, animated: false)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
                        .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5)
                )
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Text(podcast.name)
                    .font(Theme.Typography.cardTitle)
                    .lineLimit(2)
                if let subtitle = podcast.subtitle {
                    Text(subtitle)
                        .font(Theme.Typography.secondary)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !metaText.isEmpty {
                    Text(metaText)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .contentShape(.rect)
    }

    private var metaText: String {
        var parts: [String] = []
        if podcast.programCount > 0 {
            parts.append(String(localized: "共 \(podcast.programCount) 期"))
        }
        if podcast.subscriberCount > 0 {
            parts.append(String(localized: "订阅 \(Formatters.playCount(podcast.subscriberCount))"))
        }
        return parts.joined(separator: " · ")
    }
}

/// One episode in a podcast's program list: the label navigates to the
/// episode page, the trailing button plays (or pauses) it in place.
struct PodcastProgramRow: View {
    let program: PodcastProgram
    let isCurrent: Bool
    let isPlaying: Bool
    let onPlay: () -> Void

    var body: some View {
        HStack(spacing: Theme.Spacing.control) {
            NavigationLink(value: Destination.podcastProgram(program)) {
                PodcastProgramRowLabel(program: program)
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onPlay) {
                Image(systemName: isCurrent && isPlaying ? "pause.fill" : "play.fill")
                    .font(.title2)
                    .frame(width: 36, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(program.playbackTrack == nil)
            .accessibilityLabel(isCurrent && isPlaying ? "暂停节目" : "播放节目")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PodcastProgramRowLabel: View {
    let program: PodcastProgram

    var body: some View {
        HStack(alignment: .top, spacing: Theme.Spacing.control) {
            CachedAsyncImage(url: program.artworkURL, animated: false)
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous)
                        .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5)
                )
            VStack(alignment: .leading, spacing: Theme.Spacing.tight) {
                Text(program.name)
                    .font(Theme.Typography.trackTitle)
                    .lineLimit(2)
                HStack(spacing: Theme.Spacing.small) {
                    if let createTime = program.createTime {
                        Text(Formatters.date(fromMS: Int(createTime)))
                    }
                    if program.durationMS > 0 {
                        Text(PodcastFormatting.durationText(milliseconds: program.durationMS))
                    }
                }
                .font(Theme.Typography.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                if program.listenerCount > 0 {
                    Text(String(localized: "播放 \(Formatters.playCount(program.listenerCount))"))
                        .font(Theme.Typography.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .contentShape(.rect)
    }
}

// MARK: Category tile

/// One category tile on the podcast home (artwork + name).
struct PodcastCategoryTile: View {
    let category: PodcastCategory

    var body: some View {
        HStack(spacing: Theme.Spacing.control) {
            CachedAsyncImage(url: category.artworkURL, animated: false)
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.cover, style: .continuous))
            Text(category.name)
                .font(Theme.Typography.cardTitle)
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(Theme.Spacing.control)
        .background(Theme.Surface.placeholderFill,
                    in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.card)
        .contentShape(.rect)
    }
}

// MARK: Search field

/// The in-page filter/search field: the shared glass search
/// capsule (PlaylistSearchBar), like every other in-list search.
struct PodcastSearchField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        PlaylistSearchBar(text: $text, placeholder: placeholder,
                          identifier: "podcastSearch")
    }
}

// MARK: Pagination footer

/// "Loading more" spinner, or the error with a retry button, at the end
/// of a paged list.
struct PodcastPaginationFooter: View {
    let isLoading: Bool
    let failureMessage: String?
    let onRetry: () -> Void
    let onLoadMore: () async -> Void

    var body: some View {
        if let failureMessage {
            VStack(spacing: Theme.Spacing.small) {
                Text(failureMessage)
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("重试", action: onRetry)
                    .buttonStyle(.bordered)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.component)
        } else {
            HStack(spacing: Theme.Spacing.small) {
                ProgressView()
                Text("加载更多")
                    .font(Theme.Typography.secondary)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Theme.Spacing.component)
            .task {
                await onLoadMore()
            }
        }
    }
}
