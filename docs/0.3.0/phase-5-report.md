# 0.3.0 阶段 5（搜索）报告

## 概述

阶段 5 做四件事：① 搜索建议——酷狗接通真实联想接口，汽水/波点经实测无可用端点、继续返回空；② 热门搜索 + 筛选芯片复核（无改动）；③ 搜索页两处裸 spinner 换骨架屏；④ SearchViewModel 首结果 ~1 秒调用链复核（无改动）。

工作分支 `hao-music-0.3.0-deep`，基于阶段 4 之后 HEAD 57c6439。只改文件，不提交——由父 agent 验、提交、推、跑 Bitrise。

## 适用 standing rules（动手前复述）

- **绝不伪造数据**：酷狗只因 `searchtip.kugou.com/getSearchTip` 实测通了才接；汽水/波点探不到可用端点，继续返回空；不编热门词、不编建议。
- **搜索首结果 ~1 秒、播放 ~1 秒是两条分开的标准**：本阶段只碰搜索链路，不动播放逻辑、不碰播放器文件。
- **音乐永远 AVPlayer**：不碰播放内核选择器。
- **加什么删什么要逻辑通顺**：删掉的 spinner 都有骨架屏承接；酷狗建议行复用 QQ 已有的 keyword 行形态（点行即搜，无死入口）；目录字符串改成实测到的真实端点，不留假文档。
- **全 app 视觉对齐 + 最新 iOS 样式**：骨架屏复用 Phase 1/4 已有组件与尺寸（rows: 4 对 300pt 区、cardSize 160、titleHeight 28）；只用主题变量与现有骨架填充，不写死颜色，浅色/深色都可看。
- **不许登录门控功能**：酷狗联想接口裸 GET 即通，无需登录；未加任何需要登录的功能。
- **不要碰已决事项**：settings.volume 死键、4 套主题、波点最近播放合成时间戳、切平台崩溃根因——全部未碰。
- **公开文本不提 Kumone/Coda**：报告与注释均未出现这两个名字。

## 改动清单

### 新增文件（1）

| 文件 | 内容 |
|---|---|
| `Tests/HAoMusicTests/KugouSearchSuggestionsTests.swift`（69 行） | 6 个新测试，覆盖酷狗建议映射（见 § 测试） |

### 修改文件（4）

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Core/Sources/Kugou/KugouMusicAPI.swift` | 新增 `searchSuggestions(keyword:)`（公开联想接口 `searchtip.kugou.com/getSearchTip`，裸 GET、无需登录；失败抛错、调用方 `try?` 后返回空，与 QQ 同款）+ 纯函数 `suggestionKeywords(from:)`（按顺序取全部 `data[].RecordDatas[].HintInfo`，去重、去空；status 非 1 / 结构不对返回空） |
| `Sources/HAoMusic/Features/Pages/SearchView.swift` | `fetchSuggestions` 加 `.kugou` 分支（keyword 行，与 QQ 同形，上限 8 条）；注释更新：只剩汽水/波点无已验证端点；两处裸 `ProgressView`（macOS 单曲分支、iOS `mixedResults`）换骨架屏；新增按 tab 分形的 `loadingSkeleton`（综合：歌行 4 + 一个封面架；单曲：歌行 4；歌手/专辑/歌单：6 张卡片网格） |
| `Sources/HAoMusic/Core/API/MusicServiceCatalog.swift` | `.searchSuggestions` 的酷狗条目由未验证的 `"hotWords / v2/getSearchTip"` 改为实测端点 `"searchtip.kugou.com/getSearchTip"`（仅文档字符串；`supports()` 布尔值不变，无其他调用方） |
| `HAoMusic.xcodeproj/project.pbxproj` | 新测试文件四处接线（fileRef `8F3EBA07…` 改为 `8F3A21C7D04E4B9A6C1D5E7F`、buildFile `5E9B74A1C82D40F6B3A8D6E2`，见 § 接线） |

### 未改动（有意）

- `Core/Sources/QQ/QQMusicAPI.swift`：`searchSuggestions`（GetSmartBoxResult）与 `hotKeys`（GetHotkeyForQQMusicMobile）已存在且真实，复核通过，不改动。
- `Core/API/MusicAPI.swift`：`searchSuggest`（`/search/suggest/web`）已存在且真实，复核通过，不改动。
- `Core/Sources/Qishui/QishuiMusicAPI.swift`、`Core/Sources/Bodian/BodianMusicAPI.swift`：无建议方法可接，见 § 决策（探针证据）。
- `SearchViewModel` 加载链（`load`/`cappedSearch`/debounce）：复核通过，无链路问题，不改动（见 § 调用链复核）。
- 热门搜索区与 tabPicker/历史芯片：复核通过，无改动（见 § 复核）。
- `settings.volume` 死键、主题、波点时间戳、切平台崩溃：已决/另腿事项，未碰。

## 决策

### 酷狗建议：接真实接口（实测通过）

- 端点 `https://searchtip.kugou.com/getSearchTip?MusicTipCount=5&MusicTipFormat=json&keyword=<urlencoded>`，裸 GET、无请求头、无登录，2026-12-03 两次实测均 HTTP 200。
- 返回结构：`{"status":1,"error_code":0,"data":[{"RecordDatas":[{"HintInfo":"…"},…],"RecordCount":N,"LableName":"…"},…]}`；周杰伦实测 3 组共 9 条（组名 `''`/`'MV'`/`'专辑'`）。`SingerShortcut` 为空对象、`Shortcuts` 为 null——映射只读 `data[].RecordDatas[].HintInfo`，不碰这两处。
- 映射策略：全部组合并按序取（不用 `deepArrays`，它只取最长一组，会丢后两组）；去重、去空；上限 8 条放在 `fetchSuggestions`（与 QQ 同款，方法本身不设上限）。
- 实现位置：`KugouMusicAPI.searchSuggestions` 复用文件已有的 `getJSON(url, ua: Self.browserUA)`（与 `searchSongs` 的 `songsearch.kugou.com` 同款写法）与 `int(_:)`；URLComponents 强制解包常量 URL，与 `searchSongs` 同款。

