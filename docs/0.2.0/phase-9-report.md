# Phase 9 报告 — Performance（性能审计 + macOS token + ImageCache 测试）

- 分支：`hao-music-0.2.0-deep`（HAoMusic2），基于 Phase 8 提交 `c3aa992`
- 状态：**DONE — Bitrise primary #65 SUCCESS（2026-12-02 01:55，2m00s，187/187，0 失败）。**

## 0.1 Bitrise primary #64 FAILED（2026-12-02 01:47，15 个编译错，0 测试）

- 15 处错全在新测试文件 `Tests/HAoMusicTests/ImageCachePerformanceTests.swift`，全是 `await` 写进了 `XCTAssert` 的 autoclosure 里（`try await cache.usage().bytes`、 `await cache.image(...)`、`await first.value`、`await counter.count` 共 11 行、15 个错）——正是 Phase 2 #17 的同款陷阱，任务书里明文警告过，协调人还是写了。
- 修复（主 agent）：11 处一律先 `let x = await …` 取值、再对纯值断言；修完全仓 grep `XCTAssert.*await` 为 0，parse 已过。教训已记进 AGENTS.md：写测试时 grep 自己的文件，`XCTAssert` 行里出现 `await` 必须为 0。
- **重跑 primary #65 SUCCESS（2026-12-02 01:55，2m00s，187/187，0 失败；结果已记进本报告，提交待补）。Phase 9 正式 DONE。**
- **浏览器报告的 commit 哈希有误（主 agent 已核实）：** 报告写构建跑在 `1e4abcb9…`，但 `git ls-remote` 显示分支尖端就是修复提交 `dea81201bd6c671ee1069ca46273754f12f57513`，且 `1e4abcb` 不在本地任何历史里。构建是按分支尖端 `--depth=1` 拉取的，187/187 里含 6 个新测试、#64 的 15 个编译错全部消失，证明跑的就是修复后的代码——哈希是浏览器看错了，结果成立。
- 规则复述：开工前已按任务书复述 7 条适用规则 + Phase 3/4/5/6/7/8 教训；无规则冲突，未就地决定任何冲突项（拿不准的选择全在 §5/§11）。

## 0. 结论

- **先测量、再优化的审计结论：本阶段七项目标里，六项的基线已经是好的——0.1.7 性能腿 + Phase 4/6 的工作早就把它们做完了。** 本阶段是审计 + 补两个真缺口，不是大改。只动了 2 个源文件 + 1 个测试文件 + pbxproj。
- **真缺口 1（macOS token 缺失，修了）：** `Theme.Layout.coverCardTextHeight` 只有 iOS 值 58，macOS 无 token；`HomeView` 用本地重复值 58 给双行新碟上架算行高——macOS 标题可 2 行，58 比平台自己的单行架子预留值少 8pt。补 macOS token **66**（推导见 §5.1，两条独立证据收敛），删本地重复值，双行架子改读 token。iOS 零变化（58 已是 token）。
- **真缺口 2（ImageCache 性能行为零测试覆盖，补了）：** 磁盘上限 500 MB + LRU 淘汰、请求合并、clear 世代失效、内存命中四条性能契约，全仓无测试。新文件 `ImageCachePerformanceTests.swift`，6 个测试——这就是 Phase 10 要收齐的 `ImageCachePerformanceTests.swift`，本阶段随功能写出来（计划 Phase 10 注明“Phase 4/5/9 随功能写，本阶段收齐”）。
- **大文件模块化：本阶段不拆（决定见 §5.2，证据见 §7）。** `PlaybackEngine` 5661 行、`TransitionPlanner` 2941 行、`PlayerService` 4446 行、`PlayerServiceIOS` 2454 行——四个文件 0 个 `fileprivate`、0 个 `MARK` 分区；`PlaybackEngine` 是 `@unchecked Sendable` 单类 + 嵌套可变 Deck 状态，拆分等于重排音频引擎的状态归属；`TransitionPlanner` 是纯静态函数簇，拆分只动文件归属。文件行数本身不是性能问题，拆分零运行时收益、却有 Phase 3/5 同款的隔离/访问级编译风险（只有 Bitrise 能验）。不为行数而拆。
- **测量数据：设备级指标全部“未测”（见 §2.1）**——没有 Instruments、没有真机，FPS/内存/帧率数字一律不编。能量化的是：单元测试覆盖的性能契约（Bitrise 门）+ 代码级审计数（节流阈值、上限、计数），逐项列在 §2。
- 新增 **6 个测试**，总数 181 → **187**。改动 2 个源文件 + 1 个新测试文件 + pbxproj（+4）。
- 本地检查：`swiftc -parse` **3/3 通过**（仅语法筛查）；磁盘审计 282 个 app 文件、缺失 2 个（已知 `+` 文件名误报，Phase 0–8 同款，本阶段未碰）；pbxproj 严格解析通过（689 个对象，687 + 2）。
- 待主 agent：提交、Bitrise primary #64，然后派 Phase 10。

