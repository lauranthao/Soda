# HAoMusic 0.3.0 — Phase 3 歌词 完成报告

分支 `hao-music-0.3.0-deep`，基于 Phase 2 完成点 `901eb32`。3 个源码文件改 + 1 个新测试文件 + pbxproj 接线。**未提交、未推送**——git 由主 agent 做。未开 Phase 4。

> 注意：开工时 Phase 2 的 Bitrise #82 还在跑（未变绿）。本腿建立在 `901eb32` 之上；若 #82 失败，主 agent 叫停后以 Phase 2 为准，本报告的“已完成”需重新评估。

## 先核对：Phase 2 已做的部分（不重做）

- `OfflineMetadataStore.offlineLyrics(for:)`（`OfflineMetadataStore.swift:61`）已在代码里确认存在；`QueuePrefetcher.keepPlaybackData`（`:248`）和 `OfflineMetadataStore.fetchDisplayData`（`:80`）都已改调它。审计 §8 Phase 3 的两行（QueuePrefetcher:249、OfflineMetadataStore:57）**已关闭**，本腿没动它们。
- 在线歌词链（`PlayerServiceIOS.loadLyrics`，`:1967`）按平台分发已核：本地曲目 → 空；离线缓存优先；QQ（`qqMid`）→ `QQMusicAPI.lyric`；酷狗/汽水/波点（`platformSong.source`）→ `PlatformMusicAPI.lyric`；其余 → 网易 `MusicAPI.lyric`。无跨平台填歌词。