### 汽水/波点建议：继续返回空（探针证据）

- 汽水：`luna/suggest-words` 实测 404（路径不存在）；`luna/pc/sug` 返回 `ERR_INVALID_PARAM`（路径疑似存在，但正确参数/签名未知；汽水搜索走 `signedPCRequest`，无参考实现无法推断请求形态与返回结构）。不猜参数、不编结构。
- 波点：`search/tip/v2/list` 与 `search/topic/word/list` 均返回 `{"code":402,"msg":"request invalid"}`，加 `uid=-1&token=` 后仍是 402（缺未知必填参数或签名/请求头；`call()` 的默认参数已核对）。不猜参数、不编结构。
- 结论：两平台继续返回空；目录里的名字仍是未验证的名字，留待以后有真实参考再接。

### 热门搜索：只留 QQ（复核通过，无改动）

- QQ `hotKeys`（GetHotkeyForQQMusicMobile，取 10 条）真实已接；其他平台无已验证热搜端点，区块按平台隐藏，不编词。
- 酷狗热搜曾列在目录名里（`hotWords`），但 `mobilecdn.kugou.com/api/v3/search/hot` 在本机网络下连不上（HTTP 000，两次），无法验证——不接。是否在中国网络下可用，待以后复探（见 § 开放选择）。

### 筛选芯片：复核通过，无改动

- tabPicker 是分段选择器（综合/单曲/歌手/专辑/歌单），按 `supports()` 过滤；五平台四种搜索类型全有映射，测试 `testEveryPlatformSupportsEverySearchTab` 已断言——无 tab 会被隐藏，无死入口。
- 历史芯片（HistoryChip）：点词搜、点 × 只删本条，两按钮并列、无嵌套按钮；记录上限 10、去重前移，单测已覆盖。
- 未发现孤儿芯片或通向 nowhere 的入口。

### 骨架屏：按 tab 分形，复用已有组件

