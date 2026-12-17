# Phase 8 报告 — Lock Screen（锁屏增强）

- 分支：`hao-music-0.2.0-deep`（HAoMusic2），基于 Phase 7 提交 `b7eda89`
- 状态：**DONE — Bitrise primary #63 SUCCESS（2026-12-02 01:31，2m24s，181/181，0 失败）。**
- 规则复述：开工前已按任务书复述 7 条适用规则 + Phase 3/4/5/6/7 教训；无规则冲突，未就地决定任何冲突项（拿不准的选择全在 §5/§11）。

## 0. 结论

- **基线审计结论：`NowPlayingManager` 本身已经很完整**——Phase 8 不是重写，是审计 + 补三个真缺口。元数据（标题/歌手/专辑/时长）、进度同步（~2Hz tick，暂停发 rate 0）、播放/暂停/上下首/远程拖动、Session 激活失败重试 + 回落共享 center、命令注册/释放（回落时先注销旧 center 全部命令）、播放结束/停止后清理，基线里都有且接线正确。本阶段只动了 `NowPlayingManager.swift` 一个源文件 + 1 个测试文件。
- **缺口 1（真 bug，队列位置从未发布）：** `attach` 的注释一直声称发布的字典包含 queue count，但全仓 grep `PlaybackQueueCount` / `PlaybackQueueIndex` 是 0 处——锁屏/CarPlay 从来看不到“第 n 首 / 共 m 首”。本阶段补上：`updateMetadata` 发布 `MPNowPlayingInfoPropertyPlaybackQueueIndex/Count`，默认从已 attach 的 player 读（`currentIndex` / `activeQueue.count`），FM 模式不发（电台没有队列位置）；显式参数只供测试覆盖，生产调用点一个不用改。
- **缺口 2（真竞态，旧封面可能复活）：** `updateMetadata` 只靠 `artworkTask?.cancel()` 防旧封面——取消是协作式的，已通过 guard 的旧 fetch 仍可在新元数据发布后把旧封面写回去；更糟的是 `clear()` 之后，一个已通过 guard 的旧 apply 会把仅含封面的字典重新发布，锁屏上出现无标题的幽灵封面。本阶段加 `artworkGeneration` 单调令牌：每次 `updateMetadata` / `clear()` 都 +1，apply 时核对世代，不符就丢。
- **缺口 3（可观测性缺失）：** Session 激活失败与回落共享 center 全程零日志——重签包上锁屏变黑时无从诊断。本阶段加 `os.Logger`（`sb.moe.kumone` / `now-playing`，与 `CDNHost` / `PlaybackHistoryReporter` 同款），激活失败与回落各记一条 error 日志；成功路径不记，避免刷屏。
- **不改的决定（各有核实，见 §5）：** `clear()` 不注销远程命令——命令必须在切账号后继续工作，handler 本身以 `hasCurrentTrack` 守门，无当前曲目时回 `.noActionableNowPlayingItem`；队列尾自然结束时锁屏保留最后一首暂停态（Apple Music 同款行为，不是僵尸数据）；`HAoMusicApp.swift` / `Info.plist` / `PlaybackLifecycle.swift` / `PlaybackState.swift` 零改动（音频后台模式已在、入口不拥有 Now Playing 逻辑、生命周期只管同步与 checkpoint、状态结构只是持久化模型）。
- **单套 API 确认：** 全仓 grep `MPRemoteCommandCenter` / `MPNowPlayingInfoCenter` / `MPNowPlayingSession` 只有 `NowPlayingManager.swift` 一个文件在碰——没有第二套，不存在混用。
- **CarPlay：零改动**（git diff 无 CarPlay 文件；锁屏改动只动 Now Playing 发布路径，CarPlay 的 Now Playing 屏读同一份 center 数据）。
- 新增 **5 个测试**，总数 176 → **181**。改动 2 个文件（1 源 + 1 测试），pbxproj 不动（无新文件）。
- 本地检查：`swiftc -parse` **2/2 通过**（仅语法筛查）；磁盘审计 282 个 app 文件、缺失 2 个（已知 `+` 文件名误报，Phase 0–7 同款，本阶段未碰）；pbxproj 严格解析通过（687 个对象，与 Phase 7 相同——无新文件，无需改 pbx）。
- 待主 agent：提交、Bitrise primary #63，然后派 Phase 9。

