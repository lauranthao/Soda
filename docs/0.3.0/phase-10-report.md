# 0.3.0 阶段 10（收尾）报告

## 概述

阶段 10 做收尾，不立项。审计原文写明"新功能以 chen 在阶段 0 审核后拍板的清单为准；以下为审计中浮现的候选项，均未立项"，而 chen 至今没有拍板任何 Phase 10 新功能清单，所以本阶段**绝不擅自做表中任何候选新功能**——应用内 4 套主题、酷狗歌词翻译、酷狗/Qishui/Bodian 搜索建议、逐字卡拉 OK 一律不动，只做 6 项已定的遗留。候选清单见 § 候选新功能清单（只列、不做，交 chen 拍板）。

工作分支 `hao-music-0.3.0-deep`，基于阶段 9 之后 HEAD 9f2fde0。四腿各在独立 clone 里做（`HAoMusic2-p10a-macos` / `p10b-split` / `p10c-qishui-download` / `p10d-logger-privacy`），由协调人逐条验过（关键断言独立重查、计数复核、冲突手动接线）再顺序合进主 clone；合入顺序 A → D → C → B（B 与 D 在 `PlayerServiceIOS.swift` 交叉，见 § 合并）。不合 master，不发版，不动 GitHub Release。

**度量口径（全阶段统一）：本环境无 Mac、无 Instruments、无真机，所有度量均为代码追踪/算术估算，报告中一律写"估算"，绝不写成"实测"；真机实测列为待办，见 § 未验证项。**

## 适用 standing rules（动手前复述）

- **未立项的新功能一律不动**：拆分、macOS 对齐只改结构与既定行为，不改播放行为、不改回退链（各平台只用自己真实数据，绝不跨平台回退、不编数据）。
- **先想逻辑再动手**：每个改动先列检查过的上下文（iOS/macOS 双目标、播放/切歌/下载/锁屏/控制中心/动态岛）与同类位置核对，不只修报出来的第一处。
- **慢可以，全部做完是底线**：6 项逐项清零，P2 也要修完再报完成；发版前全部清零，不许把真问题悄悄挪到下一版。
- **验过才算做完**：本地 swiftc -parse 查不出类型错/隔离错/可用性错，只有 Bitrise 能验；新测试文件建完必须接进 pbxproj，否则测试数好看但新测试一个没跑——以 Bitrise 日志里的测试总数为准；XCTAssert 里不许写 await；新文件里用到的每个类型必须先 grep 仓库确认真实名字/写法；协调人新写的调用必须逐个 grep 真声明再提交；纯函数标 nonisolated；XCTAssertEqual 的 accuracy 重载没有可选值版本，先解包再断言；同步 @MainActor 函数里 Logger 插值只许单插值 + privacy: .public（#99–#101 三连败），双插值必败；测试数据必须在被测函数的定义域内。
- **macOS 的改动不许碰坏 iOS；iOS 的改动不许碰坏 macOS；双目标改完两边都要有证据。**
- **不要发任何问题卡片或决策组件给 chen**；拿不准的选择带推荐回来问父 agent（见 § 开放选择 + 推荐）。

## 改动清单

### 新增文件（11）

| 文件 | 内容 |
|---|---|
| `Sources/HAoMusic/Core/Player/PlayerServiceIOS+AudioSession.swift`（110 行） | B 腿：音频会话（中断/路由/媒体服务重置），自 `PlayerServiceIOS.swift` 拆出 |
| `PlayerServiceIOS+EntryPoints.swift`（268 行） | B 腿：入口、播放控制、队列操作 |
| `PlayerServiceIOS+PersonalFM.swift`（190 行） | B 腿：私人漫游（含汽水场景） |
| `PlayerServiceIOS+Advancing.swift`（98 行） | B 腿：切歌推进 |
| `PlayerServiceIOS+Resolution.swift`（521 行） | B 腿：解析链（`startPlaying`/`resolveAndLoad`/解锁链/`handleUnplayable`） |
| `PlayerServiceIOS+AssetInstall.swift`（452 行） | B 腿：资源安装与 item 失败处理（自 Resolution 拆出） |
| `PlayerServiceIOS+Lyrics.swift`（109 行） | B 腿：歌词 |
| `PlayerServiceIOS+Preresolve.swift`（172 行） | B 腿：B3 预解析 + 队列预取 |
| `PlayerServiceIOS+Offline.swift`（202 行） | B 腿：离线播放（下载） |
| `PlayerServiceIOS+Reporting.swift`（66 行） | B 腿：播放上报 |
| `PlayerServiceIOS+Persistence.swift`（272 行） | B 腿：持久化（最近上下文/会话保存恢复） |

