# Phase 6 报告 — Search（搜索：取消链 + 综合 tab 空态 + 历史规则）

- 分支：`hao-music-0.2.0-deep`（HAoMusic2），基于 Phase 5 提交 `429bd79`
- 状态：**DONE — Bitrise primary #60 SUCCESS（2026-12-02 00:54，1m56s，166/166，0 失败）。**
- 规则复述：开工前已按任务书复述 7 条适用规则 + Phase 3/4/5 教训；无规则冲突，未就地决定任何冲突项（拿不准的选择全在 §6/§11）。

## 0. 结论

- **取消链补完**：搜索页原来有 3 处 detached `Task` 是结构化 `.task` 管不到的孤儿请求——建议拉取、提交/点 chip/重试的 one-shot load、400ms 打字 debounce。现全部收进 stored-task + `onDisappear`（`cancelPendingWork`）：切平台 / 退页 / 重搜不再留孤儿请求；原有的 `generation` 计数 + `cappedSearch` 5 秒封顶 + `.task(id:)` 结构化取消一律保留，不另起一套取消机制。
- **真 bug 修了 1 个**：综合 tab 的 `currentEmpty` 只看单曲 + 歌手两 lane——专辑或歌单独有结果时，页面会在结果下面再贴一张“没有找到相关结果”空态，同时建议行还盖在真实结果上面。现四 lane 全看（新 `allTabIsEmpty` + 5 个回归测试）。
- **旧注释修了 2 处**：`SearchView.swift:317` 还写着已删掉的 `homeCoverShelfHeight`（常量早已是 `searchCoverShelfHeight`）；`ListSearch.swift` 注释说 `PlaylistSearchField` 是“留着的死代码”——全仓 grep：零定义、零引用，死代码早已不在，只剩注释。
- **历史规则抽成纯函数**：`SearchHistory.record` 的去重/去空/截断逻辑抽成 `inserting`（不碰 UserDefaults），5 个测试钉住；`record` 本身语义逐行等价，持久化路径不动。
- **平台能力合同钉死**：`supports` 全量测试——五平台 × 四 tab 全部支持，任一平台丢掉搜索端点时测试会明确失败，而不是悄悄藏起一个 tab。
- **建议三平台仍无**：酷狗 / 汽水 / 波点在 Core 里没有可调的建议接口（catalog 只列了端点名字，零个 Swift 方法调它们），不编假建议，留 Core 腿（见 §6.1）。
- 新增 **1 个测试文件（11 个测试）**，总数 155 → **166**。改动 3 个已有文件（SearchView.swift +164/−30、ListSearch.swift 注释、pbxproj +4）。
- 本地检查：`swiftc -parse` **3/3 通过**（仅语法筛查）；磁盘审计 282 个 app 文件、缺失 2 个（已知 `+` 文件名误报，Phase 0–5 同款）；pbxproj 严格解析通过（685 个对象，683 + 2）。
- 待主 agent：提交、Bitrise primary #60，然后派 Phase 7。

## 1. 改动清单

### 1.1 新增文件（1 个）

| 文件 | 行数 | 内容 |
|---|---|---|
| `Tests/HAoMusicTests/SearchViewModelTests.swift` | 101 | 11 个测试：综合 tab 空态 5 / 平台能力全量 1 / 历史插入规则 5（纯逻辑，不碰单例、不碰网络、不碰 UserDefaults） |

### 1.2 修改的文件（3 个）

- `Features/Pages/SearchView.swift`（+164/−30）：见 §1.2.1。
- `Features/Shared/ListSearch.swift`（注释 3 行）：`PlaylistSearchField` 注释更正（见 §5）。
- `HAoMusic.xcodeproj/project.pbxproj`（+4 行，685 对象）：新测试文件四项引用（FileReference + BuildFile + 组内引用 + Tests Sources 段引用）。

#### 1.2.1 SearchView.swift 改动明细

