import SwiftUI

/// Multi-select download (batch leg A item 17): the "勾选多首再批量下载"
/// middle state between the single-track button and 下载全部. The
/// checkbox rows already exist (`TrackListView.selection`); this file
/// owns the bottom action bar and the download-set rule, so the three
/// list pages (playlist / album / liked) share one bar instead of each
/// inventing its own.
///
/// Entry is the page toolbar's 多选 button, not a long press on a row:
/// a row's long press already opens its context menu, so a second
/// long-press meaning would fight it. Exiting clears the selection —
/// a stale checked set must never survive into the next entry.
enum TrackMultiSelect {
    /// The tracks a multi-select download actually enqueues: the selected
    /// ones, in list order, without local imports (already on this
    /// device) and without duplicates.
    static func downloadTargets(selectedIDs: Set<Int>, tracks: [Track], localIDs: Set<Int>) -> [Track] {
        var seen: Set<Int> = []
        return tracks.filter { track in
            selectedIDs.contains(track.id) && !localIDs.contains(track.id)
                && seen.insert(track.id).inserted
        }
    }
}

/// The bottom bar for multi-select download: selected count, 全选,
/// 下载所选, 取消. A floating glass card in the legacy mini-player
/// shape (15pt radius, 0.07 hairline, card shadow) so it reads as
/// chrome, not as another list row.
struct TrackMultiSelectBar: View {
    /// Bottom space a page's footer must reserve while the bar is up,
    /// so the last rows scroll clear of it: the bar itself (~56pt) plus
    /// a small gap. The PlayerClearanceSpacer below it already reserves
    /// the mini-player / tab-bar clearance.
    static let reservedHeight: CGFloat = 64

    /// The list on screen: 全选 and the download set both come from
    /// this, so a search filter narrows them the same way it narrows
    /// the rows.
    let tracks: [Track]
    @Binding var selectedIDs: Set<Int>
    /// Download-collection identity, same scheme as
    /// DownloadCollectionButton ("playlist:\(id)" / "album:\(id)").
    /// The selected download joins that collection, so it pauses,
    /// resumes and removes together with a 下载全部 of the same list.
    let owner: String
    let name: String
    /// Exits selection mode (and clears the selection). Called after a
    /// successful download, and by 取消.
    let onDone: () -> Void
    /// True when the bar is placed with `safeAreaInset` (iOS 26+): the
    /// system tab bar + accessory already own the bottom safe area, so
    /// no extra bottom padding. Otherwise the bar floats over the
    /// legacy chrome and pads itself clear of it.
    var usesSafeAreaInset = false

    @EnvironmentObject private var player: PlayerService
    @State private var isDownloading = false

    private var localIDs: Set<Int> {
        Set(tracks.filter { LocalMusicStore.shared.isLocal($0.id) }.map(\.id))
    }

    private var targets: [Track] {
        TrackMultiSelect.downloadTargets(selectedIDs: selectedIDs, tracks: tracks, localIDs: localIDs)
    }

    private var isAllSelected: Bool {
        !tracks.isEmpty && selectedIDs.isSuperset(of: tracks.map(\.id))
    }

    private var bottomPadding: CGFloat {
        guard !usesSafeAreaInset else { return 0 }
        #if os(iOS)
        // Same rule as PlayerClearanceSpacer: the floating mini player
        // and tab bar below iOS 26, the system chrome at 26+.
        if #available(iOS 26.0, *) {
            return Theme.Layout.scrollBreathingMargin
        }
        return player.hasCurrentTrack
            ? Theme.Layout.FloatingChrome.fullChromeClearance
            : Theme.Layout.FloatingChrome.tabBarClearance
        #else
        return Theme.Layout.playerChromeClearance + Theme.Layout.scrollBreathingMargin
        #endif
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.small) {
            Text("已选 \(selectedIDs.count) 首")
                .font(Theme.Typography.secondary.weight(.semibold))
                .foregroundStyle(.primary)
                .monospacedDigit()
                .lineLimit(1)

            Spacer()

            Button(isAllSelected ? "全不选" : "全选") {
                if isAllSelected {
                    selectedIDs.removeAll()
                } else {
                    selectedIDs = Set(tracks.map(\.id))
                }
            }
            .buttonStyle(.plain)
            .font(Theme.Typography.secondary)
            .foregroundStyle(Theme.accentText)
            .disabled(tracks.isEmpty)

            Button("下载所选") {
                downloadSelected()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(targets.isEmpty || isDownloading)

            Button("取消") {
                onDone()
            }
            .buttonStyle(.plain)
            .font(Theme.Typography.secondary)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Theme.Spacing.component)
        .padding(.vertical, Theme.Spacing.small)
        .compatGlass(in: RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: Theme.Radius.detail, style: .continuous)
                .strokeBorder(Theme.Surface.hairline, lineWidth: 0.5)
        )
        .themeShadow(Theme.Shadow.card)
        .padding(.horizontal, Theme.Layout.contentInset)
        .padding(.bottom, bottomPadding)
        .accessibilityIdentifier("trackMultiSelectBar")
    }

    private func downloadSelected() {
        let targets = targets
        guard !targets.isEmpty, !isDownloading else { return }
        isDownloading = true
        // Same metered flow as the single-track button and 下载全部:
        // ask only when the current network needs it, then enqueue at
        // the download quality the settings pick. No login gate —
        // downloads belong to the device, guests included.
        MeteredDownloadCenter.shared.request(bulk: true, count: targets.count,
                                             network: DownloadManager.shared.network) { metered in
            Task { @MainActor in
                defer { isDownloading = false }
                let quality = SettingsManager.shared.preferredDownloadQuality.rawValue
                let ok = await DownloadManager.shared.enqueue(
                    tracks: targets, owner: owner, name: name,
                    quality: quality, allowsMetered: metered)
                if ok {
                    ToastCenter.shared.show(String(localized: "已开始下载 \(targets.count) 首"))
                    onDone()
                } else {
                    ToastCenter.shared.show(String(localized: "下载未能开始，请重试"))
                }
            }
        }
    }
}

extension View {
    /// Pins the multi-select bar to the bottom of a track-list page.
    /// iOS 26+ uses `safeAreaInset`, so the bar rides above the system
    /// tab bar + mini-player accessory; older iOS and macOS float it
    /// over the legacy chrome instead. Attach before `.phoneCoverFlow`,
    /// so the landscape Cover Flow covers the bar rather than the bar
    /// floating over the covers.
    @ViewBuilder
    func trackMultiSelectBar(isSelecting: Bool, tracks: [Track], selectedIDs: Binding<Set<Int>>,
                             owner: String, name: String, onDone: @escaping () -> Void) -> some View {
        if isSelecting {
            #if os(iOS)
            if #available(iOS 26.0, *) {
                safeAreaInset(edge: .bottom) {
                    TrackMultiSelectBar(tracks: tracks, selectedIDs: selectedIDs, owner: owner, name: name,
                                        onDone: onDone, usesSafeAreaInset: true)
                }
            } else {
                overlay(alignment: .bottom) {
                    TrackMultiSelectBar(tracks: tracks, selectedIDs: selectedIDs, owner: owner, name: name,
                                        onDone: onDone)
                }
            }
            #else
            overlay(alignment: .bottom) {
                TrackMultiSelectBar(tracks: tracks, selectedIDs: selectedIDs, owner: owner, name: name,
                                    onDone: onDone)
            }
            #endif
        } else {
            self
        }
    }
}
