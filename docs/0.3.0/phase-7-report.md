# 0.3.0 阶段 7（五个平台）报告

## 概述

阶段 7 做五件事：① B1 严格隔离的落点复核（修了 3 处漏洞）+ 下载解析改写为显式分平台分发；② QQ 收藏写门控复核（API 层根本没设门控，已修）+ 扫码登录续期链路核对；③ 酷狗/汽水强制解包全仓复核（`raw!` 改掉、4 处 `.url!` 改掉、其余逐处证安全）+ 酷狗下载移植分析（只分析，不决定）；④ 汽水/波点榜单逐格核对（12 格，11 格已在，1 格真实缺失已补）+ 0.2.0 目录错行订正；⑤ 波点最近播放合成时间戳清除（端点无真实时间，改传 nil、UI 不再显示假时间）。

工作分支 `hao-music-0.3.0-deep`，基于阶段 6 之后 HEAD 9fe7ca1。五腿各在独立 clone 里做（`HAoMusic2-p7a-b1-download` / `p7b-qq` / `p7c-kugou` / `p7d-charts` / `p7e-bodian-recent`），由协调人逐条验过（关键断言独立重查、残留 grep、括号平衡、pbxproj 接线计数、声明逐个 grep）再合进主 clone；协调人另有两处跟进提交（B 腿 `followQQArtist` 补门控一行、A 腿酷狗/波点下载步暂缓）。只改文件，由父 agent 验、提交、推、跑 Bitrise。酷狗下载分析全文见 `docs/0.3.0/phase-7c-kugou-download-analysis.md`。

## 适用 standing rules（动手前复述）

- **回退链严格隔离**：各平台只用自己真实数据，绝不跨平台回退、绝不用别平台数据补本平台缺口；播不了就按既定链路回落，不编数据、不伪造结果，没端点的平台继续返回空。解锁 race 不算跨平台回退（见 § 决策：它只跑用户自己导入的自定义源）。
- **第一首能播的源立即播**：下载解析改写后仍是本平台步 → 解锁 race → 不可用的顺序，不把全部源问一遍；解析失败就下一个，不为找更高音质拖慢播放。
- **先想逻辑再动手**：上下文清单（五平台各自的登录态、解析链、榜单、最近播放、FM、下载、智能歌单）与同类位置核对见 § 逻辑地图；同款强制解包三文件全扫，不只修报出来的第一处。
- **慢可以，全部做完是底线**：P2 也要修完再报完成；但"需 chen 定"的两项（酷狗下载移植、QQ 扫码登录持久性真机结论）不属于可修项，单独列出、带推荐交回，不擅自做决定。A 腿的酷狗/波点下载步因此被协调人暂缓（见 § 决策）。
- **验过才算做完**：本地 swiftc -parse 只能查部分文件，类型错/隔离错/可用性错只有 Bitrise 能验；新测试文件建完必须接进 pbxproj，否则测试数好看但新测试一个没跑——以 Bitrise 日志里的测试总数为准；XCTAssert 里不许写 await；新文件里用到的每个类型必须先 grep 仓库确认真实名字/写法；协调人新写的调用必须逐个 grep 真声明再提交。
- **不许抄任何 key/secret**，不许把密钥写进代码、日志或报告；涉及真实接口行为的改动，失败时返回空或走既定回落，不许编假数据顶上去。
- **不要发任何问题卡片或决策组件给 chen**；拿不准的选择带推荐回来问父 agent（见 § 开放选择 + 推荐）。

## 改动清单

### 新增文件（7）