### 修改文件（17）

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Core/Player/PlayerService.swift`（macOS-only） | A 腿：`qishuiFeedState!` 两处改 `if let`；`seek(to:)` 加 `if !isScrubbing` 写盘 guard（+18/−5） |
| `Sources/HAoMusic/Core/Player/PlayerServiceIOS.swift` | B 腿：2739 → 473 行（类型声明 + 类声明 + 全部存储属性 + `init` 留在原文件）；D 腿的 7 处 Logger 改动由协调人合入时重接进扩展文件（见 § 合并） |
| `HAoMusic.xcodeproj/project.pbxproj` | B 腿：+44 行纯新增（11 个新文件 × FileReference + BuildFile + Player 组 children + app target Sources 阶段） |
| `Sources/HAoMusic/Core/API/MusicAPI.swift` | C 腿：+23，两个 `isDownloadOffered` 纯函数（单曲 + 合集） |
| `Sources/HAoMusic/Features/Shared/TrackDownloadButton.swift` | C 腿：+20，订阅 `CustomSourceStore`，`showsControl` 加门控 |
| `Sources/HAoMusic/Features/Pages/DownloadedMusicView.swift` | C 腿：+36，`TrackDownloadActions` 两支门控 + `DownloadCollectionButton.showsButton` |
| `Tests/HAoMusicTests/DownloadIsolationTests.swift` | C 腿：+111，13 个新测试（已有文件，零 pbxproj 改动） |
| `Sources/HAoMusic/Core/API/MusicClient.swift` 等 11 个源码文件 | D 腿：Logger 插值统一加 `privacy: .public`（见 § 决策） |
| `docs/0.3.0/audit-report.md` | D 腿：§10.5 补登记四处条件性明文路径（+1 行） |
| `docs/0.3.0/phase-10-report.md`（本文件） | 阶段 10 总报告 |

### 未改动（有意）

- `bitrise.yml`：A 腿未加 macOS 工作流——当前无 macOS target，任何 `xcodebuild -sdk macosx` 工作流都注定红，加一个注定红的 workflow 不是验证（见 § 6 项逐项结论第 1 项）。
- `Sources/HAoMusic/Resources/Info.plist`：ATS 全开只记录，一字不改（安全 patch 已拒收）。
- 三处明文 HTTP 文件（`QishuiPlayback.swift`、`KugouMusicAPI.swift`、`KugouPlaybackLog.swift`）：只记录，一字不改。
- `PlayerService.swift`（macOS，4461 行）：未拆分——iOS primary 构建根本不编译它（全文件 `#if os(macOS)`），拆了等于没验过；随 macOS target 腿一起拆 + 验（见 § 已知缺口）。
- `PlaybackEngine.swift`（5661 行）、`KugouMusicAPI.swift`（3057 行）、`QQMusicAPI.swift`（3004 行）、`TransitionPlanner.swift`（2941 行）：B 腿范围外，未碰。

## 6 项逐项结论

| # | 任务 | 结论 | 证据 |
|---|---|---|---|
| 1 | macOS 构建验证 | **目前无法以 macOS 目标构建，未硬编** | 无 macOS target/scheme/Info.plist/entitlements（SDKROOT 全是 iphoneos）；唯一 `@main` 是 iOS 的 `HAoMusicApp.swift`，`HAoMusicMacApp` 无 `@main`；`UpdaterManager` import Sparkle 但仓库无 Sparkle/SPM/Package.swift。需后续"macOS target 落地"腿（需 Xcode + Sparkle 定夺） |
| 2 | 大文件拆分 | **PlayerServiceIOS 已拆；PlayerService.swift 未拆** | 原文件 2739 → 473 行 + 11 扩展（2933 行，含每文件约 15 行头/导入/扩展壳）；方法体逐字搬移，func 总数 90 = 90；`git diff --check` 干净；pbxproj 接线逐项核对（11 文件均在 app target Sources 阶段，非测试 target） |
| 3 | `qishuiFeedState!` 两处 | **已除，全仓 0 处** | `PlayerService.swift:946、:976` 改 `if let feedState`（照 iOS 同款 `:910` pattern；macOS 无 `reportFMFailure`，保留原 `try?` + toast 语义）；审计行号 :929/:958 已漂移 |
| 4 | macOS R4 对齐 | **已做** | `seek(to:)` 末尾无条件 `persistState()` → `if !isScrubbing`；`isScrubbing`（:490）与两处 scrub UI（先清 flag 再 seek）早已就位，之前注释称 seek 会跳过写盘是假的，改后为真；暂停/中断/后台/20s 检查点/单曲循环走直接 `persistState()`，不受影响 |
| 5 | 汽水下载按钮门控 | **已做** | `isDownloadOffered` 纯函数；三类入口（行按钮 / 更多菜单与右键菜单 / 批量按钮）全部集中门控；+13 测试；两处措辞订正见 § 决策 |
| 6 | Phase 9 六项已定选择 | **全部执行** | 见 § 决策：①按 31 处结算复核；②75 个裸插值全修；③审计 §10.5 登记；④⑤⑥维持现状 |

