# 合并搜索腿报告（0.3.0 后续，chen 2026-12-03 18:20 拍板“现在加”）

## 概述

在 0.3.0（分支 `hao-music-0.3.0-deep`，基线 8ec4fdf，381 个测试）上面单独加真正的跨平台合并搜索：一个搜索框默认搜全部 5 个平台（网易、QQ、酷狗、汽水、波点），并行发起，结果合并展示；同歌名+歌手去重，网易/QQ 在前，其次酷狗，再汽水/波点；每平台超时只丢该平台；首结果 ~1 秒；点歌即播链路不动。

工作 clone：`~/workspace/deploy/HAoMusic2-merged-search`（从主 clone 路径 clone，origin 已改成 `git@github.com:lauranthao/HAoMusic2.git`）。**未提交、未推送、未合分支**——由父 agent 验、提交、推、跑 Bitrise。版本号一律没动。

## 开工前复述的适用规则（与任务无冲突，已逐条对过）

- **只用真实存在的数据和接口，不编造**：6 个新调用逐个 grep 到真实声明才写（见 § 证据），失败返回空，绝不编数据。
- **严格分平台隔离**：每平台结果只来自自己真实 API；合并只做展示层去重和排序；Track 自带各平台句柄，播放按 track 自己的平台走，不用一个平台的数据冒充另一个平台的。
- **第一可播源立即播**：解析链（PlayerServiceIOS Resolution）一个字没动；搜索只改结果来源，不碰播放逻辑。搜首结果 ~1 秒、点到出声 ~1 秒仍是两条分开的标准。
- **不加需要平台登录的功能**：5 个搜索入口全部匿名可用（网易 eapi、QQ client_search_cp、酷狗公开接口、汽水 signedPCRequest 匿名、波点 uid -1），无新增登录。
- **UI 全部走主题 token**：本次零新 UI——合并列表复用现有 TrackListView / 骨架屏 / 错误行，无新颜色、无紫色。
- **加减要有逻辑**：旧综合页四路并行没有留两个入口——单曲 lane 改成合并版，歌手/专辑/歌单三 lane 保持当前平台（见 § 决策），没有半吊子入口，没有点进去没下文的控件。
- **测试接线与断言铁律**：新测试文件已接进 pbxproj（见 § 接线）；无浮点数组断言；`XCTAssert` 里无 await（grep 为 0）；@MainActor 隔离错只有 Bitrise 能验，提交前已按现有 `cappedSearch` 同款形态逐处核对（见 § 未验证项）。

## 现状核查（动手前）

- 审计 §2.5 的“合并搜索（网易 + QQ 并行、去重；QQ 5 秒超时）已实现”是 0.1.x 旧行为；Phase 2 的 B1 严格隔离之后，现代码是严格按当前平台分发（`MusicAPI.search` 跟随 `MusicProviderContext.shared.current`），**不存在跨平台合并搜索**。Phase 5 报告 § 调用链复核已确认这一点。
- 现搜索结构（`SearchViewModel.load`）：综合 tab 四 lane（单曲/歌手/专辑/歌单）在一个 TaskGroup 并行，各自落地即发布；非网易 lane 另有 5 秒封顶（`cappedSearch`）；400ms 输入防抖；generation 门控丢旧查询响应。
- Track 自带平台句柄（`platformSong` / `qqMid` / `kugouHash` / `qishuiTrackID` / `bodianMusicID`，负数稳定 id），解析链按 track 自己的平台走（`PlayerServiceIOS+Resolution.swift:265/290`、`isNetEaseResolvable`），所以合并列表里的异平台 track 点了就能播，无需改播放链。评论按钮已是按 track 平台取的（`SongCommentsMenuButton.provider(for:)`）。

## 决策

### 只合单曲 lane，不合歌手/专辑/歌单 lane

- 任务的去重键（同歌名+歌手）本来就是单曲概念；0.1.x 的旧合并搜索也是只合单曲（网易 + QQ 并行搜歌）。
- 歌手/专辑/歌单卡片点进去是详情页，而详情页是平台作用域的（`Destination.artist/album/playlist` 不带 provider，详情页按当前平台取数）。把这三 lane 合了，点一张 QQ 歌手的卡会打开网易的详情页——是错链，不是合并。本腿不碰详情页的 provider 化（那是另一腿的量），所以三 lane 保持当前平台，综合 tab 只把单曲 lane 换成合并版。
- 单曲 tab（.songs）与综合 tab 的单曲 lane 共用同一条合并链路，只 limit 不同（单曲 tab 每平台 30 条，综合 lane 每平台 12 条，与旧 lane 的 12 一致；综合页只展示前 6 条）。

