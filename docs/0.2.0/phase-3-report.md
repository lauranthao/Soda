# Phase 3 报告 — Player（播放器视觉升级 + 大 UI 拆分）

- 分支：`hao-music-0.2.0-deep`（HAoMusic2），基于 Phase 2 提交 `2d26ca8`
- 状态：**DONE — Bitrise primary #55 SUCCESS（2026-12-01 23:21，2m26s，117/117，0 失败）。#53/#54 的编译错均已修（见 §8）。**
- 规则复述：开工前已按任务书复述 15 条适用规则；无规则冲突，未就地决定任何冲突项。

## 0. 结论

- `NowPlayingView.swift` **3635 → 1563 行（−2072）**，只剩 `NowPlayingView` 结构体本身（状态 + 布局分发 + 歌词滚动接线）。
- 新增 **6 个播放器组件文件**（计划 7 个，`NowPlayingCompactLayout.swift` 经核实**不建**，见 §4）。
- **零行为改动**：全部是逐字搬移 + 3 个方法改 struct 形态（体内容逐字）；播放引擎、状态机、平台代码、数据模型一律未碰。
- 本地检查：`swiftc -parse` **8/8 通过**（7 个播放器文件 + `Components.swift`）；磁盘审计 273 个 Swift 文件、缺失 2 个（已知 `+` 文件名误报，Phase 0–2 同款）；pbxproj 严格解析通过（657 个对象，+12）。
- 两处 macOS 渲染变化（token 对齐所致，iOS 零变化），需 Mac 目视，见 §7。
- 待主 agent：提交、Bitrise primary（9 个旧测试）、然后派 Phase 4。

## 1. 改动清单

### 1.1 新增文件（6 个，均已进 pbxproj：PBXFileReference + PBXBuildFile + Player 组 + Sources 段）

| 文件 | 行数 | 内容（来源） |
|---|---|---|
| `Features/Player/NowPlayingBackdropView.swift` | 109 | `NowPlayingBackdropView`（原 `FluidColorField`，改名）+ `StaticKaraokeBackdrop`（iOS） |
| `Features/Player/NowPlayingArtworkView.swift` | 119 | `NowPlayingArtworkView`（原 `artworkView`/`artworkSurface`）+ `PlayingArtworkBounce` + 沉浸帧类型 3 个（iOS） |
| `Features/Player/NowPlayingControlsView.swift` | 585 | `NowPlayingControlsView`（原 `controls()`）+ `NowPlayingCircleButton`（原 `circleButton`）+ 播放/暂停/队列/重复辅助 + iOS 控件 8 个 + `NowPlayingScrubber` |
| `Features/Player/NowPlayingMetadataView.swift` | 438 | `NowPlayingTrackMetaView`（原 `trackMetaView`）+ `NowPlayingQualityBadge` + `TrackFavoriteButton` + `TrackMoreMenu` + `CompactTrackHeader`/`MinimalTrackInfoRow`（iOS） |
| `Features/Player/NowPlayingLyricsLayout.swift` | 716 | `LyricBlurGate`（@MainActor）+ `LyricRowTreatment` + `DistanceLyricRow` + `LyricMainText` + `MiniLyricsView` + `IOSImmersiveLyricsColumn`/`IOSMinimalLyricsColumn`/`scrollLyricsTo`/`lyricFadeMask`（iOS） |
| `Features/Player/NowPlayingQueuePresentation.swift` | 163 | `CompactQueueContent` + `CompactQueueRow`（iOS） |

### 1.2 修改的文件（2 个）