## 决策

### macOS 构建验证：目前无法构建，不硬编（A 腿）

精确卡点（4 个，任一未解都编不过）：① 无 macOS target / scheme / Info.plist / entitlements（现有 Info.plist 含 `LSRequiresIPhoneOS`、`UIApplicationSceneManifest`、`UIBackgroundModes` 等 iOS 专属键；entitlements 只有 CarPlay 音频）；② 无 macOS 入口（唯一 `@main` 是 `HAoMusicApp.swift:5`，内含未门控的 `import CarPlay` / `import UIKit` / `@UIApplicationDelegateAdaptor`；`HAoMusicMacApp.swift` 有 `App` 与 `AppDelegate` 但无 `@main`）；③ Sparkle 未引入（`UpdaterManager.swift` import Sparkle，被 `SettingsManager.swift:301`、`AboutView.swift:93`、`HAoMusicMacApp.swift:36` 引用；仓库无 Sparkle framework/xcframework/SPM 包，pbxproj 0 处 SPM 引用、无 `Package.swift`）；④ 未验证的未知项（`import CommonCrypto` / `zlib` / `SQLite3` 在 macosx SDK 下能否解析、130 个无门控共享文件在 macOS 下是否全过——只有真正的 macOS 构建能回答，不猜）。

修复方向（请父 agent 定，见 § 开放选择）：新建 macOS target + scheme + macOS Info.plist/entitlements；`HAoMusicApp.swift` 包 `#if os(iOS)`、`HAoMusicMacApp` 加 `@main`；SPM 接入 Sparkle（或定夺 UpdaterManager 去留——后者改 macOS 既定行为，超出本阶段授权）；`bitrise.yml` 加 `macos` 工作流（先只做编译检查）；随 target 加 macOS 测试 target，把 `persistStateCallCount` 缝与 `ScrubPersistThrottleTests` 的 macOS 版补上。另注：共享代码的平台隔离本身是干净的——UIKit 导入 20 处中除 `HAoMusicApp.swift:35` 外全部在 `#if os(iOS)` / `#else` 分支内；`HAoObjC` / `HAoAudioDSP` 的 modulemap + `SWIFT_INCLUDE_PATHS` 已就位，不是卡点。

### "42 处 print("按 31 处真 print 结算（D 腿复核）

协调人独立复核一致：全仓 `print(` naive 命中 11 行，逐行确认全是 `*Fingerprint(` 标识符（`MusicClient.swift` fingerprint ×4、`AutoMixFeedbackLog.swift:166` configFingerprint、`PlayerService.swift:3306/3456/3458` configFingerprint、`AccountStore.swift:108/120/484` snapshotFingerprint），真 `print(` = 0。`Swift.print` / `debugPrint` 全仓 0。

### Logger 插值统一加 privacy: .public（D 腿，计数口径说明）

协调人任务书的 54 处含插值、31 处无 privacy，是 `Self.log.` + info/error/debug 的行级计数。D 腿独立全量复核（Python 扫描，全部 receiver：`Self.log` / `Self.resolveLog` / `log.` / `logger.` / `manager.logger.`，全部级别，Sources+Tests，含多行调用）结果是 **83 个调用点、121 个插值，其中裸插值 75 个（59 个点）**。按"含插值的 Logger 调用无 privacy 残留 = 0"的终态要求，**75 个已全部修掉**，不只修 31 个。合后复核：114 个 Logger 插值全部带 privacy，裸 = 0。