- 两处裸 spinner 都在 `isLoading && currentEmpty` 分支（300pt 区），Phase 4 同款区用 `SongRowsSkeleton(rows: 4)`——本阶段沿用。
- iOS 综合 tab：歌行 4 + 一个 `SkeletonShelf(cardSize: 160, rowHeight: coverShelfHeight, titleHeight: 28)`，与 HomeView 加载态同款参数，映射首屏真实结构（单曲行 + 封面架）。
- 歌手/专辑/歌单 tab：`CardGrid` 内 6 张 `SkeletonCardView()`（默认 160pt = `Theme.Layout.cardSize`，与 CardGrid 默认 minWidth 一致），外层 `.padding(.horizontal, contentInset)` 与 `tabContent` 的网格分支一致。
- 骨架只在 tab 全空时出现：首条 lane 落地后 `currentEmpty` 变 false，真实行立即替换骨架；失败态仍走 `ErrorStateView`，不被骨架盖住。
- 已知容差：紧凑屏（375pt）下网格列宽约 155pt，160pt 骨架卡会超出列宽约 5pt——加载态短暂灰块，无文字、无交互，可接受（见 § 未验证/后续）。

## 调用链复核（首结果 ~1 秒）

链路（现状，无改动）：输入 400ms 防抖 → `setQuery`（清旧结果、取消旧任务）→ `load(tab:)`：建议 fetch 以 detached Task 并行跑，不阻塞 lane；综合 tab 四 lane（单曲/歌手/专辑/歌单）进一个 TaskGroup 并行请求，各自落地即发布，不等最慢 lane；非网易平台每 lane 另有 5 秒封顶（`cappedSearch`，搜索任务与 5 秒睡眠赛跑）；提交路径（onSubmit/芯片/建议行）不走防抖，直接 `startLoad`。

复核结论：

- 首结果由单曲 lane 决定：400ms（仅打字路径）+ 一次搜索往返；提交路径只有一次往返。结构上满足 ~1 秒目标，无需改链路。
- **注意**：当前搜索是严格按平台分发（网易走 `searchNetease`，其余走 `PlatformMusicAPI.search`），不存在跨平台合并搜索——审计 §2.5 的“合并搜索（网易 + QQ 并行、去重）”是 0.1.x 旧行为，Phase 2 的 B1 严格隔离（各平台只用自己真实数据）之后已无跨平台合并；任务书所说的“合并”在现代码里对应的是综合 tab 四 lane 并行。本阶段不改搜索语义，不恢复跨平台合并。
- 失效保护已在：generation 门控（旧查询响应丢弃）、tab 失败可重试（`loadedTabs` 移除 + `failedTabs`）、取消传播（切 tab/离页取消结构化任务，detached 任务由 `cancelPendingWork` 取消）。
- 真实首结果时延仍需真机度量（见 § 未验证项）；本地无法测网络往返。

## 逻辑地图（改动触到的上下文）

- 搜索建议：五平台方法逐个核对——网易 `MusicAPI.searchSuggest`、QQ `QQMusicAPI.searchSuggestions`（代码在）、酷狗（本阶段新接，实测在）、汽水/波点（代码无、探针无可用端点）；`fetchSuggestions` 唯一调用点是 `load(tab:)` 里的 suggestions Task；行形态 keyword 与 QQ 共用，无新 UI 形态。
- 骨架屏：全仓 `ProgressView` 扫查——SearchView 两处已清零；其余 `ProgressView` 在下载进度/加载更多脚注等带文字场景，不属于裸 spinner，不动。DailySongsView 已是骨架（Phase 1）。
- 新调用逐个 grep 到真实声明：`getJSON(url, ua:)`（KugouMusicAPI:1979）、`Self.browserUA`（同文件多处）、`int(_:)`（:2296）、`ProviderRequestError.unknown`（同文件多处）、`SkeletonShelf(cardSize:rowHeight:titleHeight:)`（Components:30）、`CardGrid`（Cards:140）、`Theme.Layout.coverShelfHeight`（Theme:184/204）。
- 隔离：`suggestionKeywords` 是 `nonisolated static` 纯函数（只碰入参 + 同文件静态 `int`）；`searchSuggestions` 是普通实例方法（用 `session` 的 `getJSON`）；`loadingSkeleton` 是 `@ViewBuilder` 计算属性（switch 三分支类型不同，必须用 `@ViewBuilder`，与 `tabContent` 同款）。

## 测试（新增 6，预期总数 263）

| 文件 | 新增 | 内容 |
|---|---|---|
| `KugouSearchSuggestionsTests.swift`（新） | 6 | 真实返回结构展平三组、保序；重复 + 空白行被丢掉（7 条非 9 条）；status 非 1 → 空；缺 `data` → 空；空组 → 空；无 `HintInfo` 的记录跳过 |