- `Features/Player/NowPlayingView.swift`：3635 → 1563 行。删掉全部搬走的定义；调用点更新 15 处：`controls()`→`NowPlayingControlsView()` ×4、`trackMetaView()`→`NowPlayingTrackMetaView()` ×4、`artworkView()`→`NowPlayingArtworkView()` ×6、`circleButton()`→`NowPlayingCircleButton()` ×1（landscapeUtilityRow）；`FluidColorField`→`NowPlayingBackdropView` ×1；landscape 标题/歌手 token 对齐（§3）。
- `DesignSystem/Components.swift`：`homeCardTitle` macOS 13 → 15 半粗（§6 决定）；iOS 不变。
- `HAoMusic.xcodeproj/project.pbxproj`：6 个新文件各加 FileReference + BuildFile + 组内引用 + Sources 段引用（12 个新 ID，无碰撞）。

### 1.3 未碰的文件（明确）

PlaybackEngine、PlayerService / PlayerServiceIOS、全部平台代码（网易/QQ/酷狗/汽水/波点）、缓存/下载/断点续传/本地音乐、歌词解析（LyricsParser）、评论、均衡器/音效、CarPlay、后台播放、Home 及其他阶段文件。`TrackList.swift`、`PlaybackState.swift` 已核实、无需改动（§5）。

## 2. 播放状态读写图（拆分前画出，拆分后未变）

单一事实来源：**`PlayerService`（iOS 即 PlayerServiceIOS，AVPlayer）+ `MusicAccountManager` + `SettingsManager`**，全部以 `@EnvironmentObject` 注入。

| 谁 | 读 | 写 | 订阅 |
|---|---|---|---|
| `NowPlayingView`（留守） | `player.currentTrack` / `player.lyrics` / `player.isPlaying` / `settings.nowPlayingMode` | —（不写播放状态） | `@EnvironmentObject player/settings`；`@ObservedObject lyricsCursor` |
| `NowPlayingView` 的 @State（留守 UI 状态） | — | `showLyricsOnMobile`、`showQueueOnMobile`、`lyricsRecenterNonce`、`activeIndex`/`followedIndex`/`isUserScrolling`、`showSoundEffects`、`regularColumnPage` | 仅本视图 |
| 搬出的 6 个文件 | 同样三个 EnvironmentObject + 调用方传入的已解析值（封面图、`displayedTrackID`、`isPlaying`、宽度、回调） | —（不持有、不复制播放状态） | 同左 |
| `IOSImmersiveLyricsColumn` / `IOSMinimalLyricsColumn` | `PlayerService.shared.lyricsCursor`（@ObservedObject，与父视图同一对象） | 自身列内 @State（`activeIndex` 等，列私有） | lyricsCursor |

结论：没有第二个播放状态。`NowPlayingArtworkView` 只收调用方已解析的 `image/displayedTrackID/isPlaying` 三个值，不自己解析封面；`NowPlayingControlsView` / `NowPlayingTrackMetaView` 直接读环境对象。`artworkSurface` 的 hold-last-cover（`.id(displayedTrackID)` + 注释）逐字保留。

## 3. 视觉对齐（Apple Music 尺寸，token 化）

播放器标题/歌手此前是硬编码 17 半粗 / 15，与 token 值完全一致（iOS）。本阶段改 token，不改渲染（iOS）：

| 位置 | 改动 |
|---|---|
| `NowPlayingTrackMetaView`（原 trackMetaView） | 标题 → `Theme.Typography.trackTitle`；歌手 → `Theme.Typography.secondary` |
| `CompactTrackHeader`、`MinimalTrackInfoRow` | 同上 |
| `landscapeNowPlayingMetadata`（留守） | 同上 |
| `CompactQueueContent` 的 `modeButton` 图标 17 半粗 | **不动**——是 SF Symbol 图标字号，不是歌名；改 token 在 macOS 会把图标缩到 13，错。核实过程见 §8 |

未改：歌词主行 28 半粗 / 其他行 22（`bigLyricLine` 等，逐字保留）；MiniLyrics 17 半粗 / 14（迷你刻度，无对应 token）；minimal 歌词 20/17（minimal 刻度）。无新增硬编码颜色（新文件里的 `.white`/`.black` 全是搬移的旧代码；三个 struct 包装器不含任何颜色）。零紫色（grep 验证，§9）。

