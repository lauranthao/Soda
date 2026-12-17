import SwiftUI

#if os(iOS)
struct IOSPlaybackQueueView: View {
    @EnvironmentObject private var player: PlayerService
    let backdrop: ArtworkColors
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                    PlaybackHandoffList()
                        .padding(.horizontal, Theme.Spacing.small)
                        .padding(.vertical, Theme.Spacing.small)
                    if let current = player.currentTrack {
                        QueueSectionLabel("正在播放")
                        QueueRow(track: current, isCurrent: true)

                        if !player.upcomingTracks.isEmpty {
                            QueueSectionLabel("即将播放")
                                .padding(.top, Theme.Spacing.small)
                            ForEach(
                                Array(player.upcomingTracks.enumerated()),
                                id: \.offset
                            ) { index, track in
                                QueueRow(track: track, isCurrent: false, upcomingIndex: index)
                            }
                        }
                    } else {
                        // No song playing: a real button that closes
                        // the sheet so the listener can pick a song.
                        QueueEmptyState(title: "暂无待播歌曲",
                                        actionTitle: "去选一首歌播放") {
                            dismiss()
                        }
                    }
                }
                .padding(Theme.Spacing.control)
            }
            .navigationTitle("播放队列")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    SheetCloseButton { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Text(QueueCount.text(upcoming: player.upcomingTracks.count,
                                         hasCurrent: player.currentTrack != nil,
                                         includesCurrent: true))
                        .font(Theme.Typography.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .padding(.horizontal, Theme.Spacing.small)
                        .padding(.vertical, Theme.Spacing.micro)
                        .background(Theme.Surface.wash, in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.Surface.hairline, lineWidth: 0.5))
                }
            }
        }
        // One material, following the system: no forced dark, no
        // artwork-gradient scrim of its own.
        .background(.ultraThinMaterial)
        // The sheet drags to dismiss and sits on a half-height detent, so
        // it shows the system grabber like Apple Music's queue sheet.
        .presentationDragIndicator(.visible)
        .overlay(alignment: .top) {
            if let toast = toasts.current {
                ToastView(toast: toast).padding(.top, Theme.Spacing.small)
            }
        }
    }
}
#endif
