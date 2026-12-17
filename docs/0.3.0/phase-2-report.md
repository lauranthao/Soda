# HAoMusic 0.3.0 — Phase 2 播放器 完成报告

分支 `hao-music-0.3.0-deep`，基于 Phase 1 完成点 `b020363`。21 个文件（20 改 + 1 新），568 增 / 86 删。**未提交、未推送**——git 由主 agent 做。未开 Phase 3。

## 改了什么

### A. 播放器 UI（任务书 §四，Apple Music 感觉 + HAo 品牌）

**音量回来了（chen 2026-12-03 定，按任务书加）。** `player.volume` 本来就存在且已接线（`@Published Float`，didSet 写 `engine.volume` + UserDefaults `player.volume`，默认 0.8）——以前只拆了 UI，没拆状态。所以 Phase 2 只加 UI，不动引擎：

- `Features/Player/NowPlayingControlsView.swift`：新增 `NowPlayingVolumeRow`（iOS only）——扬声器图标 + `Slider(value: $player.volume, in: 0...1)`，白色（页面强制深色）。放在 `NowPlayingControlsView` 的 transport 下面（transport 抽成 `transportRow`，body 变 VStack，间距 `Theme.Spacing.component` 16）。覆盖 regular / classic / vinyl 三个布局。
- `Features/Player/NowPlayingView.swift`：`immersiveControls` 里 `CompactTransportControls()` 下面加同一行。覆盖 immersive / compact 两个布局。vinyl 共用这个 block，一并得到。
- minimal / landscape 不加（空间不够，按计划）。
- `settings.volume` 死键删了（`SettingsManager.swift` 的 `Keys.volume` 常量，复查全仓 0 引用）：活的状态是 `player.volume`，不迁移——迁移会丢掉已存用户的音量值。
- 两个过时注释改掉：`RoutePickerButton.swift:115` 的 `VolumeControl`（已不存在的类名，现改称 volume slider）；`PlayerBar.swift:254-255` 的“音乐播放器里没有音量”铁律注释（已过时，改成“音量在正在播放页，播放条只留 route picker”）。

### B. 引擎修复（审计 §8 Phase 2，逐项）

