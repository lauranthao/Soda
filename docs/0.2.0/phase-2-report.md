# HAo Music 0.2.0 Phase 2 — Home 阶段报告

- 仓库：HAoMusic2（测试线），分支 `hao-music-0.2.0-deep`
- 基线 commit：`8435502`（Phase 1 已提交；Bitrise primary #51 SUCCESS，117/117）
- 报告日期：2026-12-01
- 状态标记：`DONE` 已完成并有证据 · `PARTIAL` 部分完成 · `BLOCKED` 被拦下 · `NOT STARTED` 未开始。本报告不把计划写成已实现。
- 配套文档：`docs/0.2.0/implementation-plan.md`（Phase 2 一节）、`docs/0.2.0/design-system.md`（Phase 1 设计规范）

## 0. 规则复述

开工前已复述 15 条适用规则 + 硬限制。**发现一处冲突，已按硬限制处理（见下），其余无冲突。**

冲突：任务正文要求 featured row 回退“做法：`git diff 27e519a..HEAD` 找出行相关的改动”，而硬限制写明“任何 git 命令都不许跑（不许 commit、push、切分支、stash、checkout），git 全由主 agent 做”。硬限制优先——本阶段全程未跑任何 git 命令。后果：回退所需的 build 2 行代码无法从 git 历史取到（见 §4），该项当时标 BLOCKED。**主 agent 2026-12-01 22:31 按 §4.2 方案 2 亲自回退完毕，冲突解除。**

另记：任务简报点名的 `IOSHomeView.swift` / `IOSHomeState.swift` / `HomeShelf.swift` / `HomeShelfComponents.swift` / `IOSHomePageView.swift` / `HomeView+Sections.swift` 六个文件**都不存在**；实施计划与 Phase 0 审计（§5.1）点名的文件才是实际文件（`HomeView.swift` / `HomeCards.swift` / `HomeDiscoverySections.swift` / `HomeToplistsSection.swift` / `HomeViewModel.swift` / `HomeDiscoveryModel.swift` / `QishuiHomeView.swift`），已按实际文件核对动手。