## 1. 改动清单

### 1.1 新增文件（1 个）

| 文件 | 行数 | 内容 |
|---|---|---|
| `Tests/HAoMusicTests/ImageCachePerformanceTests.swift` | 约 200 | 6 个测试：磁盘上限 + LRU 淘汰 / 用量字节数 / 请求合并 / clear 失效旧 fetch / clear 清磁盘 + 内存 / 内存命中不重取（见 §8） |

### 1.2 修改的文件（3 个）

- `DesignSystem/Theme.swift`（+9）：macOS 分支加 `coverCardTextHeight = 66`（见 §5.1）。
- `Features/Home/HomeView.swift`（+1/−5）：删本地 `homeCoverCardTextHeight`（58）重复值；双行行高改读 `Theme.Layout.coverCardTextHeight`。
- `HAoMusic.xcodeproj/project.pbxproj`（+4 行，689 对象）：新测试文件四项引用（FileReference + BuildFile + 组内引用 + Tests Sources 段引用，与 Phase 7 同款插入位置）。

### 1.3 未碰的文件（明确）

`PlaybackEngine.swift`、`TransitionPlanner.swift`、`PlayerService.swift`、`PlayerServiceIOS.swift`、`TrackAnalyzer.swift`、`ImageCache.swift`（只读审计，零改动）、`TrackList.swift`、`SearchView.swift`（Phase 6 已做取消链）、`HomeViewModel.swift`、`HomeDiscoveryModel.swift`、全部平台 API、缓存/下载/断点续传、歌词/评论/均衡器/CarPlay/后台播放、AudioSpectrum（Phase 4 的 ring 结构，git log 确认自 Phase 4 提交 7e65042 后零改动）。

## 2. 目标逐项对照（策划书 Phase 9 目标）

### 2.1 测量数据（改前/改后）——设备级指标全部未测

| 指标 | 设备 / 系统 / 场景 | 改前 | 改后 | 结论 |
|---|---|---|---|---|
| 首页主要内容加载后流畅 | — | 未测 | 未测 | 无 Instruments、无真机；不编数字。代码证据：首页 `.task(id:)` + 60 秒节流 + LazyVStack（§2.2） |
| 搜索输入反馈即时 | — | 未测 | 未测 | Phase 6 已做 400ms debounce + 逐路出结果；本阶段零改动 |
| 常规动画 60 FPS | — | 未测 | 未测 | 无真机帧率数据；不编 |
| 长列表滚动不掉帧 | — | 未测 | 未测 | 代码证据：`TrackListView` 用 `LazyVStack`，行是窄订阅 `TrackRowPlaybackState`（§2.2） |
| 播放不卡顿 | — | 未测 | 未测 | 代码证据：进度发布 0.45 秒节流（§2.2）；音频线程零改动 |
| 连续播放 1 小时无明显内存持续增长 | — | 未测 | 未测 | 无 1 小时真机内存曲线；不编。代码证据：图片内存上限 64 MB / 300 项、磁盘上限 500 MB + LRU（§2.2），本阶段 6 个测试钉死磁盘侧契约 |
| 图片加载不阻塞主线程 | — | 未测（帧率）/ 已验（代码） | 同左 | 代码证据：解码在 `ImageCache` actor 上（非主线程），`CachedAsyncImage` 先同步读内存命中再发任务（§2.2） |