- **B1 严格分平台隔离**（chen：“各平台只用自己真实数据”）：`Core/Models/Track.swift` 新增 `isNetEaseResolvable`——`(platformSong?.source == .netease || platformSong == nil) && (qqMid?.isEmpty ?? true)`，即 QueuePrefetcher 原来内联 guard 的原样抽取。三个调用点：`PlayerServiceIOS.resolveAndLoad` 的 NetEase 分支（`if !officialFailed, track.isNetEaseResolvable`）、`MusicAPI.songPlaybackDownloadResource`（`if track.id > 0, track.isNetEaseResolvable`——id 门 alone 不够，外国 track 的 id 也可能是正数）、`QueuePrefetcher.resolveSongURL`（内联 guard 改调谓词，行为不变）。本地 track 读 `true`（无平台句柄），但播放时本地分支先返回、永远到不了 NetEase 端点；prefetcher 容忍这次失败查询。已写测试钉住。
- **B3 下一首预解析**（不是 crossfade——iOS 没有 crossfade，只缩短切歌间隙）：`PlayerServiceIOS` 新增 `PreresolvedURL`（trackID / url / servedQuality / sourceName / cacheable / durationMS / createdAt）+ `maybePreresolveNext()` / `preresolveOfficialURL(for:quality:)` / `takePreresolvedURL(for:)`。0.2s `addPeriodicTimeObserver` 里剩 <10s、正在播、非离线队列、非单曲循环、下一首非本地/非已下载、无进行中任务时触发；只跑官方链（QQ vkey → platform `songURLs` → NetEase，同样顺序），**不跑解锁链**（toast 和失败记忆属于真实播放），失败不记不报。`resolveAndLoad` 里本地/lease/缓存之后、QQ 分支之前消费；`officialFailed` 重试时不消费（官方流已标记死亡）；60 秒过期丢弃（签名可能失效）。安装路径按来源分流：NetEase 走 `loadResolvedURL`（带缓存），QQ/平台走 `installResolvedAsset`（直接装，和原来各分支一致）。`startPlaying` 里取消旧任务、清空旧条目。
- **B2 `isResolving`**：race 是真的——`startPlaying` 里 `isPlaying = true` 在任何音频 resolve 之前。`@Published private(set) var isResolving`，`startPlaying` 置 true，resolve Task 末尾 generation 相符时清掉（本地歌同一 runloop 内 true→false，不闪）。三处 spinner：`NowPlayingControlsView.playPauseButton`、`CompactTransportControls`（共用 `ResolveSpinner` + 文件内 `isShowingResolveSpinner(_:)` helper，`#if os(iOS)`——macOS 的 PlayerService 没有这个 flag）、`IOSMiniPlayerBar`（`.tint(.primary)`，跟迷你条主题走）。边界：mid-stream 死亡后的 `openAnotherSource` 重试不置 flag——重试是同一 generation 内的第二次 resolve，flag 已在第一次 resolve 返回时清掉；要覆盖需改计数器，超出 B2 范围，留待以后。
- **B11 `waitForItemOutcome` → continuation**：100ms 轮询改成 `CheckedContinuation` + 12s 超时 Task。KVO `.readyToPlay` 分支在 `itemBecameReady` 之后 resume `.loaded`，`.failed` 分支先 resume `.failed` 再调原 handler（handler 在 open loop 期间本来就 early-return：`handleUnblockItemFailure` 靠 `openingUnblockGeneration`，`handleItemFailure` 靠 `currentUnblockSourceID == nil`）。wait 开始时先看一眼 `item.status`（已决定的直接返回，不等永远不会再来的回调）。take-and-clear 保证恰好 resume 一次；`startPlaying` 里超前 `startPlaying` 会以 `.superseded` resume 挂起的 waiter。计划时假想的 `clock.onSecondElapsed` 不存在——真正的 0.2s 观察者是 `addPeriodicTimeObserver`（B3 触发点也接在那里）。
- **B4**：`fmAdvance` 两处 `qishuiFeedState!` → `if let feedState = qishuiFeedState`。
- **B10**：同两处 feed 调用包 `do/catch`；非取消错误 → `reportFMFailure(PlaybackFailure.describe(error))` + return（第一处）/ 仅上报（第二处是后台 refill，新歌已在播）；只有真正空页才报“此场景暂无更多推荐”。取消静默结束。
- **B9**：`PlayerServiceIOS` 五处 `print` → `Self.resolveLog.error(...)`（沿用文件内已有 pattern）。CachingAudioResourceLoader 的 17 处不在 brief 范围内，未动。
- **B12**：`completedTrackIDs` 全仓 0 读者（只剩声明/重置/append 三处），三处全删。
- **B5**：**核实不可复现，未改代码**——iOS 上 `upcomingTracks` 是 `[Track]`，没有 FM 行；FM 模式返回 `playNextList`（空）；`fmUpcoming` 不出现在任何 view 文件；`Panels.swift` 无 FM 引用；`upcomingCandidate` 传 `fm: []`，所以 `jumpToUpcoming`/`removeUpcoming` 里的 `.fm` early-return 是到不了的防御代码。`IOSPlaybackQueueView.swift` 未动。
- **B6**：`SleepTimer.schedule` 的 `precondition` → `guard minutes > 0 else { return }`（唯一调用方传 15/30/45/60/90，但 timer 不能让 app 崩）。
- **B7**：`VinylTurntableView` 两处 `DispatchQueue.main.asyncAfter(+0.22s)` 重置 + `onChange(trackId)` 里的 320ms `Task.sleep`，改成存在 `@State` 里的可取消 Task（cancel-before-start + onDisappear 取消），两个 asyncAfter 合并成 `scheduleSlideReset(from:)` 一个 helper（0.22s 不变）。
- **B13**：`KaraokeLyricLine.swift` 两个 `KaraokeLineView`（macOS NSView + iOS UIView）各加 `deinit { displayLink?.invalidate() }` 安全网（`stop()` 本来就会 invalidate，这是 view 未 stop 就被丢掉时的兜底）。

