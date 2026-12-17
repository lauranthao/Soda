import SwiftUI

/// The 一起听 entry for the player "…" menus: classic
/// `soundEffectsMenu`, immersive `TrackMoreMenu`, compact
/// `CompactTrackHeader`. One component at three call sites, so every
/// NowPlaying style gets the same entry and the same login gate.
///
/// - NetEase logged in → opens the room sheet.
/// - Anything else (logged out, or on QQ / 酷狗 / 汽水 / 波点) →
///   opens the unified login sheet on the NetEase panel. After a
///   successful login the room sheet opens by itself, so the tap that
///   started the flow still lands somewhere — never a dead button.
/// - In a room, the label shows the member count.
///
/// The sheets themselves live on `ListenTogetherStore` and are
/// attached once at the Now Playing root (2026-12-06, chen: 一起听
/// 点了也没反应 — a `.sheet` attached inside a `Menu` never presents
/// on iOS, so the button only flips the store's flags; see
/// NowPlayingView's root sheets next to the sound-effects sheet).
struct ListenTogetherMenuButton: View {
    @ObservedObject private var store = ListenTogetherStore.shared
    // 账号变化（切平台）时重算可见性；AccountStore 由主窗口全 app 提供。
    @EnvironmentObject private var account: AccountStore

    var body: some View {
        // 一起听只支持网易云（2026-12-06 附属全扫：chen 对私信的规则
        // 同样适用——其他平台不要加这个选项）。在房间里时例外：已进房
        // 再切平台，不能把唯一显示人数/退房的入口藏掉。
        if MusicProviderContext.shared.current == .netease || store.isInRoom {
            Button {
                store.requestOpen()
            } label: {
                if store.isInRoom {
                    Label("一起听（\(store.room?.users.count ?? 0) 人）", systemImage: "person.fill")
                } else {
                    Label("一起听", systemImage: "person.fill")
                }
            }
        }
    }
}