**macOS 渲染变化（token 对齐的副作用，需 Mac 目视）**：`trackMetaView` 在 macOS 常规布局里也被用，标题 17→13 半粗、歌手 15→12（token 的 macOS 值，Phase 1 定下的 denser 刻度）。iOS 零变化。如 chen 在 Mac 上觉得标题小了，回退办法：把 `NowPlayingTrackMetaView` 的标题改回 `.system(size: 17, weight: .semibold)` 一行。

## 4. 拆分决定：`NowPlayingCompactLayout.swift` 不建（PARTIAL， deliberate）

计划的 7 个新文件，建成 6 个。`NowPlayingCompactLayout.swift` 不建，理由：

- 4 种 compact 布局（vinyl / classic / immersive / minimal）+ regular / landscape-immersive 全是 `NowPlayingView` 的实例方法，组合的是它自己的 @State（`showLyricsOnMobile`、`showQueueOnMobile`、`lyricsRecenterNonce`、`showSoundEffects`、`activeIndex`、`followedIndex`、`isUserScrolling`、`regularColumnPage`、`isPlayerMorphing` 环境值），约 10 个状态。
- 抽出来要么把这 10 个状态穿成参数（造出第二份状态面，正是计划禁止的“两个互相打架的状态”），要么把布局函数变成读环境的 struct（布局仍需回写父视图的 @State，闭环断不开）。
- 拆分的价值已由叶子组件的搬移实现（§1.1）；布局分发留在 `NowPlayingView` 是最安全的形态。

模式 → 布局映射（已定，留守在 `NowPlayingView.compactLayout` / `body`）：

| 入口 | 分发 |
|---|---|
| iOS compact + `nowPlayingMode` vinyl / classic / immersive / minimal | `vinylCompactLayout` / `classicCompactLayout` / `immersiveCompactLayout` / `minimalCompactLayout` |
| macOS compact | vinyl → `vinylCompactLayout`，其余 → `classicCompactLayout` |
| iOS 非 compact + `landscapeNowPlayingStyle` classic / immersive | `regularLayout` / `landscapeImmersiveLayout` |
| macOS 非 compact | `regularLayout` |

## 5. 可复用核查（计划点名的 7 处，逐个核实）

| 计划点名的复用候选 | 结论 |
|---|---|
| `NowPlayingArtworkStore.swift`（封面状态） | **未复用**。它只覆盖 macOS 路径；本视图 iOS 的封面状态是 `loadedArtwork` / `lastArtworkImage` / `displayedArtworkTrackID` 三个 @State。`NowPlayingArtworkView` 改为收调用方已解析的 `image/displayedTrackID/isPlaying`，不自己解析，不造第二份状态 |
| `IOSPlaybackQueueView.swift`（现有队列 UI） | **未复用**。它是队列 SHEET（NavigationStack，`MinimalTransportControls` 的 `.sheet` 里仍在用，搬移后接线不变）。`CompactQueueContent` / `CompactQueueRow` 是嵌在播放器里的队列，是另一种呈现，各留各的 |
| `DetailArtworkBackground.swift`（封面 tint 背景） | **未复用**。它是详情页背景（平均色 tint + 随系统切换），不是播放器的“封面放大 1.24× + blur 80 + 黑色渐变罩 + 强制深色”。`FluidColorField` 改名 `NowPlayingBackdropView` 搬出 |
| `PlayerBar.swift` 里的 `ScrubberLane` | **未复用**。它是 macOS 底栏的进度条；播放器保留自己的白底深色 `NowPlayingScrubber`（已搬入 Controls 文件） |
| `TrackList.swift` | **无改动**。它是共享歌单列表（`TrackRow` / `TrackListView`，1128 行）；播放器队列不用它，核实后不动 |
| `PlaybackState.swift` | **无改动**。39 行 Codable 会话持久化，不是 UI 状态；核实后不动 |
| `settings.volume` | 再验：全仓只有 `SettingsManager.swift:130` 一处声明，零引用、零 UI。播放器文件 grep `volume` 零命中（注释除外）。音量 UI 未加 |