## 1. 改动清单

### 1.1 新增文件（0 个）

无。

### 1.2 修改的文件（2 个）

- `Core/Player/NowPlayingManager.swift`（+71/−4）：队列位置发布、`artworkGeneration` 令牌、Session 生命周期日志（见 §1.2.1）。
- `Tests/HAoMusicTests/NowPlayingRateTests.swift`（+76）：5 个队列位置测试（见 §8）。
- `HAoMusic.xcodeproj/project.pbxproj`：**不动**（无新文件）。
- 未碰的文件（明确）：`PlayerServiceIOS.swift`、`PlayerService.swift`（macOS）、`PlaybackState.swift`、`Features/Player/PlaybackLifecycle.swift`、`App/HAoMusicApp.swift`、`Sources/HAoMusic/Resources/Info.plist`（音频后台模式 `audio` 已在）、全部 CarPlay 文件（`Core/CarPlay/` 三个文件）、`SettingsManager.swift`、全部平台 API、缓存/下载/断点续传、歌词/评论/均衡器、后台播放。生产调用点（12 处 `updateMetadata`）**一个没动**——新参数全带默认值。

#### 1.2.1 NowPlayingManager.swift 改动明细

- `import os` + `private static let log = Logger(subsystem: "sb.moe.kumone", category: "now-playing")`（与 `CDNHost` 同款 import 与 subsystem）。
- `private var artworkGeneration = 0`（单调令牌）。
- `private var queuePosition: (index: Int, count: Int)?`：从已 attach 的 player 读 `currentIndex` / `activeQueue.count`；`player` 为 nil、FM 模式、`currentIndex < 0`、队列为空、`index >= count` 时返回 nil。两个平台的 `PlayerService` 类都有同名同类型三个成员（iOS `:122`/`:155`/`:175`；macOS `:137`/`:175`/`:188`），读法两边一致；`PlayerService` 是 `@MainActor`，与 manager 同 actor，无隔离问题。
- `updateMetadata(for:duration:playbackRate:queueIndex:queueCount:)`：新参数 `queueIndex: Int? = nil, queueCount: Int? = nil`，全带默认值；显式值优先，否则读 `queuePosition`；两个都有值才写进字典（缺一个就不发，不发半截数据）。`updateElapsed` 不动——它只改 elapsed/rate 两个键，队列键留在 `info` 字典里随 tick 一起发布。
- 封面世代：`updateMetadata` 里 `artworkTask?.cancel()` 之后 `artworkGeneration += 1` 并捕获 `generation`（注意：+1 在 `guard let url` 之前——没有封面的歌也要让上一首的 fetch 失效）；apply 闭包的 guard 加 `generation == self.artworkGeneration`。`clear()` 里同样 `artworkGeneration += 1`（已通过 guard 的旧 apply 否则会把仅含封面的字典重新发布）。
- 日志三处（只记失败，不记成功）：
  - `attach` 的 `becomeActiveIfPossible` 失败：error 日志，说明下次 publish 会重试、再失败则回落。
  - `reclaimSessionIfNeeded` 的重试失败：error 日志；`playing` 时才走 `fallBackToSharedCenters()`（原有逻辑不变）。
  - `fallBackToSharedCenters()` 入口：error 日志，说明元数据与命令已改发共享 center。
  - 节流：reclaim 本来就有 2 秒重试间隔 + `activationAttemptInFlight` 守门，失败日志最多 2 秒一条，不会刷屏。

## 2. 目标逐项对照（策划书 Phase 8 目标）