| 文件 | 内容 |
|---|---|
| `Tests/HAoMusicTests/DownloadIsolationTests.swift`（120 行） | A 腿 13 个新测试：路由表 10 个 + 时长一致性 3 个 |
| `Tests/HAoMusicTests/QQCollectionWriteGateTests.swift`（325 行） | B 腿 22 个新测试：门控谓词 8 个 + 续期时序 9 个 + API 层门控 5 个 |
| `Tests/HAoMusicTests/QishuiDecisionDiagnosticTests.swift`（67 行） | C 腿 7 个新测试：`decisionDiagnostic` 四个分支全覆盖 |
| `Tests/HAoMusicTests/ChartWiringTests.swift`（129 行） | D 腿 9 个新测试：目录端点精确值、五平台 supports、`.playRanking` 真缺失、五平台 exploreCategories、home slot 精确值、负 ID 保序 |
| `Tests/HAoMusicTests/BodianRecentPlaysTests.swift`（67 行） | E 腿 4 个新测试：无时间条目不匹配 7 天规则、仍进候选池、不覆盖已知时间、有时间路径回归 |
| `docs/0.3.0/phase-7c-kugou-download-analysis.md`（136 行） | C 腿酷狗下载移植分析全文 |
| `docs/0.3.0/phase-7-report.md`（本文件） | 阶段 7 总报告 |