- `SearchHistory`：`record` 的插入逻辑抽成 `static nonisolated func inserting(_:into:)`（去空、去重前移、截断 10 条）；`limit` 标 `nonisolated`（纯函数读它，否则还是隔离错——Phase 5 的 `metadataRetryBatchSize` 同款）；`record` 改调它，语义逐行等价（空查询与已在首位的重复不写盘）。
- `SearchViewModel` 新增状态：`suggestionsTask` / `suggestionsFetchInFlight` / `loadTask` / `debounceTask`（全是 stored `Task<Void, Never>?`，见 §2）。
- `SearchViewModel` 新增方法：`allTabIsEmpty`（`static nonisolated`，四 lane 全空才算空）、`cancelPendingWork`（onDisappear 入口）、`scheduleDebouncedSearch`（400ms 打字 debounce）、`startLoad`（提交/点 chip 的 one-shot load）、`startRetry`（失败行重试）。
- `SearchViewModel.setQuery`：加取消旧任务（建议拉取 + one-shot load）；**故意不取消 debounce**——debounce 自己调 `setQuery`，取消它等于自杀（见 §8.7）。
- `SearchViewModel.load`：建议拉取块移到 `loadedTabs` 早退之前（回页重拉的关键）；建议 Task 存起来 + `guard !Task.isCancelled` + 完成时清 bookkeeping；三个 stored task 全用 `[weak self]`（见 §8.5）。
- `SearchViewModel.supports` 标 `nonisolated`（纯函数，测试可调）。
- 视图：`runSearch` / `onSubmit` / 两处重试走 `startLoad` / `startRetry`；`.onChange(of: searchText)` 走 `scheduleDebouncedSearch`；新增 `.onDisappear { model.cancelPendingWork() }`；`currentEmpty` 的 `.all` 分支改调 `allTabIsEmpty`；`:317` 注释改 `searchCoverShelfHeight`。
- 改完后 `SearchView.swift` 里零 detached `Task`：只剩 stored 的三个 + `group.addTask` 结构化子任务（grep 验证，§9）。

### 1.3 未碰的文件（明确）

`MusicAPI.search` 分发、`PlatformMusicAPI.search`（四平台分发 + QQ `CancellationError` 重抛）、`MusicServiceCatalog`（能力位）、PlaybackEngine / PlayerService / PlayerServiceIOS、全部平台 API、缓存/下载/断点续传、歌词、评论、均衡器、CarPlay、后台播放、解歌的合并搜索链（去重在那里，不在本页）、`searchDefaultKeyword`（MainWindow 的 macOS 占位在用，不是死代码）。`settings.volume` 死键未动（仍只有声明）。

## 2. 取消链（现在是什么样）

| 触发点 | 旧形态 | 新形态 | 取消点 |
|---|---|---|---|
| tab 切换（`.task(id: model.tab)`） | 结构化子任务，随 `.task` 取消 | 不变 | tab 切换 / 退页（SwiftUI） |
| 平台切换（`.task(id: authenticationKey)`） | 结构化子任务，随 `.task` 取消；`reloadForProviderChange` 重跑同查询 | 不变 | 平台切换 / 退页（SwiftUI） |
| 建议拉取（`load` 内） | detached `Task`，只有 generation 守卫防旧发布，请求本身跑完 | stored `suggestionsTask` + `suggestionsFetchInFlight` | `setQuery`（重搜/切平台）+ `onDisappear`；generation 仍是二道防线 |
| 提交 / 点 history chip / 热搜词 / 建议行 | detached `Task { await load }` | `startLoad`（stored `loadTask`，后提交 supersede） | 新提交 / `setQuery` / `onDisappear` |
| 失败行重试（两处） | detached `Task { await retry }` | `startRetry`（共用 `loadTask` 槽位） | 同上 |
| 打字 debounce（400ms） | detached `Task`（sleep + `searchText == newValue` 守卫），每键一次，退页后仍会触发 | `scheduleDebouncedSearch`（stored `debounceTask`，逐键取消 + `isCancelled` 守卫） | 新键入 / `onDisappear` |
| 非网易搜索 5 秒封顶（`cappedSearch`） | task group 赛跑 + `cancelAll` | 不变 | 同 task group |
| 旧查询结果 | `generation` 计数，过期丢弃 | 不变（二道防线） | `setQuery` 每次 +1 |

