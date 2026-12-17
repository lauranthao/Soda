# HAoMusic 0.3.0 — Phase 1 首页 完成报告

> 分支：`hao-music-0.3.0-deep`（HAoMusic2）| HEAD `6c12c10` | 2026-12-03

## 改了什么（6 改 + 1 新 + 2 修）

| 提交 | 内容 |
|---|---|
| `ce8f532` | Phase 1 本体：P1-2 标题门控、每日推荐骨架、删死代码 CoverCard、README 徽章、新增 HomeViewModelTests（12 个） |
| `42beca9` | 把 HomeViewModelTests 接进 HAoMusicTests 工程目标（文件在磁盘上但没进 pbxproj，#79 没跑到它） |
| `6c12c10` | 补 `notePlayed` 调用的 `track:` 参数标签（#80 编译失败就卡在这一行） |
| 同批 | 审计报告 P1-3 更正（见下） |

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Features/Home/HomeToplistsSection.swift` | P1-2：TrendingSongsView 的裸 `.navigationTitle("近期热播")` 删了，iOS 改 `PageTitleHeader`，macOS 保留导航标题 |
| `Sources/HAoMusic/Features/Pages/SmartPlaylistView.swift` | P1-2：列表页（空态 + List）与详情页三处加 `PageTitleHeader` 门控，导航标题包进 `#if os(macOS)` |
| `Sources/HAoMusic/Features/Pages/DailySongsView.swift` | 加载中的裸 spinner 改成 `SongRowsSkeleton(rows: 8)` |
| `Sources/HAoMusic/DesignSystem/Cards.swift` | 删死代码 `CoverCard`（56 行，0 调用点，已重验） |
| `Sources/HAoMusic/DesignSystem/Theme.swift` | 删 CoverCard 后悬空的注释改成 `CoverCardBody` |
| `README.md` | 徽章 `version-0.2.0` → `version-0.1.8`（P0-2） |
| `Tests/HAoMusicTests/HomeViewModelTests.swift`（新增） | 12 个测试：初始态、orderedToplists、interleaveSongs、pickSeeds、notePlayed 未登录守卫 |
| `HAoMusic.xcodeproj/project.pbxproj` | 新测试文件接进 HAoMusicTests 目标（fileRef + buildFile + group + sources phase） |
| `docs/0.3.0/audit-report.md` | P1-3 更正（见下） |

**没动的**：`HomeView.swift`（方案 C 顺序已验无误）、`HomeViewModel.swift`（状态机 + 1800s guard + 重试路径已验无误）、播放器/歌词/曲库/搜索/设置/平台 API/引擎/音量/版本号。

## 审计更正 — P1-3 是误判，已划掉

审计说 `PlaylistDetailHero.swift:620/:633/:656` 是 "Hero 标题 24pt → token 22pt"，错的。逐行核对：三处 24pt 是 **60pt 圆形玻璃按钮里的 SF Symbol 图标**（收藏/分享/更多），不是标题；真标题在 :63/:359，早已用 `detailHeroTitle` 22pt token。文件在 `Features/Detail/`，不是审计写的 `Features/Home/`。三行不能改，审计报告 §6.2、§8、§13 三处已更正。

## 测试结果（Bitrise primary，分支触发）

| 构建 | 结果 | 说明 |
|---|---|---|
| #79 | SUCCESS，204/204 | **新测试没跑进去**——文件在磁盘上，没进 pbxproj，xcodebuild 只跑了原来的 204 个 |
| #80 | FAILED，0 个执行 | 测试目标编译失败：`HomeViewModelTests.swift:126` 缺 `track:` 标签；日志证实新文件已被编进目标（接线修好了） |
| #81 | **SUCCESS，216/216，0 失败** | 12 个新测试全部执行并通过（含修过的 `testNotePlayed_SignedOutDoesNothing`）；日志 `** TEST SUCCEEDED **` |

教训：新测试文件建完必须进 pbxproj，否则 Bitrise 数字好看但新测试一个没跑；以后每次以日志里的测试总数为准（216 = 204 + 12），不以文件在磁盘上为准。本地 `swiftc -parse` 查不出参数标签错，只有 Bitrise 能验。

## 待 chen 手机确认（不是测试项）

- 近期热播页、智能歌单列表/详情页：大标题 + 头像位置、标题到内容 28pt 间距，与每日推荐/收藏/最近播放一致（浅色 + 深色）
- 智能歌单空态页：标题在顶、空态居中、新建按钮在底
- 每日推荐加载时：8 行骨架与真实行对齐（骨架在 header 槽、真实行在 rows 槽，顶部差 8pt，加载完成瞬间有 8pt 位移，可接受）
- CoverCard 删除后全 app 无回归（0 调用点已验，编译器是最后一道关；#81 已过）

## 下一步

Phase 2（播放器）等 chen 点头再开。
