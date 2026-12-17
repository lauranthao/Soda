# Phase 5 报告 — Library + Smart Playlist（音乐库 + 智能歌单）

- 分支：`hao-music-0.2.0-deep`（HAoMusic2），基于 Phase 4 提交 `fd52200`
- 状态：**DONE — Bitrise primary #59 SUCCESS（2026-12-02 00:40，1m57s，155/155，0 失败）。**
- 规则复述：开工前已按任务书复述 7 条适用规则 + Phase 3/4 教训；无规则冲突，未就地决定任何冲突项（拿不准的选择全在 §6/§11）。

## 0. 结论

- 新增**智能歌单第一版（本地数据模式）**：规则（歌名/歌手/专辑/时长/添加时间/最近播放）+ AND / OR + 保存/编辑/删除 + 动态匹配。规则只用真实可取得的数据；**播放次数规则本版不提供**——本地没有每首歌的播放次数来源（见 §6.1），不编假数据。
- 音乐库：8 个分类逐个核实**全部已实现**（见 §5），只新增智能歌单一个入口；**零死入口、零空页面**。删除处处二次确认；删智能歌单只删规则记录，绝不碰歌曲/下载/本地文件。
- 新增 **5 个 app 文件 + 3 个测试文件**，改动 8 个已有文件（全是加法，`git diff --stat`：229 行新增，0 行删除；新文件另计 1336 行）。
- **28 个新测试**（模型 7 + 求值器 14 + 存储 7），总数 127 → **155**。
- Phase 1 遗留认领结果：4 个玻璃卡片是内容层（`compatGlass` 是背景修饰器，无需改动）；56pt 头像 4 处**全是误数**（齿轮/封面/歌单封面，不是头像，无需改动）；库文件里 `foregroundStyle(Theme.accent)` 的 4 处全是图标/按钮/选中态，不是小字正文，无需改 `accentDeep`。
- 本地检查：`swiftc -parse` **13/13 通过**（8 新 + 5 改；仅语法筛查）；磁盘审计 282 个 Swift 文件、缺失 2 个（已知 `+` 文件名误报，Phase 0–4 同款）；pbxproj 严格解析通过（683 个对象，667 + 16）。
- 待主 agent：提交、Bitrise primary #57，然后派 Phase 6。

## 1. 改动清单

### 1.1 新增文件（8 个）

| 文件 | 行数 | 内容 |
|---|---|---|
| `Core/Models/SmartPlaylist.swift` | 246 | `SmartPlaylist`（name + matchMode + rules + createdAt/updatedAt，容忍解码）+ `SmartPlaylistRule`（field/op/text/number，`isValid` + `summary`）+ `SmartPlaylistField`（6 个真实字段，**无播放次数**）+ `SmartPlaylistOperator` + `SmartPlaylistMatchMode` + `SmartPlaylistCandidate` + `SmartPlaylistSource` |
| `Core/Storage/SmartPlaylistEvaluator.swift` | 81 | 纯函数求值器：`matches(candidate:rule:)` / `matches(candidate:playlist:)` / `evaluate(_:playlist:)`。空规则/全无效规则 → 不匹配；无效规则永不匹配；日期缺失永不匹配；时长边界严格、日期边界含边界；按候选顺序返回并按 track id 去重 |
| `Core/Storage/SmartPlaylistStore.swift` | 198 | @MainActor ObservableObject：规则持久化（`ApplicationSupport/playlists/smart-playlists.json`，原子写 + 文件保护，照 `PlaylistSnapshotStore.write`）+ `savePlaylist` / `deletePlaylist`（只删规则记录）+ `refresh()`（组装候选池并求值）+ `applyRecents(_:)`（合并最近播放） |
| `Features/Pages/SmartPlaylistView.swift` | 225 | `SmartPlaylistListView`（列表 + 匹配数 + 新建/编辑/删除，删除走 confirmationDialog）+ `SmartPlaylistDetailView`（规则 chips + 播放全部 + `TrackListView` + 空结果提示）。播放 `source: .none, context: nil`（动态本地列表，没有合用的 `PlayContext`） |
| `Features/Pages/SmartPlaylistEditor.swift` | 192 | 编辑器 sheet（Form）：名称 + 匹配方式分段选择 + 规则行（字段/条件菜单 + 值控件）+ 添加/删除规则 + 保存校验（名非空、≥1 条规则、全部有效才可保存）+ 编辑模式下的删除区（二次确认） |
| `Tests/HAoMusicTests/SmartPlaylistModelTests.swift` | 104 | 7 个测试：编解码往返、容忍解码（缺键/未知字段/错配 operator 重置）、规则有效性边界、摘要组合、字段 operator 表 + 无播放次数字段 |
| `Tests/HAoMusicTests/SmartPlaylistEvaluatorTests.swift` | 168 | 14 个测试：文本包含/等于（大小写不敏感）、时长严格边界、日期含边界/缺失不匹配、无效规则不匹配、空规则/全无效规则不匹配、AND/OR、去重保序、空候选 |
| `Tests/HAoMusicTests/SmartPlaylistStoreTests.swift` | 122 | 7 个测试：保存后换实例仍在（跨“重开”）、更新不重复、删除只清规则记录（含 matches 条目与文件）、删不存在的无害、损坏文件读空、applyRecents 合并（新鲜匹配/过期不匹配）、空库 refresh 不崩 |