- 三个 stored task 全用 `[weak self]`：task 存在 model 身上，强引用 self 就是 `model -> task -> model` 的环，model 永远释放不了（§8.5）。
- `try?` 会吞掉 `CancellationError`——取消后任务仍会执行后续行：sleep 之后与建议 await 之后都加了 `guard !Task.isCancelled`（§8.6）。
- 建议拉取取消后回页不丢：`cancelPendingWork` 只在真正在途时重置 `suggestionsQuery`（`suggestionsFetchInFlight` 标志区分完成与在途），且 `load` 的建议检查在 `loadedTabs` 早退之前——回页时 lanes 不重载、建议重拉（§8.8）。

## 3. 视觉对齐（主题变量 + 现有行形）

- 本阶段**零新增界面元素**：空态、失败行 + 重试、历史 chips、热搜榜、建议行、tab 切换全部已有；修的是行为，不是样子。
- `currentEmpty` 修复影响四处渲染（加载 spinner / 失败行 / 建议区显隐 / 综合 tab 空态），全部走同一定义，不存在两处定义打架。
- 颜色：零紫色（grep 验证，§9）；无新增硬编码颜色；搜索文件里本来就没有 `foregroundStyle(Theme.accent)`，无需改 `accentDeep`。
- 深浅色：无新配色，无 light-only 代码。

## 4. 落点决定

| 决定 | 落点 | 理由 |
|---|---|---|
| 取消机制 | stored task + onDisappear，复用 `generation` | 不另起一套取消机制；结构化 `.task` 本来就是对的，只补它管不到的三处 |
| 建议拉取的取消 | `setQuery` + `onDisappear` 都取消 | 建议是 query 级的，query 换了或页走了，拉它没意义 |
| 打字后立即退页 | debounce 取消，查询不自动跑 | 取舍（§6.2）：字段里还留着键入的文字，回来再提交即可；反过来（退页后仍跑完）才是孤儿请求 |
| `currentEmpty` 定义 | 四 lane 全空 | 建议行与空态的语义本来就是“本 tab 没有结果”，两 lane 是旧实现漏了 |
| 历史规则 | 抽纯函数，不动 `record` 的持久化 | UserDefaults 路径一字不动，只把可测的部分抽出来 |
| `supports` 全 true | 测试钉死 20 个组合 | 任一平台丢端点时测试明确失败，而不是悄悄藏 tab |

## 5. 审计核查（计划点名的，逐个核实）

| 计划点名的文件/项 | 核实结论 |
|---|---|
| `SearchViewModel` 的实际定义位置（策划书 §8.1 前置确认） | **`SearchView.swift:65`，`@MainActor final class SearchViewModel: ObservableObject`（`@MainActor` 在 :64），与 View 同文件**。不是独立文件、不是别的名。全部搜索逻辑都在它身上（generation、lanes、建议、热搜、失败 tab）。（主 agent 更正：报告初稿写 :53，那行是 `SearchSuggestion`，ViewModel 在 :65。） |
| `Features/Pages/SearchView.swift`（808 行 → 942 行） | 结构已摸清：SearchHistory（UserDefaults，上限 10）+ SearchSuggestion + SearchViewModel + SearchView + HistoryChip。取消链见 §2；`currentEmpty` bug 见 §8.1 |
| `Features/Shared/ListSearch.swift`（82 行） | `SongSearchSummary`（列表内“找到 N 首”+ 空态）+ `ListSearchBar`（iOS 歌单内搜索行）+ `ListFilterField`（macOS）。全是列表内本地过滤，无网络、无取消问题，**不动**；只有 `PlaylistSearchField` 注释过期（见下） |
| `PlaylistSearchField`（ListSearch 注释称“留着的死代码”） | **全仓 grep：零定义、零引用**——死代码早已不在，只剩注释。注释已更正为核实后的事实 |
| `Core/API/MusicAPI.swift`（`search` / `searchSuggest` / `searchDefaultKeyword`） | `search` 按当前平台分发（非网易 → `PlatformMusicAPI.search`，网易 → eapi `/cloudsearch/pc`）；`searchSuggest` 是网易 `/search/suggest/web`；`searchDefaultKeyword` 有调用方（`MainWindow.swift:781`，macOS 占位），不是死代码 |
| `Core/API/PlatformMusicAPI.swift`（`search`） | 四平台分发（汽水 / 波点 / QQ catalogSearch / 酷狗）；QQ 路径 `catch is CancellationError { throw }`——取消能传到网络层；`check(ticket)` 防切平台后的旧结果 |
| `Core/API/MusicServiceCatalog.swift`（能力位） | `.searchSongs/.searchArtists/.searchAlbums/.searchPlaylists` 四表全是五平台齐全（端点名都在）；`.searchSuggestions` 一表五平台也都有名字——但名字 ≠ 可调方法（见 §6.1） |
| 建议端点可调性 | 网易 `searchSuggest` ✓、QQ `searchSuggestions` + `hotKeys` ✓（`QQMusicAPI.swift:428/445`）；**酷狗 `getSearchTip` / 汽水 `luna/suggest-words` / 波点 `search/tip/v2/list` 在 Core 里零个 Swift 方法调它们**（catalog 外 grep 零命中）——名字在，方法不在 |
| `SearchHistory` 使用方 | 只在 `SearchView.swift` 内（init 记一次 + `submit` 记 + chips 展示/删）；无外部依赖 |
| `currentEmpty` 四处使用点 | macOS 单曲分支、混合结果、建议区、综合 tab 空态——全部走同一定义，修一处全对 |