### C. 性能（审计 §5）

- **R1 直接分桶**：`AudioSpectrum` 新增 `waveformBucketRanges(sampleCount:bucketCount:)`（store 方法 + 公开转发）——直接从 ring 读 min/max，边界数学与 `VisualizerStyle.waveformBuckets` 完全一致，`SpectrumWaveformView` 的 live 分支改调它，不再每帧拷 24k snapshot 数组。`waveformSnapshot` 保留（公开 API，不删）。
- **R2 背景模糊**：`NowPlayingView.applyArtwork` 只在每首歌**第一次**到达时 bump `artworkGeneration`（seeded/preview/full 原来 bump 三次，模糊背景重渲染三次；后到达的仍更新封面和配色，full 图失败时留 preview 背景而不是上一首的旧背景——与 brief 字面“只 final”有偏差，见下）。`NowPlayingBackdropView` 四分之一尺寸渲染 + blur radius 20 + scaleEffect(4×1.24)（80 等效，约 1/16 成本）。
- **R3**：`VisualizerBandFrame` 的 TimelineView 间隔在 drive 是 `.decorative` 时变 0.1（~10fps），live/flat 保持 30fps；`VisualizerDrive` 加 `Equatable`（合成实现）以便比较。

### D. 离线歌词分平台（审计 §2.3 缺口）

- `OfflineMetadataStore` 新增 `offlineLyrics(for:)` 静态 helper：QQ → `QQMusicAPI.shared.lyric` + 手工拼 `LyricResponse`（与 `loadLyrics` 同款构造）；酷狗/汽水/波点 → `PlatformMusicAPI.shared.lyric`；网易 → `MusicAPI.lyric`。`QueuePrefetcher.keepPlaybackData` 和 `OfflineMetadataStore.fetchDisplayData` 都改调它（原来两处都是 NetEase-only，外国 track 抛 `requireNetease` 被 `try?` 吞掉、存不到歌词）。
- 同类缺口在 macOS 有两处（`LyricsSidecar.fetchAndWrite`、`PlayerService.swift:3104` 的 loadLyrics），**未动**：Phase 2 是 iOS，macOS  twin 留待 Phase 10。

## 与 brief/计划的偏差（逐项交代）

1. **R2a 不是字面的“只 final 图才 bump”**：seeded/preview/full 同一首歌三次到达；只 final 才 bump 会在 full 图失败时留下上一首的旧背景。改成“每首歌第一次到达 bump”，full 失败时留 preview 背景。这是故意的偏差，行为更安全。
2. **B2 不覆盖 `openAnotherSource` 重试**：见 B2 段末尾。重试窗口比初始 resolve 窄得多（歌已响过才死），且要覆盖需 resolve-in-flight 计数器，超出审计原意。
3. **B3 触发点**：计划写的是“0.2s PlaybackClock observer”——实际代码里没有这个回调，`PlaybackClock` 只是个 `@Published progress`，真正的 0.2s tick 是 `addPeriodicTimeObserver`。触发点接在那里，语义相同。
4. **R1 无单元测试**：`AudioSpectrumUITests` 的文件原则是“不碰 singleton”，新方法是 store 上的实例方法，绕不开 singleton；边界数学是逐字照搬已测的 `waveformBuckets`，靠代码审查 + Bitrise 编译 + 真机看波形。B1 和 B6 有测试。

## 测试

新增 9 个测试，预期总数 **216 + 9 = 225**：

- `Tests/HAoMusicTests/TrackIdentityTests.swift`（新文件，7 个）：NetEase true；QQ / 酷狗 / 汽水 / 波点 false；**正数 id 的外国 track 仍 false**（`id > 0` 门 alone 会漏掉的 case）；本地 track true（附注释说明为什么）。
- `Tests/HAoMusicTests/SleepTimerTests.swift`（+2 个）：`schedule(afterMinutes: 0)` / `(-5)` 不崩、不留 state、不写持久化 key。