隔离/同步性分类（#99–#101 教训逐处落实）：同步 @MainActor + 多插值 → hoist 成单插值（`GlobalHotKeyManager` :170/:173/:240）；同步 @MainActor + 单插值但值为属性 → 保守 hoist（:258 `self.actionHotKeyId.count` → 局部量 `registeredCount`）；同步 @MainActor + 单插值局部量（#101 已验证可编译的 pattern）→ 原地加 privacy；异步 @MainActor → 原地加 privacy；非 @MainActor（多插值已有基线先例 `LXScriptRuntime:176` 3 插值编译通过）→ 原地加 privacy；actor 隔离同步方法（基线先例 `SyncRepository:169` 同步 actor 内 2 插值带 privacy 可编译）→ 原地加 privacy。Hoist 写法：值先拼成局部 plain 字符串，Logger 只单插值，渲染出的日志文本与改前逐字相同。凭证核查：75 个值逐个看过，无 token/cookie/密码/密钥/手机号/身份证号；`CachingAudioResourceLoader:696` 的 `error.localizedDescription` 个别分支会带入远端音频 URL（原 print 已有内容，非凭证，文案未动）。

### C 腿 §4.2 四处条件性明文路径登记进审计 §10.5（D 腿，只改文档）

`audit-report.md` §10.5，"三处真实明文 HTTP 请求"之下新增 1 行（行号实测，均已 grep 核实）：QQ `qqCDNBases`（`QQMusicAPI.swift:1284`，域名节点统一升 HTTPS，仅 IP 字面量 host 保留 http，因证书对不上）；`Track.remotePlaybackURL`（`Track.swift:398`，仅网易地址 http→https，其余平台按探测到的 scheme 原样保留）；汽水 `profileAvatar`（`QishuiMusicAPI.swift:487`，服务端头像字段 http/https 原样返回）；QQ `parsePTUI`（`QQMusicAuth.swift:857`，服务端 JSONP 里首个 http/https URL 原样返回）。注明"服务端下发 URL 原样使用，非硬编码端点"。零代码改动，清单口径未扩。

### R6 的 30fps 降级彻底关闭（D 腿复核，不动）

维持 60fps。`KaraokeLyricLine.swift` 两处 display link 仍在（Phase 9 C 腿定夺：压到 30fps 至多省 <1% 单核、wipe 步进翻倍、无 Instruments 证据）。

### TrackList 行内迷你条 decorative 仍 30fps Timer（D 腿复核，不动）

`TrackList.swift:750` 仍为 `Timer(timeInterval: 1.0 / 30, ...)`，:638–:806 为 CALayer 缩放、无布局失效、仅当前播放行。

### 三路封面全失败时旧背景保留（D 腿复核，不动）

Phase 2 既有行为仍在——`NowPlayingView.applyArtwork`（`NowPlayingView.swift:434–452`）每首歌第一次到达才 bump `artworkGeneration`，full 失败留 preview 背景；`NowPlayingArtworkView.swift:62` 注释"the old cover holds until…"。

### 两处措辞订正（C 腿核实，门控本身不受影响）

1. **"目录 nil"不准确**：下载根目录是固定的（`DownloadManager.swift:61`，`OfflineStore.shared.directory/downloads`），代码里没有按曲目查目录返回 nil 的步骤；真实失败点是解析器拿不到地址抛 `.unavailable`（`ownPlatformDownload` 汽水无 case → `ownPlatformDownloadResource` 返回 nil → 无启用自定义源时跳过 unlock race → `OfflineAudioError.unavailable`，job 记 `.unavailable`）。Phase 9 报告"目录 nil"的说法在此订正；门控条件（`.none` + 无启用源）仍完全正确。
2. **"须异步读源状态"不必要**：`CustomSourceStore` 是 `@MainActor`，`sources` 是 `@Published`，init 同步读盘（`sources.json`）；`hasEnabledSources` 从首次渲染起就是正确值，不存在"先显示再消失"的窗口；视图用 `@ObservedObject CustomSourceStore.shared` 订阅，设置页开关源后按钮实时出现/消失。新测试用临时文件实证了同步可读（启用源读 true、禁用源读 false，全程同步、无 await）。任务书的精神（按钮不闪、状态正确）已达成，未硬套异步。

### C 腿三处选择（协调人确认，推荐维持）

1. 批量按钮"仅可续传 job 不保留按钮"：全汽水合集只剩失败 job 时按钮隐藏，重试只留已下载页——唯一不留必败按钮的做法，维持。
2. `TrackDownloadActions` 的"继续下载"同样被门控：失败 job 的重试从播放器菜单/右键菜单消失，但 job 本体与已下载页重试都在，与行按钮逻辑一致，维持。
3. 批量按钮隐藏时，其右键菜单里的"下载任务"快捷入口一并消失（仍可从资料库 → 我的下载进入）——菜单属于按钮，按钮没了菜单跟着没是通顺的，接受。