## 6. 待定事项（本阶段定）

### 6.1 酷狗 / 汽水 / 波点建议与热搜不提供 — DONE（不提供，报主 agent 定是否另开 Core 腿）

Core 里没有可调的建议接口：catalog 只列了端点名字（`hotWords / v2/getSearchTip`、`luna/suggest-words / luna/pc/sug`、`search/tip/v2/list / search/topic/word/list`），没有任何 Swift 方法调它们；响应形状也未经真服务器验证。加它们要新增接口方法 + 拿真服务器验形状 + 建议 UI 复用现有行形，是独立的 Core 一腿，不在本阶段顺手做（会碰网络层 + 未验证的响应结构）。本版这三个平台建议行继续为空（UI 上直接不显示，不是假数据）。

### 6.2 打字后立即退页，debounce 取消、查询不自动跑 — DONE（取舍已定）

退页即取消 debounce：回来时字段里还留着键入的文字，结果还是旧查询，用户再提交一次即可。反过来（退页后仍跑完这次搜索）就是本阶段要消灭的孤儿请求。改动点集中在 `scheduleDebouncedSearch` / `cancelPendingWork`，如主 agent 不同意可单点回退。

### 6.3 合并搜索去重不在本页 — DONE（不碰）

搜索页是单平台的（`MusicAPI.search` 按当前平台分发）；网易 + QQ 并行搜 + 去重在解歌链，不在本页、零改动。验收里的“去重”指那条链，本阶段不碰它。

### 6.4 界面无大改 — DONE

空态、失败行 + 重试、历史、热搜、建议、tab 切换全部已有且工作；本阶段修行为（取消链 + 空态定义），不改样子、不加入口。

### 6.5 迷你播放器波形 / `bandEdges` — NOT STARTED（Phase 4 遗留，与本阶段无关）

仍留后续；本阶段未碰。

### 6.6 `LocalMusicStore` 警告 — DONE（Phase 5 已清）

#54 遗留的 `metadataRetryBatchSize` 警告已在 Phase 5 修复提交 74ac1d4 里同款修掉；本阶段无新增警告。日志里另有 1 条 `ONLY_ACTIVE_ARCH` 警告，是 xcodebuild 配置噪音，与本阶段无关，不动。

## 7. 逐项回归检查表（逐项读代码 + 本地检查）

搜索行为代码除三处纯函数外全是取消链重组；分发、能力位、解歌链、下载、播放引擎一律未碰。真机验证全部列为待 chen 手机检查（Appetize 额度已空，本地无真机）。