### 2.2 审计逐项（代码级证据，有数）

| 审计项 | 基线状态 | 本阶段动作 |
|---|---|---|
| SwiftUI 不必要重绘 | ✅ 已有窄订阅：`TrackRow` 用 `@StateObject TrackRowPlaybackState`（行级状态，不订阅整个 player）+ `@ObservedObject TrackDownloadState`；`TrackListView` 行是 `LazyVStack`，`ForEach` 按 `track.id` 键；macOS `.singleRow` 分支特意避开 keyed ForEach（注释：keyed ForEach 会在 cell 复用时丢弃整个行图） | 未动 |
| 图片重复解码 | ✅ `ImageCache`：内存命中直接返回；磁盘命中解码一次后进内存；`thumbnailLimit` 下解码即缩略（`CGImageSourceCreateThumbnailAtIndex`，按需像素上限）；跨尺寸 `cachedVariant` 优先内存、大尺寸优先探查 | 未动（行为已对）；测试钉死磁盘侧（§8） |
| 图片缓存内存 | ✅ 内存 `NSCache`：iOS `countLimit` 300 / `totalCostLimit` 64 MB（cost = 宽×高×4），macOS `countLimit` 2000；磁盘 500 MB + 写后 LRU 淘汰（mtime 升序删） | 未动；测试钉死（§8） |
| 网络请求取消 | ✅ `Task.detached` 全仓 12 处代码（另 1 处是注释引用）：10 处立即 await（含 Qishui/TrackAnalyzer 的 `withTaskCancellationHandler` 接取消），1 处 `catalogLoad` 共享存储任务（存下后 await），1 处故意的 fire-and-forget 磁盘写（`LyricsSidecar.write`）；`HomeViewModel.load/loadRegional/loadLikedArtistSongs` 每次 await 后都有 `guard !Task.isCancelled`（`defer { if !Task.isCancelled { loading = false } }`）；`SearchView` Phase 6 已收链；`CachedAsyncImage` 用 `.task(id: url)` + `isCancelled` guard | 未动 |
| 大文件模块化 | ⚠️ 见 §5.2 | 不拆（决定） |
| 音频线程实时安全 | ✅ AudioSpectrum tap + PCM ring 自 Phase 4 后零改动；`TransitionPlanner` 是纯静态函数（无共享可变状态） | 未动 |
| 后台任务生命周期 | ✅ 全仓 5 处 `beginBackgroundTask` 全部配对 `endBackgroundTask`：`KugouPlaybackReporter`（defer）、`PlaybackHistoryReporter`（defer）、`SleepTimer`（begin :201，end :119/:134/:147/:221/:244，过期回调内也 end）、`DownloadPreparationActivity`（:10/:19）、`PlatformLoginSheet`（:306/:310，过期回调内 end） | 未动 |

## 3. UI（只动 macOS 一个高度）

- **iOS 零视觉变化**：`coverCardTextHeight` iOS 值仍是 58，双行架子读 token 前后同值。
- **macOS 视觉变化**：双行新碟上架架子高度从 `(size + 58) * 2 + 16` 变成 `(size + 66) * 2 + 16`，共 +16pt——长专辑名换到 2 行时不再挤占下一行。Bitrise 验不到 macOS 渲染，需 Mac 目视（§10）。
- 零紫色、零硬编码颜色、零新本地化串；新测试文件不含 UI。

## 4. 本地化

- 无新增串。token 注释是英文代码注释，不进 `Localizable.strings`。

## 5. 决定事项

### 5.1 macOS `coverCardTextHeight = 66`——两条独立证据收敛，不是猜值