### 1.2 修改的文件（8 个）

- `Core/Storage/LocalMusicStore.swift`（+14，纯加法）：`tracksWithAddedDate`（track + 导入日期，供 `addedDate` 规则）+ `lastPlayedAt(for:)`（`recent.json` 记录，供 `lastPlayed` 规则）。零行为改动。
- `Features/IOSLibraryView.swift`（+83）：我的页在“收藏的歌单”后加“智能歌单”区（SectionHeader + 44pt `+` 按钮开编辑器 + 行列表/空态，照 `createdPlaylistList` 的 56pt 行形，图标 tile 代替封面）；`.task` 里先 `refresh()` 再 `loadRecents()`，`loadRecents()` 末尾把完整最近播放列表交给 `store.applyRecents(_:)`。
- `Features/Navigation.swift`（+9）：`Destination` 加 `smartPlaylists` / `smartPlaylist(UUID)`，`DestinationsModifier` 加两处分发；`SidebarItem` 加 `smartPlaylists`。
- `Features/SidebarView.swift`（+3）：macOS/iPad 侧栏“我的”区在“已下载”后加“智能歌单”行（`wand.and.stars`），**放在登录 gate 外面**——智能歌单是设备本地功能，不登录也能用。
- `Features/MainWindow.swift`（+2）：侧栏 switch 加 `case .smartPlaylists: SmartPlaylistListView()`（穷尽 switch，缺了编不过）。
- `Resources/zh-Hans.lproj/Localizable.strings`（+46）/ `Resources/en.lproj/Localizable.strings`（+40）：智能歌单全部新串（字段/条件/界面文案），中英各一份；en 里 7 个已有的键（歌手/专辑/最近播放/更多/播放/没有匹配的歌曲/新建歌单）未重复加。
- `HAoMusic.xcodeproj/project.pbxproj`（+32 行，683 对象）：8 个新文件各加 FileReference + BuildFile + 组内引用 + Sources 段引用（Models 1 / Storage 2 / Pages 2 进 app Sources 段；Tests 3 进 Tests Sources 段）。

### 1.3 未碰的文件（明确）

PlayerService / PlayerServiceIOS、PlaybackEngine、全部平台代码、缓存/下载/断点续传、歌词、评论、均衡器、CarPlay、后台播放、现有云端普通歌单（零改动、零删除）、设置分组（Phase 7 的事，本阶段未加任何智能歌单设置项）。`settings.volume` 死键未动（仍只有声明）。`LocalMusicStore.swift:631` 的 main actor 警告未碰（#54 日志遗留，见 §6.9）。

## 2. 数据流（候选池从哪来，规则存哪去）

单一事实来源仍是 **设备上的本地数据**。Store 永不联网；最近播放列表由已经加载它的视图传进来。

| 来源 | 读 | 写 | 备注 |
|---|---|---|---|
| 本地音乐（`LocalMusicStore`） | `tracksWithAddedDate`（track + 导入日期）+ `lastPlayedAt(for:)`（`recent.json`） | — | 唯一同时带 `addedDate` 和 `lastPlayedAt` 的来源；合并优先级最高 |
| 已下载（`DownloadManager.offlineTracks`，仅 `isDownloaded`） | `assets.lastPlayed` 取最大值 | — | 无下载日期，`addedDate` 为 nil |
| 喜欢的音乐（`PlaylistSnapshotStore` 磁盘快照） | `load(id:scope:)` → `detail.tracks` | — | 只读已缓存的快照，**从不为此发网络请求**；喜欢列表没打开过时这些歌暂时不在池里，下次 refresh 后加入 |
| 最近播放（视图已加载的 `MusicAPI.recentSongs()`） | `applyRecents(_:)` 按 id 合并 `playedAt`；仅在最近播放里出现的歌以 `.recent` 加入 | — | 与我的页同一套守卫（要 cookie、QQ 没有该接口）；Store 自己不取 |
| 规则文件 | `smart-playlists.json`（`ApplicationSupport/playlists/`） | 原子写 + `DownloadFileProtection.protect`，照 `PlaylistSnapshotStore.write` | 只存规则，不存匹配结果；结果每次 refresh 重算 |
| 视图 | `store.playlists` / `store.matches[id]` | 新建/编辑 → `savePlaylist`；删除 → `deletePlaylist`（只删规则记录） | 编辑器改的是草稿，取消不留痕；保存后 `updatedAt` 由 Store 统一刷 |