## 1. 实际修改的文件

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Features/Home/HomeView.swift` | 删本地 `homeCoverShelfHeight`（218/226），8 处改用 `Theme.Layout.coverShelfHeight`；问候骨架头像 56pt 改用 `Theme.Layout.avatarSize` |
| `Sources/HAoMusic/Features/Home/HomeDiscoverySections.swift` | 删本地 `homeCoverShelfHeight`（218/226，含“shared token 必须不动”的过期注释），2 处改用 `Theme.Layout.coverShelfHeight`；`HomeLoginPrompt` 图标 40pt 改用 `Theme.Layout.emptyStateIconSize` |

未动的文件（已读过，无需改或不在本阶段改）：`HomeCards.swift`（featured row 在 §4 回退前不动；其余行已是 token）、`HomeToplistsSection.swift`（见 §7.5）、`HomeViewModel.swift`（取数逻辑已达标，见 §7.2）、`HomeDiscoveryModel.swift`（见 §7.2）、`QishuiHomeView.swift`（见 §7.6）、`DesignSystem/*`（Phase 1 已做完；featured row 的 `FeaturedCard` 在 §4 回退前不动）。

## 2. 新增的文件

无。**本次零新增 Swift 文件**，无 PBX 改动。

## 3. 修改内容与原因

### 3.1 `homeCoverShelfHeight` 两处本地重复值改用 token — DONE（零渲染变化）

- `HomeView.swift` 与 `HomeDiscoverySections.swift` 各有一份本地 `218（iOS）/ 226（macOS）`，与 `Theme.Layout.coverShelfHeight` 数值完全相同。两处共 10 个引用点（HomeView：6 处 `SkeletonShelf` + 推荐歌单 / 雷达歌单 2 处；DiscoverySections：`SkeletonShelf` 1 处 + `playlistShelf` 1 处）全部改用 token；两处本地定义删除。
- `HomeDiscoverySections.swift` 的旧注释写“kept local because the shared token must not move”——token 值与本地值相同，该理由不成立，随定义一并删除。
- 改后全仓 `homeCoverShelfHeight` 只剩 `SearchView.swift:317` 的一处注释（见 §8.4，Phase 6 文件，不在本阶段动）。

### 3.2 骨架头像与登录提示图标改用 token — DONE（零渲染变化，只命名已有值）

- `HomeView.swift:152` 问候骨架头像 `56×56` → `Theme.Layout.avatarSize`（56）。这是 Phase 1 报告 §8 点名的 DesignSystem 外 6 处 56pt 帧中属于 Home 的 1 处；其余 5 处（播放器 1、评论卡 1、我的页 3）在 Phase 3/5 的文件里，不在本阶段动。
- `HomeDiscoverySections.swift` 的 `HomeLoginPrompt` 图标 `40pt` → `Theme.Layout.emptyStateIconSize`（40），与 `ErrorStateView` / `EmptyStateView` 同一 token。Phase 1 §9 点名的同类项。

### 3.3 首页视觉落地（Phase 1 token 落到页面）— DONE（核对，未新增改动）

- 逐项核对：页标题 34 粗（`HomeGreetingHeader` 的 `pageTitle`）、区块标题 22 粗（`SectionHeader` 的 `homeSectionTitle`）、卡片标题 17 半粗（`homeCardTitle`）、歌名 17 半粗（`trackTitle`，Phase 1 已改）、歌手 15（`secondary`）——首页调用点全部走 token，无硬编码字号新增。内容左右边距 24pt（`contentInset`）、区块间距 28/34pt（`sectionSpacing`）全页一致。

## 4. featured row 回退到 build 2 — DONE（主 agent 亲自回退，2026-12-01 22:31）

chen 2026-12-01 22:12 回“2”定：回退到 build 2 的行。**主 agent 按 §4.2 方案 2 亲自回退完毕。** 做法：`git diff 27e519a..8435502` 确认回退范围只有两处——`DesignSystem/Cards.swift` 的 `FeaturedCard`（`width` 参数 + 卡片内 `.frame(width:)` + 相关注释）与 `Features/Home/HomeCards.swift` 的 `FeaturedCardsRow` / `FeaturedCardsRowSkeleton`（0.50 系数/160 下限/8pt edge spacer/无 GeometryReader 容器）；`Theme.swift` 的 diff 只有 Phase 1 的 token，`HomeView.swift` 与 27e519a 零 diff（2pt 补偿 build 2 已有），两处不回退。逐 hunk 手工恢复到 27e519a（全以 `git show 27e519a:` 为准，未凭记忆重建），严禁整文件 checkout，Phase 1 的 token 全保留。验收证据：`git diff 27e519a` 在 4 个文件上只剩 Phase 1 + Phase 2 的 token 改动，`HomeCards.swift` 与 27e519a **零 diff**；全仓 `FeaturedCard(width:` / `FeaturedCardsRow.edgeInset` 零残留（`Cards.swift:127` 的 `edgeInset` 属通用 `Shelf` 结构，与精选行无关）；`swiftc -parse` 4/4 通过；磁盘审计 267 文件、0 缺失（2 个 `+` 文件名误报）。

### 4.1 当前代码里能认出的 build 10 痕迹（已读文件确认，写给回退执行者）

回退涉及 **2 个文件的行相关部分**（`FeaturedCard` / `FeaturedCardsRow` 只被 `HomeView`、`QishuiHomeView`、`HomeCards` 自身使用，全仓无其他调用点）：

| 位置 | 当前 build 10 写法 | build 2 应有的写法（据 saga 记录，未经源码核实——回退时以 `git show 27e519a:` 为准） |
|---|---|---|
| `DesignSystem/Cards.swift` `FeaturedCard` | `let width: CGFloat` 参数；`.frame(width: width, height: 340)` 在 Button 内的 ZStack 上（宽度在卡片自己身上） | 无 `width` 参数；宽度由父级在 Button 外加 `.frame(width:)` 施加 |
| `DesignSystem/Cards.swift` `FeaturedCardSkeleton` | `.frame(height: FeaturedCard.cardHeight)`，宽度由父级给 | 待核实：build 2 是否有该骨架；如无，回退时骨架按 build 2 的行几何重写，不删（加载占位仍需它） |
| `Features/Home/HomeCards.swift` `FeaturedCardsRow.cardWidth` | 0.50 系数、下限 160、上限 480 | 0.86（MEMORY.md 0.1.8 记录：“首页横滑精选卡片行（86% 宽、最多 6 张）”） |
| `Features/Home/HomeCards.swift` `FeaturedCardsRow` 容器 | 普通 `ScrollView` + `HStack(spacing: component)` + 8pt clear edge spacer；无 GeometryReader、无高度钉死 | 旧容器：含 GeometryReader（build 8 删掉的）、HStack 间距 `section`（20） |
| `Features/Home/HomeCards.swift` `FeaturedCardsRowSkeleton` | 用 build 10 的 `cardWidth` + `edgeInset` | 按 build 2 的行几何重写 |
| `Features/Home/HomeView.swift` `featuredSection` | iOS 上 `.padding(.vertical, 30 - Theme.Layout.sectionSpacing)`（2pt 补偿） | 待核实：该补偿是否 build 2 已有；回退时以 27e519a 为准 |
| `DesignSystem/Theme.swift` | 未发现行几何 token（build 10 注释称旧 `section`（20）间距“随旧容器死了”，是 HStack 间距值，不是 token） | 回退执行者用 diff 确认有无 token 变动 |

### 4.2 解拦条件 — 已执行（主 agent，方案 2）

1. 主 agent 跑 `git diff 27e519a..8435502 -- Sources/HAoMusic/DesignSystem/Cards.swift Sources/HAoMusic/Features/Home/HomeCards.swift Sources/HAoMusic/Features/Home/HomeView.swift Sources/HAoMusic/DesignSystem/Theme.swift`，把行相关的 hunks 交给下一位协调人（或直接告诉我），由协调人逐 hunk 手工恢复；或
2. 主 agent 亲自把上述两文件的行相关部分恢复到 27e519a（**只恢复行相关部分**：`Cards.swift` 里 Phase 1 刚加的 `artistName` / `emptyStateIconSize` token、`Theme.swift` 里 Phase 1 的改动必须保留；严禁整文件 checkout），随后由协调人核对结果。

回退后的验收：`git diff 27e519a -- <上述行相关范围>` 为空（Phase 1 token 除外）；Bitrise primary 通过；真机上行即 build 2 已验收过的样子，不再“改进”它。

## 5. 编译结果

| 项 | 状态 | 证据 |
|---|---|---|
| 本地 `swiftc -parse`（改动的 2 个文件） | DONE，2/2 通过，0 失败 | swiftc 6.2；注意：`-parse` 只查语法，类型错误查不出 |
| 磁盘 vs 工程审计 | DONE | 267 个 Swift 文件，2 个 NO_FILEREF——`CachingAudioResourceLoader+Delegates.swift`、`SyncRecord+Presentation.swift`，均为 `+` 文件名误报（已知规则），实际 0 缺失；本次零新增 Swift 文件 |
| Bitrise primary（编译 + 9 个旧测试） | DONE | primary #52 SUCCESS（2026-12-01 22:33，2 分 12 秒，Xcode 26.2 / M2 Pro Large；xcodebuild 日志 “Executed 117 tests, with 0 failures”；Tests 标签页显示 0 是因为工作流用 script 跑 xcodebuild、未导出测试报告，以日志为准；日志里的 nw_socket 警告只是模拟器网络套接字警告，不是测试失败） |

## 6. 测试结果

| 项 | 状态 | 说明 |
|---|---|---|
| 9 个旧测试（AccountSwitch / AudioCacheKey / DownloadResume / NowPlayingRate / PlaybackSession / SleepTimer / TestHelpers / UnblockFailureMemory / UnblockMatch） | DONE | primary #52：117 个测试全部通过，0 失败；各套件 15/12/13/5/27/8/12/25，合计 117 |
| 视觉对齐检查表 | DONE（本地核对，见 §3.3） | token 值已逐项 grep 核对；真实渲染待真机检查 |
| grep：零紫色 | DONE | `Features/Home/` + `DesignSystem/` 内 `purple` 0 处 |
| grep：零新增硬编码颜色 | DONE | 本阶段改动只把字面量换成已有 token，未引入任何新颜色值 |
| grep：零音量 UI | DONE | `Features/Home/` 内 `volume` 0 处 |
| grep：`foregroundStyle(Theme.accent)` 文字 | DONE（0 处） | `Features/Home/` 内 0 处；全仓 24 处在其他文件，不在 Home |

## 7. 已达标项核查（计划验收项，逐项读代码确认——多数在 Phase 2 前已实现，本阶段未改取数逻辑）

### 7.1 加载占位、网络失败与空状态齐全 — DONE

- 整页：`loadingBody`（问候骨架 + `FeaturedCardsRowSkeleton` + 3 张 feature-card 骨架 + 6 个 `SkeletonShelf`，与加载后页面同 insets，防跳动）；榜单挂了但发现栏/每日已出时显示已加载内容，不整页报错（`HomeView.body` 的 `.error` 分支）。
- 分区：最近播放（加载 `SongRowsSkeleton` / 失败 `ShelfErrorRow` + 重试 / 空隐藏）；地区热门、喜欢的歌手推荐（同款三态）；发现栏每 slot 独立三态（内容 / 失败 `ShelfErrorRow` + 重试 / 加载骨架 / 空 `ShelfEmptyRow` 或 `EmptyStateView`，见 `HomeDiscoverySections.section`）；榜单每卡独立三态（10 行骨架 / 失败 + 重试 / 空“暂无榜单歌曲”，见 `HomeToplistsSection`）；汽水听歌模式（未登录提示 / 失败重试 / 默认偏好兜底）。
- 某一区失败不清空整页：失败只落在该区（`failedSlots` / `failedToplistIDs` / `recentsFailed` / `regionalFailed` / `likedArtistFailed` 各自独立）。

### 7.2 回页不重复请求 — DONE

- `HomeViewModel.load`：同账号 30 分钟内复用整页（`loadedAt` + 1800s TTL），只刷新每日精选与前三榜单（各榜单另有自己的 30 分钟 TTL + 在途去重 `toplistRequests`）；账号/平台一切换才清数据。`state` 仅在榜单与新碟都空时才置 `.loading`，回页不闪骨架。
- `HomeDiscoveryModel.load`：15 分钟 TTL（900s）+ 在途去重（`request` token）；`HomeView.task(id: sessionRevision-isLoggedIn)` 只在会话/登录变化时重跑。
- 最近播放：60 秒节流（`lastRecentsRefresh`）+ 切歌本地前插（`notePlayed`），回 tab 只在节流过期后才刷新网络，本地行始终在屏上。

### 7.3 图片加载不闪烁 — DONE（核查，无改动）

- `CachedAsyncImage`（`Core/Storage/ImageCache.swift`）：初始化时用内存缓存播种（重建视图不闪占位）；`CachedImageState` 把像素绑定到 URL（复用行不串图）；URL 变化时先同步读内存再起任务；加载完成交叉淡入（`AppAnimation.quick`）。
- `ImageCache`：内存 + 磁盘两级、有界（内存 countLimit 2000 / 64MB、磁盘有界增长）、在途请求合并；解码按 CDN `param` 下采样（`thumbnailLimit` + `CGImageSourceCreateThumbnailAtIndex`），内存图另有 `preview` 二次下采样。
- 各面按需取图：榜单头 160、封面行 384、feature 卡 512、精选卡 768。无 Home 特有的图片缺口，故本阶段未改图片代码（深度性能优化属 Phase 9）。

### 7.4 五平台首页栏目各自正确 — DONE（核查）

- 发现栏按 `provider.homeDiscoverySlots` 逐平台渲染（`HomeDiscoverySections`）；精选行按平台取列表（网易 `recommendPlaylists`、QQ/酷狗发现栏 `.playlists`、波点 `.personalPlaylists`、汽水 `.radios`）；汽水独立首页（听歌模式 + 排行榜 + 电台）；网易专属栏（雷达/地区热门/新碟/歌手/每日推荐/私人漫游/心动模式）不移植到其他平台。登录/游客切换：`task(id:)` 与 `authentication` 变化清数据重载；登录门控 slot 未登录时显示登录提示而非空页。

### 7.5 榜单样式统一 — DONE（核查，未改布局）

- 首页榜单卡与 Explore 的 `ToplistGrid` 共用同一卡片处理（`.primary.opacity(0.04)` 填充、16pt 圆角、10pt 内边距，见 `HomeToplistsSection` 注释与 `ExploreView` 两处同款背景）。逐卡懒加载、Equatable 防整组重建、每卡独立失败重试。

### 7.6 最近播放实时更新 — DONE（核查）

- `HomeView.onReceive(player.$currentTrack)` → `model.notePlayed` 本地前插 + 节流网络刷新；与 `RecentsView` 同规则（未登录或 QQ 隐藏）。

## 8. 发现的问题

| 级别 | 问题 | 证据 | 处理 |
|---|---|---|---|
| P1（BLOCKED） | featured row 回退未做（见 §4） | §0 冲突；无 build 2 行源码副本 | 等主 agent 供 diff 或亲自回退 |
| P2 | `HomeView.homeArtistShelfHeight`（iOS 190）与 `Theme.Layout.artistShelfHeight`（iOS 160）数值不同——**不是重复，是各有用途**：Home 的 `ArtistCard(size: 160)` 需 160 + 10 间距 + 名字行 ≈ 190；token 的 160 只够 Search（`artistCards`，128pt 图）与艺人详情（`SimilarArtistCell`，128pt 图）的 128 + 10 + 名字 ≈ 158。盲目把 Home 改成 token 会把艺人名截掉。 | 三处调用点逐个量过 | 本阶段不改；token 的 iOS 值对 Search/详情正确，Home 本地值正确，各留各的。报告记一笔，防后人“统一”掉 |
| P2 | macOS `homeCardTitle`（13 半粗，来自 `.headline` 的平台默认值）比 `cardTitle`（15 半粗）小 | `Components.swift:113`；调用点横跨 Home / Detail / Explore / Search / Library 五处 | 本阶段不改（改 token 会动五个面的 macOS 标题，需 macOS 真机目视；建议 Phase 3 定：macOS 改 15 半粗与 `cardTitle` 对齐，macOS 226pt 行高有余量；一行改动） |
| P2 | 简报/方案 C 称榜单为“竖排榜单行，每行一个榜带前三首歌预览”，但当前实现是横向滑动的榜单卡、每卡 10 行 | `HomeToplistsSection.swift`（横向卡 + 10 行 + 逐卡懒加载 + Equatable） | 本阶段不重建：当前设计是 2.0 视觉工作后的既定形态，与 Explore `ToplistGrid` 同款处理，Phase 0 未 flag；实施计划 Phase 2 只要求“榜单统一样式”（已达标，§7.5）。如 chen 要竖排，那是另一次设计决定，不在本阶段悄悄改 |
| P3 | `SearchView.swift:317` 注释仍写 `homeCoverShelfHeight`（已删的 HomeView 本地名） | grep | Phase 6 文件，不在本阶段动；Phase 6 改 `searchCoverShelfHeight` 时一并改注释 |
| P3 | `QishuiHomeView` 听歌模式选中态用 `Theme.accent`（26pt 图标 + 描边） | `QishuiHomeView.swift` 选中分支 | 不改：26pt 大图标选中态属填充/选中态用法（同 tint），不是小字正文；标题仍走 `.primary`。已核对 |
| P3 | 56pt 头像帧在 DesignSystem 外剩 5 处（播放器 1、评论卡 1、我的页 3） | 全仓 grep | Phase 3/5 碰到时认领（Phase 1 §9 原清单） |
| P3 | `HomeView.homeCoverCardTextHeight`（58）只在 iOS 有对应 token；macOS 无 `coverCardTextHeight` token（macOS 标题可 2 行，58 是新碟双行高的近似值） | `Theme.swift`（macOS 分支无此 token） | 本阶段不改（不猜 macOS 值）；Phase 3/9 如量 macOS 新碟布局再定 |
| — | `settings.volume` 死键（仅声明、无引用、无 UI） | Phase 0 已记 | Phase 7 评估清理 |

## 9. 尚未完成的任务

- **featured row 回退到 build 2**（§4，DONE）——主 agent 已亲自回退；Bitrise 通过后 Phase 2 完成。
- Bitrise primary（编译 + 9 个旧测试）— primary #52 SUCCESS，117/117 通过（2026-12-01 22:33）；Phase 2 完成，Phase 3 已启动。
- 真机视觉检查：首页各区（精选行回退后、骨架、失败/空状态、深浅色）——Appetize 额度已空，待 chen 手机或 AWS Device Farm。
- 本地化：本次零新增/改动用户可见字符串，无 `.strings` 改动。

## 10. 需主 agent 决定的事

1. **featured row 回退** — DONE：主 agent 亲自恢复（§4），未凭记忆重建，全以 `git show 27e519a:` 为准。
2. **榜单形态**（§8 P2）：简报的“竖排榜单行”与当前横向榜单卡不一致。建议维持现状（理由见 §8）；如 chen 明确要竖排，单独立项，不在 Phase 2 尾巴上改。
3. **macOS `homeCardTitle` 13 → 15**（§8 P2）：建议 Phase 3 时改（改 token 一行，影响 Home/Detail/Explore/Search/Library 的 macOS 标题，需 macOS 目视确认）。
4. **Phase 3 启动条件** — 已满足：featured row 回退落地 + Bitrise primary #52 通过；Phase 3 协调人已派。