- **证据 A（架子预留值，决定性）：** 同平台同卡片的单行架子 `coverShelfHeight`（macOS）= 226，`cardSize` = 160，226 − 160 = **66**。注释明说该架子是“artwork, then up to two lines of title and one of subtitle”——66 就是 macOS 上这套文字栈（2 行标题 + 1 行副标题）的预留值。双行架子用 58，等于比同平台同卡片的预留值少 8pt，自相矛盾。
- **证据 B（文字栈算术，交叉验证）：** `CoverCardBody` 的 VStack 间距是 `Theme.Spacing.small` = 8（双平台共用）；标题 `homeCardTitle` macOS 15pt 半粗（`Components.swift:120`）、行数上限 `shelfTitleLineLimit` = 2；副标题 `caption` macOS 11pt、1 行。8 + 2×~19 + 8 + ~14 ≈ 68，与 66 在字体度量舍入误差（±2pt）内一致。
- **为什么不取 68：** 字体行高是运行时度量，Linux 上算不准；架子预留值 66 是代码库自己已经在用的数，双行与单行在同一平台必须一致，取 66。真正的校验是 Mac 目视（§10），不是再算一遍。
- **旧值 58 的错因：** 它是 iOS 值（8 + 22 + 8 + 20，单行标题），`HomeView` 的本地常量原样照搬；Phase 2 的 token 化只做了 iOS 分支，macOS 分支漏了。

### 5.2 大文件不拆——行数不是性能问题，拆分只有风险没有收益

- `PlaybackEngine`（5661 行）：单个 `@unchecked Sendable` 类 + 嵌套 `Deck` 可变状态（fader/ride/trim/ratePad/stall 等几十个字段跨方法共享）。拆文件等于重排音频引擎的状态归属，任何一次漏改都会在 Bitrise 才暴露（本地 parse 查不出隔离/类型错，Phase 3/5 教训）。
- `TransitionPlanner`（2941 行）：单个 `enum` + 23 个 `private static func`，纯函数、无共享可变状态——技术上可拆成 `extension`，但 23 个 `private` 全要放宽访问级（Phase 5 的 fileprivate 陷阱同款），且拆分后运行时行为一字不变。
- `PlayerService`（4446 行）/ `PlayerServiceIOS`（2454 行）：双平台同名不同文件，各自已有内聚的播放状态机；拆分同样只动文件归属。
- 结论：四个文件 0 个 `fileprivate`、0 个 `MARK` 分区，连“先按现有分区拆”的抓手都没有。不为行数而拆；如以后要拆，应单独立项、逐文件拆、逐个 Bitrise 验，不塞进性能阶段。

### 5.3 观察到、但不改的一项

- `CachedAsyncImage` 的默认 placeholder 每个行里都有一个 `GeometryReader`（为算 28% 的音符大小）。长列表里每行一个 GeometryReader 是已知的 SwiftUI 性能异味，但 placeholder 只在封面未到时可见、且没有帧率数据证明它是瓶颈；改它要动所有行的占位布局。**无测量就不动**，记在这里供 Phase 10 真机帧率验证时对照。

### 5.4 `settings.volume` 与 LoginSheet——本阶段无关，不动

- Phase 7 的两项（死键评估、QR 图标误数）已有结论，本阶段文件清单里没有它们，零改动。

## 6. 逐项回归检查表

| 检查项 | 结果 | 证据 |
|---|---|---|
| iOS 视觉零变化 | ✅ | token iOS 值 58 不变；双行架子 iOS 读值前后相同 |
| macOS 双行架子与单行架子预留一致 | ✅（代码层面） | 66 = 226 − 160；本地重复值已删，全仓 `homeCoverCardTextHeight` 0 处（§9） |
| 现有 181 个测试不删不坏 | ✅（本地计数） | 总数 181 → 187，新增 6 个，旧测试文件零改动。编译 + 通过待 Bitrise（§10） |
| 五平台 / 播放引擎 / 缓存 / 下载 / 歌词 / 评论 / 均衡器 / CarPlay / 后台播放 | ✅ 未破坏 | 以上文件全部未碰（§1.3）；改动只触及 token、首页行高算式、1 个测试文件 |
| 音频线程（tap/DSP/ring） | ✅ 未破坏 | AudioSpectrum 自 Phase 4 后零改动；本阶段无音频线程代码 |
| 取消链无孤儿请求 | ✅ | 12 处 `Task.detached` 代码逐项核对（§2.2）；`HomeViewModel` 的 `isCancelled` guard 全在 |
| 后台任务 begin/end 配对 | ✅ | 5 处逐项核对（§2.2） |
| 图片不阻塞主线程 | ✅（代码层面） | 解码在 actor 上；`CachedAsyncImage` 内存命中同步返回。帧率待真机（§10） |
| 音乐播放器零音量 UI | ✅ | 本阶段零 UI（除 macOS 一个高度值） |
| 全仓零紫色 | ✅ | 改动文件 grep 验证（§9） |