## 6. 待定事项（本阶段定）

### 6.1 macOS `homeCardTitle` 13 → 15 — DONE（已改）

- 证据：调用点 15 处（实测 grep）：AlbumDetailView 1、ArtistDetailView 2、ExploreView 2、HomeView 3、HomeDiscoverySections 1、HomeCards 1、SearchView 2、IOSLibraryView 3，横跨 Home / Detail / Explore / Search / Library 五个面。
- 改的理由：同角色的 `cardTitle` 在 macOS 已是 15 半粗（`Theme.swift:79`）；`homeCardTitle` 的 13 只来自 `.headline` 的 macOS 默认值，不是刻意选择（token 注释只写“17pt 半粗”，无 macOS 区分）；macOS `coverShelfHeight` 226pt（`Theme.swift:152`），+2pt 有余量。
- 改法：`Components.swift:113` 一行，macOS 分支 `.system(size: 15, weight: .semibold)`，iOS 保持 `.headline.weight(.semibold)`（17 半粗）不变。
- 未验：Bitrise 只编 iOS（本工程 `SDKROOT = iphoneos`，无 macOS 目标，macOS 分支从不参与 CI 编译），所以这行改动 **Bitrise 验不到**，需 Mac 目视。回退：删 macOS 分支一行。

### 6.2 56pt 头像在 DesignSystem 外剩 5 处 — DONE（纠正：播放器 0 处）

- Phase 1 §9 的“播放器 1 处”是误数：`NowPlayingView.swift:2589` 的 56pt 框是 `TransportPressButtonStyle` 的 skip 按压圆环（`Circle().stroke(...).frame(width: 56, height: 56)`），不是头像。搬移后仍在（`NowPlayingControlsView.swift:229`），未动。
- 播放器实际 56pt 头像：**0 处**，本阶段无头像改动。
- 剩下真实的 56pt 头像 4 处，不归 Phase 3：评论卡 1 处（`CommentShareCard.swift:132`）、我的页 3 处（`IOSLibraryView.swift:64/435/574`）。留给认领它们的阶段。

### 6.3 `HomeView.homeCoverCardTextHeight`（58）macOS 无 token — NOT STARTED（留 Phase 9）

- 本阶段未量 macOS 新碟布局，未猜 macOS 值。按任务书留给 Phase 9。

## 7. 逐项回归检查表（逐项读代码 + 本地检查）

行为代码全部逐字搬移（体内容零改），引擎未碰；下表“代码”列 = 搬移后仍接线正确的证据。真机验证全部列为待 chen 手机检查（Appetize 额度已空，本地无真机）。