合并规则：按 track id 去重，优先级 local > downloaded > liked > recent（既是本地又是喜欢的歌算本地歌）；后到的来源只补前一个来源缺失的 `addedDate` / `lastPlayedAt`，不抢 `source` 标签。候选顺序 = 组装顺序（本地按导入日期在前），匹配结果保持该顺序。

## 3. 视觉对齐（主题变量 + 现有行形）

- 颜色：56pt 图标 tile 用 `Theme.accent` 图标 + `accent.opacity(0.12)` 底（图标位，不是小字正文，与 §0 的 accent 核查结论一致）；规则 chips 用 `.primary.opacity(0.06)` 静默胶囊（与 `DetailSecondaryButton` 同款）；其余文字全是 `trackTitle` / `secondary` token。零紫色（grep 验证，§9）；无新增硬编码颜色（§9 里 5 个命中全是 `.whitespaces` 误报）。
- 尺寸：56pt 行高 + 12pt 垂直 padding + 行间 Divider，照 `createdPlaylistList` 原样；`+` 按钮 44pt，照“创建的歌单”标题行；区标题 `SectionHeader(largeTitle: true)` + `sectionHeaderSpacing`，与相邻两区一致。
- 四主题 × 深浅色：新 UI 只用主题变量与系统语义色（`.primary` / `.secondary` / `.tertiary`），无 light-only 配色；编辑器是标准 `Form`，随系统走。

## 4. 落点决定

| 入口 | 落点 | 理由 |
|---|---|---|
| 我的页 | “收藏的歌单”之后、“收藏的专辑”之前 | 智能歌单是歌单的一种，跟两个歌单区放一起；登录与否都有（设备本地功能） |
| macOS / iPad 侧栏 | “我的”区，“已下载”之后，登录 gate 之外 | `IOSLibraryView` 是 iOS-only，macOS 没有我的页；侧栏是 macOS 的对等入口；放 gate 外因为不登录也能用 |
| 列表页 | `Destination.smartPlaylists` → `SmartPlaylistListView` | 与 `librarySection` / `collections` 同款全页 |
| 详情页 | `Destination.smartPlaylist(UUID)` → `SmartPlaylistDetailView` | 规则 chips + 匹配数 + 播放全部 + `TrackListView`（共享行样式与缺封面占位） |
| 新建/编辑 | Form sheet（`SmartPlaylistEditor`），名称 + 匹配方式 + 规则 | 草稿制：取消不留痕；保存校验拦住空名/空规则/未填值的规则；删除只在编辑模式出现 |
| 播放 | `source: .none, context: nil` | 智能歌单是动态本地列表，不是可重载的固定地点，`PlayContext` 的 kind 里没有合用的一项；不记为地点 |

## 5. 审计核查（计划点名的，逐个核实）

| 计划点名的文件/项 | 核实结论 |
|---|---|
| `Core/Models/Track.swift`（计划点名的新模型文件） | **存在**（401 行）。只有 id/name/artists/album/durationMS——**无添加时间、无单首播放次数**。这是 §6.1 的根源 |
| `Core/Storage/LocalMusicStore.swift` | `LocalMusicEntry` 有 `dateAdded`；`recent.json` 持久化最近播放（上限 100，`PlayerServiceIOS.swift:990` 调 `recordPlayed`）；`delete(ids:)` 删文件（有确认框）。本阶段只加了两个只读 accessor（§1.2） |
| `Core/Storage/PlaylistSnapshotStore.swift` | actor，磁盘 JSON（`ApplicationSupport/playlists/<scope>/<id>.json`），`load(id:scope:)`；scope = `AccountStore.offlineScope` |
| `DownloadManager.offlineTracks` | `[OfflineLibraryTrack]`（track + assets；assets 有 `lastPlayed`）；**无下载日期**，下载的歌 `addedDate` 为 nil |
| `Features/IOSLibraryView.swift`（618 行，`#if os(iOS)`） | 结构已摸清：profile/login 卡、statsRow、quickGrid、recents shelf、创建/收藏歌单、收藏专辑/歌手、退出登录。智能歌单区按其现有 pattern 接入 |
| `Features/Pages/LibraryPages.swift` / `CollectionsView.swift` / `LocalMusicView.swift` / `DownloadedMusicView.swift` / `Features/Shared/TrackList.swift` | LocalMusicView 已有排序/站内搜索/多选/删除确认；DownloadedMusicView 移除下载有确认 + “其他歌单中的相同歌曲也会移除下载”提示；TrackRow 已用 `RetryableArtworkImage`（缺封面占位 + 失败重试）；CollectionsView 无排序/筛选——保持原样，不动 |
| 音乐库 8 分类 vs 现实 | 歌曲（喜欢）/专辑/歌手/歌单/本地音乐/已下载/最近播放**全部已实现**；只有智能歌单是新增。**没有为本阶段新造任何未实现的入口** |
| `RecentPlay` / `PlayRecordItem.playCount` / `PlaybackHistoryReporter` | `RecentPlay` = song + `playedAt`（在线接口，QQ 无）；`playCount` 是平台榜单数据；reporter 只向平台上报。本地无单首播放计数——见 §6.1 |
| 四个玻璃卡片（Phase 1 遗留） | **内容层，无需改动**：`.compatGlass`（`Theme.swift:260`）是只改背景的修饰器（iOS 26+ 玻璃 / 否则 ultraThinMaterial），卡片内容本就正确 |
| 56pt 头像剩 4 处（Phase 1 遗留） | **全是误数，无需改动**：`IOSLibraryView.swift:64` 是 56pt 玻璃齿轮（故意的设置入口）；`:435`/`:574` 是 56pt 歌单封面；`CommentShareCard.swift:132` 是 56pt 歌曲封面。与 Phase 3 的播放器按压圆环同款误数 |
| `foregroundStyle(Theme.accent)` 小字正文（Phase 1 遗留，全仓约 24 处） | 库文件里 4 处已核实：`LocalMusicView.swift:605`（选中指示）、`DownloadedMusicView.swift:384`（按钮文案）、`:516`（下载图标）、`TrackList.swift:516`（播放中喇叭图标）——**全是图标/按钮/选中态，不是小字正文**，无需改 `accentDeep`。其余 20 处不在本阶段文件里，不动 |