## 7. 发现的问题

- **真缺口 1——macOS token 缺失（已修）：** `coverCardTextHeight` 只有 iOS 分支；`HomeView` 本地重复值 58 在 macOS 上比平台预留值少 8pt，长专辑名换 2 行时会挤占下一行。修法：macOS token 66 + 删本地值 + 改读 token（§5.1）。
- **真缺口 2——ImageCache 性能契约零测试（已补）：** 磁盘上限 + LRU、请求合并、clear 世代、内存命中四条契约无测试。修法：6 个新测试（§8）。
- **审计确认无问题的七件事（不改）：** 取消链（12 处 detached 代码逐项）、后台任务配对（5 处）、进度 0.45 秒节流（`PlayerServiceIOS:362`，`abs(seconds - progress) > 0.45` 才发布）、TrackRow 窄订阅、LazyVStack 行、音频线程、HomeViewModel 的 `isCancelled` guard。
- **磁盘审计的 2 个 NO_FILEREF 是已知误报**：`CachingAudioResourceLoader+Delegates.swift` 与 `SyncRecord+Presentation.swift`——两个文件名都带 `+`，是审计脚本的已知误报类（Phase 0–8 同款）；本阶段未碰这两个文件。`ImageCachePerformanceTests.swift` 不在缺失列表里，说明四项 pbx 引用都对上了。

## 8. 测试

- 新文件 `Tests/HAoMusicTests/ImageCachePerformanceTests.swift`（约 200 行，6 个测试；总数 181 → **187**）。全部用注入的 `URLSession`（`URLProtocol` stub，200 响应 + 1×1 PNG）或注入的 `offlineArtwork` 闭包供数，零真实网络：
  - `testDiskWrite_StaysWithinLimit`：上限设为 3 张图 − 1 字节，连取 5 张不同 URL → 用量 = 2 张图字节数、剩 2 个文件、最新文件必在（LRU 最老优先淘汰 + 写中文件不受逐）。
  - `testUsage_ReportsDiskBytes`：取 2 张 → `usage().bytes` = 2 × PNG 字节数（字节记账精确）。
  - `testInflight_CoalescesConcurrentFetches`：stub 延迟 200ms，两路并发取同一 URL → stub 只收到 1 次请求、两路都拿到图。
  - `testClear_InvalidatesStaleFetch`：stub 延迟 300ms，取图中途 `clear()` → fetch 本身仍返回图，但内存查不到、磁盘为空（世代守门）。
  - `testClear_RemovesDiskAndMemory`：取 1 张后 `clear()` → 内存空、用 0、目录空。
  - `testMemoryHit_ServesWithoutRefetch`：`offlineArtwork` 计数器；取两次 → 只调 1 次。
- **没写的测试（诚实说明）：** 内存 `NSCache` 的 64 MB / 300 项上限——要可观测地测得先灌满 64 MB 解码图，又慢又 flaky，不写；FPS/滚动帧率/1 小时内存曲线——没有真机与 Instruments，不写假测试充数，列为真机用例（§10）。
- 旧测试文件：**零改动**。`ImageCachePerformanceTests.swift` 就是 Phase 10 计划里要收齐的同名文件，本阶段随功能写出。

## 9. 本地验证证据