| # | 项 | 代码 | 真机 |
|---|---|---|---|
| 1 | 五平台搜索能力保留 | `MusicAPI.search` 分发、`PlatformMusicAPI.search` 四平台、`MusicServiceCatalog` 能力位零改动；`supports` 全量测试钉死 20 个组合 | 待真机检查（各平台结果、网易+QQ 优先顺序不变） |
| 2 | 去重 / 优先顺序不变 | 解歌合并搜索链零改动（§6.3）；搜索页本身单平台，无跨平台合并可改 | 待真机检查 |
| 3 | 取消 / 重搜 / 断网恢复有测试或真机用例 | 纯逻辑部分有测试（历史 5 / 空态 5 / 能力 1）；异步取消链（打字切平台、退页、重搜、断网重试）列为真机用例（§10.2） | 待真机检查 |
| 4 | 历史记录不丢 | `record` 语义逐行等价（UserDefaults 路径不动）；`inserting` 5 个测试（去空/去重前移/截断 10 条） | 待真机检查 |
| 5 | 搜索首结果 ~1 秒不变 | lanes 逐路发布不变；建议仍与 lanes 并行拉取（stored task 不串行化）；debounce 仍 400ms | 待真机检查（时间） |
| 6 | 综合 tab 空态正确 | `allTabIsEmpty` 四 lane + 5 个测试（专辑独有/歌单独有回归用例在内）；四处使用点同一定义 | 待真机检查 |
| 7 | 退页不留孤儿请求 | 三处 detached Task 全收进 stored-task + `onDisappear`（§2 表）；`SearchView.swift` 里零未托管 `Task{}`（grep） | 待真机检查（退页后无后台搜索） |
| 8 | 切平台重跑同查询 | `reloadForProviderChange` 不变；`setQuery` 取消旧建议拉取 + 旧 one-shot load | 待真机检查 |
| 9 | 失败 tab 可见 + 可重试 | `failedTabs` + `ErrorStateView` + `startRetry` 不变（只换了任务载体）；重试走同一 stored 槽位 | 待真机检查（断网重试） |
| 10 | 编译通过 | 本地 `swiftc -parse` 3/3；真正的门是 Bitrise（主 agent 跑） | DONE（primary #60，BUILD SUCCEEDED） |
| 11 | 155 个旧测试通过 + 11 个新测试 | 旧测试一字未动；新测试 1 个文件 11 个用例（纯逻辑） | DONE（primary #60：166/166，0 失败） |
| 12 | 零紫色 | grep 全部改动文件：零命中 | DONE |
| 13 | 零新增硬编码颜色 | 无新 UI、无新配色 | DONE |
| 14 | 零音量 UI | grep 改动文件 `volume`：零命中 | DONE |
| 15 | 深浅色 | 无新配色；`currentEmpty` 修复只改布尔逻辑，不改颜色 | 待真机检查 |
| 16 | macOS 搜索分支 | 同款 `currentEmpty` 定义；macOS 单曲分支的加载/失败行走同一逻辑 | 待 Mac 目视（Bitrise 验不到，见 §11.4） |

## 8. 发现的问题（写代码时抓到的坑，均已修）