## 6. 待定事项（本阶段定）

### 6.1 播放次数规则不提供 — DONE（不提供，报主 agent 定是否另开一腿）

本地没有每首歌的播放次数来源：`Track` 没有该字段；`PlayRecordItem.playCount` 是平台榜单数据（不是本地计数）；`PlaybackHistoryReporter` 只把播放上报给平台，不在本地计数。加一个本地播放计数器要新增一个持久化存储并在每次播放时写——是独立的一腿，不在本阶段顺手做（会碰播放路径）。本版规则字段因此只有 6 个（`SmartPlaylistField.allCases.count == 6`，有测试钉住）；编辑器里根本不出现播放次数选项，用户看不到一个点进去是假数据的入口。

### 6.2 存储不分 scope（设备本地）— DONE

智能歌单存在 `smart-playlists.json`，不按账号 scope 分文件：它是对**本机曲库**的规则，换账号后曲库变了，匹配结果跟着重算；规则本身跟设备走。跨设备同步不在本版范围。

### 6.3 最近播放由视图传进来，不由 Store 取 — DONE

`SmartPlaylistStore` 永不调网络。`applyRecents(_:)` 只合并调用方已经加载好的列表（我的页的 `loadRecents()` 与列表页自己的加载，共用“要 cookie、QQ 除外”的守卫）。`refresh()` 会重放上次合并过的 recents，不丢播放时间。

### 6.4 空规则不匹配任何歌 — DONE（有测试）

没有规则（或规则全无效）的歌单匹配结果为空：一个还没配好的歌单不能悄悄吞掉整个曲库。编辑器新建时默认给一条空规则，保存按钮在规则填完之前一直是禁用的。

### 6.5 边界语义 — DONE（有测试）

时长是严格不等（正好 3:00 的歌既不“长于 3 分钟”也不“短于 3 分钟”）；日期含边界（正好 7 天前播放过算“最近 7 天内”，7 天零 1 分钟前不算）。文本匹配大小写不敏感；`equals` 是整串相等。

### 6.6 喜欢的歌只读磁盘快照 — DONE

喜欢列表没在 app 里打开过时，它的歌暂时不在候选池里（Store 不为此发网络请求）；打开一次后快照落盘，下次 refresh 即加入。这是“不联网”约束的直接后果，写进 §2 备注。

### 6.7 设置里不加智能歌单项 — DONE（留给 Phase 7）

排序/刷新配置这类设置项本阶段一个没加——最小必要是零个（刷新发生在视图出现与增删改之后，不需要用户配）。Phase 7 统一分组时再定。

### 6.8 迷你播放器波形 / `bandEdges` — NOT STARTED（Phase 4 遗留，与本阶段无关）

仍留后续；本阶段未碰。

### 6.9 `LocalMusicStore.swift:631` main actor 警告 — NOT STARTED（与本阶段无关）

#54 日志遗留，Swift 6 语言模式下会是错误；本阶段未碰，留待后续阶段处理。

## 7. 逐项回归检查表（逐项读代码 + 本地检查）

行为代码除两个只读 accessor 外全是新增；播放引擎、云端歌单、下载、本地音乐一律未碰。真机验证全部列为待 chen 手机检查（Appetize 额度已空，本地无真机）。

