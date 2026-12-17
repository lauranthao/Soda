# 0.3.0 阶段 8（播放引擎）报告

## 概述

阶段 8 做三件事：① §9.3 引擎 15 条不变量回归（14 条通过，1 条真违反已修，1 条条文过期已更新）；② R4 `persistState` 写盘节流（scrub 中跳过写盘，附度量）；③ R5 锁屏封面尺寸统一（先核对 ImageCache 去重结果：不去重，已统一为单份 1024px）+ 队列/状态持久化复核（0 缺口，只加回归测试）。

工作分支 `hao-music-0.3.0-deep`，基于阶段 7 之后 HEAD 41c2ec0。三腿各在独立 clone 里做（`HAoMusic2-p8a-invariants` / `p8b-r4` / `p8c-r5-persist`），由协调人逐条验过（关键断言独立重查、机理逐行核对、pbxproj 接线计数、声明逐个 grep）再顺序 cherry-pick 进主 clone；C 腿合入时 pbxproj 两处冲突，协调人手工合并（两边条目全保留，见 § 合并）。不重写 `PlayerServiceIOS.swift`，不移植 macOS 双卡座引擎，不做 crossfade/无缝。

## 适用 standing rules（动手前复述）

- **音乐只用 AVPlayer**：绝不跟视频/直播的播放内核选择器走；播放逻辑按歌一刀/LX Music：先停旧、带身份取 URL、切歌丢弃过期 URL；第一首能播的源立即播。
- **先想逻辑再动手**：上下文清单（播放/切歌/快进/scrub/锁屏/控制中心/动态岛/后台/单曲循环/逐曲播放次数/睡眠定时器/上报/账号切换/登出）与同类位置核对见 § 逻辑地图；`persistState` 全部调用点逐个核对，不只修报出来的第一处。
- **慢可以，全部做完是底线**：15 条不变量逐条清零，P2 也要修完再报完成；"需 chen 定"的项（见 § 开放选择）不属于可修项，单独列出、带推荐交回，不擅自做决定。
- **验过才算做完**：本地 swiftc -parse 只能查部分文件，类型错/隔离错/可用性错只有 Bitrise 能验；新测试文件建完必须接进 pbxproj，否则测试数好看但新测试一个没跑——以 Bitrise 日志里的测试总数为准；XCTAssert 里不许写 await；新文件里用到的每个类型必须先 grep 仓库确认真实名字/写法；协调人新写的调用必须逐个 grep 真声明再提交；纯函数标 `nonisolated`，否则测试调不到；`XCTAssertEqual` 的 accuracy 重载没有可选值版本，先解包再断言。
- **锁屏/控制中心/动态岛点上一曲/下一曲必须可用**；点动态岛、控制中心、锁屏 Now Playing 不打开 app——改动不许碰坏这些行为。
- **不要发任何问题卡片或决策组件给 chen**；拿不准的选择带推荐回来问父 agent（见 § 开放选择 + 推荐）。

## 改动清单

### 新增文件（4）

| 文件 | 内容 |
|---|---|
| `Tests/HAoMusicTests/PreresolveTrialTests.swift`（73 行） | A 腿 5 个新测试：B3 预解析门控纯函数（完整歌曲接受、试听拒绝、空 URL 拒绝、缺 URL 拒绝、试听+空 URL 拒绝） |
| `Tests/HAoMusicTests/ScrubPersistThrottleTests.swift`（133 行） | B 腿 5 个新测试：scrub 中 seek 不写盘、显式 seek 写一次、拖动结束 seek 写盘、burst 20 次 save 只写 1 次盘、5 个 flush 周期各写 1 次 |
| `Tests/HAoMusicTests/ImageCacheCrossSizeTests.swift`（167 行） | C 腿 4 个新测试：同尺寸两次下载 1 次、同尺寸并发合并 1 次、768+1024 两尺寸下载 2 次（钉住未去重证据）、锁屏与播放器 URL 相同 |
| `Tests/HAoMusicTests/PlaybackQueuePlanTests.swift`（113 行） | C 腿 10 个新测试：playNext 先排空、limit 跨两段合计、limit 0、repeat-all 回卷、无循环到尾为空、currentIndex -1 从头、FM 只返回 FM 列表、预取 5 首上限、20 分钟上限、0 时长截断窗口 |
| `docs/0.3.0/phase-8-report.md`（本文件） | 阶段 8 总报告 |