| 目标 | 基线状态 | 本阶段动作 |
|---|---|---|
| 歌曲元数据完整（标题/歌手/专辑/时长） | ✅ 已有（`updateMetadata` 全四项 + elapsed 0 + rate + `MediaType.audio`） | 未动 |
| 封面更新：切歌后跟换，不留上一首 | ⚠️ 基本有，但有竞态（取消是协作式）+ `clear()` 后幽灵封面 | ✅ `artworkGeneration` 令牌（§1.2.1） |
| 进度同步：锁屏进度与实际一致，播放/暂停状态一致 | ✅ 已有（tick 超过 0.45s 才发布，~2Hz；暂停发 rate 0） | 未动 |
| 播放/暂停、上一首、下一首、远程进度拖动 | ✅ 已有，全部带 `hasCurrentTrack` 守门；seek 走 `changePlaybackPositionCommand` → `player.seek(to:)`（系统侧已把 position 夹在 [0, duration] 内） | 未动 |
| Session 激活失败后的恢复 | ✅ 重试 + 回落逻辑已有；❌ 零日志、不可观测 | ✅ 三处 error 日志（§1.2.1） |
| 命令注册和释放 | ✅ attach 注册、回落时先注销旧 center 全部命令再注册新 center；`attach` 每进程一次（两个单例 init 各调一次，iOS/macOS 是同名不同文件、不重复编译） | 未动（`clear()` 不注销是刻意决定，§5.2） |
| 播放结束或停止后清理锁屏信息 | ✅ `clear()` 存在，双平台都在切账号/清空状态时调（iOS `:2368`、macOS `:4338`）；队列尾自然结束保留最后一首暂停态（Apple Music 同款，§5.3） | 未动（只给 `clear()` 加了世代 +1，防幽灵封面） |
| 队列位置“n of m” | ❌ **缺失**：注释声称有，代码从未发布 | ✅ 新增发布（§1.2.1） |

## 3. UI（不碰）

- 本阶段**零 UI 改动**：锁屏、控制中心、动态岛、CarPlay Now Playing 屏全部由系统渲染同一份 `MPNowPlayingInfoCenter` 数据；不画自己的锁屏 UI，不新增任何视图、颜色、字号。
- 零紫色、零硬编码颜色、零新本地化串。

## 4. 本地化

- 无新增串。日志文案是英文诊断信息，不进 `Localizable.strings`（与全仓日志惯例一致）。

## 5. 决定事项

### 5.1 队列位置的读取方式——manager 读 player，不改 12 个调用点

- 备选 A（调用点传参）：12 处 `updateMetadata` 调用点（iOS 4 处、macOS 8 处）各传 `currentIndex` / `activeQueue.count`——改动面大，且恢复路径（`currentIndex` 可能为 -1）的传值容易各写各的。
- 备选 B（manager 读 player，本阶段采用）：`queuePosition` 一处读，全部调用点零改动；`updateMetadata` 只在“有队列位置”时发两个键，没有就一个不发。测试用显式参数覆盖发布路径，用 player-state 回落测试覆盖推导路径（§8）。
- FM 模式不发：`isFMMode` 时返回 nil——电台没有“第 n 首 / 共 m 首”，发了是假数据。

### 5.2 `clear()` 不注销远程命令——刻意决定

- 注销了命令，切账号后锁屏/耳机按键会一直失灵到下次 `attach`——而 `attach` 每进程只跑一次（单例 init），等于永久失灵。
- 不注销是安全的：每个命令 handler 都以 `hasCurrentTrack` 守门，无当前曲目时回 `.noActionableNowPlayingItem`；`clear()` 本身只清 `info` + `playbackState = .stopped` + like 失效，不留可误触的状态。
- 结论：`clear()` 保持只清数据、不动命令；本阶段只给它加了 `artworkGeneration += 1`（防幽灵封面）。

### 5.3 队列尾自然结束保留最后一首暂停态——不是僵尸数据