1. **`currentEmpty` 只看两 lane（已修）。** 综合 tab 的空判断是 `songs.isEmpty && artists.isEmpty`，专辑/歌单两 lane 没算进去——专辑独有结果时，页面在专辑架子下面再贴一张“没有找到相关结果”，建议行也还盖在真实结果上面。修法：抽 `allTabIsEmpty`（四 lane 全空），`currentEmpty` 改调它；5 个测试钉住（含专辑独有、歌单独有回归用例）。教训：布尔定义要对照它服务的全部 lane 数一遍，不能只看顺眼的两项。
2. **建议拉取是 detached Task（已修）。** `load` 里 `Task { fetchSuggestions }` 不归任何 `.task` 管——tab 切换、退页、重搜都取消不了它，请求跑完才停（generation 守卫只防旧发布，不防请求本身）。修法：存 `suggestionsTask`，`setQuery` + `onDisappear` 取消。
3. **debounce 是 detached Task（已修）。** `.onChange` 里每键一次 `Task { sleep 400ms; if searchText == newValue ... }`——旧 sleep 全都睡满才死，退页后还会触发一次搜索。修法：`scheduleDebouncedSearch` 存起来，逐键取消 + 退页取消。
4. **提交/点 chip/重试是 detached Task（已修）。** `onSubmit`、`runSearch`、两处失败行重试全是 `Task { await load/retry }`。修法：`startLoad` / `startRetry` 共用 stored `loadTask` 槽位，后提交 supersede。
5. **stored Task 强引用 self 成环（写代码时自查抓到，已修）。** task 存在 model 身上，闭包里调 `self` 的方法就是 `model -> task -> model` 的环——model 永远释放不了。修法：三个 stored task 全用 `[weak self]`（`guard let self` 后再干活）。教训：凡是把 Task 存在持有它的对象身上的，第一反应就该是 `[weak self]`。
6. **`try?` 吞掉 CancellationError（已修）。** 取消后任务仍会执行后续行——sleep 的 `try?` 吞掉取消错误后必须有 `guard !Task.isCancelled`，建议 await 之后同理。这是本阶段最容易漏的点：没有这行守卫，取消只是“建议”，任务照跑。
7. **`setQuery` 里不能取消 debounceTask（已修）。** debounce 自己调 `setQuery`——在 `setQuery` 里取消 debounce 等于自杀：取消后自己的 `await load` 走失败分支，把 tab 标 failed。修法：`setQuery` 只取消建议拉取 + one-shot load，不碰 debounce。
8. **onDisappear 取消建议后回页不重拉（已修）。** 光取消不够：`load` 的建议检查原来在 `loadedTabs` 早退之后——tab 已加载时回页直接 return，建议永远不重拉。修法两处：① 建议检查移到早退之前（回页只重拉建议，不重载 lanes）；② `cancelPendingWork` 只在真正在途时重置 `suggestionsQuery`（`suggestionsFetchInFlight` 标志区分完成与在途），否则每次推详情页回来都会多一次重拉。
9. **`nonisolated` 必须成对标（已修）。** `inserting` 标 `nonisolated` 时 `Self.limit` 也要标，否则还是隔离错（Phase 5 的 `metadataRetryBatchSize` 同款）；`supports` / `allTabIsEmpty` 同理——@MainActor 类里的静态纯函数，测试要调就得标。本地 `swiftc -parse` 查不出（隔离错不是语法错），只有 Bitrise 能验。
10. **注释两处过期（已修）。** `:317` 的 `homeCoverShelfHeight`（常量早已改名 `searchCoverShelfHeight`）；`ListSearch` 的 `PlaylistSearchField`“留着的死代码”（全仓零定义零引用，死代码早已不在）。

另记：`searchDefaultKeyword` 一度以为是死代码——核实后有调用方（`MainWindow.swift:781`，macOS 占位），未动该文件。

## 9. 本地验证证据