| # | 项 | 代码 | 真机 |
|---|---|---|---|
| 1 | 播放/暂停 | `playPauseButton`（`player.togglePlayPause`）逐字进 Controls 文件；`PlayPauseSymbolEffect` 同文件 | 待真机检查 |
| 2 | 上一首/下一首 | `player.previous()` / `player.next()`（skip 按压样式）逐字保留 | 待真机检查 |
| 3 | 进度拖动 | `NowPlayingScrubber` 逐字进 Controls 文件；`ScrubEndFeedback` 同文件 | 待真机检查 |
| 4 | 队列（嵌在播放器里） | `CompactQueueContent` / `CompactQueueRow` 逐字进 Queue 文件；仍读同一 `player` 队列 | 待真机检查 |
| 5 | 队列 Sheet | `MinimalTransportControls` 的 `.sheet` 仍弹 `IOSPlaybackQueueView`（Controls 文件 :408/:412） | 待真机检查 |
| 6 | 随机 | `queueOrderIcon` / `queueOrderIsActive` / `cycleQueueOrder`（iOS：`toggleShuffle`）逐字进 Controls 文件 | 待真机检查 |
| 7 | 单曲循环 / 列表循环 | `player.cycleRepeatMode()` + `repeatModeAccessibilityValue`（不循环/列表循环/单曲循环）逐字保留 | 待真机检查 |
| 8 | 歌词显示与同步 | `IOSImmersiveLyricsColumn` / `IOSMinimalLyricsColumn` / `DistanceLyricRow` / `LyricMainText` 逐字进 Lyrics 文件；仍读同一 `lyricsCursor` | 待真机检查 |
| 9 | 歌词全屏打开重新定位 | `recenterToCursor` 逐字保留：立刻 `adoptCursor` 一次 + `Task.sleep(500_000_000)` 后第二次，两次都受 `!isUserScrolling` 保护（Lyrics 文件 :489 起） | 待真机检查 |
| 10 | parseLRC 认 `[offset:]` | `LyricsParser.parseLRC` 未动（`Core/Models/LyricsParser.swift:64`）：`offsetTag` 正则单独一遍扫描，正 offset 减时间、末个标签获胜、全篇适用 | 待真机检查 |
| 11 | 收藏 | `TrackFavoriteButton`（`account.toggleLike`）逐字进 Metadata 文件；macOS 喜欢按钮仍在 transport 行（Controls 文件 macOS 分支） | 待真机检查 |
| 12 | 均衡器/音效 | `TrackMoreMenu` 的 `onOpenSoundEffects` 逐字保留；`showSoundEffects` 仍由父视图持有、经闭包传入 `NowPlayingTrackMetaView` | 待真机检查 |
| 13 | 切歌 | 切歌路径未动（`player.next/previous` + `player.currentTrack` 驱动）；封面交叉淡入逐字保留（§7.14） | 待真机检查 |
| 14 | 切歌不闪 | `artworkSurface` 逐字保留：`.id(displayedTrackID)`（新图到了才推进 ID）+ 旧图 hold 住 + `.transition(.opacity)`（Artwork 文件） | 待真机检查 |
| 15 | 失败恢复 | 失败记忆/回落逻辑在 PlayerService/解析层，未碰 | 待真机检查 |
| 16 | 编译通过 | 本地 `swiftc -parse` 8/8；真正的门是 Bitrise（主 agent 跑） | DONE（primary #55，46s 编译通过） |
| 17 | 9 个旧测试通过 | 本地未跑测试（无 xcodebuild）；Bitrise primary 由主 agent 跑 | DONE（primary #55：117/117，0 失败；Tests 标签页显示 0 是工作流用 script 跑 xcodebuild 未导出报告，以日志为准） |
| 18 | 零紫色 | grep 全部改动文件：零命中 | DONE |
| 19 | 零新增硬编码颜色 | 新文件里的颜色全是搬移的旧代码；三个 struct 包装器不含任何颜色字面量 | DONE |
| 20 | 零音量 UI | grep 播放器文件 `volume`：零命中（注释除外）；`settings.volume` 仍只有声明 | DONE |
| 21 | 五个平台能力 | 未碰平台代码/登录/搜索/解析；改动只限播放器视图 + 一个 DesignSystem token | DONE（代码级） |
| 22 | 本地化 | 零新增用户可见字符串（新文件里的 3 处 `String(localized:)` 全是搬移的旧串：“音源”“链接已复制”）；中英文文件无需改动 | DONE |

## 8. 发现的问题（拆分中抓到的三个坑，均已修）