- 核实：iOS `advanceToNext` 尾部（`:913` 起）自然结束时 `isPlaying = false; progress = 0; engine.replaceCurrentItem(with: nil)` + `updateElapsed(0, rate: 0)`——锁屏继续显示最后一首、进度 0、暂停态。macOS 同款（`:556` 注释 "The deck drained (queue end)"）。
- 这是 Apple Music 的行为：播完最后一首，锁屏不清空。`clear()` 只在切账号/清空状态时调。结论：不改。

### 5.4 动态岛 / 耳机线控 / 蓝牙媒体按键——无单独代码

- 动态岛读同一份 Now Playing info；线控/蓝牙按键走同一套远程命令（play/pause/next/prev）。本阶段无新增接线，全部列为真机用例（§10）。

### 5.5 `settings.volume` 与 LoginSheet——本阶段无关，不动

- Phase 7 的两项（死键评估、QR 图标误数）已有结论，本阶段文件清单里没有它们，零改动。

## 6. 逐项回归检查表

| 检查项 | 结果 | 证据 |
|---|---|---|
| 元数据完整（标题/歌手/专辑/时长） | ✅ 未破坏 | `updateMetadata` 的 info 字典只加了两个键，四项原值一行未动（§9 diff） |
| 封面：切歌换封面、不留旧封面 | ✅（代码层面） | `artworkGeneration` 令牌 + `clear()` 内 +1；旧 fetch 的 apply 世代不符即丢。真机目视待验证（§10） |
| 进度同步 + 播放/暂停状态 | ✅ 未破坏 | `updateElapsed` 一行未动；tick 逻辑未碰 |
| 播放/暂停/上下首/远程拖动 | ✅ 未破坏 | 命令注册代码一行未动；`registerRemoteCommands` 未碰 |
| Session 激活失败恢复 + 可观测 | ✅（代码层面） | 重试 + 回落逻辑未动；新增三处 error 日志。真机抢占恢复待验证（§10） |
| 命令注册/释放无重复响应 | ✅ 未破坏 | `attach` 每进程一次（单例 init）；回落时先注销旧 center 全部命令（05-F15 逻辑未动）；全仓只有本文件碰两套 center API |
| 播放结束/停止后清理 | ✅ 未破坏 | `clear()` 语义不变，只加世代 +1；双平台调用点未动 |
| 队列位置“n of m” | ✅（代码层面） | 显式参数 2 测试 + 回落 1 测试 + tick 保持 1 测试（§8）；FM 不发。真机目视待验证（§10） |
| 不混用两套 Now Playing API | ✅ | 全仓 grep：三类 API 只出现在 `NowPlayingManager.swift`（§9） |
| CarPlay 不破坏 | ✅（代码层面） | git diff 无 CarPlay 文件；CarPlay Now Playing 屏读同一份 center 数据。真车待验证（§10） |
| 五平台 / 播放引擎 / 缓存 / 下载 / 歌词 / 评论 / 均衡器 / 后台播放 | ✅ 未破坏 | 以上文件全部未碰；改动只触及 Now Playing 发布路径 + 1 个测试文件 |
| 现有 176 个测试不删不坏 | ✅（本地计数） | 总数 176 → 181，新增 5 个，旧测试文件零改动（除本文件）。编译 + 通过待 Bitrise（§10） |
| 锁屏不显示假数据 | ✅ | 队列位置缺失时不发键；无封面时不发封面；FM 不发队列位置 |
| 音乐播放器零音量 UI | ✅ | 本阶段零 UI |
| 全仓零紫色 | ✅ | 改动文件 grep 验证（§9） |

## 7. 发现的问题

