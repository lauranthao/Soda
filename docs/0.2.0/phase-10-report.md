# Phase 10 报告 — 最终验收发布

> 分支 `hao-music-0.2.0-deep`，基准 `246f5ba` → Phase 9 完成点 `e42573a` + 本阶段改动。
> 本阶段只做验收、版本统一与交付文档：**不做 UI 改动，不动任何业务代码，不合并，不发版**。
> 状态：**DONE（代码与构建）——Bitrise primary #66 SUCCESS（194/194）+ ipa #67 SUCCESS（测试 IPA 已出，包内版本实测 0.2.0 / 11，见 §10）**。真机项（五平台回归、性能体感、macOS 目视、CarPlay 真车）待 chen 手机验证（见 §12），不写成通过。

## 0. 结论

- **测试文件收齐**：16 个测试文件、**194 个测试**（187 个旧测试一个不少 + 本阶段新增 `NowPlayingMetadataTests.swift` 7 个）。计划点名的 5 个文件全部在盘；`LibraryRegressionTests.swift` 写不出——记 NOT STARTED 并说明原因（§2.2），不写假测试。
- **五平台回归**：代码层面逐项核对完毕，写成 `docs/0.2.0/five-platform-regression.md`；真机才能验的逐项标“待 chen 手机验证”。
- **iOS 16 兼容**：部署目标 16.0（6 个配置全是）；TextRenderer 类 iOS 18+ API **代码使用为 0**（3 处命中全是注释）；`MPNowPlayingSession`（iOS 16+）用法符合；iOS 17+ API 全部有 `@available` 门。两个缺口如实记录：`MACOSX_DEPLOYMENT_TARGET` 全仓未设、macOS 代码从未被 Bitrise 编译（§4）。
- **版本统一**：五处（pbxproj / Info.plist / docs/version.json / bitrise.yml 产物名 / README）+ README“当前版本”行，共六处，全部改到 **0.2.0 build 11**，逐处核对无一处旧值（§5）。build 号 11 的取法与两个待主 agent 确认的选择见 §13。
- **性能对比**：设备级指标 Phase 9 全部是“未测”，如实写“未测”，不编数；代码级审计数与测试钉死的契约逐项列出（§6）。
- **交付文档**：策划书 §16 的 12 项清单逐项标状态，见 §8 主表；chen 测试说明写成 `docs/0.2.0/chen-test-notes.md`（Phase 8 的 12 项 + Phase 9 的 5 项 + macOS 目视，一字未改原文搬运）。

## 1. 改动清单

### 1.1 新增文件（4 个）

| 文件 | 说明 |
|---|---|
| `Tests/HAoMusicTests/NowPlayingMetadataTests.swift` | 锁屏元数据真值测试，7 个（§2.1）。与 `NowPlayingRateTests` 同款写法：读 `NowPlayingManager.shared.publishedInfoCenter`（真机上 app 已 attach 会话，manager 发往会话自己的 center，不是 `MPNowPlayingInfoCenter.default()`） |
| `docs/0.2.0/phase-10-report.md` | 本报告 |
| `docs/0.2.0/five-platform-regression.md` | 五平台专项回归表（§3） |
| `docs/0.2.0/chen-test-notes.md` | 给 chen 的测试说明（§7 末 + §8） |

### 1.2 修改的文件（5 个）

| 文件 | 改动 |
|---|---|
| `HAoMusic.xcodeproj/project.pbxproj` | 新测试 4 处引用（FileReference + BuildFile + group children + Tests Sources phase，ID `00BD318F26F427BF7CE60C01` / `48162847E95858C306280CF1`，已验唯一）；版本 8 行：MARKETING_VERSION 4 处 → 0.2.0，CURRENT_PROJECT_VERSION 4 处 → 11 |
| `Sources/HAoMusic/Resources/Info.plist` | CFBundleShortVersionString 0.1.8 → 0.2.0；CFBundleVersion 10 → 11 |
| `docs/version.json` | `{"build":11,"ipa":"https://github.com/lauranthao/HAoMusic/releases/download/v0.2.0/HAoMusic.ipa","version":"0.2.0"}`（旧值 0.1.8 build 2 + v0.1.8 资产 URL） |
| `bitrise.yml` | `:141` 产物名 `HAoMusic-v0.1.8.zip` → `HAoMusic-v0.2.0.zip` |
| `README.md` | 徽章 `version-0.1.8` → `version-0.2.0`；顶部新增 0.2.0 build 11 更新日志条目（测试版，未发布）；“当前版本”行 `0.1.8 build 2` → `0.2.0 build 11（测试版，未发布）`。0.1.8 及更早的日志条目是历史，如数保留 |

### 1.3 未碰的文件（明确）