## 改了什么

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Features/Player/NowPlayingLyricsLayout.swift` | ① minimal 列无歌词骨架 bug 修好（见下）；② immersive 列歌词主行改走 token |
| `Sources/HAoMusic/Features/Player/NowPlayingView.swift` | classic `bigLyricLine` 与横屏卡拉 OK 行改走 token |
| `Sources/HAoMusic/DesignSystem/Theme.swift` | `Theme.Typography` 新增歌词主行 token：`lyricMainActiveSize` 28 / `lyricMainActiveWeight` semibold / `lyricMainInactiveSize` 22 / `lyricMainInactiveWeight` regular |
| `Tests/HAoMusicTests/LyricsTests.swift`（新增） | 15 个测试（见下） |
| `HAoMusic.xcodeproj/project.pbxproj` | 新测试文件接进 HAoMusicTests 目标（4 行插入，已核） |

### 1. 真 bug：minimal 列无歌词时骨架永远转

`IOSMinimalLyricsColumn` 的 else 分支对“加载中（`lyrics == nil`）”和“无歌词（空 `ParsedLyrics`）”不区分，一律显示骨架行。无歌词的歌在 minimal 模式下会永远显示加载骨架。classic（`lyricsScroll`）、immersive 列都是四段式：有词 → 列表；纯音乐 → 图标；加载中 → 骨架；无词 → `EmptyView`。本腿把 minimal 改成同样的四段式：`else if player.lyrics == nil` → 骨架，`else` → `EmptyView`（与另两列同一句注释）。空白处点按仍可通过下层 `Color.clear` 的 `toggleMinimalLyrics` 关歌词页，不留死区。

### 2. 歌词主行字号进 token

三处全尺寸歌词列表（classic `bigLyricLine`、immersive 列、横屏卡拉 OK 行）原来各写一遍 `28 / 22 / semibold / regular` 字面量；minimal 列（20/17）是另一套小字号，有意不同，不动。新增的 4 个 token 是唯一事实来源，值与 standing scale（歌词主行 28 semibold）一致。副行/翻译行（17/15）不在 standing scale 里，不动。

## 核过、没改的东西（逐项交代）

- **R6 卡拉 OK 帧率上限：不动。** 审计自己的条件是“无 profiling 证据则不动”。代码里已有两重节流：display link 30–60fps + `wipeHasMoved` 的 1/64 alpha 步进门控（静止的句子整秒不重绘）；且注释写明旧 30fps 手工节流被删的原因——它是 display link 之上的第二个 pacer，回调稍早到就被丢，wipe 会以半速跑。把上限压回 30fps 会重蹈这个覆辙，且没有 Instruments 数据支持。保持 60fps 上限。
- **空白处点按语义：不动，但 brief 的写法与铁律有出入，需主 agent 注意。** 逐布局核过：classic / immersive 的空白点按是**调回控制条**（`lyricsControlsRevealed.toggle()`，注释写明“离开页面是标题行封面或顶部歌词按钮，用户永远不会没控制可用”）；vinyl / minimal 的空白点按是**回封面**。这与 MEMORY 铁律“tap blank lyrics to recall”（调回控制条）一致。brief 里的“tap blank lyrics → cover back”是简写，只对 vinyl/minimal 成立；若 chen 要 classic/immersive 也改成回封面，需他明确说，本腿不擅自改行为。
- **点封面开歌词**：四布局都通（classic 封面点按、vinyl 碟面点按、minimal 封面点按、immersive `onTapImmersiveArtwork`——除非开了“点封面打开专辑”设置）。打开时 `lyricsRecenterNonce + 1`，三列 + classic 列表双重回中（立即一次 + 0.5s 后一次，用户手动滚动时不打扰，3s hold 在 `LyricsScrollTracking`）。
- **点歌词行跳转**：四处调用点都走 `player.seek(to: line.time)`。
- **逐字卡拉 OK 不恢复**：`LyricMainText` 注释写明 TextRenderer 方案已砍（三次对真 SDK 失败）；当前 native wipe（display link + 按词点亮）保留。
- **酷狗歌词翻译：没做。** 审计 §2.3 的“未实现”属实：`KugouMusicAPI.lyric` 只返回原词字符串，`PlatformMusicAPI.lyric` 的酷狗分支只拼 `lrc`，无 `tlyric` 来源。网易/QQ/汽水/波点都有翻译链路（QQ 在 `loadLyrics` 里拼，汽水在 `QishuiPlayback` 里合并进 `tlyric`，波点在 `BodianMusicAPI.lyricResponse` 里从重复时间戳解析译文进 `tlyric`，还有 yrc 逐词时间）。酷狗翻译需要先找到上游翻译接口——代码库里没有这个接口的引用，按“只用真实来源”不能凭空写，留待以后单独一腿（先查接口，再实现，再真机验）。
- **引擎没动**：`PlayerServiceIOS`、`QueuePrefetcher`、`OfflineMetadataStore` 零改动；15 条引擎不变量未碰。

## 测试

新增 15 个测试，预期总数 **225 + 15 = 240**：

- `Tests/HAoMusicTests/LyricsTests.swift`（新文件）：`LyricRowTreatment` 的 blur（分级 + 2.4 封顶 + 浏览/减弱动效/高对比/门控时为 0）、opacity（唱中 1、浏览 0.72、已唱 0.30、未唱按距离衰减）、scale、clampedDistance（±6 封顶）；`LyricMainText.alphas`（未开始全暗 0.28、唱中逐字点亮、唱完全亮、标点跟前字、空 words 返回空）；token 值钉住（28/22）。纯函数测试，无单例、无网络、无音频、无 UI。调用参数标签逐个对过声明（`alphas(for:words:at:)`、`blur(distance:isBrowsing:reduceMotion:increasedContrast:gateSuppressed:)` 等）。
- minimal 骨架分支是 SwiftUI 视图分支，单测写不了——代码核对 + Bitrise 编译 + 真机看（见下）。

**pbxproj 已接线**：`LyricsTests.swift` 按 Phase 1/2 的 4 处 pattern 接入（PBXFileReference + PBXBuildFile + group children + test target PBXSourcesBuildPhase），`git diff` 核实正好 4 行插入，两个新 ID 全仓唯一。

本地验证（screen only，Bitrise 才是 gate）：
- `swiftc -parse`：3 个改动源码文件全部通过；测试文件无语法错误（`no such module 'HAoMusic'` 是 standalone parse 的预期报错，已滤掉）。
- grep 核查：全尺寸歌词行不再有 `mainActiveSize: 28` 字面量；minimal 仍是 20/17（有意）；新测试文件里 `XCTAssert...await` = 0。
- **未跑**：xcodebuild / Bitrise（无 Xcode 环境）。主 agent 触发 Bitrise primary（分支 `hao-music-0.3.0-deep`，不要用 commit hash），预期 240 个测试，重点看总数是否从 225 涨到 240（Phase 1 的 #79 教训：总数不涨 = 新测试没跑）。

## 上下文核对（brief 要求）

- 五平台歌词：在线链按平台分发（上文）；离线链 Phase 2 已按平台分发；翻译只在平台提供时显示（网易/QQ/汽水/波点有——波点在 `BodianMusicAPI.lyricResponse` 里从重复时间戳解析译文进 `tlyric`；只有酷狗无）。
- 登录/未登录：歌词加载不依赖登录态（公开接口）；离线缓存按账号 scope 隔离（Phase 2 已有）。
- 在线/离线：离线队列下不取歌词，只读缓存（`loadLyrics` 的 `usesOfflineQueue` 门控未动）。
- 亮/暗/跟随系统：歌词页强制深色（`NowPlayingView.preferredColorScheme(.dark)`），行文字白色系不变；token 只改字号/字重，不碰颜色。
- 锁屏/控制中心/灵动岛/CarPlay：歌词只在播放页内，不涉及。
- 同类点：三列 + classic 列表的四段式状态（有词/纯音乐/加载中/无词）已逐一对过，只 minimal 缺一段；`MiniLyricsView` 无词时显示空（`Color.clear`），与整页逻辑一致；`lyricFadeMask` 28/56pt 与 `scrollLyricsTo` 共享 helper，三列不会漂移。

## 待 chen 手机确认（不是测试项）

- minimal 模式下无歌词的歌：不再显示骨架，应为空白页（点空白仍可回封面）
- 三列歌词主行字号/字重与改前一致（28 semibold 唱中 / 22 regular 其余，token 只是换了写法，值没变）
- 卡拉 OK wipe 在真机上的流畅度（R6 未改动，仍是 60fps 上限 + 1/64 门控）
- 各平台歌词显示与翻译开关（网易/QQ/汽水/波点有翻译，只有酷狗无）

## 下一步

主 agent：先确认 Phase 2 的 #82 结果 → 复查 → commit → push → Bitrise primary（分支触发）。通过后报 Phase 3 给 chen，等他点头再开 Phase 4。
