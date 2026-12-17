import SwiftUI

/// 设置 → 不感兴趣与屏蔽: the local list behind the track menu's
/// 不感兴趣 / 屏蔽歌手. Every entry can be lifted here; nothing is
/// hidden anywhere else, so this page is the whole management surface.
struct BlockedContentSettingsView: View {
    @ObservedObject private var store = BlockedContentStore.shared
    @State private var confirmingClearAll = false

    var body: some View {
        Form {
            Section {
                Text("不感兴趣的歌曲和屏蔽的歌手不会出现在推荐、每日推荐、漫游和搜索结果里。")
                Text("主动打开的歌单、歌手页、音乐库和下载不受影响，里面的歌曲照常显示和播放。")
                Text("这份名单只保存在本机，不会同步到任何平台账号。")
            } header: {
                Text("过滤范围")
            }
            .settingsGlassRow()

            if store.isEmpty {
                Section {
                    VStack(spacing: Theme.Spacing.small) {
                        Image(systemName: "hand.thumbsdown")
                            .font(.system(size: 28, weight: .light))
                            .foregroundStyle(.tertiary)
                        Text("还没有不感兴趣的歌曲或屏蔽的歌手")
                            .font(Theme.Typography.body.weight(.medium))
                            .foregroundStyle(.primary)
                            .multilineTextAlignment(.center)
                        Text("长按任意歌曲，在菜单里选「不感兴趣」或「屏蔽歌手」")
                            .font(Theme.Typography.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Theme.Spacing.section)
                }
                .settingsGlassRow()
            }

            if !store.artists.isEmpty {
                Section {
                    ForEach(store.artists) { entry in
                        HStack(spacing: Theme.Spacing.control) {
                            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                                Text(entry.name)
                                    .font(Theme.Typography.body)
                                    .lineLimit(1)
                                Text(providerName(entry.provider))
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("解除屏蔽") { store.unblockArtist(entry) }
                                .buttonStyle(.borderless)
                                .foregroundStyle(Theme.accentText)
                        }
                    }
                } header: {
                    Text("屏蔽的歌手（\(store.artists.count)）")
                } footer: {
                    Text("按歌手名匹配，所有平台的同名歌手都会被过滤。")
                }
                .settingsGlassRow()
            }

            if !store.songs.isEmpty {
                Section {
                    ForEach(store.songs) { entry in
                        HStack(spacing: Theme.Spacing.control) {
                            VStack(alignment: .leading, spacing: Theme.Spacing.micro) {
                                Text(entry.title)
                                    .font(Theme.Typography.body)
                                    .lineLimit(1)
                                Text(songSubtitle(entry))
                                    .font(Theme.Typography.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button("取消不感兴趣") { store.unblockSong(entry) }
                                .buttonStyle(.borderless)
                                .foregroundStyle(Theme.accentText)
                        }
                    }
                } header: {
                    Text("不感兴趣的歌曲（\(store.songs.count)）")
                } footer: {
                    Text("其他平台的同一首歌（同歌名、同歌手）也会被过滤。")
                }
                .settingsGlassRow()
            }

            if !store.isEmpty {
                Section {
                    Button("全部解除", role: .destructive) {
                        confirmingClearAll = true
                    }
                }
                .settingsGlassRow()
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .navigationTitle("不感兴趣与屏蔽")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheetWallpaperBackground()
        .confirmationDialog("全部解除？", isPresented: $confirmingClearAll,
                            titleVisibility: .visible) {
            Button("全部解除", role: .destructive) { store.clearAll() }
            Button("取消", role: .cancel) {}
        } message: {
            Text("不感兴趣的歌曲和屏蔽的歌手会重新出现在推荐、漫游和搜索结果里。")
        }
    }

    private func providerName(_ rawValue: String) -> String {
        MusicProvider(rawValue: rawValue)?.name ?? rawValue
    }

    private func songSubtitle(_ entry: BlockedSong) -> String {
        entry.artistNames.isEmpty
            ? providerName(entry.provider)
            : "\(entry.artistNames) · \(providerName(entry.provider))"
    }
}