- `swiftc -parse`（Linux Swift 6.2，**仅语法筛查，不是编译证明**）：3/3 通过，零输出——`Theme.swift`、`HomeView.swift`、`ImageCachePerformanceTests.swift`。
- 磁盘审计：`python3 ~/workspace/.tmp/disk-phase-audit.py`——282 个 app 文件，缺失 2 个（§7 的已知 `+` 误报）；`ImageCachePerformanceTests.swift` 已注册。
- pbx 严格解析：`python3 ~/workspace/.tmp/pbx_strict_parse.py`——PARSE OK，689 个对象（687 + 2：FileReference + BuildFile）。pbx diff 目视过：4 行插入，tab 缩进正确，无 `);` 错位（与 Phase 7 同款位置）。
- 关键 grep：
  - `homeCoverCardTextHeight`：全仓 0 处（本地重复值已清零）。
  - `coverCardTextHeight`：iOS 58（`:142`）、macOS 66（`:161`）、`HomeView.swift:269` 读 token。
  - `func test` 总数：187（181 + 6）。
  - 零紫色：改动文件无 `purple`。
  - `Task.detached`：12 处代码逐项核对（§2.2）；`beginBackgroundTask` / `endBackgroundTask`：5 处配对（§2.2）。
- `git diff --stat`：3 个文件改动（14 insertions / 5 deletions）+ 1 个新文件（`ImageCachePerformanceTests.swift`）。

## 10. 尚未完成的任务（待验证，勿写成通过）

- **Bitrise primary #64**：编译 + 181 个旧测试 + 6 个新测试（187 个）全过。本地 parse 只是语法筛查——类型 / 隔离 / 可用性错误只有 xcodebuild 能验。特别注意两处本地验不到的：新测试文件里的 `URLProtocol` stub + `Insecure.MD5` + actor 内测试（`@testable import` 下的 `ImageCache` 可注入 init、`CacheUsage.bytes` 的可见性）；macOS 分支的 token 在 iOS 目标下是否完全不参与编译（`#else` 分支，Bitrise 工程纯 iOS 目标——应无影响，以 Bitrise 为准）。
- **真机用例（chen 手机确认清单）**：
  1. 首页加载后滑动流畅，无肉眼卡顿；切平台后首页刷新无闪烁。
  2. 搜索输入即时出字、建议行不卡输入。
  3. 长列表（歌单几百首）快速滚动不掉帧、封面不闪白。
  4. 播放连续性：播 1 小时不卡、切歌即时；锁屏/控制中心进度正常。
  5. 内存：播 1 小时后切回首页，app 不变慢、不闪退（无 Instruments 曲线，只能凭体感 + 是否闪退判断）。
- **macOS 目视**：新碟上架双行架子在 Mac 上是否留白合理（66 是否合适）；长专辑名换 2 行时是否还挤占下一行。Bitrise 验不到（工程纯 iOS 目标），需 Mac 目视。
- **Instruments 测量（未做）**：FPS、滚动帧率、1 小时内存曲线——本阶段无设备无工具，未测；Phase 10 如有真机 + Instruments 再补数，不编。

## 11. 需要主 agent 决定的事

- **提交 + Bitrise primary #64**：本阶段不提交、不触发 Bitrise（任务书规定），请主 agent 接手。
- **Phase 10 派发**：本阶段完成后可派 Phase 10（最终验收发布）。
- **大文件不拆的决定**（§5.2）：请主 agent 确认记录——如以后要拆，单独立项、逐文件拆、逐个 Bitrise 验，不塞进性能阶段。
- **真机 + Mac 目视清单（§10）**：请主 agent 在交付 chen 测试 IPA 时，把真机用例与 Mac 目视项附在测试说明里——模拟器与 Bitrise 都验不到这些，只能 chen 手机 + Mac 确认。

## 附：完整改动文件清单

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/DesignSystem/Theme.swift` | +9：macOS `coverCardTextHeight = 66` |
| `Sources/HAoMusic/Features/Home/HomeView.swift` | +1/−5：删本地 `homeCoverCardTextHeight`，双行行高改读 token |
| `Tests/HAoMusicTests/ImageCachePerformanceTests.swift` | 新文件，6 个测试 |
| `HAoMusic.xcodeproj/project.pbxproj` | +4 行（新测试文件四项引用） |
