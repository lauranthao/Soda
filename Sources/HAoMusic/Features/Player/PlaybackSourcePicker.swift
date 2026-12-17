#if os(iOS)
import SwiftUI

/// The playback source picker (Phase 7, N15, "音源优选"): the current
/// platform's official tiers and the built-in source, side by side.
/// Tapping a row switches the playing song to that source from the
/// current position. A row is marked "当前" when it is the source
/// playing now.
struct PlaybackSourcePicker: View {
    let track: Track

    @ObservedObject private var player = PlayerService.shared
    @Environment(\.dismiss) private var dismiss

    @State private var officialTiers: [(quality: AudioQuality, servedQuality: AudioQuality)]?
    @State private var nativeState: NativeProbeState = .checking

    private enum NativeProbeState {
        case checking
        case found(AudioQuality?)
        case failed(String)
    }

    var body: some View {
        NavigationStack {
            List {
                Section("本地") {
                    if DownloadManager.shared.isDownloaded(trackID: track.id)
                        || LocalMusicStore.shared.isLocal(track.id) {
                        Button {
                            choose(.local)
                        } label: {
                            HStack {
                                Text("本地文件").foregroundStyle(.primary)
                                Spacer()
                                if player.offlinePlaybackLease != nil {
                                    badge("当前")
                                }
                            }
                        }
                        .disabled(player.isSwitchingAudioQuality)
                    } else {
                        Text("本地没有这首歌的下载或导入文件。")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowBackground(Color.clear)
                Section("官方音源") {
                    if let officialTiers {
                        if officialTiers.isEmpty {
                            Text("当前平台没有官方音源。")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(officialTiers, id: \.quality) { tier in
                            Button {
                                choose(.official(tier.quality))
                            } label: {
                                HStack {
                                    // Actual tier below the asked tier:
                                    // red, so a downgrade is never
                                    // mistaken for the real thing.
                                    Text(tier.servedQuality.rank < tier.quality.rank
                                         ? "实际 \(tier.servedQuality.displayName)"
                                         : tier.servedQuality.displayName)
                                        .foregroundStyle(tier.servedQuality.rank < tier.quality.rank
                                                         ? Theme.destructiveText : .primary)
                                    Spacer()
                                    if isCurrentOfficial(tier.quality) {
                                        badge("当前")
                                    }
                                }
                            }
                            .disabled(player.isSwitchingAudioQuality)
                        }
                    } else {
                        HStack {
                            ProgressView()
                            Text("正在探测官方音源…")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .listRowBackground(Color.clear)
                Section("内置音源") {
                    nativeRow
                }
                .listRowBackground(Color.clear)
                if player.isSwitchingAudioQuality {
                    Section {
                        HStack {
                            ProgressView()
                            Text("正在切换音源…")
                                .font(Theme.Typography.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            // List 默认是不透明底，会盖住身后的壁纸（2026-12-06
            // sheet-wallpaper leg，同播客搜索）。去底 + 行透明。
            .scrollContentBackground(.hidden)
            .navigationTitle("音源优选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
            .task {
                await probe()
            }
        }
        // Sheets had no wallpaper at all (2026-12-06 sheet-wallpaper leg).
        .sheetWallpaperBackground()
        .sheetChrome()
    }

    @ViewBuilder
    private var nativeRow: some View {
        switch nativeState {
        case .checking:
            HStack {
                ProgressView()
                Text("正在探测内置音源…")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        case .found(let servedQuality):
            Button {
                choose(.native)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: Theme.Spacing.small) {
                            Text("内置音源")
                                .foregroundStyle(.primary)
                            if player.currentUnblockSourceID == .native {
                                badge("当前")
                            }
                        }
                        Text(servedQuality?.displayName ?? String(localized: "未知音质"))
                            .font(Theme.Typography.caption)
                            .foregroundStyle(
                                (servedQuality?.rank ?? -1) < AudioQuality.hires.rank
                                    ? Theme.destructive : .secondary)
                    }
                    Spacer()
                    Text("七源直连")
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(player.isSwitchingAudioQuality)
        case .failed(let reason):
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("内置音源")
                        .foregroundStyle(.primary)
                    Text(reason)
                        .font(Theme.Typography.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("七源直连")
                    .font(Theme.Typography.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(Theme.Typography.caption)
            .foregroundStyle(Theme.accentText)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .background(Theme.accent.opacity(0.12), in: Capsule())
    }

    /// The row is the source playing now: no pin, no custom source,
    /// and the serving tier is this one.
    private func isCurrentOfficial(_ quality: AudioQuality) -> Bool {
        player.pinnedSource == nil
            && player.currentUnblockSourceID == nil
            && player.servedQuality == quality.rawValue
    }

    /// A row tap switches from the current position and closes the
    /// picker on success. A track change while the picker is open
    /// closes it instead: the pin belongs to the old track.
    private func choose(_ choice: PlaybackSourceChoice) {
        guard player.currentTrack?.id == track.id else {
            dismiss()
            return
        }
        Task {
            if await player.switchSource(to: choice) { dismiss() }
        }
    }

    private func probe() async {
        async let official = probeOfficial()
        async let native = probeNative()
        officialTiers = await official
        nativeState = await native
    }

    /// The built-in source at Hi-Res: the tier shown is the one the
    /// probe measured on the served stream, never the tier asked for.
    private func probeNative() async -> NativeProbeState {
        do {
            if let resolved = try await NativeSourceProvider()
                .resolve(track: track, quality: .hires) {
                return .found(resolved.servedQuality)
            }
            return .failed(String(localized: "没有找到同一首歌"))
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Every tier the track's own platform actually serves, highest
    /// first. The probe asks for the tier and takes only what the
    /// server returns — a tier that refuses simply is not offered.
    private func probeOfficial() async -> [(quality: AudioQuality, servedQuality: AudioQuality)] {
        await withTaskGroup(of: (AudioQuality, AudioQuality)?.self) { group in
            for quality in AudioQuality.allCases {
                group.addTask {
                    guard let stream = await PlayerService.officialStreamURL(track: track, quality: quality) else { return nil }
                    return (quality, stream.servedQuality ?? quality)
                }
            }
            var found: [(AudioQuality, AudioQuality)] = []
            for await item in group {
                if let item { found.append(item) }
            }
            return found.sorted { $0.0.rank > $1.0.rank }
        }
    }
}
#endif