- 全部 `Sources/` 业务代码：本阶段不做 UI 改动、不动播放逻辑、不动五平台能力、不动缓存/下载/歌词/评论/均衡器/CarPlay/后台播放。
- `LXHostPreload` 里的 `version: '2.0.0'`：脚本宿主 API 版本，不是应用版本，留着（0.1.8 时已定）。
- `settings.volume` 死键：只评估不删除，等 chen 定（§13）。

## 2. 测试文件收齐

### 2.1 盘点：16 个测试文件，194 个测试

| 文件 | 测试数 | 来源 |
|---|---|---|
| AccountSwitchTests.swift | 15 | 基线 |
| AudioCacheKeyTests.swift | 12 | 基线 |
| AudioSpectrumUITests.swift | 10 | Phase 4 |
| DownloadResumeTests.swift | 13 | 基线 |
| ImageCachePerformanceTests.swift | 6 | Phase 9 |
| **NowPlayingMetadataTests.swift** | **7** | **Phase 10 新增** |
| NowPlayingRateTests.swift | 10 | 基线 |
| PlaybackSessionTests.swift | 27 | 基线 |
| SearchViewModelTests.swift | 11 | Phase 6 |
| SettingsTests.swift | 10 | Phase 7 |
| SleepTimerTests.swift | 8 | 基线 |
| SmartPlaylistEvaluatorTests.swift | 14 | Phase 5 |
| SmartPlaylistModelTests.swift | 7 | Phase 5 |
| SmartPlaylistStoreTests.swift | 7 | Phase 5 |
| UnblockFailureMemoryTests.swift | 12 | 基线 |
| UnblockMatchTests.swift | 25 | 基线 |
| **合计** | **194** | 187（Phase 9 已验）+ 7（本阶段） |

计划点名的 5 个文件逐个核实全部存在：`SmartPlaylistModelTests.swift`、`SmartPlaylistEvaluatorTests.swift`、`SmartPlaylistStoreTests.swift`、`AudioSpectrumUITests.swift`、`ImageCachePerformanceTests.swift`。187 个旧测试一个不删、不改、不坏（本阶段只新增文件，未动任何旧测试文件）。

### 2.2 `NowPlayingMetadataTests.swift`（DONE，7 个新测试）

- **可写的原因**：`NowPlayingRateTests` 的 pattern 已存在（`@MainActor` 类 + `NowPlayingManager.shared` + `publishedInfoCenter` 测试用 accessor）；`updateMetadata` 发布标题/歌手/专辑/时长/已播 0/速率/音频类型 + 播放状态，全部是纯逻辑可断言的。
- **7 个测试**：元数据四项（标题/歌手/专辑/时长）、已播从 0 起、媒体类型为 audio、速率 0 → paused、速率 1 → playing、`updateElapsed` 保留元数据只改进度与速率、`clear()` 清空信息且状态为 stopped。
- **防坑**：`Track(localID:...)` 的 album 无封面 URL，`updateMetadata` 发布后即返回，不触发封面抓取、不联网；`setUp`/`tearDown` 各调一次 `clear()`（与 RateTests 同款）；**`XCTAssert.*await` 为 0**（先取值再断言，Phase 2 #17 / Phase 9 #64 的教训）；本地 `swiftc -parse` 通过。类型/隔离/可用性只有 Bitrise #66 能验。

### 2.3 `LibraryRegressionTests.swift`（NOT STARTED，写不出，有原因）

- 8 个音乐库入口是 `IOSLibraryView` 里的 SwiftUI 视图接线（sections + quick cells）；`LibrarySection` 枚举只有 2 个 case（createdPlaylists / subscribedPlaylists），**没有可枚举 8 个分类的测试缝**。
- 可测的音乐库逻辑（SmartPlaylist 模型/求值器/存储/排序）已被 Phase 5 的 28 个测试 + Phase 7 的 5 个测试覆盖，重复写一层“回归”只是换名重测同一逻辑。
- **决定**：不写假测试充数，记 NOT STARTED。真机侧的音乐库回归走 `chen-test-notes.md` §E（每平台播一首歌）与 Phase 5 的人工检查项。

## 3. 五平台专项回归

完整表见 `docs/0.2.0/five-platform-regression.md`。要点：

- **代码层面 DONE**：登录、搜索（4 tab）、播放、歌词、评论（读）、点喜欢、新建/加歌单——五平台目录端点全非空；Phase 6 测试钉死 5 平台 × 4 tab 搜索支持。
- **代码层面不支持（目录里就是 nil，不是缺测试）**：QQ 最近播放、QQ/汽水/波点下载、汽水个人 FM、汽水/波点排行榜、QQ/酷狗/汽水/波点评论写操作、酷狗收藏专辑、酷狗/汽水/波点搜索建议与热词（目录只有端点名，零个 Swift 方法调用——Phase 6 遗留 Core 腿）。
- **有限支持**：酷狗下载仅限完整可验证的本地音频库，不下云盘。
- **真机待验**：每项后都标“待 chen 手机验证”；重点两项是切平台 → 搜歌 → 播歌（0.1.7 遗留崩溃，代码无根因）和 QQ 点喜欢/加歌单。