### 修改文件（11）

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Core/Player/PlayerServiceIOS.swift` | A 腿：新增 `static nonisolated isPreresolvableNetEaseData(_:)`（:2132），`preresolveOfficialURL` 网易分支加门控（:2162），试听片段不再进 B3 预解析；B 腿：`seek(to:)` 加 `if !isScrubbing { persistState() }`（:685），`persistState()` 加计数 seam `persistStateCallCount`（:2653-2656，仅测试读） |
| `Sources/HAoMusic/Features/Player/NowPlayingControlsView.swift` | B 腿：scrub `onEnded` 改成先清 `isScrubbing` 再 `seek`（:609-615），否则拖动结束那次 seek 也会被跳过、最终位置不落盘 |
| `Sources/HAoMusic/Features/Player/PlayerBar.swift` | B 腿：同上（:459-465） |
| `Sources/HAoMusic/Core/Player/NowPlayingManager.swift` | C 腿：锁屏取图尺寸未变（1024），注释补充 R5 单份约定（:346-351） |
| `Sources/HAoMusic/Features/Player/NowPlayingView.swift` | C 腿：`currentArtworkURL` 768→1024（:404） |
| `Sources/HAoMusic/Features/IOSMainWindow.swift` | C 腿：morph 封面 768→1024（:354） |
| `Sources/HAoMusic/Features/Pages/FMView.swift` | C 腿：FM 封面 768→1024（:63） |
| `Sources/HAoMusic/Features/Shared/NowPlayingArtworkStore.swift` | C 腿：artwork store 768→1024（:83） |
| `Tests/HAoMusicTests/PlaybackSessionTests.swift` | C 腿：+1 个测试（有 session 时 legacy 必为 nil） |
| `HAoMusic.xcodeproj/project.pbxproj` | 4 个新测试文件接线（每文件 FileReference 3 次、BuildFile 2 次，逐个 ID 核对；C 腿合入时两处冲突由协调人手工合并，两边条目全保留） |
| `docs/0.3.0/audit-report.md` | 协调人跟进：§9.3 第 14 条条文更新（旧"永不在音乐播放器加音量"作废，见 § 决策）+ §14 第 1 项记为已定 |

### 未改动（有意）

- `PlayerService.swift`（macOS）：B 腿 R4 只改 iOS，macOS `seek` 的无条件 `persistState` 未动（见 § 开放选择）。
- `PlaylistDetailHero.swift:436/441` 的 768：歌单封面，不是当前曲目封面，不在 R5 范围。
- 128px 小缩略图（`PlayerBar` / `IOSMiniPlayerBar` / `MenuBarPlayer`）与各列表 96/160/384 封面：刻意保持小尺寸，未动。
- `settings.volume` 死键：Phase 6 遗留，仍等 chen 定，本阶段未动。
- §9.3 其余 14 条不变量的代码未动（回归通过）；`PlaybackState.swift` / `PlaybackQueuePlan.swift` 生产代码未动（复核 0 缺口）。

## 决策

### #5 真违反：B3 预解析会把试听片段当整首缓存（A 腿修了）

机理（协调人逐行核对过）：网易预解析分支返回 `PreresolvedURL(cacheable: true)`，切歌时经 `takePreresolvedURL` 走 `loadResolvedURL`；`loadResolvedURL` 只在 `!isTrial` 时挂缓存 loader（:1568），而 `isTrial = true` 只在正常解析链的网易分支（:1396）才置位——预解析路径从不置位。所以修复前，VIP 试听歌在切歌前 10 秒被预解析后，试听片段会被缓存成整首歌并标目标档。修法：`preresolveOfficialURL` 网易分支加 `isPreresolvableNetEaseData` 门控（`freeTrialInfo == nil && URL 非空`），与 `QueuePrefetcher.resolveSongURL :237` 的既有规则一致；试听被拒后本次切歌走正常解析链（回退缓存→解锁链→试听 toast→不缓存），行为与直接播一致。QQ/`songURLs` 预解析分支 `cacheable: false` 直装不缓存，无此问题。

### R4 守卫落点：只守 `seek(to:)`，不守 `persistState()` 本体（B 腿）

`pause()`、音频中断、后台 `checkpointPlayback()` 必须在 scrub 中途也能写盘，否则杀进程丢进度。守卫只放在 `seek(to:)` 这一处；全部 `persistState` 调用点（约 20 处）逐个审计过，除 `seek` 外全部未动（队列/模式/生命周期操作，与 scrub 正交，或是必须写盘的路径）。

### R4 前提修正：当前 scrub UI 拖动中本来就不调 `seek(to:)`

两处 scrub UI 的 `onChanged` 只写本地 `dragProgress` + `isScrubbing = true`，`seek(to:)` 只在 `onEnded` 调一次——一次真实 scrub 今天已是 1 次 seek = 1 次写盘。R4 的真实暴露面是连续 seek 调用方（未来 live-scrub、歌词连续点、锁屏连续 seek、单曲循环 `seek(to: 0)` 等）。度量见 § 测试（R4 度量）。

### R5 方案：不降锁屏，播放器四处升到 1024（C 腿）

任务书字面方案 A（锁屏改 768）会把 tap-to-fullscreen 封面从 1024 降到 768，3x 屏全屏约 1170–1320px 宽、需放大 1.5–1.7 倍，与 `NowPlayingManager.swift:346` 注释的 1024 高清需求直接冲突。改用等价的单份方案：四处播放器 768 统一升到 1024，锁屏不动。同样 1 次下载 / 1 份磁盘 / 1 条内存，零画质损失，总字节反而下降（原来 768+1024 两份，现在只 1 份 1024；播放器封面最大 340pt≈1020px@3x，原来也被 768 拉伸，清晰度反而提升）。

### §9.3 第 14 条条文过期：已更新，不删音量（协调人）

代码现实与审计条文相反，且是 chen 亲口推翻的：`NowPlayingControlsView.swift:186-201` 有音量滑杆，注释写明 "chen 2026-12-03: the music player gets volume back, per the task book"；`PlayerService.volume` 驱动 `engine.volume`。A 腿正确地没删音量。协调人已更新审计 §9.3 第 14 条条文（音量已按任务书加回，底栏不重复）与 §14 第 1 项（记为已定）；§4/§5/§14 其余提及旧铁律处是审计当时（2026-12-03）的历史记录，未动。

## 15 条不变量逐条结论（A 腿，协调人抽查关键项）

| # | 不变量 | 结论 | 证据 |
|---|---|---|---|
| 1 | iOS 单 AVPlayer，不移植 macOS 双卡座 | 通过 | 唯一 `engine = AVPlayer()`（:215）；全文件无 `PlaybackEngine`/`DeckChain` 引用 |
| 2 | Generation 门控 | 通过 | `startPlaying` 递增；`resolveAndLoad` / `installResolvedAsset` / `loadLyrics` / `advanceOffline` / `handleConnectivityItemFailure` 各续延均核对 generation；全文件 30 个 `Task {` 无一漏核对 |
| 3 | 失败 item 只重载一次 | 通过 | `handleItemFailure`：同 generation 第二次失败走 `openAnotherSource` |
| 4 | 失败记忆语义 | 通过 | `noMatch` 10 分钟、`noStream` 60 秒；超时永不记；手动播放只清自定义源记忆，自动切歌保留 |
| 5 | 音质降档 + 试听永不缓存 | **修了 1 处** | 见 § 决策：B3 预解析试听门控 |
| 6 | 5 连败停止；streak 只在真 ready 或非失败切歌清零 | 通过 | `handleUnplayable`：`< 5` 才继续，否则停；清零仅三处（`startPlaying` 非失败切歌、`itemBecameReady`、账号重置） |
| 7 | 锁屏契约 | 通过 | `MPNowPlayingSession` 绑 AVPlayer、手动发布；解析中 rate 0、安装后 rate 1；封面受 `artworkGeneration` 保护；`clear()` 递增 generation；不注册 15s 快进/快退 |
| 8 | 中断/媒体服务恢复 | 通过 | 只在 `.shouldResume` 时恢复；路由丢失仅 `.oldDeviceUnavailable` 暂停；`mediaServicesWereLost` 重建会话、`mediaServicesWereReset` 从 `progress` 重解析 |
| 9 | 离线/账号作用域 | 通过（措辞注记） | lease/缓存写盖账号戳；真切换时停 lease 播放；`playbackSyncSuppressed` 先置位、`flush()` 后清除。注记：审计"重启离线扫描"在代码里是取消旧扫描 + `offlineScanID` 作废、下次切歌重扫——与基线一致，非回归 |
| 10 | 播放上报每首歌一个 session；本地曲不上报 | 通过 | `begin`/`finish` 配对；单曲循环经 `seek` 重播不走 `startPlaying`，先 `finish` 再 `begin` |
| 11 | 睡眠定时器持久化 | 通过 | 截止时间存 UserDefaults，启动恢复、过期立即触发；后台任务只作 ~30s 宽限窗口 |
| 12 | 频谱 tap 契约 | 通过 | 每 item 一个 tap；`beginPreparing` 每首歌换 store；不可 tap 用装饰 fallback；音频线程只碰预分配缓冲 |
| 13 | 队列顺序 | 通过 | `playNextList` 先排空；`upcomingTracks` 队尾 `prefix(200)`；FM 无上一首/随机/循环。注记：200 上限只 cap 队尾部分，`playNextList` 插队在前不计入——与基线一致 |
| 14 | 音量铁律 | **条文过期，已更新** | 见 § 决策；代码与 chen 2026-12-03 决定一致，未改代码 |
| 15 | 状态持久化 | 通过 | 变更时 + 每 20s 写盘；恢复校验账号；legacy 仅无账号登录时恢复。注记：审计"仅登出时恢复"措辞偏窄，代码是"无账号登录时"——与基线一致 |

## 逻辑地图（改动触到的上下文）

- **B3 预解析**：切歌前 10 秒、非单曲循环；锁屏/上报/播放次数/睡眠定时器/快进/后台均不经过该分支；`PlayCountStore`、最近播放、失败记忆、generation 门控均未动。
- **R4 节流**：全部 `persistState` 调用点逐个审计（20s 检查点已在 `guard !isScrubbing` 的 0.2s 观察器内；暂停/中断/后台检查点无 scrub 守卫是正确的）；单曲循环 `handleItemEnded` 调 `seek(to: 0)` 时 `isScrubbing` 为 false，仍写盘，未变；锁屏 seek（`NowPlayingManager` :207，走 `seek(to:)`，`isScrubbing` 为 false）仍正常存进度。
- **R5 取图**：取图点全仓穷举（grep `album.picUrl?.resizedImageURL`）：当前曲目大封面共 5 处（锁屏 1024 不动 + 四处 768→1024）；其余尺寸均为列表/小图/歌单封面等非当前曲目表面，未动；`artworkGeneration` 防幽灵逻辑一行未动。
- **持久化复核**：`restoreState` 先 `RecentsOnly` 解 recents 再解完整 state（01-F17）；session 校验失败 catch 后 recents 已保留；`resume(_:)` 同步路径同样调 `validateAccess`；登出/切换账号时先写空 session 再 `flush()` 落盘；FM 列表不持久化、现取现用。
- **同类位置核对**：macOS `PlayerService.swift` 的 `seek` 也有无条件 `persistState`（未动，见 § 开放选择）；CarPlay `changeRepeatModeCommand` 处理直接赋值 `player.repeatMode`，绕过 `cycleRepeatMode` 的 FM 门控（观察，未修，见 § 开放选择）。

## 测试（新增 25，预期总数 360）

| 文件 | 新增 | 内容 |
|---|---|---|
| `PreresolveTrialTests.swift`（新） | 5 | 门控纯函数：完整歌曲接受、试听拒绝、空 URL 拒绝、缺 URL 拒绝、试听+空 URL 拒绝；`SongURLData` 经 JSON 解码构造 |
| `ScrubPersistThrottleTests.swift`（新） | 5 | scrub 中 seek 不写盘且 progress 照常移动、显式 seek 写一次、拖动结束 seek 写盘、burst 20 次 save 只写 1 次盘且为最新快照、5 个 flush 周期各写 1 次 |
| `ImageCacheCrossSizeTests.swift`（新） | 4 | 真实 `ImageCache` + 注入 `URLSession`（StubURLProtocol 计数请求）：同尺寸两次下载 1 次、同尺寸并发合并 1 次、768+1024 下载 2 次、锁屏与播放器 URL 相同 |
| `PlaybackQueuePlanTests.swift`（新） | 10 | `PlaybackQueuePlan.next` + `PrefetchLimits.window` 纯函数：playNext 先排空等 10 项 |
| `PlaybackSessionTests.swift` | +1 | 有 session 时 legacy 必为 nil |

铁律遵守：`XCTAssert*` 里无 await（全仓 grep `XC[A-Za-z]*([^)]*await` 为 0）；新测试类按需标 `@MainActor`（ScrubPersistThrottleTests 触 @MainActor 单例；PreresolveTrialTests / PlaybackQueuePlanTests / ImageCacheCrossSizeTests 为纯函数/注入式测试）；纯函数标 `nonisolated`（`isPreresolvableNetEaseData`）；计数 `static var` 标 `nonisolated(unsafe)`（ScrubPersistThrottleTests 的 `encodeCount`）。

### 接线（pbxproj，4 文件 × 1）

- PreresolveTrialTests：fileRef `3E13F1729780A815C5C50243`（3 次）、buildFile `14A7979661632AC7B0696F89`（2 次）。
- ScrubPersistThrottleTests：fileRef `19F3B5DF725F59787C3ED689`（3 次）、buildFile `F00A450450D39F7234D4D17D`（2 次）。
- ImageCacheCrossSizeTests：fileRef `F52B8895899A4872BDD3B160`（3 次）、buildFile `4F79001919AD4F2590C93EB1`（2 次）。
- PlaybackQueuePlanTests：fileRef `E6E69D5DAC60404F9DABCD73`（3 次）、buildFile `824777CD7FB44B759805DF42`（2 次）。

### R4 度量（B 腿：代码追踪 + 逐行转录 150ms 合并算法的模拟，不是真机 Instruments 实测）

| 场景 | 基线调用/写盘 | 改后调用/写盘 |
|---|---|---|
| 20 次 scrub 中 seek（100ms 间隔） | 20 / 10 | **0 / 0** |
| 20 次 scrub 中 seek（burst） | 20 / 1 | **0 / 0** |
| 20 次 scrub 中 seek（20ms 间隔） | 20 / 3 | **0 / 0** |
| 一次真实 scrub（拖动 + 抬起） | 1 / 1 | **1 / 1（抬起那次 seek 仍写，不变）** |
| 显式 seek（歌词点、锁屏 seek） | 1 / 1 | **1 / 1（不变）** |
| 暂停 / 后台切出（scrub 中途） | 写盘 | **写盘（不变）** |

即：scrub 期间写盘清零；拖动结束与显式 seek 的写盘一次不少，杀进程进度丢失窗口没有变大。

### R5 核对（C 腿：逐行核实过，不是推测）

- `resizedImageURL`：网易 URL 加 `param=768y768` / `param=1024y1024`、酷狗按尺寸改 path 段——768 与 1024 是两个不同 URL（QQ 会去尺寸回原图、iOS 上 ByteDance 不改 URL，这两家不受影响）。
- `ImageCache.image(for:)`：内存 key 是完整 URL 字符串；磁盘 key 用 `imageSourceURL`，而它只对 ByteDance（macOS-only fragment）剥 fragment，网易原样返回——磁盘 key 也是按尺寸分的；网络请求直接用带尺寸的 URL；in-flight key 也是完整 URL，不跨尺寸合并。
- `cachedVariant`（:181-183）只把别尺寸的图当 preview 先显示，仍会下载精确尺寸——省首屏时间，不省下载次数。
- 改前后（网易封面，每首歌）：下载 2 次→1 次、磁盘 2 份→1 份、内存 2 条→1 条；锁屏全屏画质 1024 不变。

## 合并（协调人）

三腿提交 cherry-pick 进主 clone（`hao-music-0.3.0-deep`，均基于 41c2ec0）：

| 腿 | 腿分支提交 | 主 clone 提交 | 合入情况 |
|---|---|---|---|
| A | `016e26d` | `78cb529` | 干净合入 |
| B | `2bd830c` | `dd58a04` | 干净合入（`PlayerServiceIOS.swift` 自动合并） |
| C | `c7389af` | `8cc695e` | pbxproj 两处冲突，协调人手工合并：build phase 与 group children 各保留三方条目（B 的 1 条 + C 的 2 条），定义段无冲突 |

合后复核（协调人独立做过）：

- 合并后 `PlayerServiceIOS.swift` 同时含 A 腿门控（:2132、:2162）与 B 腿守卫（:685）与计数 seam（:2653-2656）；五处 1024 取图全在；剩余 768 仅 `PlaylistDetailHero` 两处（歌单封面）。
- 全部 14 个改动 Swift 文件花括号/方括号/圆括号差值均为 0；pbxproj 无冲突残留，4 个新文件 FileReference 各 3 次、BuildFile 各 2 次，无重复 FileRef path；`git diff --check` 干净。
- 全仓 `grep "func test"` 计数 **360**（335 + 5 + 5 + 15）；全仓 `XCTAssert(... await ...)` 为 0。
- 三腿 clone（`HAoMusic2-p8a-invariants` / `p8b-r4` / `p8c-r5-persist`）保留在原地，含各腿原始提交，供追溯。

## 本地验证（已做）

- **本机无 Swift 工具链**（三腿与协调人均无 `swiftc`，`swiftc -parse` 没跑成）。本地 parse 本来就查不出类型错/隔离错/可用性错，真正的门是 Bitrise，见 § 未验证项。
- 替代验证（协调人独立做过）：
  - A 腿 #5：`SongURLData.freeTrialInfo` 真实存在（`Models.swift:342`，`try?` 解码）；`loadResolvedURL :1568` 只在 `!isTrial` 时挂缓存 loader；正常链在 :1396 置 `isTrial = true`；预解析网易分支 `cacheable: true`（:2151 附近）→ 经 `takePreresolvedURL`（:1251）走 `loadResolvedURL`；`QueuePrefetcher.resolveSongURL :237` 同样查 `freeTrialInfo == nil`，先例属实。
  - B 腿 R4：两处 `onChanged` 逐行看过，只写 `dragProgress` + `isScrubbing = true`，拖动中不调 `seek`；全仓只有这两处 iOS UI 置 `isScrubbing`；`PlaybackStateStorage.save` 是泛型、150ms 合并、`flush()` 是 `queue.sync` 同步写盘——测试的 burst/flush 断言前提成立。
  - C 腿 R5：`imageSourceURL`（`Models.swift:586`）只对 ByteDance fragment 剥离，网易原样返回；`cacheKey` 是 MD5 hex（`ImageCache.swift:250-253`），与测试的 diskName 算法一致；`ImageCache(directory:session:maximumDiskBytes:offlineArtwork:)` 初始化签名真实存在。
  - 持久化复核：`PlaybackState.init` 仅当 `session == nil` 才解 `legacy`；`restoreState` 的 `RecentsOnly` 先解 recents 再解完整 state；CarPlay repeat 观察属实（`NowPlayingManager.swift:239` 直接赋值）。

## 未验证项

- **Bitrise primary（下一次构建）**：预期 **360/360**（335 + 25）。重点看：4 个新测试文件是否真的跑了（日志里的测试总数必须等于 360）；SwiftUI 文件与平台 API 文件只在 Bitrise 编译；macOS 分支（`PlayerService.swift` 的门）iOS 构建不编译。
- **真机验证清单**（chen 手机，Phase 8）：
  1. #5：VIP 试听歌在切歌前 10 秒预解析时窗内，切歌后是否仍只播试听片段、不进缓存（静态证据已足，真机复现是补强）。
  2. R4：拖动结束抬起后最终位置落盘、锁屏 seek 存进度、scrub 中途切后台/杀进程恢复进度。
  3. R5：锁屏 tap-to-fullscreen 封面清晰度（应与改前一致，1024 未变）、播放器封面 / morph 封面 / FM 封面在真机上的清晰度（预期略有提升）、换歌后锁屏封面只下一次（流量侧）。
  4. 锁屏/控制中心/动态岛上一曲/下一曲回归；点 Now Playing 不打开 app。

## 已知缺口 / 后续腿（不属于本阶段）

- **macOS R4 对齐**：`PlayerService.swift`（macOS-only）的 `seek` 也有无条件 `persistState`，本阶段未碰（见 § 开放选择）。
- **CarPlay repeat 门控观察**：`changeRepeatModeCommand` 直接赋值 `player.repeatMode`，绕过 FM 门控；FM 内无功能影响（推进走 `fmAdvance`、单曲循环排除 FM，该值只在退出 FM 后生效），未修（见 § 开放选择）。
- **#9/#13/#15 三处措辞注记**：审计文字偏松、代码与基线一致，无需改代码（见 § 15 条表）。
- **度量说明**：R4 磁盘写次数是代码追踪 + 算法模拟，不是真机 Instruments 实测；R5 下载次数是代码证据 + 注入式测试（StubURLProtocol 计数），不是真机流量实测。

## 开放选择 + 推荐（交父 agent 定，不发问题卡片）

1. **macOS R4 对齐做不做**：推荐单独立项——iOS 腿先合，macOS `seek` 的同款节流另开一腿，避免本腿范围蔓延；改法与 iOS 相同（`seek` 内 `!isScrubbing` 守卫 + drag-end 先清 flag），但 macOS 双卡座引擎的 scrub 路径需另行核对，不能直接照搬。
2. **CarPlay repeat 门控要不要收口**：推荐不动——FM 内无功能影响，改它会动 CarPlay 行为；如后续腿要统一，再把 `changeRepeatModeCommand` 处理改成走 `cycleRepeatMode` 语义（FM 内拒绝）。
3. **§9.3 第 14 条已按 chen 决定更新**：不是开放选择，是已定的跟进（见 § 决策）；如父 agent 认为审计原文不应动，可 revert 该行，代码行为不受影响。