1. **LyricBlurGate 的 `@MainActor` 差点丢了（已修）。** 它的声明是 `@MainActor final class`，属性行夹在文档注释与 `final class` 之间；抽取脚本只认 `///` 注释，把 `@MainActor` 孤留在原文件尾部，`swiftc -parse` 报 `expected declaration` 才发现。已把注释 + `@MainActor` 补回新文件、原文件尾部清掉。教训：抽取声明要连同其属性行一起带走。
2. **`modeButton` 的 17 不是歌名（已避开）。** 旧 2953 行 `.font(.system(size: 17, weight: .semibold))` 在 `CompactQueueContent` 的 `modeButton` 里，是 SF Symbol 图标字号，不是歌名。第一次跑脚本时按“歌名”去套 token 被计数断言拦下，核实后改为不动。
3. **`artworkView` 的 trailing 闭包有一处包了 `withAnimation`（已修）。** 928 行（classic 封面）是 `artworkView(...) { withAnimation(AppAnimation.spring) { showLyricsOnMobile = true } }`，不是裸赋值。直接套 token 式替换会把它拆坏；已加第二种形状单独处理，替换后 `onTapArtwork: { withAnimation(AppAnimation.spring) { showLyricsOnMobile = true } }`，行为不变。

另记：`NowPlayingView.swift` 的目标工程是纯 iOS（`SDKROOT = iphoneos`，`TARGETED_DEVICE_FAMILY = 1,2`），`#if os(macOS)` 分支在 CI 里从不编译。本阶段搬移时原样保留了全部 `#if os(iOS)` / `#if os(macOS)` 边界（iOS 段进新文件时仍包 `#if os(iOS)`），macOS 侧的改动（§3、§6.1）Bitrise 验不到，只能 Mac 目视。

4. **Bitrise primary #53 编译失败的两个错（主 agent 修，2026-12-01 22:58）。** 本地 `swiftc -parse` 只查语法，两个都是类型错，parse 查不出——再证 Bitrise 才是门：
   - `NowPlayingControlsView.swift:174`：`var action: @escaping () -> Void`——`@escaping` 只能写在函数参数上，不能写在存储属性上。原 `circleButton(...)` 是函数，`action` 参数的 `@escaping` 合法；改成 `struct NowPlayingCircleButton` 后照抄到了属性上。修法：删 `@escaping`（存储闭包默认就是 escaping），一行。
   - `NowPlayingControlsView.swift:358`：`struct Triangle` 与 `VinylTonearmView.swift:250` 的 `private struct Triangle` 重声明。原文件里它是 `private struct Triangle`，两份 private 同名各在各的文件里不冲突；搬到新文件时丢了 `private`，变成 internal，与 Vinyl 的那份撞了。核实：全仓 `Triangle()` 的调用只有 VinylTonearmView:208 一处（用它自己的那份），搬过来的这份零引用——是死代码。修法：直接删掉，不改名、不改 private。教训：拆分搬移类型时，`private` 必须跟着走；搬完 grep 全仓确认同名类型与引用点。

5. **Bitrise primary #54 又败 5 个错（主 agent 修，2026-12-01 23:19）。** 上一份浏览器报告先误读成 “cannot find 'NowPlayingArtworkView' in scope”，拉完整日志核实后纠正：5 条全是 `cannot find 'displayedTrackID' in scope`（NowPlayingView.swift:522/858/928/1231/1347；#53 的两个旧错已消失；构建跑的是 ca713fb，已用 GIT_CLONE_COMMIT_HASH 核对）。根因：父视图的状态叫 `displayedArtworkTrackID`（:41 `@State`），拆分时 6 处调用点写成了 `displayedTrackID: displayedTrackID`——参数名（新组件的属性名）是对的，值用的变量名是错的（新组件内部才叫 `displayedTrackID`，父视图没有这个变量）。修法：6 处一律改 `displayedTrackID: displayedArtworkTrackID`（sed 全仓核对：父视图剩余裸 `displayedTrackID` 0 处；其余 `displayedArtworkTrackID` 引用 :381/:385/:404/:427/:1118/:1122/:1146 全是对的）。教训：拆分时组件属性名 ≠ 调用方变量名，调用点必须逐个对调用方的实际变量名，不能按组件属性名顺手写；`swiftc -parse` 照样查不出（名字错是类型错）。
   - 另记 #54 日志里 1 条警告（与本阶段无关，不修）：`LocalMusicStore.swift:631` main actor 隔离的静态属性 `metadataRetryBatchSize` 在非隔离上下文引用，Swift 6 语言模式下会是错误——当前 SWIFT_VERSION 5.0 只报警告，留待后续阶段处理。