## 4. iOS 16 兼容性检查

| 检查项 | 结果 | 证据 |
|---|---|---|
| 部署目标 | 16.0，6 个 pbxproj 配置全是 | `IPHONEOS_DEPLOYMENT_TARGET = 16.0`（:1633/:1691/:1852/:1881 及另两处，共 6 处） |
| TextRenderer 类 iOS 18+ API | **代码使用 0** | 全仓 grep `TextRenderer` / `TextProxy` / `.textRenderer` / `TextAttribute` / `customAttribute` / `flattenedRuns`：3 处命中，**全是 `NowPlayingLyricsLayout.swift:243-245` 的注释**（说明逐字卡拉 OK 已砍），零 API 调用 |
| `MPNowPlayingSession`（iOS 16+） | 符合 | `NowPlayingManager.swift:149` 使用；部署目标 16.0，不低于 API 要求 |
| iOS 17+ API 的门 | 全部有门 | `PlayPauseSymbolEffect`、`ScrubEndFeedback`（NowPlayingControlsView.swift）各有 `if #available(iOS 17, macOS 14, *)`，注释注明门是承重的；迷你播放器 symbolEffect（IOSMiniPlayerBar.swift:220-228）有 `if #available(iOS 17.0, *)`；`.onChange(of:initial:)`（:108）在 `@available(iOS 26.0, *)` 类型内 |
| `MainWindow.swift` | macOS 专属 | 文件第 5 行 `#if os(macOS)`，iOS 目标不编译 |

**缺口（记录，不掩盖）：**

1. **`MACOSX_DEPLOYMENT_TARGET` 全仓未设**（pbxproj grep 0 处）：macOS 目标的部署版本未钉死。`TARGETED_DEVICE_FAMILY = "1,2"`（iPhone + iPad）且无 `SUPPORTED_PLATFORMS` 行，工程只有一个 iOS scheme（`HAoMusic.xcscheme`），两个 target（app + Tests）。
2. **macOS 代码从未被 Bitrise 编译**：primary 与 ipa 工作流都是纯 iOS 目标；`#if os(macOS)` 分支（PlaybackEngine、MainWindow、macOS PlayerService）只在 Mac 本地编过，CI 里零覆盖。macOS 侧行为（包括本阶段 §12 的 macOS 目视项）只能靠 Mac 目视。

## 5. 版本统一为 0.2.0

Phase 0 的四处不一致现状核实：与基线完全一致（version.json 0.1.8 build 2 / Info.plist 0.1.8 build 10 / pbxproj 0.1.3 build 2 / Tests 1.0 build 1），逐处改到 0.2.0 build 11：

| 处 | 改前 | 改后 | 核对 |
|---|---|---|---|
| pbxproj MARKETING_VERSION（app Debug + Release） | 0.1.3 | **0.2.0** | 2 处 |
| pbxproj MARKETING_VERSION（Tests Debug + Release） | 1.0 | **0.2.0** | 2 处 |
| pbxproj CURRENT_PROJECT_VERSION（app Debug + Release） | 2 | **11** | 2 处 |
| pbxproj CURRENT_PROJECT_VERSION（Tests Debug + Release） | 1 | **11** | 2 处 |
| Info.plist CFBundleShortVersionString / CFBundleVersion | 0.1.8 / 10 | **0.2.0 / 11** | 2 行 |
| docs/version.json | 0.1.8 build 2，ipa 指向 v0.1.8 | **0.2.0 build 11，ipa 指向 v0.2.0** | 全文 |
| bitrise.yml `:141` 产物名 | HAoMusic-v0.1.8.zip | **HAoMusic-v0.2.0.zip** | 1 行 |
| README 徽章 + 顶部日志 + “当前版本”行 | 0.1.8 / 0.1.8 build 2 | **0.2.0 / 0.2.0 build 11（测试版，未发布）** | 3 处 |

**build 号 11 的取法**：现有最高 build 号是 Info.plist 的 10（已发布的 0.1.8 是 build 2，中间 build 3–10 只存在于 HAoMusic master，从未发布）；11 是下一个递增号，且保证测试 IPA 比任何 0.1.8 构建都新。版本号不动只加 build 号的旧规则已被 chen 批准的 0.2.0 升版取代。

**三处提醒（主 agent 复核，§13）：**① version.json 的 ipa URL 指向尚不存在的 v0.2.0 发布页资产——只有 chen 批准并合并后才存在；测试 IPA 装上后 ReleaseChecker 比对 0.2.0/11 == 0.2.0/11，不会误提示更新。② Tests target 的版本也跟应用对齐了（1.0/1 → 0.2.0/11）。③ **最终版本号以实际 Archive 产物为准**——Archive 只能由主 agent 在 Bitrise ipa 工作流上跑；本阶段只改了版本值并写清验证步骤（§12），未触发任何 Bitrise 工作流。