| # | 项 | 代码 | 真机 |
|---|---|---|---|
| 1 | 本地歌曲正确读取 | 候选池第一路就是 `LocalMusicStore.tracksWithAddedDate`（只读 accessor，不改读取路径）；`addedDate` 规则对本地歌生效 | 待真机检查 |
| 2 | 已下载音乐正常播放 | 下载的歌进候选池只读 `offlineTracks` + `assets.lastPlayed`；播放走现有 `TrackListView` → `PlayerService.play`，与下载页同款 | 待真机检查 |
| 3 | 列表刷新无重复数据 | `refresh()` 按 id 去重（优先级 local > downloaded > liked > recent）；求值器二次去重（有测试）；匹配结果保持组装顺序 | 待真机检查 |
| 4 | 删除不误删本地音频文件 | 删智能歌单只删 `smart-playlists.json` 里的一条规则记录（`deletePlaylist` + confirmationDialog + 文案“只删除这条规则，不会删除任何歌曲”）；`LocalMusicStore.delete(ids:)` 未碰；智能歌单列表里没有“移除歌曲”操作（动态列表无此概念） | 待真机检查 |
| 5 | 歌曲详情与播放入口正常 | 详情页用共享 `TrackListView`（行点按播放、详情入口与所有歌单页一致）；播放全部走 `DetailPlayButton` | 待真机检查 |
| 6 | 页面切换不丢关键状态 | 规则存在磁盘文件里，`@Published playlists` 由 Store 持有；详情页读 `store.playlist(id:)`，编辑后同一 id 就地更新 | 待真机检查 |
| 7 | 规则全覆盖单元测试 | 28 个新测试：模型 7 / 求值器 14 / 存储 7；AND/OR、空规则、无匹配、全匹配、边界全有（§9） | DONE（待 Bitrise 跑：primary #57） |
| 8 | 旧数据回归无变化 | 旧收藏/歌单/下载记录零改动：候选池只读；喜欢列表只读磁盘快照；`LocalMusicStore` 只加了两个只读 accessor；`git diff` 8 个改动文件 229 行全新增、0 行删除 | DONE（代码级） |
| 9 | 新建规则保存后重开仍在 | `savePlaylist` → 原子写 `smart-playlists.json`；测试 `testSavePersistsAcrossRelaunch` 用新实例重读同一文件验证 | 待 Bitrise + 待真机检查（真机杀进程重开） |
| 10 | 修改规则后匹配结果正确更新 | `savePlaylist` 后 `evaluateAll()` 立即重算；详情页 `.task` 里 `refresh()`；有测试（更新替换不重复） | 待 Bitrise + 待真机检查 |
| 11 | 空结果有明确提示 | 详情页空匹配显示 `EmptyStateView`（“没有匹配的歌曲”+ 放宽条件/先播歌的提示）；列表页空歌单同款空态；空规则匹配为空（§6.4） | 待真机检查 |
| 12 | 编译通过 | 本地 `swiftc -parse` 13/13；真正的门是 Bitrise（主 agent 跑） | DONE（primary #59，BUILD SUCCEEDED） |
| 13 | 9 个旧测试文件通过 + 28 个新测试 | 旧测试一字未动；新测试 3 个文件 28 个用例（纯逻辑，不碰音频单例、不碰网络）；`testRefreshWithEmptyLibraryMatchesNothing` 是唯一碰生产单例的测试（空库 refresh，见 §8.7） | DONE（primary #59：155/155，0 失败；`testDateBoundaryInclusive` 在 #58 失败后经 §12 修复通过） |
| 14 | 零紫色 | grep 全部新文件：零命中 | DONE |
| 15 | 零新增硬编码颜色 | 新文件颜色全是 `Theme.accent`（图标 tile）+ `.primary.opacity(0.06)`（chips）+ 系统语义色；grep 的 5 个命中全是 `.whitespaces` 误报（§9） | DONE |
| 16 | 零音量 UI | grep 新文件 `volume`：零命中；`settings.volume` 仍只有声明（全仓 1 处） | DONE |
| 17 | 五个平台能力 | 未碰平台代码/登录/搜索/解析；喜欢列表只读磁盘快照，不调接口 | DONE（代码级） |
| 18 | 本地化 | 新串中英各一份（脚本核对：新代码用的 30 个真实键在 zh/en 里全有，零重复；3 个“缺失”是插值计数串，不是键） | DONE |
| 19 | 深浅色 | 全主题变量，无 light-only 配色 | 待真机检查 |
| 20 | macOS 侧栏入口 | `SidebarItem.smartPlaylists` + `MainWindow` switch + 侧栏行；编辑器是标准 Form | 待 Mac 目视（Bitrise 验不到，见 §11.4） |

## 8. 发现的问题（写代码时抓到的坑，均已修）