### B 腿访问级别放宽（协调人确认，推荐保持）

拆分固有：`@Published private(set)` 属性与全部 `private` 存储成员必须改为 internal，否则跨文件 extension 无法编译（`fileprivate` 不够，Phase 1 教训）。除 `private init()` 外无任何 `private` / `fileprivate` 残留。这是 Swift 跨文件扩展的唯一合规做法，无行为与签名变化；若后续想收紧，只能把方法搬回主文件，即放弃本次拆分。

## 逻辑地图（改动触到的上下文）

- **A 腿 qishui!**：只换绑定方式（`if let feedState`），`feedState` 是绑定时捕获的局部值，`await feedPage` 期间即使别的任务改了 `qishuiFeedState` 也不会出现"检查时非 nil、调用时已变 nil"的竞态；两段 `fmAdvance` 的分支挂接（`qishuiFeedState = page.state` / 空队列置 nil + toast + `return` / `else` 走 `fetchFMTracks` 三重试）语义不变。
- **A 腿 R4**：guard 只在 macOS `seek` 内，不在 `persistState()` 内；直接调 `persistState()` 的路径（`pause`、切歌/队列重排、20s 检查点）全部不受影响；macOS 拖动中本来就不调 seek（`onChanged` 只改本地 `dragProgress`），拖动结束 seek 时 flag 已清、终点必存；20s tick 在 :429 已因 `!isScrubbing` 提前 return。
- **B 腿拆分**：方法体逐字搬移（89 个搬移成员 + 4 个迁回属性逐个与原始文件比对，除声明行 `private` 前缀外完全一致）；`PlaybackClock`/`LyricsCursor` 是 `@MainActor` 类型，每个扩展文件都写成 `@MainActor extension PlayerService`；`init()` 内的 `#if os(iOS)` 块原样留在主文件；音频会话成员外层的两处冗余 `#if os(iOS)` 被各扩展文件的文件级 guard 取代；每个扩展文件首行 `#if os(iOS)`、末行 `#endif`；外部调用只用公开内部 API，签名未变；测试用的两个内部符号仍可达（`isPreresolvableNetEaseData` 仍 `static nonisolated`；`persistStateCallCount` 留在主文件）。
- **B 腿中途抓到的一个真 bug**：第一版拆分脚本对无花括号单行声明的结尾判断错误，把 `recordRecent`/`playbackSession`/`persistState` 的方法体误吞进主文件造成重复定义——被校验脚本的重复签名扫描抓到，已修脚本、从原始文件重做、复核通过。
- **C 腿门控**：只关"新下载 offer"，不管已有任务——进行中的传输（暂停/取消）、已下载文件（移除）、已在跑的提交照常保留；仅失败/暂停 job 的重试被门住（`resumeJobs` 会把 job 打回 `.queued`，`prepare()` 必重新解析，汽水无源时仍是 `.unavailable`；该 job 仍可从已下载页重试）。检查过的上下文：歌曲列表行、专辑/歌单/歌手详情、播放队列（Panels，macOS）、播放器更多菜单、行右键菜单、已下载页、本地音乐（TrackList 的 `!isLocal` 门本来就挡住本地曲目，未动）。锁屏/控制中心：全仓 enqueue 与三类按钮的 grep 证明其中没有任何下载入口（只有 Now Playing 播放控制），不受影响。
- **D 腿 Logger**：只换插值的 privacy 标注与个别 hoist，文案与级别语义不变；渲染出的日志文本逐字相同；`PlayerService.swift`（macOS-only）与 `PlayerServiceIOS.swift`（iOS-only）的改动各自只在对应目标内。
- **同类位置核对**：`qishuiFeedState!` 全仓改后 0 处（改前恰好 2 处）；`print(` 全仓真 0 处；Logger 裸插值全仓 0 处；`PlayerService.swift`（macOS）有自己平行的 `PlaybackClock`/`LyricsCursor`/`updateLyricsCursor`，B 腿未碰；仓库内无其他 `extension PlayerService`。

## 测试（新增 13，预期总数 381）

| 文件 | 新增 | 内容 |
|---|---|---|
| `Tests/HAoMusicTests/DownloadIsolationTests.swift`（已有文件） | 13 | 汽水无源→隐藏；汽水有启用源→显示；酷狗/波点/网易/QQ 无源→显示；本地曲目无源→隐藏、有启用源→显示；合集混合→显示、全汽水无源→隐藏、全汽水有源→显示；空合集纯函数→false（视图层加载中仍显示）；自定义源启用标志同步可读 |