## 6. 性能对比报告

### 6.1 设备级指标（Phase 9 §2.1 原样搬运，全部“未测”）

| 指标 | 设备 / 系统 / 场景 | 改前 | 改后 | 结论 |
|---|---|---|---|---|
| 首页主要内容加载后流畅 | — | 未测 | 未测 | 无 Instruments、无真机；不编数字。代码证据：首页 `.task(id:)` + 60 秒节流 + LazyVStack |
| 搜索输入反馈即时 | — | 未测 | 未测 | Phase 6 已做 400ms debounce + 逐路出结果；本阶段零改动 |
| 常规动画 60 FPS | — | 未测 | 未测 | 无真机帧率数据；不编 |
| 长列表滚动不掉帧 | — | 未测 | 未测 | 代码证据：`TrackListView` 用 `LazyVStack`，行是窄订阅 `TrackRowPlaybackState` |
| 播放不卡顿 | — | 未测 | 未测 | 代码证据：进度发布 0.45 秒节流；音频线程零改动 |
| 连续播放 1 小时无明显内存持续增长 | — | 未测 | 未测 | 无 1 小时真机内存曲线；不编。代码证据：图片内存上限 64 MB / 300 项、磁盘上限 500 MB + LRU，本阶段前已有 6 个测试钉死磁盘侧契约 |
| 图片加载不阻塞主线程 | — | 未测（帧率）/ 已验（代码） | 同左 | 代码证据：解码在 `ImageCache` actor 上（非主线程），`CachedAsyncImage` 先同步读内存命中再发任务 |

### 6.2 代码级审计（Phase 9 §2.2，有数）

- **SwiftUI 不必要重绘**：`TrackRow` 用 `@StateObject TrackRowPlaybackState`（行级状态）+ `@ObservedObject TrackDownloadState`；`TrackListView` 行是 `LazyVStack`，`ForEach` 按 `track.id` 键。
- **图片重复解码**：`ImageCache` 内存命中直接返回；磁盘命中解码一次后进内存；`thumbnailLimit` 下解码即缩略；跨尺寸 `cachedVariant` 优先内存、大尺寸优先探查。
- **图片缓存内存**：iOS `NSCache` countLimit 300 / totalCostLimit 64 MB（cost = 宽×高×4），macOS countLimit 2000；磁盘 500 MB + 写后 LRU 淘汰。
- **网络请求取消**：`Task.detached` 全仓 12 处代码（另 1 处注释引用）；`HomeViewModel` 每次 await 后都有 `guard !Task.isCancelled`；`SearchView` Phase 6 已收链；`CachedAsyncImage` 用 `.task(id: url)` + `isCancelled` guard。
- **大文件模块化**：不拆（决定，Phase 9 §5.2：PlaybackEngine 5661 / TransitionPlanner 2941 / PlayerService 4446 / PlayerServiceIOS 2454 行；行数不是性能问题，拆分零运行时收益、只有隔离/访问级编译风险）。
- **音频线程实时安全**：AudioSpectrum tap + PCM 环自 Phase 4 后零改动；`TransitionPlanner` 是纯静态函数。
- **后台任务生命周期**：全仓 5 处 `beginBackgroundTask` 全部配对 `endBackgroundTask`。
- **测试钉死的契约**：`ImageCachePerformanceTests` 6 个（磁盘上限+LRU/用量字节/请求合并/clear 世代失效/clear 清磁盘+内存/内存命中不重取，零真实网络）。

## 7. 新功能使用说明

（给 chen 的版本见 `chen-test-notes.md` §D，这里是完整版。）

- **Audio Visualizer（4 种模式，Phase 4）**：频谱 / 波形 / 环形 / 简约，全部基于 AudioSpectrum 真实采样——波形走新增 PCM 环（48,000 采样预分配 + 一次 memcpy，音频线程零分配/零锁；`waveformSnapshot` 主线程取，reset 后从静音长起，不闪上一首的尾巴）；Tap 只装一次；默认开；开关在设置 → 外观或播放器“…”菜单，位置设置（标题下方默认 / 底部）三处落点 × 两种放法；`bandEdges` 不改（4 个频段）。
- **Smart Playlist（Phase 5）**：本地数据模式，规则 歌名/歌手/专辑/时长/添加时间/最近播放 + AND/OR + 保存/编辑/删除/动态匹配；存 `smart-playlists.json`，原子写 + 文件保护；永不联网。**播放次数规则本版不提供**——本地没有单首播放次数来源（Track 无该字段，PlayRecordItem.playCount 是平台榜单数据），不编假数据，另开一腿再做。排序设置在设置 → 智能歌单（创建时间默认 / 名称 / 匹配数，纯函数 `SmartPlaylist.sorted`）。
- **锁屏增强（Phase 8）**：队列位置首次发布（`updateMetadata` 发布 `PlaybackQueueIndex/Count`，默认从已 attach 的 player 读 `currentIndex` / `activeQueue.count`，FM 不发）；旧封面竞态修掉（`artworkGeneration` 单调令牌）；Session 激活失败与回落加 `os.Logger`（sb.moe.kumone / now-playing）error 日志。刻意不改：`clear()` 不注销远程命令（切账号后命令必须继续工作，handler 以 `hasCurrentTrack` 守门）；队列尾自然结束保留最后一首暂停态（Apple Music 同款）。