- **真缺口 1——队列位置从未发布（已修）：** `attach` 的注释“which the automatic publisher would omit”后列举 "(elapsed time, queue count, artwork)"，但 `updateMetadata` 的字典里从来没有 `PlaybackQueueIndex/Count`，全仓 grep 0 处。锁屏/CarPlay 因此看不到“第 n 首 / 共 m 首”。修法：`queuePosition` 从 player 读 + `updateMetadata` 发布（§1.2.1）。
- **真竞态 2——旧封面可能在新元数据后发布（已修）：** 只靠 `artworkTask?.cancel()`，取消是协作式的；`clear()` 之后已通过 guard 的旧 apply 还会把仅含封面的字典重新发布（幽灵封面）。修法：`artworkGeneration` 令牌，`updateMetadata` / `clear()` 各 +1，apply 核对世代。
- **缺口 3——Session 激活失败零日志（已修）：** `attach` 的 `becomeActiveIfPossible { _ in }` 直接丢弃结果，重签包上锁屏变黑时无从诊断。修法：三处 error 日志（§1.2.1）。
- **审计时确认无问题的三件事（不改）：** `PlayerService` 与 `PlayerServiceIOS` 是同名不同文件（iOS/macOS 各编一个），不存在“基类 init + 子类 init 两次 attach”的重复注册——双重注册的担心不成立；`clear()` 不注销命令是刻意决定（§5.2）；队列尾保留最后一首暂停态是标准行为（§5.3）。
- **磁盘审计的 2 个 NO_FILEREF 是已知误报**：`CachingAudioResourceLoader+Delegates.swift` 与 `SyncRecord+Presentation.swift`——两个文件名都带 `+`，是审计脚本的已知误报类（Phase 0–7 同款）；本阶段未碰这两个文件。

## 8. 测试

- `Tests/HAoMusicTests/NowPlayingRateTests.swift`（+76 行，5 个新测试；总数 176 → **181**）：
  - `testQueuePositionPublishedWhenProvided`：显式 queueIndex 2 / queueCount 5 → 发布为 `PlaybackQueueIndex` 2 / `PlaybackQueueCount` 5。
  - `testQueuePositionIndexZeroIsValid`：显式 0 / 1 → 发布（index 0 是真实位置，防 `> 0` 误写）。
  - `testUpdateElapsedKeepsQueuePosition`：metadata 带队列 → `updateElapsed(10, rate: 1.0)` → 队列键仍在（tick 只动 elapsed/rate）。
  - `testClearDropsQueuePosition`：metadata 带队列 → `clear()` → `nowPlayingInfo` 为 nil（整字典清掉，队列键不留）。
  - `testQueuePositionFallsBackToPlayerState`：不传显式参数，断言发布值与 `PlayerService.shared` 的实时状态一致（ present 当且仅当非 FM 且 `currentIndex >= 0` 且队列非空且 `index < count`）。先读 player 状态、再 publish，全程同步 `@MainActor` 无挂起点，测试宿主恢复了什么队列都不影响确定性。
- **封面世代令牌没有单元测试**：竞态是时序相关的，`ImageCache` 走网络/磁盘，测试里无法确定性地复现“旧 fetch 在新元数据后发布”——不写假测试充数，靠代码审查 + 真机切歌目视（§10）。
- **日志没有单元测试**：`os.Logger` 输出不进断言；三处日志只在失败路径触发，正常测试跑不到。靠代码审查。
- 旧测试文件：**除本文件外零改动**。`NowPlayingRateTests` 原有 5 个测试一行未动。
- 注意：本文件是 Xcode-only（`NowPlayingManager` 依赖的 AVFoundation / MediaPlayer 在 Linux Swift 工具链不存在），与 Phase 6 的 W3 注释一致——Linux 下 parse 只作语法筛查。

## 9. 本地验证证据

- `swiftc -parse`（Linux Swift 6.2，**仅语法筛查，不是编译证明**）：2/2 通过，零输出——`NowPlayingManager.swift`、`NowPlayingRateTests.swift`。
- 磁盘审计：`python3 ~/workspace/.tmp/disk-phase-audit.py`——282 个 app 文件，缺失 2 个（§7 的已知 `+` 误报）；本阶段无新文件。
- pbx 严格解析：`python3 ~/workspace/.tmp/pbx_strict_parse.py`——PARSE OK，687 个对象（与 Phase 7 相同——无新文件，pbxproj 未动）。
- 关键 grep：
  - `MPRemoteCommandCenter` / `MPNowPlayingInfoCenter` / `MPNowPlayingSession`：全仓只在 `NowPlayingManager.swift` 一个文件（单套 API，§6）。
  - `func test` 总数：181（176 + 5）。
  - 零紫色：改动文件无 `purple`。
  - `settings.volume`：未碰（本阶段文件清单外）。