1. **`Theme.Spacing.page` 不存在（已修）。** 详情页最初写 `.padding(.horizontal, Theme.Spacing.page)`——`Spacing` 里根本没有 `page`（只有 micro/tight/small/control/component/group/section）。`swiftc -parse` 查不出（类型错不是语法错）。修法：改 `Theme.Layout.contentInset`（24pt，各详情页同款）。教训：新 token 先 grep `Theme.swift` 确认存在，不要凭记忆写。
2. **`Theme.Spacing.large` / `Theme.Spacing.regular` 不存在（已修）。** 同上，两个文件 7 处全是凭空写的 token。修法：`large` → `group`（24），`regular` → `component`（16，编辑器行内 pickers 间距用 `small` 8）。教训同上：写完新文件后对全部 `Theme.*` 引用逐个 grep 核对（已做，§9）。
3. **`confirmationDialog` 的 `presenting:`  variant 是 iOS 17+（已修）。** 两个删除确认框最初用 `presenting:` 形式，部署目标是 iOS 16.0，编不过。修法：改回 iOS 16 形式（`isPresented` + `titleVisibility: .visible`，action 闭包里直接读 state），与 `MusicAccountsSection.swift:328` 同款。教训：新 API 先查可用版本——部署目标 16.0 是硬线。
4. **`FlowLayout` 不存在（已修）。** 详情页规则 chips 最初假设有个 `FlowLayout`——全仓没有。修法：改 `VStack` 纵排 chips（规则通常 1–3 条，纵排干净）。教训：复用前先 grep 确认存在，不要假设。
5. **`EmptyStateView` 的第三参数是 `subtitle` 不是 `message`（已修）。** 且 `title` 是 `LocalizedStringKey`——传 `String(localized:)` 的值编不过（只有字面量能隐式转）。修法：视图里全部新串改用字面量（代码库既有 pattern，`.strings` 查键不变）。教训同 1：新组件先读定义再调用。
6. **模型测试的 locale 陷阱（已修）。** `displayName`/`summary` 走 `String(localized:)`，测试断言硬编码中文的话，英文测试宿主下会失败。修法：摘要测试改为“组合断言”（拿 `displayName` 当件拼出期望串，只钉格式/顺序/括号/数值），不钉任一 locale 的词。教训：断言本地化输出时，先想测试宿主的 locale。
7. **`@MainActor` 测试类里不要 override `setUp`/`tearDown`（已修）。** 最初的 `SmartPlaylistStoreTests` 用 `setUp` 建临时目录——隔离问题上没必要赌编译器。修法：每测试一个 `fileURL()` helper（建目录 + `addTeardownBlock` 删），无 override。
8. **pbxproj 插入后必须看 diff（已做）。** 脚本插入后 `git diff` 逐项核对：32 行纯新增（8 FileReference + 8 BuildFile + 8 组内引用 + 8 Sources 段引用），`---` 文件头之外零 `-` 行；strict parse 683 对象；磁盘审计 8 个新文件零缺失。

另记：`RecentPlay` 已有 `init(song:playedAt:)`（`Models.swift:478`），审计时一度以为没有——核实后未改该文件。

## 9. 本地验证证据

- `swiftc -parse`（Swift 6.2 Linux）：13/13 通过——`SmartPlaylist.swift`、`SmartPlaylistEvaluator.swift`、`SmartPlaylistStore.swift`、`SmartPlaylistView.swift`、`SmartPlaylistEditor.swift`、`IOSLibraryView.swift`、`Navigation.swift`、`SidebarView.swift`、`MainWindow.swift`、`LocalMusicStore.swift` + 3 个测试文件（仅语法筛查，不是编译证明；§8 的 7 个坑里 6 个是 parse 查不出的，已靠人工复查抓到）。
- 磁盘审计：`~/workspace/.tmp/disk-phase-audit.py` —— Swift 文件 282 个（274 + 8 新），缺失 2 个：`CachingAudioResourceLoader+Delegates.swift`、`SyncRecord+Presentation.swift`，均为已知 `+` 文件名误报（Phase 0–4 同款），与本阶段无关。
- pbxproj 严格解析：`pbx_strict_parse.py` —— PARSE OK，683 个对象（667 + 16）。逐项核对：8 个新 FileReference 各出现 3 次（定义 + BuildFile 引用 + 组内引用），8 个 BuildFile 各出现 2 次（定义 + Sources 段引用）；新 ID 与旧 ID 零碰撞（生成时校验过）。
- grep：新文件紫色 0、音量 0；`settings.volume` 全仓 1 处（仅声明）；`@escaping` 1 处——是编辑器 init 的**函数参数**（合法且必需），不是存储属性（Phase 3 的坑是存储属性上的 `@escaping`）；硬编码颜色 0（5 个命中全是 `.whitespaces`）；新串：新代码用的 30 个真实键在 zh/en 里全有、零重复。
- 符号逐项核查（grep 实证，非记忆）：`Track.duration` / `artistNames` / `Hashable`（`Track.swift:40/73/74`）；`OfflineLibraryTrack.assets` / `isDownloaded`（`DownloadModels.swift:85-90`）；`PlaylistSnapshot.detail.tracks`（`PlaybackQueuePlan.swift:133` 与 `PlaylistContent.swift:81` 同款用法）；`MusicProvider.qq`；`Theme` 全部引用（`Spacing`/`Radius`/`Layout`/`Typography` 逐项对 `Theme.swift`）；`EmptyStateView(icon:title:subtitle:)` / `DetailPlayButton(disabled:action:)` / `TrackListView(tracks:style:source:)` 签名；`MusicAPI.recentSongs()` 无参；`RecentPlay(song:playedAt:)` 存在。
- 测试：28 个新用例（`func test` 计数：模型 7 / 求值器 14 / 存储 7），全仓总数 127 → 155；本地未跑测试（无 xcodebuild）。唯一碰生产单例的测试是 `testRefreshWithEmptyLibraryMatchesNothing`（空库 refresh：单例在测试宿主里初始化，读不到本地音乐/下载/喜欢快照，期望匹配为空——Bitrise 上若有问题，首选是删这一个测试，不动功能）。