## 8. 交付文档（策划书 §16 的 12 项清单）

| # | 交付项 | 状态 | 证据 / 位置 |
|---|---|---|---|
| 1 | 源码改动清单 | DONE | 基线 `246f5ba` → 本阶段工作目录（含未提交改动）：64 个文件改动（38 新增 + 26 修改，见附录）；27 个提交（Phase 0–9）+ 本阶段待主 agent 提交 |
| 2 | 每个改动文件的说明 | DONE | 各阶段报告 §1 逐文件说明（phase-1..9-report.md）；本阶段 §1 |
| 3 | 新增文件清单 | DONE | 38 个：源码 15 + 测试 8 + 文档 15（见附录） |
| 4 | 修改文件清单 | DONE | 26 个（见附录；Phase 10 新增修改 Info.plist / version.json / bitrise.yml / README.md，pbxproj 在 Phase 4–9 已改、本阶段续改） |
| 5 | 已修复 Bug 清单 | DONE | §9（产品 bug 5 个 + 构建期编译错 6 轮，均已修并记录教训） |
| 6 | 新增功能说明 | DONE | §7；chen 版见 chen-test-notes.md §D |
| 7 | 页面视觉升级说明 | DONE | Phase 1（trackTitle 半粗 + 3 token）→ Phase 2（featured row 回退 build 2 + 首页 token 收尾）→ Phase 3（播放器拆 6 组件 + 标题/歌手 token；macOS homeCardTitle 13→15）→ Phase 4（可视化 4 模式）→ Phase 7（设置重分组 + 可视化位置 + 智能歌单排序）→ Phase 9（macOS coverCardTextHeight 66） |
| 8 | 测试结果 | DONE | 194/194，0 失败——Bitrise primary #66 SUCCESS（2026-12-02 02:10，2m42s；主 agent 读完整日志核实：`Executed 194 tests, with 0 failures (0 unexpected)`；新 `NowPlayingMetadataTests` 7 个全过，见 §10） |
| 9 | 五个平台兼容性测试结果 | PARTIAL | 代码层面 DONE，见 five-platform-regression.md；**真机部分待 chen 手机验证** |
| 10 | 性能测试数据 | PARTIAL | 代码级审计 + 契约测试 DONE（§6.2）；**设备级指标全部“未测”（§6.1），不编数** |
| 11 | 构建结果 | DONE | primary #50–#66：11 次 SUCCESS / 6 次 FAILED 后修复通过；ipa #67 SUCCESS（2026-12-02 02:22，2m13s）；Archive 产物版本号已实测：包内 CFBundleShortVersionString 0.2.0 / CFBundleVersion 11（§10） |
| 12 | 未完成事项和已知问题 | DONE | 已列出，见 §12 |

## 9. 发现的问题

### 9.1 本次 0.2.0 周期修掉的产品 bug

1. **综合 tab 空态误显（Phase 6，已修）**：`currentEmpty` 只看单曲+歌手，专辑/歌单独有结果时页面会再贴一张空态、建议行盖在结果上面。修法：四 lane 全看的 `allTabIsEmpty`。
2. **队列位置从未发布（Phase 8，已修）**：注释声称有、代码 0 处。修法：`updateMetadata` 发布 `PlaybackQueueIndex/Count`。
3. **旧封面幽灵复活竞态（Phase 8，已修）**：`cancel` 是协作式，`clear()` 后旧 apply 会把仅含封面的字典重新发布。修法：`artworkGeneration` 单调令牌。
4. **Session 激活失败零日志（Phase 8，已修）**：`becomeActiveIfPossible { _ in }` 直接丢弃结果。修法：三处 error 日志。
5. **macOS 新碟双行架子挤占（Phase 9，已修）**：`coverCardTextHeight` 只有 iOS 值 58，macOS 上比平台预留值少 8pt。修法：补 macOS token 66（两条证据收敛：架子预留 226−160=66 决定性；文字栈算术 ≈68 在舍入内一致）。

### 9.2 构建期编译错（6 轮，均已修，教训已记进 AGENTS.md）