### 超时

- 网易保持现有不封顶行为；QQ / 酷狗 / 汽水 / 波点各 5 秒（照搬 `cappedSearch` 的 TaskGroup 形态：搜索腿与 5 秒睡眠腿赛跑，先到者胜）。超时或失败只丢该平台的 batch，不拖垮整页；5 个平台全失败才算本 tab 失败（进 `failedTabs`，错误行可重试）。

### 无限滚动

- 现搜索页**本来就没有分页**：所有 `load` 调用 offset 都是 0，单曲 tab 旧行为是一次拉 100 条、可滚动。没有可保留的分页逻辑；合并版一次拉每平台 30 条（最多 150 条，去重后更少），同样一次拉完、可滚动，行为与旧版一致。

## 改动清单

### 新增文件（2）

| 文件 | 内容 |
|---|---|
| `Sources/HAoMusic/Features/Pages/MergedSearch.swift`（62 行） | 纯合并逻辑：`providerPriority`（网易、QQ、酷狗、汽水、波点）、`dedupKey(for:)`（歌名 + 歌手，trim + 小写 + 折叠空白；不去版本后缀，`"晴天 (Live)"` 与 `"晴天"` 是两首）、`normalize(_:)`、`merge(_:)`（按优先级分块、块内保 API 顺序、首次出现胜出；输出顺序只取决于 batch 内容，与到达顺序无关） |
| `Tests/HAoMusicTests/MergedSearchTests.swift`（139 行） | 12 个新测试（见 § 测试） |