- `swiftc -parse`（Swift 6.2 Linux）：3/3 通过——`SearchView.swift`、`ListSearch.swift`、`SearchViewModelTests.swift`（仅语法筛查，不是编译证明；§8 的隔离类问题 parse 查不出，已按 Phase 5 教训逐项自查）。
- 磁盘审计：`~/workspace/.tmp/disk-phase-audit.py` —— app Swift 文件 282 个（只扫 `Sources/`，与 Phase 5 持平——本阶段无新增 app 文件），缺失 2 个：`CachingAudioResourceLoader+Delegates.swift`、`SyncRecord+Presentation.swift`，均为已知 `+` 文件名误报（Phase 0–5 同款），与本阶段无关；新测试文件在 pbx 有四项引用（§1.2）。
- pbxproj 严格解析：`pbx_strict_parse.py` —— PARSE OK，685 个对象（683 + 2：1 个 FileReference + 1 个 BuildFile）；`git diff` 逐项核对：+4 行纯新增，组内引用 + Sources 段引用 + 定义齐全，ID 与旧 ID 零碰撞（生成时校验过）。
- grep：改动文件紫色 0、音量 0；存储属性 `@escaping` 0；`homeCoverShelfHeight` 全仓 0；`SearchView.swift` 里无未托管 `Task{}`（只剩 stored 的三个 + `group.addTask` 结构化子任务）。
- 符号逐项核查（grep 实证，非记忆）：`supports` 的 catalog 映射——四表全五平台（`MusicServiceCatalog.swift` 逐行对过）；summary 解码只要求 `id`（`Models.swift` 三处 `init(from:)` 全是 `try?` + 默认值）；`MusicProvider.allCases` 5 个、`Tab.allCases` 5 个；两处重试调用点全改 `startRetry`；`onSubmit` / `runSearch` 全改 `startLoad`；`onChange` 全改 `scheduleDebouncedSearch`；`PlaylistSearchField` 全仓零定义零引用。
- 测试：11 个新用例（`func test` 计数：空态 5 / 能力 1 / 历史 5），全仓总数 155 → 166；本地未跑测试（无 xcodebuild）。异步取消链无单元测试——generation + stored task 的时序行为本地无法确定性验证，列为真机用例（§7.3/§10.2）。

## 10. 尚未完成的任务

| # | 任务 | 状态 |
|---|---|---|
| 1 | 主 agent 提交 + Bitrise primary #60（编译 + 155 旧 + 11 新 = 166 测试） | DONE：826b467；**primary #60 SUCCESS（2026-12-02 00:54，1m56s，166/166，0 失败）** |
| 2 | 真机回归（§7 真机列：五平台搜索、去重/优先顺序、取消/重搜/断网重试、历史不丢、首结果时间、综合 tab 空态、退页无后台搜索、深浅色） | NOT STARTED（待 chen 手机；Appetize 额度 2027-01-01 才恢复） |
| 3 | macOS 目视：搜索页 macOS 分支渲染（Bitrise 验不到，纯 iOS 目标） | NOT STARTED（需 Mac） |
| 4 | Phase 7（Settings） | NOT STARTED（待本阶段 Bitrise 通过后派） |
| 5 | 迷你播放器波形 / `bandEdges` 更细频段 | NOT STARTED（Phase 4 遗留，见 §6.5） |
| 6 | 酷狗/汽水/波点建议 + 热搜 Core 腿 | NOT STARTED（见 §6.1/§11.2） |

## 11. 需要主 agent 决定的事

1. **提交 + Bitrise**：改动 4 个路径（1 新 + 3 改），无 git 冲突点；请按每阶段单独提交的惯例提交本阶段，触发 Bitrise primary #60。测试总数将从 155 变为 166（11 个新用例）。
2. **酷狗/汽水/波点建议与热搜**：Core 里没有可调的建议接口，本版不提供（§6.1）。如要，须另开一腿（新增接口方法 + 真服务器验响应形状 + 建议 UI 复用现有行形），请定是否开、放哪个阶段。
3. **打字后退页的取舍**：debounce 取消、查询不自动跑（§6.2）。如不同意，改动点在 `scheduleDebouncedSearch` / `cancelPendingWork`，可单点回退。
4. **macOS 目视**：搜索页 macOS 分支渲染 Bitrise 验不到（纯 iOS 目标），需 Mac 目视（与 Phase 3/4/5 的 macOS 项同款情况）。
5. **无其他决定项**：合并搜索去重不在本页、界面无大改、建议三平台空着，均已按任务书就地定好、证据在 §6；如主 agent 不同意其中任何一项，改动都在 §1 标明了位置，可单点回退。

## 附：完整改动文件清单（交回用）

**新增（1 个）：**
- `Tests/HAoMusicTests/SearchViewModelTests.swift`

**修改（3 个）：**
- `Sources/HAoMusic/Features/Pages/SearchView.swift`（+164/−30，取消链 + 空态 + 历史纯函数 + 两处注释）
- `Sources/HAoMusic/Features/Shared/ListSearch.swift`（注释 3 行，`PlaylistSearchField` 注释更正）
- `HAoMusic.xcodeproj/project.pbxproj`（+4，新测试文件的四项引用）