#53（`@escaping` 上存储属性 + 死 `Triangle` 重声明）、#54（`displayedTrackID` vs `displayedArtworkTrackID`）、#57（@MainActor 静态方法作 init 默认参数值）、#58（两处 `Date()` 读数的精确边界测试）、#61（`HAoTestSupport.track()` 漏传必填 `id`）、#64（11 处 `XCTAssert` 里写 `await`）。这些是构建问题，不是产品 bug；每次修复都单独提交并记了教训。

### 9.3 本阶段新发现

1. **README 漏了一处版本**：除五处之外，“当前版本：**0.1.8 build 2**”行也含旧值（README.md:64）。已一并改到 0.2.0 build 11——版本统一实际是六处，不是五处。
2. **macOS 部署目标未钉死**（§4 缺口 1）：`MACOSX_DEPLOYMENT_TARGET` 全仓未设；macOS 代码从未被 Bitrise 编译（§4 缺口 2）。本阶段不改（改部署目标是构建配置变更，需主 agent 定，见 §13）。

## 10. 测试

- **总数**：194 个（§2.1），187 个旧测试未动 + 7 个新测试（`NowPlayingMetadataTests`）。
- **本地**：新测试文件 `swiftc -parse` 通过；`XCTAssert.*await` 全仓 0（新文件已验）；旧测试文件未碰。
- **Bitrise**：primary #66 SUCCESS（2026-12-02 02:10，2m42s，194/194，0 失败）。主 agent 亲自读了下载的完整日志（768 KB）核实：`Executed 194 tests, with 0 failures (0 unexpected) in 3.110 (3.349) seconds`；`Test Suite 'All tests' passed at 2026-12-01 18:10:40.282.`；新 `NowPlayingMetadataTests` 7 个全过（`Test Suite 'NowPlayingMetadataTests' passed at 2026-12-01 18:10:38.572.`）。编译错 0 个；唯一诊断是 AccountStore.swift:268:19 的旧警告（`constant 'sublists' inferred to have type '()'`，重复 3 次，Phase 10 未碰的代码）。新测试在 xcodebuild 下的三个本地验不到点全部通过：`publishedInfoCenter` 是会话 center、NSNumber/Double 桥接均正常。
- **历史**：primary #50–#66 共 17 次：11 次 SUCCESS（#50、#51、#52、#55、#56、#59、#60、#62、#63、#65、#66）/ 6 次 FAILED（#53、#54、#57、#58、#61、#64），每次失败后修复提交、下一轮通过。Bitrise Tests 标签页恒显示 "All tests (0)"（工作流不导出到 Tests 插件），以 xcodebuild 日志汇总行为准。

## 11. 本地验证证据

| 检查 | 命令 / 方法 | 结果 |
|---|---|---|
| 新测试 parse | `swiftc -parse Tests/HAoMusicTests/NowPlayingMetadataTests.swift` | 通过 |
| `XCTAssert.*await` | grep 新测试文件 | 0 处 |
| pbx 严格解析 | `pbx_strict_parse.py` | PARSE OK，objects=691（Phase 9 的 689 + 2） |
| 磁盘 vs pbx 审计 | `disk-phase-audit.py` | 282 个 Swift 文件；missing 2 个——全是已知误报（`CachingAudioResourceLoader+Delegates.swift`、`SyncRecord+Presentation.swift`，文件名带 `+`）；`NowPlayingMetadataTests.swift` 已注册，不在 missing 里 |
| pbx diff 目视 | `git diff` pbxproj | 4 处新文件引用位置正确（group children / FileReference / BuildFile / Sources phase）；8 行版本值位置正确（app/Tests 各 Debug+Release） |
| 版本五处一致 | grep 各文件 | 全部 0.2.0 / 11（§5 表）；版本敏感文件里 0.1.8 残留 0 处；README 剩余 0.1.8 命中 2 处全是历史日志条目 |
| TextRenderer | 全仓 grep 6 个模式 | 3 处命中，全是注释，代码使用 0 |
| 测试总数 | `grep -rh "func test" Tests/HAoMusicTests/*.swift \| wc -l` | 194 |
| iOS 17+ API 门 | grep `symbolEffect` / `sensoryFeedback` / `onChange(of:initial:)` | 全部有 `@available` 门（§4） |

## 12. 尚未完成的任务（待验证，勿写成通过）

