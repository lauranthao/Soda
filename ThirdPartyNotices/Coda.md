# Coda (Wow-CaiCai/Coda) — 多平台登录与首页移植

[Wow-CaiCai/Coda](https://github.com/Wow-CaiCai/Coda)，GNU Affero General Public License, version 3（[LICENSE](../LICENSE)）。HAo Music 已按 AGPL-3.0 分发。

0.1.7 的五平台登录与各平台首页照 Coda 上游 0.1.3（commit 22bc58e）的逻辑移植，代码为 HAo Music 重写，不是复制粘贴：

- 网易 / QQ / 酷狗 / 汽水 / 波点扫码登录（`Core/Sources/QQ/QQMusicAdditionalLogin.swift`、`Core/Sources/Kugou/`、`Core/Sources/Qishui/`、`Core/Sources/Bodian/`）
- 账号管理：已保存账号列表、切换、添加、删除、导入导出、游客浏览（`Core/Storage/MusicAccountManager.swift`、`Features/Pages/MusicAccountsSection.swift`、`Features/Pages/PlatformLoginSheet.swift`）
- 当前平台分发：`Core/Storage/MusicProvider.swift`、`Core/API/MusicServiceCatalog.swift`、`Core/API/PlatformMusicAPI.swift`、`Features/Home/HomeDiscoveryModel.swift`、`Features/Home/HomeDiscoverySections.swift`、`Features/Home/QishuiHomeView.swift`
- 切换账号时清空歌单库/收藏、重置播放器（`Core/Storage/AccountStore.swift` 的 `changeProvider`、`PlayerService` 的 `resetForMusicAccountChange`）
- 各平台播放与歌词分发（`PlayerService` / `PlayerServiceIOS` 的酷狗/汽水/波点分支、`Core/Player/Unblock/CustomAudioSourceProvider.swift` 的酷狗映射）

Coda 的上游出处见其仓库；波点部分的上游另见 [Bodian.md](Bodian.md)。

差异：HAo Music 只移植首页 / 账号 / 登录 / 播放 / 歌词需要的语义，未移植搜索、专辑/歌手详情、评论、歌单编辑、云盘等；QQ 电台、汽水听歌模式等需登录的栏目在未登录时显示登录提示；网易现有栏目（雷达/地区热门/新碟/歌手）只保留在网易首页，不搬到其他平台。