## 9. 本地验证证据

- `swiftc -parse`（Swift 6.2 Linux）：`NowPlayingView.swift`、`NowPlayingBackdropView.swift`、`NowPlayingArtworkView.swift`、`NowPlayingControlsView.swift`、`NowPlayingMetadataView.swift`、`NowPlayingLyricsLayout.swift`、`NowPlayingQueuePresentation.swift`、`DesignSystem/Components.swift` —— **8/8 通过**（仅语法筛查，不是编译证明）。
- 磁盘审计：`~/workspace/.tmp/disk-phase-audit.py` —— Swift 文件 273 个（267 + 6 新），缺失 2 个：`CachingAudioResourceLoader+Delegates.swift`、`SyncRecord+Presentation.swift`，均为已知 `+` 文件名误报（Phase 0–2 同款），与本阶段无关。
- pbxproj 严格解析：`pbx_strict_parse.py` —— PARSE OK，657 个对象（645 + 12）。
- grep：紫色 0、音量 UI 0（播放器文件）、`settings.volume` 全仓 1 处（仅声明）、新文件无新增颜色字面量、无新增本地化字符串。
- 调用点核对（脚本计数断言 + 人工读过）：`NowPlayingControlsView()` ×4、`NowPlayingTrackMetaView()` ×4、`NowPlayingArtworkView()` ×6（trailing 闭包 3、普通 3）、`NowPlayingCircleButton()` ×1、`NowPlayingBackdropView()` ×1；原方法名在 `NowPlayingView.swift` 中零残留（定义与调用均无）；搬走的类型定义在原文件零残留（用法保留，均已是 internal）。

## 10. 尚未完成的任务

| # | 任务 | 状态 |
|---|---|---|
| 1 | 主 agent 提交 + Bitrise primary（编译 + 117 测试） | DONE：e7f09b3 + 修复 ca713fb + f364ff2；primary #53 FAILED（§8 第 4 条）→ #54 FAILED（§8 第 5 条）→ **#55 SUCCESS（2026-12-01 23:21，2m26s，117/117，0 失败）** |
| 2 | 真机回归（§7 真机列：播放/切歌/歌词/队列/循环/收藏/均衡器） | NOT STARTED（待 chen 手机；Appetize 额度 2027-01-01 才恢复） |
| 3 | macOS 目视：`trackMetaView` 标题 17→13、歌手 15→12；`homeCardTitle` 13→15（§3、§6.1） | NOT STARTED（Bitrise 验不到，需 Mac） |
| 4 | `homeCoverCardTextHeight` macOS token | NOT STARTED（留 Phase 9，见 §6.3） |
| 5 | 56pt 头像：评论卡 1 处 + 我的页 3 处 | NOT STARTED（不归 Phase 3，见 §6.2） |
| 6 | `NowPlayingCompactLayout.swift` | NOT STARTED（经核实不建，见 §4；不是遗漏） |
| 7 | Phase 4（Visualizer） | 已派（待协调人交回） |

## 11. 需要主 agent 决定的事

1. **提交 + Bitrise**：改动 9 个文件（8 个 Swift + pbxproj），无 git 冲突点；请按每阶段单独提交的惯例提交本阶段，触发 Bitrise primary。
2. **macOS 两个渲染变化是否接受**（§3、§6.1）：都是 token 对齐的必然结果，iOS 零变化；如 chen 在 Mac 上觉得播放器标题小了或封面卡片标题大了，按报告里的回退行各改一行即可。建议随 Phase 3 一起提交（改动小、可逆），Mac 目视后定。
3. **无其他决定项**：56pt 头像、“CompactLayout 不建”、复用四项均已按任务书就地定好、证据在 §4–§6；如主 agent 不同意其中任何一项，改动都在 §1 标明了位置，可单点回退。
