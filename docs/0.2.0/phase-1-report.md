# HAo Music 0.2.0 Phase 1 — Design System 阶段报告

- 仓库：HAoMusic2（测试线），分支 `hao-music-0.2.0-deep`
- 基线 commit：`12c9ddb`（Phase 0 审计+计划，含策划书全文对齐）
- 本阶段 commit：`8435502`（Phase 1 提交；Bitrise primary #51 在其上跑过，SUCCESS）
- 报告日期：2026-12-01
- 状态标记：`DONE` 已完成并有证据 · `PARTIAL` 部分完成 · `BLOCKED` 被拦下 · `NOT STARTED` 未开始。本报告不把计划写成已实现。
- 配套文档：`docs/0.2.0/design-system.md`（统一设计规范：token 表、使用规则、对齐检查表、后续认领清单）

## 0. 规则复述

开工前已复述 15 条适用规则 + 硬限制，无冲突。Phase 1 只改 DesignSystem 文件；不碰 Home/Player/播放核心/数据模型/平台代码；featured row 不动（chen 定回退到 build 2，Phase 2 做，目标是 27e519a 树里的行文件——主 agent 已核实该提交只动了 GlassTabBar / IOSMainWindow / Info.plist，行文件与 14ddf33 相同）。

## 1. 实际修改的文件

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/DesignSystem/Theme.swift` | `trackTitle` 中粗→半粗（双分支）；新增 `artistName`、`avatarSize`、`emptyStateIconSize` 三个 token |
| `Sources/HAoMusic/DesignSystem/Cards.swift` | `ArtistCard` 名改用 `artistName` token；`ErrorStateView` / `EmptyStateView` 图标改用 `emptyStateIconSize`；ArtistCard 10pt 间距加注释定为有意值 |
| `Sources/HAoMusic/DesignSystem/Components.swift` | 5 处 56pt 头像改用 `avatarSize`；`SkeletonShelf` 注释修正（224/232 → 218/226），`titleHeight` 默认 20 → 28 |

未动的文件（已读过，无需改）：`ButtonStyles.swift`（芯片字号/内边距是有意值，注释写明）、`ArtworkPalette.swift`（取色数据）、`ShelfEdgeClip.swift`、`LayoutSizeClass.swift`、`RubyText.swift`、`StorageCapacityBar.swift`（已走 token）。

## 2. 新增的文件

| 文件 | 说明 |
|---|---|
| `docs/0.2.0/design-system.md` | 统一设计规范（token 表、使用规则、对齐检查表、后续认领清单） |
| `docs/0.2.0/phase-1-report.md` | 本报告 |

以上是文档，不进 Xcode 工程（与 Phase 0 的两份报告同样处理），无需 PBX 登记。**本次零新增 Swift 文件**，无 PBX 改动。

## 3. 修改内容与原因

### 3.1 `trackTitle` 中粗 → 半粗（唯一的真实视觉改动）— DONE

- iOS：`.body.weight(.medium)` → `.body.weight(.semibold)`；macOS：13pt medium → 13pt semibold。
- 原因：chen 2026-12-01 定“歌名 17 半粗”，token 之前是中粗，落后于决定。改前已列出全部 14 个调用点逐个检查：全是歌名（下载页、本地音乐、菜单栏播放器、路由选择、音效页、播放器队列、评论页、列表、我的页），另有一处复用是评论者名字，半粗同样合理。播放器主标题 17 半粗是 build 9 已定的值，本改动让 token 与之一致。
- 影响面：仅字重变化，无布局/结构改动；macOS 同步改半粗（同角色、仅尺寸更密）。

### 3.2 新增三个 token（零渲染变化，只命名已有值）— DONE

- `Typography.artistName`（15 中粗，双分支同值）：`ArtistCard` 的艺人名之前是硬编码 `.system(size: 15, weight: .medium)`。有意不用 `secondary`（15 常规）——名字比歌下方的歌手行更有分量。
- `Layout.avatarSize`（56）：共用 56pt 账号头像（首页问候、页标题、头像回退）。注释写明与 `playerBarHeight`（也是 56，但那是播放条）严格区分、不可合并——改前 grep 确认两者无关。
- `Layout.emptyStateIconSize`（40）：居中空/错状态的图标尺寸（`ErrorStateView` / `EmptyStateView` 之前各写死 40）。

### 3.3 `SkeletonShelf` 注释与默认值修正（零行为变化）— DONE

- 注释 “home cover shelves: 224/232” 是错的：token 与 `HomeView.homeCoverShelfHeight` 都是 218/226，已改成 218/226。
- `titleHeight` 默认 20 → 28：注释写“home 22pt titles: 28”，且 7 个调用点全部显式传 28，默认值 20 只会误导后来人。无行为变化。

### 3.4 交付：首页、播放器的视觉初版 — PARTIAL（按计划：token 与组件先行）

- token 与组件层已完成（见 `design-system.md`）；页面落地在 Phase 2（Home）/ Phase 3（Player），本阶段不改任何页面文件。

## 4. 修改原因汇总

Phase 1 前设计系统已高度 token 化（0.1.8 / 2.0 几轮视觉改造的结果）：颜色、圆角、间距、字阶、阴影、布局、动效均有 token。本阶段只做三件事：① 把唯一落后于 chen 决定的 token（`trackTitle` 字重）对齐；② 把 DesignSystem 内残留的硬编码值命名成 token（艺人名、头像、空状态图标）；③ 修正两处错的注释/默认值。其余硬编码值逐个核对后判定为有意值（见设计规范 §7），不动。

## 5. 编译结果

| 项 | 状态 | 证据 |
|---|---|---|
| 本地 `swiftc -parse`（DesignSystem 全部 9 个文件） | DONE，9/9 通过，0 失败 | 主 agent 工具链 swiftc 6.2；注意：`-parse` 只查语法，类型错误查不出 |
| 磁盘 vs 工程审计 | DONE | 267 个 Swift 文件，2 个 NO_FILEREF——`CachingAudioResourceLoader+Delegates.swift`、`SyncRecord+Presentation.swift`，均为 `+` 文件名误报（已知规则），实际 0 缺失；本次零新增 Swift 文件 |
| Bitrise primary（编译 + 9 个旧测试） | DONE | primary #51 SUCCESS（2026-12-01 22:19，2 分 00 秒，Xcode 26.2 / M2 Pro Large；xcodebuild 日志 “Executed 117 tests, with 0 failures”；Tests 标签页显示 0 是因为工作流用 script 跑 xcodebuild、未导出测试报告，以日志为准） |

## 6. 测试结果

| 项 | 状态 | 说明 |
|---|---|---|
| 9 个旧测试（AccountSwitch / AudioCacheKey / DownloadResume / NowPlayingRate / PlaybackSession / SleepTimer / TestHelpers / UnblockFailureMemory / UnblockMatch） | DONE | primary #51：117 个测试全部通过，0 失败；各套件 15/12/13/5/27/8/12/25，合计 117 |
| 视觉对齐检查表 | DONE（本地核对，见 §7） | token 值已逐项 grep 核对；真实渲染待真机检查 |
| grep：零紫色 | DONE | 全仓 `purple` 0 处 |
| grep：零新增硬编码颜色 | DONE | DesignSystem 内只剩 token 定义与 `ArtworkPalette` 取色数据；全仓 `Color(red:)` 只剩黑胶唱片实物颜色（`VinylRecordView` / `VinylTonearmView`，有意） |
| grep：零新增音量 UI | DONE | DesignSystem 内 `volume` 0 处；Phase 1 未引入任何音量 UI |
| 新 token 引用核对 | DONE | `artistName` 定义 2 处（双分支）+ 引用 1 处；`avatarSize` 定义 1 处 + 引用 5 处；`emptyStateIconSize` 定义 1 处 + 引用 2 处 |

## 7. 视觉对齐检查表（验收项，逐项核对）

- [x] 页标题 34 粗：`pageTitle` = `.largeTitle.bold()`（iOS 34pt）。但 `LoginSheet` 有两处 `.system(size: 34)` 绕过 token——Phase 7 认领。
- [x] 区块标题 22 粗：`sectionTitle` / `homeSectionTitle` = `.title2.bold()`。
- [x] 卡片标题 headline：`cardTitle` = `.headline`；`homeCardTitle` = 17 半粗。
- [x] 歌名 17 半粗：`trackTitle` 本阶段由中粗改半粗（双分支）。
- [x] 歌手 15：`secondary` = `.subheadline`（15pt）；艺人名另有 `artistName`（15 中粗）。
- [x] 深浅色 + 跟随系统可读：accent 固定值双模式沿用已验证的既定值；VIP/品质徽章已按 ~5.5:1 修过；accent 作文字的对比度缺口（约 3.7:1）已写入设计规范 §1，留给后续阶段按规则认领。

## 8. 发现的问题

| 级别 | 问题 | 证据 | 影响阶段 |
|---|---|---|---|
| P1（已修） | `trackTitle` 字重落后于 chen 的决定（中粗 vs 已定的半粗） | 14 个调用点逐个核对 | 本阶段已修 |
| P2 | accent 作文字对比度约 3.7:1，低于小字 4.5:1；全仓 24 处 `foregroundStyle(Theme.accent)` 文字 | grep；VIPBadge 注释有同款旧账 | Phase 2–7：碰到这些位置时文字改 `accentDeep` |
| P2 | `HomeView.homeCoverShelfHeight`（218/226）与 `Theme.Layout.coverShelfHeight` 数值重复 | grep | Phase 2：回退 featured row 时一并用 token 替换 |
| P2 | macOS `homeCardTitle`（13 半粗）比 `cardTitle`（15 半粗）小 | token 定义 | Phase 2/3 核对 |
| P2 | `LoginSheet` 两处 `.system(size: 34)` 绕过 `pageTitle` | grep | Phase 7 |
| P3 | 56pt 头像帧在 DesignSystem 外还有 6 处（Home、播放器、评论卡、我的页等），未用 token | grep | Phase 2/3/5 碰到时认领 |
| P3 | `IOSLibraryView` 四处玻璃圆角卡片是否算内容层 | `compatGlass` 调用点核对 | Phase 5 定夺 |
| P3 | `IOSUpdater` 三处 40pt 图标未用 `emptyStateIconSize` | grep | 后续阶段碰到时认领 |
| — | `settings.volume` 死键（仅声明、无引用、无 UI） | Phase 0 已记 | Phase 7 评估清理 |

## 9. 尚未完成的任务

- Bitrise primary（编译 + 9 个旧测试）— primary #51 SUCCESS，117/117 通过（2026-12-01 22:19）；Phase 2 已启动。
- 真机视觉检查：`trackTitle` 改半粗后的实际观感（列表/队列/播放器）、深浅色可读性——Appetize 额度已空，待 chen 手机或 AWS Device Farm。
- 本地化：本次零新增/改动用户可见字符串，无 `.strings` 改动。

## 10. 需主 agent 决定的事

1. **跑 Bitrise primary** — DONE：primary #51 SUCCESS，117/117；本阶段已提交（8435502）。
2. **macOS `trackTitle` 同步改半粗**：已改（同角色、仅尺寸更密）。如主 agent 认为 macOS 应保持中粗，请在提交前指出——改回只需一行。
3. **Phase 2 启动条件**：featured row 回退目标已定（build 2，27e519a 树里的行文件）；Phase 2 协调人须先核实 commit 再动手，只回退行相关改动。