铁律遵守：全仓 `XCTAssert(... await ...)` 为 0；`isDownloadOffered` 是纯函数（调用方供 flag，不碰单例）；无新测试文件，pbxproj 零改动（C 腿）——不存在"总数好看但新测试没跑"的接线风险；B 腿 pbxproj 为 44 行纯新增（11 文件接线）；A/D 无测试文件改动。

### 接线（pbxproj）

B 腿：显式 PBXFileReference + PBXBuildFile，无同步组；每个新文件四处接线（FileReference ×1、ref ID 出现 3 次、build ID 出现 2 次且全部落在 app target 的 `PBXSourcesBuildPhase` 内，测试 target 阶段未进）。协调人独立复核：新 build 文件确在 HAoMusic app target 的 Sources 阶段（298 文件），不在 HAoMusicTests 阶段（35 文件）。

## 合并（协调人）

四腿提交 cherry-pick 进主 clone（`hao-music-0.3.0-deep`），基线 9f2fde0：

| 腿 | 腿分支提交 | 主 clone 提交 | 合入情况 |
|---|---|---|---|
| A（macOS） | `d0aeb2c` | `ac4efa7` | 干净合入（1 文件，+18/−5） |
| D（Logger） | `c61aba8` | `82c1423` | 干净合入（12 文件，+64/−59） |
| C（汽水下载门控） | `ad54755` | `90f604d` | 干净合入（4 文件，+187/−3） |
| B（拆分） | `235a51b` | `29cbf05` | **1 处冲突，手动接线**（见下） |

**B × D 交叉处理**：D 先合，改了 `PlayerServiceIOS.swift` 内 7 处 Logger 插值；B 从旧基线拆，把这些方法搬进扩展文件时带的是旧版行。cherry-pick 时仅 `PlayerServiceIOS.swift` 冲突（pbxproj + 11 个新文件干净合入）。协调人取 B 版结构（`git checkout --theirs`），再把 D 的 7 处改动按原样重接进新位置（`PlayerServiceIOS.swift:357` 激活音频会话、`PersonalFM.swift:90` FM trash、`Resolution.swift:205` 缓存 lookup / `:301` Playback URL（含 `track.id` 的 privacy）、`AssetInstall.swift:60` 无缓存播放 / `:109` fallback lookup / `:418` 释放 lease），合后复核：拆分文件内裸插值 = 0，全仓裸插值 = 0，D 的 7 行 privacy 全在。

合后复核（协调人独立做过）：

- A 腿：diff 逐行看过（仅 `PlayerService.swift`）；`qishuiFeedState!` 全仓 grep 为 0；`isScrubbing` 在 :490、两处 scrub UI 先清 flag 再 seek（`NowPlayingControlsView:614`、`PlayerBar:464`）逐项核对属实；macOS 4 卡点逐项核对属实（SDKROOT 全是 iphoneos、唯一 `@main` 是 iOS、Sparkle 无 SPM、无 Package.swift）。
- D 腿：diff stat 与报告一致（12 文件，+64/−59）；宽口径 grep（全部 receiver/级别）合后裸插值 = 0；`GlobalHotKeyManager` 4 处 hoist 逐行看过（多插值先拼 plain 字符串再单插值 + privacy，日志文本逐字相同）；审计 §10.5 四处路径逐一 grep 属实（`qqCDNBases` :1284、`remotePlaybackURL` Track.swift:398、`profileAvatar` :487、`parsePTUI` QQMusicAuth.swift:857）。
- C 腿：diff 逐行看过；`isDownloadOffered` 双纯函数与 `showsControl` 改动属实；全仓 `.enqueue(` 仅 3 处，全在已门控的两个组件内；`CustomSourceStore` init 同步读盘（:91）核实，"须异步读"订正成立；下载根目录固定（`DownloadManager.swift:61`）核实，"目录 nil"订正成立。
- B 腿：重跑工人校验脚本 `/tmp/p10b_verify.py`——89 个搬移成员 + 4 个迁回属性逐字比对通过，func 总数 85 = 85（另有 4 个文件级类型函数与 `play`/`samplePlaybackReporting` 两组重载，原文件同样存在）；审计脚本 2 处"重复声明"是误报（`servedQuality` 是 `PreresolvedURL` 属性与类属性，分属不同类型；`source` 是类属性与方法内局部量，原文件同样存在）；11 个新文件首行 `#if os(iOS)`、末行 `#endif`，除 `private init()` 外无 `private` / `fileprivate` 残留；pbxproj 接线经 Python 核对确在 app target Sources 阶段。
- 四腿 clone（`HAoMusic2-p10a-macos` / `p10b-split` / `p10c-qishui-download` / `p10d-logger-privacy`）保留在原地，含各腿原始提交，供追溯。
- 全仓计数（合后主 clone）：`func test` **381**；真 `print(` 0（naive 残留 11 行全是 `*Fingerprint(` 标识符）；Logger 裸插值 0；`git diff --check` 干净。