- **ipa 工作流**：#67 SUCCESS（2026-12-02 02:22，2m13s，xcode-archive development 导出）。产物 `HAoMusic-v0.2.0.zip`，7,945,548 字节，md5 `65b13b929c01d51b3243e6c5e356864c`；主 agent 亲自解包核实：包内 CFBundleShortVersionString 0.2.0、CFBundleVersion 11、bundle id com.haostudio.music、MinimumOSVersion 16.0。测试 IPA 已发 chen（~/workspace/.tmp/music020b11/HAoMusic.ipa）；**未合并 HAoMusic，未建 GitHub Release**——等 chen 测好再合并、再发版。
- **真机用例**：Phase 8 的 12 项（chen-test-notes.md §A）+ Phase 9 的 5 项（§B）+ macOS 目视 3 项（§C）+ 五平台回归表（five-platform-regression.md §2）——全部待 chen 手机验证。
- **设备级性能指标**：FPS、滚动帧率、1 小时内存曲线——无 Instruments、无真机，全部“未测”；有真机 + Instruments 再补数，不编。
- **macOS 构建**：工程纯 iOS 目标，macOS 代码 CI 零覆盖；`MACOSX_DEPLOYMENT_TARGET` 未设（§4）。
- **CarPlay**：接线在基线里已齐（SceneManifest + carplay-audio entitlement + Core/CarPlay/），真车验证仍未做；TrollStore 是否认该权限未验。绝不 claim 真车可用。
- **未完成的功能腿（0.2.0 之后，chen 重开才做）**：本地单首播放次数存储 + Smart Playlist 播放次数规则（Phase 5 遗留）；酷狗/汽水/波点搜索建议与热词 Core 腿（Phase 6 遗留）；酷狗歌词翻译；`settings.volume` 死键删不删（等 chen 定）。
- **已知问题（不修，记录在案）**：QQ 最近播放无端点（为空是已知限制）；非网易评论无点赞数、评论写操作仅网易；`CachedAsyncImage` 里 `GeometryReader` 的观察项（Phase 9 §5.3，未动）；逐字卡拉 OK 已砍（TextRenderer 全家是 iOS 18+，三轮编译失败后删除，逐词 wipe 仍在）；56pt 头像 token 化已全部清零（Phase 5 的 4 处是误数）。

## 13. 需要主 agent 决定的事

1. **build 号 11**：取法见 §5（现有最高是 Info.plist 的 10）。如认为应另取（如与 HAoMusic master 的 build 10 对齐成别的号），请改。
2. **Tests target 版本对齐**：MARKETING_VERSION 1.0 → 0.2.0、CURRENT_PROJECT_VERSION 1 → 11，与 app 完全一致。如认为测试包不应跟应用版本，请改回。
3. **version.json 的 ipa URL**：已指向尚不存在的 v0.2.0 发布页资产（chen 批准并合并后才存在）。测试 IPA 阶段无影响（ReleaseChecker 比对相等，不提示更新）；如认为测试阶段不应指向不存在的资产，请改。
4. **macOS 部署目标**：`MACOSX_DEPLOYMENT_TARGET` 未设、macOS 代码 CI 零覆盖——是否补一个 macOS 构建验证（本地 Mac 或 Bitrise macOS 工作流），或就此记录在案。
5. **`settings.volume` 死键**：删不删等 chen 定（已写进 chen-test-notes.md §F）；主 agent 发测试 IPA 时把这一条附上即可，不用现在决定。
6. **LibraryRegressionTests 记 NOT STARTED**：理由见 §2.3。如主 agent 认为应换个写法补一个（如测 `IOSLibraryView` 的 8 个入口文案常量），请指示。

## 附：完整改动文件清单

基线 `246f5ba` → 本阶段工作目录（未提交）。Phase 0–9 合计：56 个文件，+7535/−2255；本阶段新增 4 个文件、修改 5 个文件（其中 pbxproj 在 56 个里已计入）。

### A. 新增文件（38 个）

**源码（15 个）**

- `Sources/HAoMusic/Core/Models/SmartPlaylist.swift`（Phase 5）
- `Sources/HAoMusic/Core/Storage/SmartPlaylistEvaluator.swift`（Phase 5）
- `Sources/HAoMusic/Core/Storage/SmartPlaylistStore.swift`（Phase 5）
- `Sources/HAoMusic/Features/Pages/SmartPlaylistEditor.swift`（Phase 5）
- `Sources/HAoMusic/Features/Pages/SmartPlaylistView.swift`（Phase 5）
- `Sources/HAoMusic/Features/Player/NowPlayingArtworkView.swift`（Phase 3）
- `Sources/HAoMusic/Features/Player/NowPlayingBackdropView.swift`（Phase 3）
- `Sources/HAoMusic/Features/Player/NowPlayingControlsView.swift`（Phase 3）
- `Sources/HAoMusic/Features/Player/NowPlayingLyricsLayout.swift`（Phase 3）
- `Sources/HAoMusic/Features/Player/NowPlayingMetadataView.swift`（Phase 3）
- `Sources/HAoMusic/Features/Player/NowPlayingQueuePresentation.swift`（Phase 3）
- `Sources/HAoMusic/Features/Player/NowPlayingVisualizerView.swift`（Phase 4）
- `Sources/HAoMusic/Features/Player/SpectrumBarsView.swift`（Phase 4）
- `Sources/HAoMusic/Features/Player/SpectrumWaveformView.swift`（Phase 4）
- `Sources/HAoMusic/Features/Player/VisualizerStyle.swift`（Phase 4）