**pbxproj 已接线**：`TrackIdentityTests.swift` 按 Phase 1 的 4 处 pattern 接入（PBXFileReference + PBXBuildFile + group children + test target PBXSourcesBuildPhase），`git diff` 核实正好 4 行插入。两个新 ID 经 grep 确认全仓唯一。

本地验证（screen only，Bitrise 才是 gate）：
- `swiftc -parse`：19 个改动源码文件全部通过；两个测试文件无语法错误（`no such module 'HAoMusic'` 是 standalone parse 的预期报错，已滤掉）。
- grep 核查：`print(` 在 PlayerServiceIOS = 0；`completedTrackIDs` 全仓 = 0；`qishuiFeedState!` = 0；`settings.volume` / `Keys.volume` / `VolumeControl` 全仓 = 0；新/改测试文件里 `XCTAssert...await` = 0。
- **未跑**：xcodebuild / Bitrise（无 Xcode 环境）。主 agent 触发 Bitrise primary（分支 `hao-music-0.3.0-deep`，不要用 commit hash），预期 225 个测试，重点看总数是否从 216 涨到 225（Phase 1 的 #79 教训：总数不涨 = 新测试没跑）。

## 布局复查（brief 要求 review 4 个布局）

`NowPlayingView` 实际有 7 个布局函数，音量行覆盖其中 5 个：regular（`leftColumn`）、classic（`classicCompactLayout` 两分支）、vinyl（`vinylCompactLayout`）走 `NowPlayingControlsView` 内置的行；compact、immersive 走 `immersiveControls` 里的行。minimal（`MinimalTransportControls`）和 landscape（`landscapeTransportRow`）按计划不加。regular 的 `leftColumn` 上下有 Spacer 吸收新增的 ~46pt（16 间距 + 约 30 行高），不溢出。亮/暗/跟随系统：播放页强制深色，音量行白色系与 transport 一致；迷你条 spinner 用 `.primary` 跟随主题；其余改动不碰颜色。

## 待 chen 手机确认（不是测试项）

- 音量行在 immersive / classic / regular / vinyl 四类布局里位置、间距、手感（Slider 拖动是否跟手）。
- 切歌间隙是否肉眼变短（B3 预解析）；弱网下切歌是否仍正常（预解析失败时走正常 resolve）。
- 正在解析时 transport 和迷你条显示 spinner 而不是暂停图标（B2）。
- 波形、背景模糊、可视化在真机上的观感与性能（R1/R2/R3 都是同值改动，理论上观感不变）。
- 离线歌词：QQ/酷狗/汽水/波点歌曲缓存后离线是否有歌词（§2.3 修复）。
- FM 汽水场景断网/空页时的提示文案（B10）。

## 下一步

主 agent：复查 → commit → push → Bitrise primary（分支触发）。通过后报 Phase 2 给 chen，等他点头再开 Phase 3。

## 主 agent 复核补记（2026-12-03）

- **B4 补记**：报告“`qishuiFeedState!` = 0”只对 iOS 文件成立。同款强制解包在 macOS-only 的 `PlayerService.swift:929、:958` 还剩两处——那是 macOS 引擎的 `fmAdvance`，错误语义与 iOS 不同（ToastCenter vs `reportFMFailure`），且 iOS 的 Bitrise 构建根本不编译 macOS 代码，留待 Phase 8/10 的 macOS 腿处理，不在本腿改。
- 其余复核：21 文件 568+/86- 与报告一致；`isNetEaseResolvable` 谓词 + 三处调用点已核；`crossfade` 在 PlayerServiceIOS 中 0 处（没引入）；`resolveGeneration` 仍在（46 处）；音量状态接线（`engine.volume` + UserDefaults `player.volume`，默认 0.8）已核；`settings.volume` / `VolumeControl` / `completedTrackIDs` 全仓 0；新测试文件 pbxproj 接线 4 行插入已核；测试总数 225（216 + 9）已核。