铁律遵守：新调用先 grep 到真实声明再写；无 `HAoTestSupport.track` 调用（纯 JSON 映射不需要）；`XCTAssert*` 里无 await（grep `XC[A-Za-z]*([^)]*await` 为 0）；无浮点数组断言；新测试类无需 `@MainActor`（被测函数是 `nonisolated static`）。

### 接线（pbxproj，四处 × 1）

- KugouSearchSuggestionsTests.swift：fileRef `8F3A21C7D04E4B9A6C1D5E7F`，buildFile `5E9B74A1C82D40F6B3A8D6E2`（HAoMusicTests 组 + test sources phase）。
- 验证：fileRef 出现 3 次、buildFile 出现 2 次，与 PlayCountStoreTests 的既有模式一致；两个 ID 在接线前 grep 为 0（无冲突）。

## 本地验证（已做）

- **本机无 Swift 工具链**：`swiftc` 不在 PATH，全盘也找不到——本地 `swiftc -parse` 做不了（与 Phase 4 不同，本次无可用工具链）。真正的门是 Bitrise，见 § 未验证项。
- 替代验证（已做）：
  - 映射算法逐字转写 Python，对真实返回（`/tmp/kg-suggest.json`，实测保存）跑通：9 条、有序、去重；6 个测试期望逐条验过（含重复/空白/status 非 1/缺 data/空组/无 HintInfo）。
  - 括号平衡：4 个改动文件花括号/方括号差值均为 0；Kugou 文件圆括号差值 -1 与 HEAD 一致（原文件已有，来自字符串/注释里的括号），新增行差值 0。
  - 全仓 grep：SearchView 的 `ProgressView` 已清零（0 处）；新测试文件 `XCTAssert…await` 为 0；`searchSuggestions` 在酷狗文件里无重名。
  - 探针证据（2026-12-03）：酷狗联想两次 200；汽水 `luna/suggest-words` 404、`luna/pc/sug` ERR_INVALID_PARAM；波点两个 tip 路径 402（加 uid/token 后仍 402）；酷狗热搜 mobilecdn 两次 HTTP 000。

## 未验证项

- **Bitrise primary（下一次 #90）**：预期 **263/263**（257 + 6）。重点看：新测试文件是否真的跑了（日志里的测试总数必须等于 263，#79 的教训）；SwiftUI 文件（骨架屏三分支）只在 Bitrise 编译。
- **真机验证清单**（chen 手机，Phase 5）：
  1. 切到酷狗，输入关键词（如“周杰伦”），出现关键词建议行；点一行即按该词搜索。
  2. 酷狗无网络/接口失败时建议区静默为空，不报错、不出假词。
  3. 汽水/波点输入关键词时建议区为空（不编词）；网易/QQ 建议行为与 0.1.8 一致。
  4. 搜索页首次加载：综合 tab 先出歌行骨架 + 封面架骨架，再出真实结果；单曲 tab 出歌行骨架；歌手/专辑/歌单 tab 出卡片网格骨架；失败时仍见“网络连接失败”+ 重试。
  5. 骨架在浅色/深色下都可看；375pt 紧凑屏网格骨架无明显溢出。
  6. 打字搜索首结果约 1 秒内出现（慢网下综合 tab 单曲 lane 先出，不等其他 lane）；提交搜索无 400ms 延迟感。

## 已知缺口 / 后续腿（不属于本阶段）

- **酷狗热搜**：`mobilecdn.kugou.com` 在本机网络下连不上，无法验证；QQ 热搜仍是唯一热搜源。如需接酷狗热搜，先在中国网络下复探该端点再定（见 § 开放选择）。
- **汽水/波点建议**：端点名只存在于目录字符串里，无真实参考；如以后拿到上游参考实现或文档，再接。
- **网格骨架 375pt 溢出约 5pt**：见 § 决策；如需根治，可让 `SkeletonCardView` 读 `flexibleCardWidth` 按列宽自适应（另腿）。

## 开放选择 + 推荐（交父 agent 定，不发问题卡片）

1. **酷狗热搜接不接**：本机探不到 `mobilecdn.kugou.com`，无法验证。推荐：先不接，等有人能在中国网络下复探并确认返回结构后再接；QQ 热搜已够用。
2. **汽水/波点建议**：推荐保持返回空，直到拿到真实端点参数/签名/返回结构；不要凭目录名字猜。
