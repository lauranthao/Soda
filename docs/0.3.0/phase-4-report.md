# 0.3.0 阶段 4（音乐库）报告

## 概述

阶段 4 做三件事：① 本地逐曲播放次数存储（PlayCountStore）+ 智能歌单「播放次数」规则；② 删除语义回归复核 + 下载页/本地页加载态统一成骨架屏；③ 离线库 schema v1 复核（不升级）。

工作分支 `hao-music-0.3.0-deep`，基于 Phase 3 之后 HEAD 8aa64a6。只改文件，不提交——由父 agent 验、提交、推、跑 Bitrise。

## 改动清单

### 新增文件（2）

| 文件 | 内容 |
|---|---|
| `Sources/HAoMusic/Core/Storage/PlayCountStore.swift`（112 行） | 本地逐曲播放次数存储。见 § schema |
| `Tests/HAoMusicTests/PlayCountStoreTests.swift`（88 行） | 8 个新测试 |

### 修改文件（11）

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Core/Models/SmartPlaylist.swift` | 字段新增 `.playCount`（显示名「播放次数」，算子 `[.atLeast, .atMost]`，非文本字段）；算子新增 `.atLeast`（「至少」）、`.atMost`（「至多」）；规则摘要加 `"N 次"` 分支；候选新增必填 `let playCount: Int`；文件头注释的 v1 拒绝理由改写为 Phase 4 已有本地来源的说明；`number` 注释补「次数」 |
| `Sources/HAoMusic/Core/Storage/SmartPlaylistEvaluator.swift` | `.atLeast`/`.atMost` 求值（guard 字段必须是 `.playCount`，比 `candidate.playCount`）；`.playCount` 加进 contains/equals 的 return-false 列表和 withinLastDays 的字段分支 |
| `Sources/HAoMusic/Core/Storage/SmartPlaylistStore.swift` | 新增可注入 `playCountStore`（`init(fileURL:playCountStore: PlayCountStore? = nil)`，nil → shared；不用 shared 作默认值，避免 @MainActor 默认参数在调用点求值的隔离错——#74 教训）；`assembleCandidates` 三处来源（本地/下载/我喜欢）供数；`mergeRecents` 新最近播放候选供数、重建时保留旧 `playCount`；合并去重时保留 `playCount` |
| `Sources/HAoMusic/Features/Pages/SmartPlaylistEditor.swift` | 字段切换默认次数：`.duration` 或 `.playCount` → 5，否则 30；`textPlaceholder` 加 `.playCount`；值编辑器加 `playCount` 分支（Stepper「至少/至多 N 次」，1...100） |
| `Sources/HAoMusic/Core/Player/PlayerServiceIOS.swift` | `startPlaying` 里 `PlayCountStore.shared.recordPlayed(track)`，紧跟本地 `recordPlayed` 调用之后（见 § 挂接点） |
| `Sources/HAoMusic/Features/Pages/LibraryPages.swift` | RecentsView、CloudView 的裸 `ProgressView`（300pt 区）改 `SongRowsSkeleton(rows: 4)`；注释「shows the spinner」→「shows the skeleton」 |
| `Sources/HAoMusic/Features/Pages/DownloadedMusicView.swift` | 未就绪态的裸 `ProgressView` 改 `SongRowsSkeleton(rows: 4)` |
| `Tests/HAoMusicTests/SmartPlaylistEvaluatorTests.swift` | helper 加 `playCount` 参数；`duplicateA` 构造补 `playCount: 0`；新增 4 个测试 |
| `Tests/HAoMusicTests/SmartPlaylistModelTests.swift` | `testFieldOperators` 更新：字段数 6→7，playCount 算子 `[.atLeast, .atMost]`，删 v1 拒绝断言；新增 3 个测试 |
| `Tests/HAoMusicTests/SmartPlaylistStoreTests.swift` | 新增 2 个测试（可注入 store） |
| `HAoMusic.xcodeproj/project.pbxproj` | 两个新文件各四处接线（fileRef + buildFile + group children + sources build phase），ID 见 § 接线 |

### 未改动（有意）

- `LocalMusicView.swift`：无加载 spinner，无改动。
- `Core/Storage/OfflineStore.swift`：schema v1 复核通过，不升级，不改动。
- RecentsView 的榜单 tab（`PlayRecordItem.playCount`，平台榜单数据）：不动，只给智能歌单供数。

## Schema 与迁移（PlayCountStore）

- 位置：`ApplicationSupport/playlists/play-counts.json`（与 SmartPlaylistStore 的 `playlists.json` 同目录，复用 `HAoPaths.applicationSupport` + `DownloadFileProtection.prepareDirectory`/`protect` 的既有写法）。
- 结构：`Envelope{version: 1, records: [Record{trackID, count, lastPlayedAt}]}`；`currentVersion = 1`。
- 键：`Track.id`（全局唯一：网易正 id；QQ/酷狗/汽水/波点为平台句柄的稳定负哈希；本地导入为只向下递增的负 id，永不复用——见 Track.swift 注释与 `takeNextID`）。
- 迁移：无旧版本，不存在迁移。容错加载：文件缺失/损坏/未来版本 → 空 store（`count > 0` 过滤）；写盘 atomic，失败只打印（与 SmartPlaylistStore 同款处理）。
- 不剪枝：删除不清理记录。候选只来自现存曲目，孤儿记录无影响；下载删除后曲目仍可流播，计数必须保留；本地 id 永不复用，旧记录不会错挂到新歌。
- `lastPlayedAt` 一并记录，供 Phase 10 听歌统计中心用；Phase 4 的候选不消费它。
- 无记录数上限。

## 决策

### 挂接点：`PlayerServiceIOS.startPlaying`

每首歌开始播放都经过这里（手动点歌/自动切歌/恢复/重试），本地 `recordPlayed(track.id)` 调用就坐在这里。计数语义定为**每次开始播放记 1 次，与本地 `lastPlayed` 记录同一事件**，所以「播放次数」规则和「最近播放」规则对「播过」的理解一致。

排除过的候选：`beginPlaybackReporting`（只报平台曲目，跳过本地歌）；`finishPlaybackReporting(completed:)`（`completed=true` 只在自然播完——听了 95% 切歌就不算）；`HomeViewModel.notePlayed`（只首页歌单架、有鉴权 + QQ 守卫）。

已知缺口（有意不修，见 § 未验证/后续）：
- 单曲循环不计数：循环从 seek() 重启，不经过 startPlaying——本地最近播放记录有同样缺口。
- 解析失败仍计数：startPlaying 在解析之前就调 recordPlayed，今天本地 `recordPlayed` 同样如此；计数口径是「开始播放」，不是「播出声」。

### 删除语义回归（复核通过，无代码改动）

三路删除已分离，各自语义完整：

- 歌单删除：`PlaylistDetailView.deletePlaylist()` → `MusicAPI.deletePlaylist(id:)`（服务端）+ `account.refreshLibrary()`（快照随刷新丢掉）+ toast。
- 下载删除：`DownloadManager.deleteLocalAudio` → `cancelJobs(deletingTracks:)` → `store.removeDownloads`（只删文件；提示「歌曲仍会保留在歌单中」）。
- 本地删除：`LocalMusicStore.delete(ids:)`（文件 + 索引 + recentRecords）+ `movePlaybackOffDeletedTracks`（@MainActor 自由函数，已正确）+ 提示「文件会从手机上删除」。
- 智能歌单删除：`SmartPlaylistStore.deletePlaylist`（只删规则；对话框「只删除这条规则，不会删除任何歌曲」）。
- `LocalMusicStore.delete` 同时清理 recent.json；`takeNextID` 永不复用 id，所以 PlayCountStore 的旧记录不会错挂。

### 骨架屏

三处裸 spinner（各 300pt 内容区）改 `SongRowsSkeleton(rows: 4)`（Phase 1 的 DailySongsView 用 `rows: 8`；骨架行 68pt iOS / 56pt macOS，4 行 ≈ 275pt，贴合原 300pt 区）：RecentsView、CloudView、DownloadedMusicView 未就绪态。

保留的 ProgressView（不是裸 spinner）：加载更多脚注（LibraryPages:415、DownloadedMusicView:366，带文字）；每任务下载进度（DownloadedMusicView:369–372）。LocalMusicView 无加载态。

### 离线 schema v1（复核，不升级）

`OfflineAudioDatabase`：SQLite，`PRAGMA user_version=1`，`currentPayloadSchemaVersion = 1`，`assets` + `quarantined_assets` 两表。PlayCountStore 是独立 JSON 文件，与离线 schema 无交互。

## 逻辑地图（改动触到的上下文）

- 智能歌单规则：字段/算子/求值器/编辑器/候选组装/合并去重——全部 7 处分支点已逐个核对（全仓 grep `SmartPlaylistField`/`SmartPlaylistOperator`，视图层只用 `rule.summary`，无 switch 遗漏）。
- 最近播放：`mergeRecents` 供数 + 重建保留；RecentsView 榜单 tab 的平台 `playCount` 不动。
- 下载/本地列表：候选来源供数；删除语义见上。
- 离线缓存：无交互。
- 播放器：唯一新增调用在 `startPlaying`；`PlayerService` 是 @MainActor 类，`PlayCountStore.shared` 调用在隔离上下文内（与同位置的 `LocalMusicStore.shared.recordPlayed` 同款）。

## 测试（新增 17，预期总数 257）

| 文件 | 新增 | 内容 |
|---|---|---|
| `PlayCountStoreTests.swift`（新） | 8 | 未知曲目 0 次；重复记数 1→2；分曲目独立；`lastPlayedAt` 随每次播放更新；同文件重建实例后计数仍在（模拟重启）；缺失文件 → 空；损坏文件 → 空；未来版本 → 空 |
| `SmartPlaylistEvaluatorTests.swift` | 4 | atLeast 边界（正好 N 次算满足、N-1 不满足、0 次不满足）；atMost 边界（正好 N 次满足、N+1 不满足、0 次满足）；算子错配字段永不匹配（文本字段用 atLeast、count 字段用 withinLastDays）；与其它规则组合（AND） |
| `SmartPlaylistModelTests.swift` | 3 | playCount 规则有效性（0 次/缺失无效——「至少 0 次」会匹配全部）；摘要 `"播放次数至少5 次"`；容错解码（playCount 规则正常解码；文本算子配 count 字段重置为 `.atLeast` 且无效） |
| `SmartPlaylistStoreTests.swift` | 2 | 候选带真实计数（记 2 次 → 候选 playCount 2 → atLeast-2 规则命中）；refresh 后从 store 重建计数（再记 1 次 → refresh → 候选 2） |

铁律遵守：全部新调用先 grep 到真实声明再写；`HAoTestSupport.track(id:name:)` 按声明传参（`id` 必填）；无浮点数组 accuracy 断言；XCTAssert* 里无 await（grep `XC[A-Za-z]*([^)]*await` 为 0）；新测试类 `@MainActor`（与被测 store 一致）。

### 接线（pbxproj，四处 × 2）

- PlayCountStore.swift：fileRef `D93EBA07FE9C4C3D90FB6959`，buildFile `D72AC474B1614EDBBF2E0FE2`（Storage 组 + app sources phase）。
- PlayCountStoreTests.swift：fileRef `7DDF16A40F214D459F10460B`，buildFile `69D15DF5820A436894379881`（HAoMusicTests 组 + test sources phase）。
- 验证：每个 fileRef 出现 3 次、每个 buildFile 出现 2 次，与 LyricsTests/SmartPlaylistStore 的既有模式一致。

## 本地验证（已做）

- `swiftc -parse`：12 个改动文件全过。
- 最小桩 typecheck（Linux Swift 6.2）：真实 `SmartPlaylist.swift` + `SmartPlaylistEvaluator.swift` + `PlayCountStore.swift` + 构造验证文件（memberwise init 接受 `playCount:` 标签、求值器调用、store 调用）——全过。唯一插曲：桩里 `String(localized:)` 需补一个同名初始化器（Linux 工具链没有该 API，属平台差异，原文件本来就用它）；以及非隔离函数调 @MainActor 初始化器会报错——这正是 Phase 4 代码里用 `@MainActor` 测试类和 `?? .shared` 写法的原因，生产调用点（@MainActor 的 `PlayerService.startPlaying`、`SmartPlaylistStore.init`）均在隔离上下文内。
- 全仓 grep：全部 9 处 `SmartPlaylistCandidate(` 构造都传 `playCount`；无遗漏的字段/算子 switch；三处裸 spinner 已清零（剩余 ProgressView 全是带文字脚注或下载进度）。

## 未验证项

- **Bitrise primary（下一次 #88）**：预期 **257/257**。本地 `swiftc -parse` 看不到类型错；真正的门是 Bitrise。重点看：新测试文件是否真的跑了（日志里的测试总数必须等于 257，#79 的教训）；SwiftUI 文件（编辑器、骨架屏三处）只在 Bitrise 编译。
- **真机验证清单**（chen 手机，Phase 4）：
  1. 智能歌单新建规则选「播放次数」，算子「至少/至多」+ Stepper 次数，保存后匹配结果与实际播放次数一致（播一首歌 3 次，「至少 3 次」命中，「至少 4 次」不命中）。
  2. 播歌后退回智能歌单页，计数实时更新（`refresh()` 在页面出现时跑）。
  3. 杀掉 app 重进，播放次数仍在（play-counts.json 持久化）。
  4. 智能歌单「播放次数」规则在浅色/深色下显示正常；编辑器 Stepper 标签「至少 N 次」无截断。
  5. 最近播放页、云盘页、下载页首次加载出现骨架行而非转圈；加载更多脚注仍正常。
  6. 删除一首已下载的歌：文件删掉，歌单里仍在；再播它（流播），计数继续累加。
  7. 删除一首本地歌：文件 + 索引 + 最近记录都删掉；智能歌单里不再出现。

## 已知缺口 / 后续腿（不属于本阶段）

- **macOS 播放计数**：macOS `PlayerService.startPlaying` 没有 `recordPlayed` 调用（本地最近播放也一样），本阶段只接 iOS。macOS 腿与 `PlayerService.swift:929、:958` 的 `qishuiFeedState!` 同批处理。
- **单曲循环不计数**：见 § 决策。修的话要动循环重启路径，超出本阶段范围。
- **解析失败仍计数**：同上；计数口径是「开始播放」。
- **Kugou 歌词翻译**：Phase 3 已确认无上游 tlyric 来源，不属于本阶段。