### 修改文件（15）

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Core/API/MusicAPI.swift` | A 腿：`songPlaybackDownloadResource` 改写为显式分平台分发（新增 `ownPlatformDownload(for:)` 路由表 + `OwnPlatformDownload` 枚举 + `ownPlatformDownloadResource` + `downloadDurationAgrees`）；任意平台步的断网错误现都直接抛出（旧代码只覆盖网易步）；`songDownloadResource`（无调用方）与 `songDownloadURL` 加隔离/正 id 门；`fmTrash(id:)` 加 `id > 0` guard。协调人跟进：酷狗/波点下载步暂缓（见 § 决策） |
| `Sources/HAoMusic/Core/API/PlatformMusicAPI.swift` | B 腿跟进（协调人）：`followQQArtist` 补 `requireQQCollectionWrites()` 一行，与另 6 个 QQ 写入口一致；E 腿：波点最近播放分支删掉 `now - offset` 合成，改传 `playedAt: nil` |
| `Sources/HAoMusic/Core/Models/Track.swift` | A 腿：`isNetEaseResolvable` 加固，5 个句柄字段全查（旧代码只查 `qqMid`；持久化 JSON 可带 `kugouHash`/`qishuiTrackID`/`bodianMusicID` 而不带 `platformSong`） |
| `Sources/HAoMusic/Core/Player/PlayerService.swift`（macOS） | A 腿：`resolveSource` 里 `preferredSongURL` 加 `!officialFailed + isNetEaseResolvable` 门（原先无条件调用，别平台曲目 id 直送网易端点）；`fmTrash` 加 `isNetEaseResolvable` 门（外来曲目静默跳过） |
| `Sources/HAoMusic/Core/Player/PlayerServiceIOS.swift` | A 腿：`fmTrash` 加 `isNetEaseResolvable` 门（同上） |
| `Sources/HAoMusic/Core/Sources/QQ/QQMusicAPI.swift` | B 腿：新增 `collectionWriteCredential()`（internal seam），强制 `supportsCollectionWrites`，失败在任何网络调用前抛准确文案；8 个写方法（like、建/删/改名/改曲目歌单、收藏歌单/专辑、关注歌手）全部改用它；读操作 15 处仍用旧方法，不受影响 |
| `Sources/HAoMusic/Features/SidebarView.swift` | B 腿：右键菜单"删除歌单/取消收藏"不再用 `try?` 静默吞错，改成 do/catch + Toast |
| `Sources/HAoMusic/Core/Sources/Qishui/QishuiPassportSession.swift` | C 腿：`decisionDiagnostic :328` 的 `raw!` 改成 `if let` 安全写法 |
| `Sources/HAoMusic/Core/Sources/Kugou/KugouMusicAPI.swift` | C 腿：4 处 `.url!` 改 `guard let`（`songURLWebOnce :1735`、`songURLOnce :1770`、歌词搜索 `:1848`、歌词下载 `:1862`），返回与函数内既有失败返回一致的 `(nil, 0, -1, nil)` / `continue` |
| `Sources/HAoMusic/Core/Sources/Kugou/KugouPlaybackLog.swift` | C 腿：`compress` 加空输入守卫（空 `Data` 的 `baseAddress!` 会崩；仓库内两处调用均可证明非空，无行为变化，属纵深防线） |
| `Sources/HAoMusic/Core/Sources/Bodian/BodianCatalog.swift` | E 腿：`recentPlays` 只改注释（函数本身只返回 `[ProviderSong]`，时间不流经此处） |
| `Sources/HAoMusic/Core/Storage/SmartPlaylistStore.swift` | E 腿：`mergeRecents` 删掉 `play.playedAt ?? Date()`——无时间条目保持 `lastPlayedAt: nil`，不覆盖已有真实播放时间；无时间歌曲仍进候选池 |
| `Sources/HAoMusic/Features/Explore/ExploreView.swift:562` | D 腿：汽水 `exploreCategories` 加 `"排行榜"`（加载器与渲染早已通用） |
| `docs/0.2.0/five-platform-regression.md` | D 腿：§1"排行榜"行改为 ✓✓✓✓✓（引 `.toplists`），新增独立"听歌排行（个人）"行，§3 第 4 条删"无排行榜"，文末加订正说明 |
| `HAoMusic.xcodeproj/project.pbxproj` | 5 个新测试文件接线（每文件 FileReference 3 次、BuildFile 2 次，逐个 ID 核对；C 腿合并时与 D 腿冲突，四处 hunk 手工合并，两边条目全保留） |

### 未改动（有意）

- `MusicServiceCatalog` 下载行未改：酷狗 `"downloadResource / v5/url"` 幻影条目仍在，等 chen 定做还是不支持后再改（见 § 开放选择）。
- `docs/0.2.0/chen-test-notes.md` 与 `phase-10-report.md` 里"汽水/波点没有排行榜"的旧话未动：前者是 chen 的话，后者是历史报告（见 § 开放选择）。
- 波点无独立 `isBodianChart` helper（两处内联 `reference.isChart == true`）：与汽水不对称但行为一致，未动。
- B 腿三个观察（`renewCredential` 非 force 路径要求 `credentialExpiry` 非 nil；`renewedCredential` 在续期返回相同 key 时抛 `.expired`；`fetchQRCode()` 开头清空内存 cookies 但 `isLoggedIn` 仍 true）：缺真机/服务器证据，未动（见 § 开放选择）。
- 酷狗 `downloadResource` 未移植；汽水下载仍不支持（C 级维持不变）；QQ 评论写未动（C 不支持，不补）。
- §9.3 的 15 条引擎不变量未碰；`settings.volume` 死键、播放器音量未动。

## 决策

### 解锁 race 不算跨平台回退（A 腿判断，协调人复核通过）

实证：`UnblockService.orderedSources`（`UnblockService.swift:44-49`）只返回用户自己导入的自定义源（`CustomAudioSourceProvider`），注释明言"User-imported custom sources are the only unlock path now"。自定义源是用户自己的导入、按歌名搜索，不是另一平台的官方数据；它在曲目自有平台无地址后运行，与播放链同一 race、同一源、同一超时。因此它不是跨平台回退。quality 标签仍只按实际拿到的数据标（解锁源一律 standard 保守档）。

### 酷狗/波点下载步暂缓（协调人决定，A 腿原实现已合入后由跟进提交撤下）

A 腿把下载解析改写为显式分平台分发时，顺带给酷狗（自有 playback 流作 provisional 资源）与波点（自有 `audioUrl` 流 + `previewOnly` + 时长一致性检查）各加了一个下载步。协调人验过后决定暂缓两步、恢复到下载不可用（行为与本阶段前一致），路由表与 `downloadDurationAgrees` 保留，理由：

- **酷狗**：任务书明文规定酷狗下载移植是"需 chen 定"的项、"不要自己决定做还是不做"。A 腿的步在功能上就是做了这件事（C 腿的分析描述的移植方案与该步逐项一致：复用 v5/url 取地址、分发器加酷狗分支、复用 `provisionalDownloadResource`）。且 C 腿指出的前置条件没满足：酷狗代码全文无试听字段读取（grep `trial/freeTrial/试听` 零命中），`KugouMusicAPI.playback` 全程无试听处理，`SongURLResult` 不带时长——VIP 歌被当成试听片段返回时，会被存成"已下载"的完整歌。这是真实的坏数据风险，不是理论风险。
- **波点**：试听防护是到位的（`checkRight` status 3 → `previewOnly` + 时长检查），但波点下载是审计 C 级（不支持），新增一个下载能力超出本阶段"按裁决调整"的范围（"只做这些，不扩范围"）。与酷狗同类改动区别对待没有道理，故一并暂缓。
- **实现没丢**：两步的完整实现保留在 A 腿 clone（`HAoMusic2-p7a-b1-download`，提交 `797325a`）里，chen 一点头就能一步恢复；`MusicAPI.swift` 的注释写明了暂缓原因与恢复路径。暂缓不产生新决定——行为保持本阶段前的原样，决定权仍在 chen 手里。

### QQ 收藏写门控：API 层根本没设门控（B 腿发现的真漏洞）

8 个收藏写方法全走 `collectionCredential()`（只查 `isLoggedIn + collectionCredential != nil`），不查 `canRenewCredential`。Cookie 导入登录只要粘贴的 Cookie 里带 `musickey/qqmusic_key/qm_keyst` 之一，就会生成 `collectionCredential`，于是 8 个写操作都会真的发网络请求去写——与"cookie 导入登录永远不可写"的政策相悖。修法是 API 层新增 `collectionWriteCredential()` 兜底 + 上层 6 个入口本来就有的 `requireQQCollectionWrites()`；协调人另补了第 7 个入口 `followQQArtist` 的上层一行（API 层已能挡，这行只是把门控放到同一层，行为不变）。

### 榜单：0.2.0 目录那行是错的，不是代码缺失（D 腿定性）

目录"排行榜"一行引用的 feature key 是 `.playRanking`（个人听歌排行），不是排行榜（`.toplists`）。`.toplists` 五平台全有，汽水/波点的方法与分发器自 0.1.7（提交 `1000525`）即存在。逐格核对 12 格，11 格已在且一致，1 格真实缺失已补（汽水发现页"排行榜"分类）。另注：chen 定的排行榜布局是"竖排榜单行、每行一个榜带前三首歌预览"，当前 0.3.0 首页是全平台共用的横向榜单卡片、每卡 10 行（Phase 1 已定的设计，本腿没改它——改它是跨五平台的设计腿）；汽水 `chartEntries` 全量取前 10，波点 `chartTopSongs` 实时取 10、失败兜底 bangNew 预览 5 首，10 / 5 都 ≥ 3，满足布局要求，无需补。

### 波点最近播放：端点没有真实时间，走"标注、不编数据"（E 腿）

`playlist/history/page` 每行是完整 Song 对象，无 createTime / playTime / timestamp / addTime / listenTime 任一字段（Song 全部字段逐一核对过）；写入端点也不带时间戳；服务端内部必有时间（才能 newest-first + 500 上限）但没有任何接口暴露出来。分发器改传 `playedAt: nil`（`RecentPlay.playedAt` 本来就是 `Date?`，无需改类型）；UI 上 `LibraryPages.relativeTime(nil)` 返回 nil，行不显示时间文本；`SmartPlaylistStore.mergeRecents` 的 `?? Date()` 一并修掉，否则智能歌单"最近 N 天播放过"会把全部波点最近播放都算成刚播过。求值器 `guard let date else { return false }`（"unknown is not recent"）是既定语义，本阶段未改。

### 酷狗下载：推荐做（C 腿，见分析全文）

按钮已摆在那里（`TrackDownloadButton` 无平台门控，`supportsDownloads` 全仓零调用方；歌单"下载全部"也不分平台），两种选择都要动代码：做——兑现目录承诺、消灭必败按钮，代价一条新腿 + 真机验证 VIP/试听/续传；不做——零回归风险，但须同时改目录酷狗栏为 nil **并**藏起行内按钮与歌单批量两个入口（只改目录不藏按钮，必败按钮原地保留），还要更正回归报告措辞。C 腿推荐做。唯一不确定项：移植前须对真实 v5/url 响应查清试听以何种字段出现。

## 逻辑地图（改动触到的上下文）

- **播放链**：iOS `resolveAndLoad` 全程、macOS `resolveSource` 全程、预解析 `preresolveOfficialURL`、预取 `QueuePrefetcher.resolveSongURL`、歌词三段回落、FM（`fetchFMTracks`/`fmTrash`）、队列解析 `resolveOnline`。
- **下载链**：`DownloadManager` 唯一调用方（经默认 Resolver）、`songPlaybackDownloadResource` 三段旧链、`provisionalDownloadResource` / `unlockDownloadResource` / `downloadResource` builder、`TrackDownloadButton`（无门控）、歌单"下载全部"（`PlaylistContent.canDownloadAll`）、`DownloadResumeTests` 回归面。
- **QQ 登录态**：cookie 导入（`importCookies`，无续期材料）vs App 扫码（`poll`→`completeOAuth` 存 `openid/unionid/refresh_token/refresh_key/musickeyCreateTime/keyExpiresIn`，续期材料齐全）vs 微信扫码（`wxuin` + `refresh_key`，同样可写）；续期链路三常量（6h 提前量、播放中 10 分钟检查、5 分钟重试）+ `nextRenewalCheckDelay`（到期前 6h、上限 3600s、下限 60s、不可续期返回 nil 结束循环）+ 启动时 `refreshCredentialIfNeeded` + 播放中 `refreshCredentialForPlayback` + 写操作过期重试。
- **榜单链**：`PlatformMusicAPI` 分发（topLists/playlistDetail/toplistPreviewTracks/isQishuiChart/chart 注册）、`MusicAPI` 入口路由、`MusicServiceCatalog`（`.toplists`/`.toplistSongs`/`.playRanking` 三行）、`BodianCatalog`（charts/chartTopSongs/chartSongs/homeSections）、`QishuiMusicAPI`（charts/chartEntries/knownCharts）、`HomeView`/`QishuiHomeView`/`HomeViewModel.load` 与 `loadToplistTracks`、`HomeDiscoveryModel`/`HomeDiscoverySections`/`HomeDiscoverySlot`、`ExploreViewModel` 刷新分支 + `ExploreView` 渲染 + `ToplistsView` + `CarPlayContentStore:186`。
- **最近播放**：读取（`BodianCatalog.recentPlays`）、写入（`CloudHistoryReporter` → `appendRecentPlay`）、上报（`PlaybackHistoryReporter.scheduleReconciliation`，nil 正确处理）、UI 显示（`LibraryPages.relativeTime` + `TrackRow.trailingText`、首页 `RecentPlaysShelf` 本来就不显示时间）、排序（`HomeViewModel.loadRecents`、`LibraryPages.load`、`IOSLibraryView` 均不排序）、智能歌单（`SmartPlaylistStore.mergeRecents` + `SmartPlaylistEvaluator.withinLastDays`）、本地历史（`LocalMusicStore`/`PlayCountStore`，真实本地时间，不动）。
- **同类位置核对**：`MusicAPI.lyric/album/artist/playlistDetail/songDetails/personalFM/similarSongs` 均有 current 分发或 `id > 0` 内部 guard；`PlatformMusicAPI.songURLs` 各分支 guard 自家句柄（酷狗空 hash→missingHash、汽水空 trackID→抛、波点空 reference→抛、QQ 空 mid→抛），`song(id)` 强制 source==当前 provider；`QueuePrefetcher` 已有门；QQ 读操作 15 处仍用 `collectionCredential()`，不受 B 腿改动影响；网易/酷狗/汽水最近播放均用真实时间（酷狗读行 `ot`、`time <= 0` 跳过；汽水读 `play_start_timestamp`，非法跳过），QQ 无最近播放端点。

## 测试（新增 59，预期总数 335）

| 文件 | 新增 | 内容 |
|---|---|---|
| `DownloadIsolationTests.swift`（新） | 13 | 路由表 10 个（五平台 + 正 id 外来曲目 + 本地 + 解码残留句柄三例）与时长一致性 3 个；纯模型测试，无网络 |
| `TrackIdentityTests.swift` | +4 | JSON 解码的酷狗/汽水/波点句柄（无 platformSong、正 id）→ 不可解析；无句柄对照 → 可解析 |
| `QQCollectionWriteGateTests.swift`（新） | 22 | 门控谓词 8 个（扫码可写、cookie 导入有 key 但不可写、cookie 导入无 key、未登录、登出清门控、微信扫码可写、仅 `refresh_key` 可续期、空 `refresh_token` 不算续期材料）、续期时序 9 个（expiry 解析、三常量值、远期封顶 3600s、临期下限 60s、6h 提前量、无 age 默认 3600s、cookie 导入/未登录返回 nil）、API 层门控 5 个（seam 直验、点赞拒、8 写全拒无网络、未登录点赞报文、无 key 导入仍报准确文案） |
| `QishuiDecisionDiagnosticTests.swift`（新） | 7 | `decisionDiagnostic` 四个分支：字符串官方 URL、字符串非官方 URL、对象 URL、缺失 `url`，另数字 42、数组、`NSNull` 各一 |
| `ChartWiringTests.swift`（新） | 9 | 目录端点精确值（`.toplists`/`.toplistSongs` 五平台）、`supports(.toplists)` 五平台全 true、`.playRanking` 汽水/波点确为 nil 而其余三平台有、`exploreCategories` 五平台都含"排行榜"、汽水/波点 home slot 精确值 + 榜单不在 slot 内、`HomeDiscoverySlot.bodian` 类型映射 3/4/5/10/11 与未知类型 nil、`orderedToplists` 对负 ID 保持原序 |
| `BodianRecentPlaysTests.swift`（新） | 4 | 无时间条目不匹配 7 天规则但仍进候选池且 `lastPlayedAt == nil`、无时间条目仍可被标题规则匹配、后到的无时间合并不覆盖已知播放时间、有时间路径回归守卫 |

铁律遵守：新调用先 grep 到真实声明再写（`KugouMusicAPI.playback(song:quality:)` :1443、`BodianMusicAPI.playback(_:quality:)` :543、`ProviderSongSource.name`、`SongURLResult.url/.quality`、`PlaybackResource.url/.durationMS/.quality`、`SmartPlaylistStore(fileURL:)`/`applyRecents`/`matches`/`candidates`、`HAoTestSupport.track/tempDirectory/remove`、`MusicServiceCatalog.mappings[.toplists]?.endpoint(for:)`、`HomeViewModel.orderedToplists` 均已核对）；`XCTAssert*` 里无 await（全仓 grep `XC[A-Za-z]*([^)]*await` 为 0）；无浮点数组断言；新测试类按需标 `@MainActor`（ChartWiringTests 触 @MainActor 类型，其余纯函数测试不需要）。

### 接线（pbxproj，5 文件 × 1）

- ChartWiringTests：fileRef `7025517E53B5F2B5E4985241`（3 次）、buildFile `2B3860D211E3E2EB4724731B`（2 次）。
- QQCollectionWriteGateTests：fileRef `C4D8A73B6DAD32C1D96A78E5`（3 次）、buildFile `39558470540545D0089838E9`（2 次）。
- BodianRecentPlaysTests：fileRef `21FD4A2AA83C40F49E35863410EC6A68`（3 次）、buildFile `8984E1BC221E4D53AB0789605A02060D`（2 次）。
- QishuiDecisionDiagnosticTests：fileRef `E4A67419D8E0D7CC9EB1FB45`（3 次）、buildFile `42C6827D27F0DB8A21D92948`（2 次）。
- DownloadIsolationTests：fileRef `8DAA9C2709EF8D03D37A6C1F`（3 次）、buildFile `8BA8757C1E35E29C5BBC00B3`（2 次）。

## 本地验证（已做）

- **本机 Swift 工具链不全**：B 腿对 4 个改动文件跑过 `swiftc -parse` 全过；E 腿用 `~/workspace/.swift-toolchain/swift-6.2` 对 4 个文件跑过 parse 全过；A/C 腿的 VM 上无 `swiftc`（`which` 与全盘查找均无结果）。本地 parse 本来就查不出类型错/隔离错/可用性错，真正的门是 Bitrise，见 § 未验证项。
- 替代验证（协调人独立做过）：
  - B1：`Track` 解码器逐行核对（`:135-138` 句柄独立读 + platformSong 兜底，旧谓词漏洞属实）；macOS `resolveSource` 的 `var data: SongURLData?` 结构确认门为假时 data 保持 nil、走既有后备链；`.fmFeedback` 目录值逐字核对（netease `fmTrash`，QQ/酷狗 nil）。
  - 下载：`UnblockService.orderedSources`（:44-49）只返回用户自定义源，注释 :42 佐证；`SongURLResult` 无时长字段、`KugouMusicAPI.playback` 全程无试听处理（grep `trial/preview/试听` 零命中），酷狗试听风险属实；`BodianMusicAPI.playback` 的 `previewOnly`（:552）与 `PlaybackResource.durationMS`（:530）真实存在。
  - QQ 门控：`collectionWriteUnsupportedMessage` 常量真实存在（`QQMusicAuth.swift:570`，文案逐字一致）；8 处调用点逐个在 diff 里确认；读操作 15 处未动。
  - 强制解包：`:2420` 的 `query["mid"/"dfid"/"clienttime"]!` 现场确认字面字典已设三键、中间无删除路径；三文件已无 `.url!` 残留；`(nil, 0, -1, nil)` 与两函数内既有非 200 返回逐字一致。
  - 榜单：端点值与 `MusicServiceCatalog.swift:42/:58/:59` 逐字一致；homeDiscoverySlots 精确值与 :97-100 一致；Explore 加载器 :190 与渲染 :263 已确认通用。
  - 最近播放：`RecentPlay.playedAt: Date?`（`Models.swift:473`）；`relativeTime(nil)` 返回 nil（`LibraryPages.swift:220-223`）；求值器 `guard let date else { return false }`（`SmartPlaylistEvaluator.swift:56`）。
  - 括号平衡：全部新测试文件与 `MusicAPI.swift` 改后花括号/方括号/圆括号差值均为 0。
  - pbxproj：五文件 FileReference 各出现 1 次（path 行）、FileRef ID 各 3 次、BuildFile ID 各 2 次，无重复无丢失；C 腿合并冲突四处 hunk 手工合后逐个 ID 重数。
  - 全仓 diff 抽查：`git diff 9fe7ca1..HEAD --stat` 22 文件 +1174/−67；每腿 diff 与汇报一致，无顺手改动。

## 未验证项

- **Bitrise primary（下一次构建）**：预期 **335/335**（276 + 59）。重点看：新测试文件是否真的跑了（日志里的测试总数必须等于 335，#79 的教训）；SwiftUI 文件与平台 API 文件只在 Bitrise 编译；macOS 分支（`PlayerService.swift` 的门）iOS 构建不编译。
- **真机验证清单**（chen 手机，Phase 7）：
  1. QQ：App 扫码登录重启后是否仍在、musickey 是否按 6h 提前量自动续期、续期失败是否只影响写操作不影响播放；cookie 导入点赞/建歌单/关注是否确实弹准确提示；扫码登录点赞/加歌单/建歌单真机是否成功。
  2. 下载：酷狗/波点曲目仍不可下载（暂缓后的行为）；汽水仍不可下载；FM 外来曲目不再弹"标记不喜欢失败"假报错；macOS 播放回归（无 macOS 真机可验）。
  3. 榜单：汽水/波点榜单是否真实出现在首页（行是否存在、顺序、封面是否正常）；榜单内容是否真实（前 10 首、排名升降、点榜单进详情是否播对）；汽水发现页"排行榜"分类是否真实出现、点进去是否出榜单；波点 22 个榜全量横滑是否可接受。
  4. 最近播放：波点登录后，最近播放页不再显示假时间（行无时间文本）、顺序仍是最新在前；智能歌单"最近 N 天播放过"不再把波点歌全算进去。
  5. 酷狗/汽水/波点播放回归（B1 加固与 fmTrash 门控未改变正常路径，仍需真机确认）。

## 已知缺口 / 后续腿（不属于本阶段）

- **酷狗下载**：等 chen 定（见 § 开放选择）。实现已在 A 腿 clone 里，一步可恢复。
- **波点下载**：等 chen 定（同上）。
- **QQ 三个观察**：见 § 开放选择，等真机证据。
- **D 腿两个事项**：见 § 开放选择。
- **网格骨架 375pt 溢出约 5pt**（Phase 5 遗留）：未动。

## 开放选择 + 推荐（交父 agent 定，不发问题卡片）

1. **酷狗下载做还是明确不支持**：推荐做（见 § 决策；C 腿分析全文在 `phase-7c-kugou-download-analysis.md`）。若 chen 选做：恢复 A 腿实现（`HAoMusic2-p7a-b1-download` 提交 `797325a` 的酷狗分支）+ 移植前对真实 v5/url 响应查清试听字段（唯一不确定项）；若选不做：改目录酷狗栏为 nil + 藏起行内按钮与歌单批量两个入口 + 更正回归报告措辞，三件事须同时做。
2. **波点下载做还是不支持**：推荐做——试听防护已到位（`previewOnly` + 时长检查），实现同样在 A 腿提交 `797325a` 里，一步可恢复；若不做，波点曲目的下载按钮同样无平台门控（`TrackDownloadButton` 不分平台，`supportsDownloads` 全仓零调用方），点下去必定失败——与酷狗同一问题，建议与第 1 项一起定按钮入口的收口方式。
3. **QQ 三个观察**（B 腿，未改）：① `renewCredential` 非 force 路径要求 `credentialExpiry` 非 nil，若 QQ 首次登录响应不带 `keyExpiresIn`，主动续期永不触发——要不要补默认值，需真机看首次登录响应里到底有没有这两个字段；② `renewedCredential` 在续期返回相同 key 时抛 `.expired`，若 QQ 续期本就可能原样返回 key 会误判——无服务器证据；③ `fetchQRCode()` 开头清空内存 cookies 但 `isLoggedIn` 仍 true，状态短暂不一致（写操作仍会被拒，安全）。推荐：三项都等 chen 手机证据再定，不无证据改。
4. **D 腿两个事项**：① `chen-test-notes.md` 与 `phase-10-report.md` 里仍写着"汽水/波点没有排行榜"——前者是 chen 的话、后者是历史报告，D 腿都没动。推荐：chen-test-notes 由父 agent 判断是否向 chen 求证后改；phase-10-report 保持原样、只在五平台回归表订正处留痕。② 波点无独立 `isBodianChart` helper（两处内联判断）——与汽水不对称但行为一致。推荐：不动，保持现状；如后续腿要统一再抽 helper。