## 本地验证（已做）

- **本机无 Swift 工具链**（四腿与协调人均无 `swiftc`，`swiftc -parse` 没跑成）。本地 parse 本来就查不出类型错/隔离错/可用性错，真正的门是 Bitrise，见 § 未验证项。
- 替代验证（协调人独立做过）：见 § 合并"合后复核"——A 腿 scrub 上下文与 macOS 卡点、B 腿校验脚本重跑与审计误报核实、C 腿入口枚举与两处订正核实、D 腿 hoist 逐行与四处登记核实，全部逐项 grep/读代码确认。

## 未验证项

- **Bitrise primary（待父 agent 触发——见下）**：预期 **381/381**（368 + 13）。重点看：13 个新测试是否真的跑了（日志里的测试总数必须等于 381）；B 腿拆分编译（扩展文件的 `@MainActor` 标注与放宽后的内部成员）；D 腿 `GlobalHotKeyManager` hoist 处与同步 @MainActor 单插值各处的编译；C 腿 `CustomSourceStore.shared` 在 `TrackDownloadButton` / `TrackDownloadActions` / `DownloadCollectionButton` 三处的 `@ObservedObject` 接线。
- **Bitrise 触发方式（协调人未完成，需父 agent 接手）**：本环境无 Bitrise CLI、无触发 token（`which bitrise` 无结果，workspace 内无 token 文件），且子 agent 不能用 live browser——协调人无法自行触发构建。触发条件：HAoMusic2 应用，primary workflow，分支 `hao-music-0.3.0-deep`（不要用 commit hash），HEAD `29cbf05` + 本报告提交。Bitrise #103（阶段 9）已于 2026-12-03 15:54 查为 368/368 全过，分支基线是绿的。
- **macOS 代码 iOS 构建不编译**：A 腿两处改动（`qishuiFeedState!`、`seek` guard）所在的 `PlayerService.swift` 全文件 `#if os(macOS)`，iOS primary 构建时是空文件——这两处改动**不在**本次 Bitrise 验证范围内，首次真正验证要等 macOS target 腿的 `macos` 工作流。同理，B 腿未拆的 `PlayerService.swift` 也一样。
- **真机 Instruments 实测待办（需 Mac，不在本环境能力内）**：卡拉 OK wipe 的 Time Profiler + Core Animation FPS；冷启动 `DYLD_PRINT_STATISTICS` / Instruments App Launch；列表滚动 Scroll Hitch / FPS（阶段 9 遗留，仍未做）。
- **真机验证清单**（chen 手机，Phase 10）：
  1. 汽水行下载按钮消失；启用自定义源后按钮出现；全汽水专辑/歌单头栏批量按钮隐藏；已下载曲目的移除按钮仍在。
  2. 汽水场景 FM 连续翻页（私人漫游场景下翻到下一页是否正常）。
  3. 拖动进度条后抬起、歌词点行、锁屏 seek 后杀进程重进，进度是否落在正确位置（尤其拖动中途杀进程——scrub 中不写盘是设计行为，终点写盘由拖动结束 seek 保证）。
  4. 拆分后全 app 播放回归：切歌/锁屏/控制中心/动态岛/上一曲/下一曲；点 Now Playing 不打开 app。

## 0.3.0 全阶段验证状态总表（Phase 0–10）

| 阶段 | 内容 | 验证状态 |
|---|---|---|
| 0 | 源码审计 | 报告已交付（提交 3f438b0，`docs/0.3.0/audit-report.md` 676 行） |
| 1 | 首页 | 已验过（Bitrise #81，216/216） |
| 2 | 播放器 | 已验过（Bitrise #84，225/225） |
| 3 | 歌词 | 已提交（f8ef826）；报告撰写时 Bitrise #82 还在跑，最终构建号未在记忆中记录，待核对 |
| 4 | 音乐库 | 已验过（Bitrise #89，257/257） |
| 5 | 搜索 | 已验过（Bitrise #90，263/263） |
| 6 | 设置/设计系统 | 已验过（Bitrise #91，276/276） |
| 7 | 五平台 | 已验过（Bitrise #95，335/335）；酷狗/波点下载跟进已验过（Bitrise #97，364/364） |
| 8 | 播放引擎 | Bitrise #96 成功（预期 360；随后 #97 364/364 全过，内含阶段 8 的 25 个新测试） |
| 9 | 性能+安全 | 已验过（Bitrise #103，368/368） |
| 10 | 收尾 | **待 Bitrise primary，预期 381/381**（本报告 HEAD `29cbf05` + 报告提交）；macOS 构建验证未决（见 § 已知缺口） |