## 10. 尚未完成的任务

| # | 任务 | 状态 |
|---|---|---|
| 1 | 主 agent 提交 + Bitrise primary #57（编译 + 127 旧 + 28 新 = 155 测试） | DONE：350e194；**#57 FAILED（14 秒，1 个编译错，见 §12）→ 74ac1d4 修复 → #58 FAILED（154/155，`testDateBoundaryInclusive`，见 §12）→ 0137503 修复 → primary #59 SUCCESS（2026-12-02 00:40，1m57s，155/155，0 失败）** |
| 2 | 真机回归（§7 真机列：本地/下载/最近播放进池、规则编辑后更新、杀进程重开持久化、空结果提示、深浅色） | NOT STARTED（待 chen 手机；Appetize 额度 2027-01-01 才恢复） |
| 3 | macOS 目视：侧栏“智能歌单”行 + 编辑器 Form 在 macOS 下的渲染（Bitrise 验不到，纯 iOS 目标） | NOT STARTED（需 Mac） |
| 4 | Phase 6（Search） | NOT STARTED（待本阶段 Bitrise 通过后派） |
| 5 | 迷你播放器波形 / `bandEdges` 更细频段 | NOT STARTED（Phase 4 遗留，见 §6.8） |
| 6 | `LocalMusicStore.swift:631` main actor 警告 | NOT STARTED（与本阶段无关，见 §6.9） |

## 11. 需要主 agent 决定的事

1. **提交 + Bitrise**：改动 16 个路径（8 新 + 8 改），无 git 冲突点；请按每阶段单独提交的惯例提交本阶段，触发 Bitrise primary #57。测试总数将从 127 变为 155（28 个新用例）。
2. **播放次数规则**：本地无单首播放次数来源，本版不提供该规则（§6.1）。如要，须另开一腿（新增本地播放计数存储 + 每次播放写记录），请定是否开、放哪个阶段。
3. **存储不分 scope**：智能歌单跟设备走，不跟账号走（§6.2）。如 chen 要“换号后智能歌单跟着走”，须改存储结构，请确认当前做法可接受。
4. **macOS 目视**：侧栏行与编辑器 Form 在 macOS 下的渲染 Bitrise 验不到（纯 iOS 目标，macOS 分支从不参与 CI 编译），需 Mac 目视（与 Phase 3/4 的 macOS 项同款情况）。
5. **`LocalMusicStore.swift:631` main actor 警告**：仍未动（#54 日志遗留），请定放哪个阶段修。
6. **无其他决定项**：空规则不匹配、边界语义（时长严格/日期含边界）、喜欢列表只读磁盘快照、设置零新增，均已按任务书就地定好、证据在 §6；如主 agent 不同意其中任何一项，改动都在 §1 标明了位置，可单点回退。

## 12. Bitrise #57 失败与修复（主 agent，2026-12-02 00:30）