### 修改文件（2）

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Features/Pages/SearchView.swift`（+106/−3） | `SearchViewModel` 新增：`mergedSongBatches`（每平台一批，按到达即发布）；`setQuery` 里随旧状态一起清掉它；`providerSongs(provider:keyword:limit:)`（每平台自己的真实搜索 API，见 § 证据）；`mergedSongBatch(provider:keyword:limit:)`（非网易 5 秒封顶，照搬 `cappedSearch` 形态）；`loadMergedSongs(keyword:limitPerPlatform:requestGeneration:)`（5 平台并行 TaskGroup，每批到达即 `songs = MergedSearch.merge(mergedSongBatches)`，generation 门控；返回是否至少一平台交货）；`load(tab:)` 里综合 tab 的单曲 lane 改成合并版（limit 12，lane 的 SearchResult 只作交货信号）、单曲 tab 改成合并版（limit 30，全失败才进 `failedTabs`）。歌手/专辑/歌单 lane 与三个单 tab、`cappedSearch`、`searchSupported`、建议、热搜、防抖、generation 门控全部未动 |
| `HAoMusic.xcodeproj/project.pbxproj`（+8） | 两个新文件各四处接线（见 § 接线） |

### 未改动（有意）

- 播放链（`PlayerServiceIOS+Resolution`、`TrackListView`、`TrackRow`、可播性判断）一个字没动：合并列表复用现有 `TrackListView`，点歌走同一条 `player.play(tracks:playableTracks, ...)`。
- 搜索建议与热搜仍按当前平台（建议是辅助行，与合并列表无关；汽水/波点本来就无建议端点）。
- 切平台行为未动：`reloadForProviderChange` 仍会重跑同一查询（合并单曲会重拉五平台，歌手/专辑/歌单 lane 本来就需要重拉）。
- 版本号、README、docs/version.json 未动。

## 每处新调用的证据（grep 到真实声明才写）

| 调用 | 真实声明位置 |
|---|---|
| `MusicAPI.searchNetease(keyword, type: .songs, limit:limit, offset: 0)` | `Sources/HAoMusic/Core/API/MusicAPI.swift:1425`（`static func searchNetease(_ keywords: String, type: SearchType, limit: Int = 30, offset: Int = 0)`）；`.songs` 是 `SearchResult.songs: [Track]?` |
| `QQMusicAPI.shared.searchSongs(keyword:limit:offset:)` | `Sources/HAoMusic/Core/Sources/QQ/QQMusicAPI.swift:210`（`-> [ProviderSong]`，client_search_cp，匿名） |
| `KugouMusicAPI.shared.searchSongs(keyword:limit:)` | `Sources/HAoMusic/Core/Sources/Kugou/KugouMusicAPI.swift:758`（`-> [ProviderSong]`，无 offset 参数，与 `PlatformMusicAPI.search` 的用法一致） |
| `QishuiMusicAPI.shared.search(keyword:type:limit:offset:)` | `Sources/HAoMusic/Core/Sources/Qishui/QishuiMusicAPI.swift:701`（`-> SearchResult`，`.songs: [ProviderSong]`；注释：走 signedPCRequest，匿名可用；这就是“用名字搜索解析”） |
| `BodianMusicAPI.shared.searchSongs(keyword:limit:offset:)` | `Sources/HAoMusic/Core/Sources/Bodian/BodianMusicAPI.swift:513`（`-> (songs: [ProviderSong], total: Int?)`，注释：匿名可用，uid -1 无 token 也能查） |
| `PlatformMusicAPI.shared.tracks(_:)` | `Sources/HAoMusic/Core/API/PlatformMusicAPI.swift:233`（internal，同模块可调；`register` 按 `song.source` 取平台，与当前平台无关；`PlatformMusicAPI` 是 `@MainActor`，`SearchViewModel` 同为 `@MainActor`，与 `cappedSearch` 调 `searchSupported` 同款形态） |
| `MusicAPI.SearchResult(songs:albums:artists:playlists:songCount:albumCount:artistCount:playlistCount:)` | memberwise init，`searchSupported`（SearchView.swift）已有同款 `.init(songs: nil, ...)` 调用 |
| 测试构造：`Track(id:song:artists:album:)` / `Track(qqSong:)` / `Track(kugouSong:)` / `Track(qishuiSong:)` / `Track(bodianSong:)` / `ProviderSong(id:name:artists:album:coverURL:duration:source:...)` / `QishuiTrackReference(trackID:)` / `BodianTrackReference(musicID:)` | `Track.swift`（四便利构造器均保留歌名、按 `" / "` 拆歌手，已逐个读过）、`ProviderModels.swift:114`（memberwise init 带默认值）、`DownloadIsolationTests.swift`（同款构造用法） |

## 测试（新增 12，预期总数 393）

| 测试 | 内容 |
|---|---|
| `testProviderPriorityCoversAllFiveProvidersInOrder` | 优先级钉死：网易、QQ、酷狗、汽水、波点，一个不少、顺序不错 |
| `testSameSongFromNetEaseAndQQKeepsNetEaseCopy` | 同歌两平台只留一条，留网易那条（id 123456） |
| `testQQCopyWinsOverKugouCopy` | QQ 胜过酷狗 |
| `testBatchesMergeInPriorityOrderRegardlessOfDictionaryOrder` | 五平台各一首、字典故意倒序放，输出仍按优先级排 |
| `testSameTitleDifferentArtistBothKept` | 同名不同歌手都留 |
| `testSameArtistDifferentTitleBothKept` | 同歌手不同歌都留 |
| `testDedupIgnoresCaseAndSurroundingWhitespace` | `"Hello"/"Adele"` 与 `"  hello  "/" adele "` 算同一首 |
| `testDuplicateWithinOneProviderDeduped` | 同平台内重复也去重，留第一条 |
| `testEmptyBatchesMergeToEmpty` | 空 batch 合出空 |
| `testMissingProvidersAreSkipped` | 只有 QQ 有结果时只出 QQ 的 |
| `testDedupKeyNormalization` | key 本身：大小写/空白等价、换歌手不等价 |
| `testLiveVersionSuffixIsNotDeduped` | `"晴天 (Live)"` 与 `"晴天"` 两首都留（后缀不剥离的决定钉死） |

铁律遵守：纯函数测试，无 singleton、无网络、无音频；`XCTAssert…await` 为 0；无浮点断言；测试类无需 `@MainActor`（被测函数是普通静态函数）。

### 接线（pbxproj，各四处）

- `MergedSearch.swift`：fileRef `92B7F09268F8854150A8B693`（出现 3 次）、buildFile `6094DDB59ACDB1B160DFEFF0`（出现 2 次）——接在 SearchView 同款位置（Pages 组 + app target sources phase）。
- `MergedSearchTests.swift`：fileRef `EA15C6823478A5A8CD3474A5`（出现 3 次）、buildFile `E743F30AF452BEB1E6AAC85D`（出现 2 次）——接在 KugouSearchSuggestionsTests 同款位置（HAoMusicTests 组 + test target sources phase）。
- 四个 ID 接线前 grep 均为 0（无冲突）；接线后计数与 Phase 5 模式一致；`git diff --check` 干净。

## 本地验证（已做）

- `swiftc -parse`（Linux Swift 6.2，`~/workspace/.swift-toolchain/swift-6.2-RELEASE-ubuntu24.04/usr/bin/swiftc`）：`MergedSearch.swift`、`SearchView.swift`、`MergedSearchTests.swift` 三文件全部通过，exit 0，无输出。**按既往教训，这只是语法屏障**：它查不出类型错、参数标签错、`@MainActor` 隔离错——真正的门是 Bitrise。
- 合并算法逐字转写 Python，12 个测试的期望逐条跑通（13 项检查全过，含 key 等价/不等价两项）。
- 括号平衡：三文件 `{}`/`()`/`[]` 差值均为 0。
- 全仓 grep：新测试文件 `XCTAssert…await` 为 0；两个新文件 `print(` 为 0；`func test` 总数 393（381 + 12）。
- `git status`：改动文件 4 个——`project.pbxproj`（+8）、`SearchView.swift`（+106/−3）、`MergedSearch.swift`（新，62 行）、`MergedSearchTests.swift`（新，139 行）。版本文件未动。

## 未验证项（需 Bitrise + 真机，单列）

- **Bitrise primary（待父 agent 触发）**：预期 **393/393**。重点看：12 个新测试是否真的跑了（日志里的测试总数必须等于 393）；`loadMergedSongs` / `mergedSongBatch` / `providerSongs` 的 `@MainActor` 隔离（TaskGroup 子任务里调实例方法、调 `PlatformMusicAPI.shared.tracks`）；`withTaskGroup(of: [Track]?.self)` 的 sleep 腿 `return nil` 类型；`.all` lane 任务里调 `self.loadMergedSongs` 的隔离；`MusicAPI.SearchResult` 合成构造的 memberwise init。
- **真机（chen 手机）**：搜一个常见歌名，五平台结果是不是真的合在一个列表里、顺序是不是网易/QQ 在前；同歌只留一条；某个平台超时/挂掉时其他平台结果是否照常出（可断网单个平台复现较难，至少看列表不空）；点一条 QQ / 酷狗 / 汽水 / 波点的歌是不是立即出声、切歌是不是正常；汽水搜歌是不是出结果（名字搜索）；波点搜歌是不是出结果；综合 tab 的歌手/专辑/歌单是不是仍是当前平台的；首结果是不是 ~1 秒内出现。
- **性能**：五平台并行发请求，弱网下的首结果时延与单平台对比，未实测。

## 已知后续（不属于本腿）

- **异平台 track 的“收藏到歌单 / 喜欢”**：行菜单里的这两个操作走的是当前平台的曲库（`MusicAPI.playlistTracks(op: "add", ...)` 是网易接口，`AccountStore.toggleLike` 同理）。合并列表出现后，一条 QQ track 在网易当前平台下点“收藏到歌单”会调网易接口传一个 QQ 的负数 id，服务端会报错、界面显示失败（看得见的失败，不是静默错存）。这是既有行为（任何异平台 track 在任何列表里都一样），不是本腿引进的；要修需另开一腿（按 track 自己的平台过滤歌单 / 门控按钮）。
- **歌手/专辑/歌单跨平台合并**：需先把详情页做成 provider 化（`Destination` 带 provider），另开一腿。
- **合并搜索的 load-more**：现搜索页本来就没有分页；如以后要每平台翻页，需按平台分别记 offset + 跨页去重（`mergedSongBatches` 需按页累积），另开一腿。
- **搜索建议仍按当前平台**：建议行与热搜未合并不影响合并列表；如要建议也合并，需汽水/波点先有可用建议端点（Phase 5 已探过：没有）。