**测试（8 个）**

- `Tests/HAoMusicTests/AudioSpectrumUITests.swift`（Phase 4，10 个测试）
- `Tests/HAoMusicTests/ImageCachePerformanceTests.swift`（Phase 9，6 个测试）
- `Tests/HAoMusicTests/NowPlayingMetadataTests.swift`（Phase 10，7 个测试）
- `Tests/HAoMusicTests/SearchViewModelTests.swift`（Phase 6，11 个测试）
- `Tests/HAoMusicTests/SettingsTests.swift`（Phase 7，10 个测试）
- `Tests/HAoMusicTests/SmartPlaylistEvaluatorTests.swift`（Phase 5，14 个测试）
- `Tests/HAoMusicTests/SmartPlaylistModelTests.swift`（Phase 5，7 个测试）
- `Tests/HAoMusicTests/SmartPlaylistStoreTests.swift`（Phase 5，7 个测试）

**文档（15 个）**

- `docs/0.2.0/design-system.md`（Phase 0）
- `docs/0.2.0/implementation-plan.md`（Phase 0）
- `docs/0.2.0/phase-0-report.md` 至 `docs/0.2.0/phase-9-report.md`（Phase 0–9，各阶段报告）
- `docs/0.2.0/phase-10-report.md`（本报告）
- `docs/0.2.0/five-platform-regression.md`（Phase 10）
- `docs/0.2.0/chen-test-notes.md`（Phase 10）

### B. 修改文件（26 个）

- `HAoMusic.xcodeproj/project.pbxproj`（Phase 3–10：新文件注册 + 版本统一）
- `Sources/HAoMusic/Core/Player/AudioSpectrum.swift`（Phase 4：PCM 环 + waveformSnapshot）
- `Sources/HAoMusic/Core/Player/NowPlayingManager.swift`（Phase 8：队列位置 + 封面世代令牌 + 日志）
- `Sources/HAoMusic/Core/Storage/LocalMusicStore.swift`（Phase 5：metadataRetryBatchSize 隔离修复）
- `Sources/HAoMusic/Core/Storage/SettingsManager.swift`（Phase 7：可视化位置 + 智能歌单排序设置）
- `Sources/HAoMusic/DesignSystem/Cards.swift`（Phase 1–2：token）
- `Sources/HAoMusic/DesignSystem/Components.swift`（Phase 1–2：token）
- `Sources/HAoMusic/DesignSystem/Theme.swift`（Phase 1/9：token，含 macOS coverCardTextHeight 66）
- `Sources/HAoMusic/Features/Home/HomeCards.swift`（Phase 2：featured row 回退 build 2）
- `Sources/HAoMusic/Features/Home/HomeDiscoverySections.swift`（Phase 2：token）
- `Sources/HAoMusic/Features/Home/HomeView.swift`（Phase 2/9：token）
- `Sources/HAoMusic/Features/IOSLibraryView.swift`（Phase 5：智能歌单入口）
- `Sources/HAoMusic/Features/MainWindow.swift`（Phase 2：token）
- `Sources/HAoMusic/Features/Navigation.swift`（Phase 3：拆分相关）
- `Sources/HAoMusic/Features/Pages/SearchView.swift`（Phase 6：取消链 + allTabIsEmpty + 历史纯函数）
- `Sources/HAoMusic/Features/Pages/SettingsView.swift`（Phase 7：重分组 + 可视化/智能歌单设置）
- `Sources/HAoMusic/Features/Player/NowPlayingView.swift`（Phase 3：3635→1563 行，拆出 6 个组件；Phase 4：可视化落点）
- `Sources/HAoMusic/Features/Shared/ListSearch.swift`（Phase 6 相关）
- `Sources/HAoMusic/Features/SidebarView.swift`（Phase 3/9 相关）
- `Sources/HAoMusic/Resources/en.lproj/Localizable.strings`（各阶段新字符串）
- `Sources/HAoMusic/Resources/zh-Hans.lproj/Localizable.strings`（各阶段新字符串）
- `Tests/HAoMusicTests/NowPlayingRateTests.swift`（Phase 8：5 个新测试——注：此文件基线已有，Phase 8 追加了测试）
- `Sources/HAoMusic/Resources/Info.plist`（Phase 10：0.2.0 / 11）
- `docs/version.json`（Phase 10：0.2.0 build 11）
- `bitrise.yml`（Phase 10：产物名 HAoMusic-v0.2.0.zip）
- `README.md`（Phase 10：徽章 + 0.2.0 日志条目 + 当前版本行）

> 注：附录 B 共 26 项；其中 `NowPlayingRateTests.swift` 基线已有、Phase 8 只追加了 5 个测试——计入“修改”而非“新增”，与 `git diff --name-only --diff-filter=M` 的口径一致。