- **primary #57 FAILED（2026-12-02 00:04，14 秒，0 测试）：1 个编译错**——`SmartPlaylistStore.swift:39:25: error: call to main actor-isolated static method 'defaultFileURL()' in a synchronous nonisolated context`（note 在 :20:17）。根因：Store 是 `@MainActor`，`defaultFileURL()` 因此也被主 actor 隔离；但 `init(fileURL: URL = defaultFileURL())` 的默认值在调用点（同步非隔离上下文）求值，调不了主 actor 隔离的方法。本地 `swiftc -parse` 查不出（隔离错不是语法错）——与 Phase 3 的自由函数隔离错、Phase 3 的 `nonisolated` 工厂同款。
- **修法（主 agent，提交待补）：`defaultFileURL()` 标 `nonisolated`**——它只是拼路径的纯函数，不碰任何 actor 状态（Phase 3 Kuwo 工厂同款修法）。全仓只有这一处调用（:39 默认参数），测试里全传显式 fileURL，不受影响。
- **同批顺手修掉 #54 日志遗留的警告**：`LocalMusicStore.swift:645`（Phase 5 加 14 行后行号从 631 移到 645）`warning: main actor-isolated static property 'metadataRetryBatchSize' can not be referenced from a nonisolated context; this is an error in the Swift 6 language mode`——`retryMissingMetadata(maxCount: Int = LocalMusicStore.metadataRetryBatchSize)` 的默认值同样在非隔离上下文求值。修法：`private static let metadataRetryBatchSize = 5` 标 `nonisolated`（纯常量，零行为变化）。该警告原定 Phase 9 修，同一类隔离问题、同一行修复成本，提前到本阶段清掉；Phase 9 不再背这项。
- 日志里另有 1 条 `ONLY_ACTIVE_ARCH` 警告，是 xcodebuild 配置噪音，与本阶段无关，不动。
- 修复后待 Bitrise primary #58（预期 155/155）。
- **primary #58 FAILED（2026-12-02 00:32，2m37s，154/155）：编译已过，1 个测试失败**——`SmartPlaylistEvaluatorTests.testDateBoundaryInclusive`（:78 `XCTAssertTrue failed`），其余 154 个全过。根因是测试本身，不是求值器逻辑：测试用自己的 `Date()` 算出“正好 7 天前”，求值器在求值时又读了一个更晚的 `Date()` 当边界——时间在两次读数之间前进了，`sevenDaysAgo >= boundary` 永远为假。主 agent 在 Linux Swift 上复现证实：两次 `Date()` 读数 → false；共享一个 `now` → true，超界 60 秒 → false。
- **修法（主 agent，提交待补）：求值器注入时钟**——`matches(_:rule:now: Date = Date())`、`matches(_:playlist:now:)`、`evaluate(_:playlist:now:)` 三处全加 `now` 参数并逐层透传，边界用 `now` 算；生产调用方（Store 的 `evaluate`）用默认值，行为零变化。测试 `testDateBoundaryInclusive` 改成共享一个 `now`（构造日期与断言都用它），精确边界从此可确定性测试。其余 13 个求值器测试不动（3 天/2 天的余量以天计，不存在竞态）。
- 修复后待 Bitrise primary #59（预期 155/155）。
- **primary #59 SUCCESS（2026-12-02 00:40，1m57s，155/155，0 失败；结果已记进 §0/§7/§10，提交待补）。Phase 5 正式 DONE。**（注：浏览器报告的分套件名录与文件清单对不上——如 `SmartPlaylistEvaluatorTests 12` 与实测 14 个 `func test` 不符，`SmartPlaylistModelsTests 25` 也不是已知套件名——应是浏览器误读套件名；总数 155、0 失败与 `testDateBoundaryInclusive passed` 三处关键事实来自 xcodebuild 汇总行，以它们为准。）

## 附：完整改动文件清单（交回用）

**新增（8 个）：**
- `Sources/HAoMusic/Core/Models/SmartPlaylist.swift`
- `Sources/HAoMusic/Core/Storage/SmartPlaylistEvaluator.swift`
- `Sources/HAoMusic/Core/Storage/SmartPlaylistStore.swift`
- `Sources/HAoMusic/Features/Pages/SmartPlaylistView.swift`
- `Sources/HAoMusic/Features/Pages/SmartPlaylistEditor.swift`
- `Tests/HAoMusicTests/SmartPlaylistModelTests.swift`
- `Tests/HAoMusicTests/SmartPlaylistEvaluatorTests.swift`
- `Tests/HAoMusicTests/SmartPlaylistStoreTests.swift`

**修改（8 个）：**
- `Sources/HAoMusic/Core/Storage/LocalMusicStore.swift`（+14，两个只读 accessor）
- `Sources/HAoMusic/Features/IOSLibraryView.swift`（+83，智能歌单区 + refresh/recents 接线 + 编辑器 sheet）
- `Sources/HAoMusic/Features/Navigation.swift`（+9，两处 Destination + 一处 SidebarItem）
- `Sources/HAoMusic/Features/SidebarView.swift`（+3，侧栏行）
- `Sources/HAoMusic/Features/MainWindow.swift`（+2，switch 分发）
- `Sources/HAoMusic/Resources/zh-Hans.lproj/Localizable.strings`（+46）
- `Sources/HAoMusic/Resources/en.lproj/Localizable.strings`（+40）
- `HAoMusic.xcodeproj/project.pbxproj`（+32，8 个新文件的四项引用）