- `git diff --stat`：2 个文件改动（143 insertions / 4 deletions）。diff 已通读：`artworkGeneration += 1` 在 `guard let url` 之前（无封面的歌也要让上一首 fetch 失效）；`queuePosition` 三个守门条件（FM / index / count）齐全；三处日志只在失败分支。

## 10. 尚未完成的任务（待验证，勿写成通过）

- **Bitrise primary #63**：编译 + 176 个旧测试 + 5 个新测试（181 个）全过。本地 parse 只是语法筛查——类型 / 隔离 / 可用性错误只有 xcodebuild 能验。特别注意两处本地验不到的：`queuePosition` 读 `player.activeQueue` / `currentIndex` / `isFMMode`（两个平台 `PlayerService` 的同名成员，类型须一致）；`import os` + `Logger(subsystem:category:)` 在 iOS 16 部署目标下的可用性（与 `CDNHost` 同款写法，已过 Bitrise）。
- **真机用例（chen 手机确认清单，模拟器验不准，逐项列出）**：
  1. 锁屏元数据：标题 / 歌手 / 专辑 / 时长四项正确。
  2. 锁屏封面：切歌后封面跟着换，不留上一首；无封面的歌不显示假图；快速连切三首，封面最终停在当前一首。
  3. 锁屏进度：进度条与实际播放一致；暂停时进度停住、状态显示暂停；恢复后继续走。
  4. 控制中心：播放/暂停、上一首、下一首、拖动进度条全部可用；喜欢（心形）状态与 app 内一致。
  5. 动态岛：播放时显示当前歌曲；点按动态岛的行为与基线一致（不打开 app，见 Phase 0 结论）。
  6. 耳机线控 / 蓝牙耳机媒体按键：单击播放/暂停、双击下一首、三击上一首。
  7. 远程拖动：锁屏进度条拖动后 app 内进度同步跟上。
  8. 切歌后封面更新：见第 2 项（快速连切是竞态回归项）。
  9. 别的 app 抢占后恢复：播着歌时打开别的音频 app 抢走播放，回来点播放——锁屏恢复显示；重签包上激活失败时，锁屏仍可用（回落共享 center），且日志里有 error 记录可查。
  10. 队列位置：锁屏/CarPlay Now Playing 显示“第 n 首 / 共 m 首”（新功能，iOS 锁屏不一定外显，以控制中心/CarPlay 为准）；FM 模式不显示队列位置。
  11. 播放结束：最后一首播完，锁屏保留最后一首暂停态（不是清空、不是僵尸数据）。
  12. 切账号：切账号后锁屏旧信息清掉，不留上一账号的歌。
- **macOS 目视**：macOS 无锁屏——本阶段 macOS 侧只有队列键随 `updateMetadata` 一起发（同一份代码），Bitrise 验不到 macOS 行为；Mac 的“现在播放”菜单栏/控制中心表现需 Mac 目视（低优先级，iOS 是主战场）。
- **旧设置升级保留**：本阶段不碰设置，无影响。

## 11. 需要主 agent 决定的事

- **提交 + Bitrise primary #63**：本阶段不提交、不触发 Bitrise（任务书规定），请主 agent 接手。
- **Phase 9 派发**：本阶段完成后可派 Phase 9（Performance）。
- **真机用例清单（§10）**：请主 agent 在交付 chen 测试 IPA 时，把 12 项真机用例附在测试说明里——模拟器与 Bitrise 都验不到这些，只能 chen 手机确认。

## 附：完整改动文件清单

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Core/Player/NowPlayingManager.swift` | +71/−4：队列位置发布、`artworkGeneration` 令牌、Session 生命周期日志 |
| `Tests/HAoMusicTests/NowPlayingRateTests.swift` | +76：5 个队列位置测试 |