## 候选新功能清单（只列、不做，交 chen 拍板）

| 候选 | 涉及文件 | 备注 | 推荐 |
|---|---|---|---|
| 应用内 4 套主题（若 chen 要） | `DesignSystem/Theme.swift` + 全调用点 | chen 2026-12-03 08:39 已定：不新立项，按 Phase 6 原文（品牌色+浅/深/跟随）做；Phase 6 已落地（Bitrise #91） | 不再立项，从候选清单划掉 |
| 酷狗歌词翻译 | 酷狗 lyric 链 | 0.2.0 遗留；需真实翻译字段/接口存在 | 先查酷狗是否提供公开翻译字段/接口，存在再立项，否则不动 |
| 酷狗/Qishui/Bodian 搜索建议 | `PlatformMusicAPI.swift` + `SearchView.swift` | 酷狗已在 Phase 5 落地（searchtip.kugou.com 公开联想接口）；Qishui/Bodian 无可调用方法（审计确认，仅 QQ 有 `GetSmartBoxResult`） | 先确认 Qishui/Bodian 真实端点存在再立项，否则只留酷狗 |
| 逐字卡拉 OK（TextRenderer） | 全新 | 须先拿真 iOS 18 SDK 声明逐项核对；此前连败三轮被砍 | 不做（现有逐词 wipe 已够用；除非 chen 明确要且接受成本） |
| 大文件拆分（剩余） | `PlayerService.swift`、`PlaybackEngine.swift`、`KugouMusicAPI.swift`、`QQMusicAPI.swift`、`TransitionPlanner.swift` | `PlayerServiceIOS.swift` 本阶段已拆；其余未拆 | `PlayerService.swift` 随 macOS target 腿；其余四文件随后续重构分批拆，不单独立项 |
| macOS 构建验证（Phase 10 缺口） | — | 0.2.0 遗留；本阶段结论是目前无法构建（4 卡点，见 § 决策） | 开"macOS target 落地"腿（需 Xcode + Sparkle 定夺），见 § 开放选择 |

## 已知缺口 / 后续腿（不属于本阶段）

- **macOS target 落地腿**：新建 macOS target + scheme + macOS Info.plist/entitlements；`HAoMusicApp.swift` 包 `#if os(iOS)`、`HAoMusicMacApp` 加 `@main`；SPM 接入 Sparkle（或定夺 UpdaterManager 去留）；`bitrise.yml` 加 `macos` 工作流（先只做编译检查）；随 target 加 macOS 测试 target，把 `persistStateCallCount` 缝与 `ScrubPersistThrottleTests` 的 macOS 版补上；`PlayerService.swift` 拆分随该腿一起做 + 验。本腿做不了（需 Xcode，本机无；Sparkle 接入方式待定）。
- **CarPlay repeat 门控观察**：`changeRepeatModeCommand` 直接赋值 `player.repeatMode`，绕过 FM 门控；FM 内无功能影响，未修（Phase 8 已记）。
- **度量说明**：全部度量是代码追踪 + 算术估算，不是真机 Instruments 实测（阶段 9 遗留，仍未做）。

## 开放选择 + 推荐（交父 agent 定，不发问题卡片）

1. **macOS target 落地腿现在开还是记为后续**：推荐记为后续单独一腿（需 Xcode 环境 + Sparkle 决策，不在本 VM 能力内；且 chen 未拍板 macOS 上线目标，本阶段先以 iOS 381 全绿收口）。
2. **B 腿访问级别放宽**：推荐保持（Swift 跨文件扩展的唯一合规做法，无行为与签名变化）。
3. **C 腿三处选择**（批量按钮仅可续传 job 不保留、"继续下载"同样门控、批量按钮隐藏时右键菜单入口一并消失）：推荐维持/接受（唯一不留必败按钮的做法）。
4. **`PlayerService.swift` 拆分**：推荐随 macOS target 腿，不现在拆（iOS 构建验不到 macOS 文件，拆了等于没验过）。
