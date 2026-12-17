# Phase 9 C 腿报告：R6 卡拉 OK wipe profiling 与定夺 + R7 记录 + ATS / 三处明文 HTTP 现状 + 冷启动 / 列表滚动 profiling

- 基线：`e2baa2c`（Phase 8），分支 `hao-music-0.3.0-deep`；本腿分支 `p9c-r6-profiling`
- 方法：**代码追踪 + 算术估算，无 Instruments、无真机、无 Mac**。本报告所有 profiling 结论均为「估算」，绝非「实测」。
- 生产代码改动：**零**（R6 定夺为不动；R7/ATS/HTTP 均为现状记录，不改一字）。
- 参考：审计报告 `docs/0.3.0/audit-report.md` §5（R6/R7）、§10.5；Phase 3 报告 R6 一节。Phase 2 报告全文无 "R6"（grep 为 0），R6 的「不动」决定只记在 Phase 3 报告里。

---

## 1. R6：卡拉 OK wipe profiling（代码追踪）

### 1.1 两处 displayLink 生命周期核对（逐行）

文件：`Sources/HAoMusic/Features/Player/KaraokeLyricLine.swift`（macOS `#if` 分支 + iOS `#else` 分支，两份对称实现）。

| 环节 | macOS 分支 | iOS 分支 | 结论 |
|---|---|---|---|
| `startDisplayLink` | :228，`:238 preferredFrameRateRange = (30, 60, 60)` | :349，`:358 preferredFrameRateRange = (30, 60, 60)` | 两处一致，上限 60fps |
| `stopDisplayLink` | :244（invalidate + nil） | :363（同左） | 一致 |
| 启动条件 | :193 `update()` 里 `playing` false→true 时启动 | :290 同左 | 只在播放时启动 |
| 停止条件 | :195 `playing` true→false 时停；:215 `viewDidMoveToWindow` window==nil 时停 | :292 同左；:312 `didMoveToWindow` window==nil 时停 | 暂停、离窗都停 |
| `deinit` 兜底 | :174 `deinit { displayLink?.invalidate() }`（B13 注释） | :265 同左 | **两处都在**，Phase 2/3 所说的兜底仍在 |
| 防重复启动 | :229 `guard displayLink == nil else { return }` | :350 同左 | 无重复建 link |
| 逐帧回调 | :250 `step()`，先过 `wipeHasMoved` 门控才 `needsDisplay = true` | :369 同左（`setNeedsDisplay()`） | 门控覆盖全部逐帧重绘路径 |

**门控有无绕过：无。** 逐帧触发点只有 `step()` 一个，且它必先过门控。其他重绘点全是事件驱动、不走逐帧：
- `update()` 的 `needsDisplay/setNeedsDisplay`（macOS :198-200；iOS :297-299）：只在输入真的变了（`content.update` 返回 true）或 `playing` 翻转时才触发；
- iOS `layoutSubviews`（:333-338）：有 `drawnSize` 守卫，只在 `bounds.size` 真变时才重绘；
- `draw()` 本身只读 `livePlaybackTime` 做当前帧绘制，从不触发重绘。

`wipeHasMoved`（:133-141）：以 1/64 alpha 步进量化当前各字透明度，与上次重绘时的量化值比对，不变则返回 false；空 words/空 line 返回 false。静止的句子整秒不重绘。

### 1.2 是否仅当前行跑 link（逐层核对）

- 全仓唯一调用点：`NowPlayingLyricsLayout.swift:248`，在 `LyricMainText.body` 里，且条件为 `isActive && verbatim && words 非空`。非当前行走 `else` 分支的静态 `LyricText`，不建 link。
- `DistanceLyricRow` 调用点共 4 处：immersive 列（`NowPlayingLyricsLayout.swift:502`）、minimal 列（:675）、classic 大行（`NowPlayingView.swift:1664`）、横屏卡拉 OK 行（:1685）。四者分属 `NowPlayingView` 的互斥 `if/else` 分支，同一时刻只挂载一个布局；`TabView` pager 同时挂载歌词页 + 评论页，但评论页无 karaoke 行；`MiniLyricsView`（三行预览）用纯 `Text`，不用 `KaraokeLyricLine`。布局切换动画过渡期内可能短暂双挂载（≤2 个 link，短暂）。
- `playing` 门：`NowPlayingLyricsLayout.swift:254` 为 `player.isPlaying && windowVisibility.isVisible`。macOS 上 `isVisible` 要求窗口未最小化、未被遮挡（`MainWindowVisibility.swift`）；**iOS 上无窗口 coordinator，`isVisible` 恒为 true，本质上门只剩 `isPlaying`**；后台时 display link 随系统 vsync 停止触发（系统行为，本环境未验证）。
- 结论：**同一时刻最多 1 个 display link 在跑（切换过渡期短暂 ≤2），且只在播放中、只在当前行、只在词级时间数据存在时。**「仅当前行跑 link」属实，且比审计原话更强：是「仅当前行、仅逐词行」。

补充：macOS 另有一条独立路径——`DesktopLyrics.swift:201` 用 `TimelineView(.animation(minimumInterval: 1/30, paused: !player.isPlaying))` 驱动逐词透明度，**已是 30fps**，不走 display link，不在 R6 范围内（R6 只针对 `KaraokeLyricLine` 的 display link），此处只记录、不动。

### 1.3 算术估算：60fps 下实际重绘率

`alphas(for:at:)`（`NowPlayingLyricsLayout.swift:277-302`）：每字在其 `word.duration` 内从 0.28 亮到 1.0，单字 ramp 时长 `per = max(word.duration, 0.05) / 字的格数`。假设（未实测，见 §1.5）：逐词时间典型 0.2–0.5 秒/词，中文 yrc 多为 1 字/词；每行 3–5 秒（任务书给定假设）。

- 一字 ramp 0.3 秒：alpha 跨度 0.72 → 1/64 步进共约 46 步，每步约 6.5ms；60fps 帧间隔 16.7ms → **每帧约 2.6 步，门控几乎每帧都通过**。
- 四字词 0.4 秒：每字 ramp 0.1 秒，每步约 2.2ms → 门控每帧都通过。
- 词间空隙（无字在 ramp 中）：门控不通过，重绘 0 次。
- 估算：**唱词进行中重绘率 ≈ 55–60 次/秒；词间空隙 0 次/秒；整首歌平均（按唱词覆盖约 75–90% 时长计）≈ 40–55 次/秒。** 60fps 上限不是每秒 60 次重绘的承诺，而是门控放行时的上限。
- 单次重绘成本：`RubyAttributedString.make` + Core Text 画一行（约 10–40 字形），几何固定、不触发布局、不波及其他视图。量级估算为每帧数十微秒，**不到 1% 单核**。对照：旧 `TimelineView` 方案每帧重测整条布局链，文件头注释称约占 40% 单核——现方案已把这部分清掉。

### 1.4 定夺：选 (a)——证据不足，维持 60fps 不动

| 考量 | 结论 |
|---|---|
| 审计条件 | 「无 profiling 证据则不动」；本环境无 Instruments、无真机，无法产生 profiling 证据，条件未满足 |
| 成本上界 | 最多 1 个 link、1 行、门控放行时才重绘；单次成本量级为数十微秒/帧，无证据表明这是瓶颈 |
| 压到 30fps 的收益 | 至多省约 25 次/秒的单行小重绘（估算），省下的 CPU 不到 1% 单核 |
| 压到 30fps 的代价 | 每帧 alpha 步进翻倍（约 5 步/帧 vs 约 2.5 步/帧），wipe 前缘肉眼可见地更顿；120Hz ProMotion 机上 30fps 仅为屏幕刷新率的 1/4（现 60fps 已是 1/2） |
| 回归检查点（若以后改） | 逐字 wipe 观感（前缘是否顿挫）、逐行 wipe 观感、与播放时间的同步（不得滞后）、暂停/切行/切布局时 link 启停、classic / immersive / minimal / 横屏四布局逐一核对 |

**对 Phase 3 报告一处说法的订正（诚实记录）：** Phase 3 称「把上限压回 30fps 会重蹈（旧 30fps 手工节流）覆辙，wipe 会以半速跑」。该说法不精确：旧节流是 display link 之上的**第二个 pacer**，回调稍早到就被丢，导致 wipe 按回调计数推进而非按时间推进，才会半速；`preferredFrameRateRange` 上限 30 只是让 link 以 30Hz 采样**绝对播放时间**（`alphas` 是时间的纯函数），wipe 不会滞后、不会半速，只会步进变粗。订正后结论不变——仍选不动——但理由是「无证据 + 收益微小 + 观感变差」，不是「会半速」。

### 1.5 上下文清单（已逐项想过）

歌词四布局（classic / immersive / minimal / 横屏卡拉 OK）共用同一 `LyricMainText` → `KaraokeLyricLine` 链路，本腿零改动故四者行为全不变；锁屏/控制中心/灵动岛/CarPlay 不跑歌词 wipe，不涉及；后台时 link 随 vsync 停（系统行为，未验证，列入待确认）；`playing` 门在 iOS 上实际只剩 `isPlaying`（`isVisible` 恒 true），已如实记录。

---

## 2. R7：每轨一个 TaskGroup（现状记录，结论：不改）

- 审计行号已漂移：审计称 `PlayerServiceIOS.swift:1813-1826`，现实际位置为 **`loadAudioTrack(from:timeout:)`（`PlayerServiceIOS.swift:1982-1996`）**，行号漂移约 +169 行；唯一调用点为 `:1676`（`installAsset` 路径，`timeout: 2`）。
- 结构：`withTaskGroup(of: AVAssetTrack?.self)`，两个子任务——(1) `asset.loadTracks(withMediaType: .audio).first`（真实工作）；(2) `Task.sleep(2s)` 后返回 nil（超时兜底）。`group.next()` 取先到者，随后 `cancelAll()`。
- 定量依据（不提案的理由）：
  - 频率：每安装一轨一次，即**每首歌一次**，不是每帧、不是每秒；
  - 成本：1 个 TaskGroup + 2 个子 Task 的分配，量级为几次小堆分配；相对它守护的网络解析 + `AVPlayerItem` 安装，可忽略；
  - **2s 睡眠任务不占线程**：`Task.sleep` 是挂起，不占 CPU、不占线程，只是一个小堆对象 + 定时器登记；加载先赢时 `cancelAll()` 立即取消它，最坏情况（加载挂死）它也只存活 ≤2 秒；
  - 删掉它等于删掉 2 秒超时——慢源会无限拖住播放安装，这是它存在的意义。
- 另有一处易混淆的睡眠任务：`waitForItemOutcome` 里的 12 秒超时 `Task`（`:1817`），每 item-outcome 等待一个，同样挂起不占线程；不是每 asset 的 TaskGroup，不在 R7 范围内，只记录。
- 结论：**不改。**

---

## 3. ATS 现状记录（不改，一字不改）

`Sources/HAoMusic/Resources/Info.plist:56-60`，逐行核对无误，与审计一致：

| 行 | 内容 |
|---|---|
| 56 | `<key>NSAppTransportSecurity</key>` |
| 57 | `<dict>` |
| 58 | `<key>NSAllowsArbitraryLoads</key>` |
| 59 | `<true/>` |
| 60 | `</dict>` |

现状：ATS 全开（`NSAllowsArbitraryLoads = true`），无例外域名、无其他 ATS 键。**未改动。**

---

## 4. 三处明文 HTTP 现状记录（不改，一字不改）

| # | 审计位置 | 现位置 | 状态 | 上下文 |
|---|---|---|---|---|
| 1 | `QishuiPlayback.swift:30` | `:30`，**无漂移** | 在 | `QishuiSigner.url = URL(string: "http://103.236.75.83:8899/sign")!`；文件内注释已标明「已知风险（审计 02-F-01，不改行为）：请求走明文 http，token 随公开仓库发布」；汽水搜索/播放/收藏全靠它签名 |
| 2 | `KugouMusicAPI.swift:2742` | **漂移至 :2784** | 在 | `legacyCommentJSON(childrenID:page:limit:)`（:2783），`URLComponents(string: "http://m.comment.service.kugou.com/index.php")!`（:2784），`r=commentsv2/getCommentWithLike`；调用点：评论主链路失败时兜底（:2751）与空结果时补查（:2755）。审计的 :2742 现为同一函数内网关 POST `"/mcomment/v1/cmtlist"` 的调用行，legacy URL 本体已下移 42 行 |
| 3 | `KugouPlaybackLog.swift:166` | `:166`，**无漂移** | 在 | `request(_:query:body:kind:)` 内 `URLComponents(string: "http://d.kugou.com\(path)")!`；注释说明 CSCC 走该官方 HTTP 端点，凭证信封 RSA 加密、播放上报 AES 加密 |

**未改动（含注释、格式、行号）。**

### 4.1 全仓 `http://` 扫描（只登记，不改）

方法：`grep -rn "http://" --exclude-dir=.git` 全仓 + `Sources/ Tests/` Swift 复核。结果：

- Swift 内共 15 行含 `http://`（另有 0 行 `w3.org`/schema 命名空间——复核时未再命中）。
- 三处真实明文请求端点：上表 3 处，**无新增硬编码明文端点**。
- 其余 12 行全部不是请求：1 行注释（`Track.swift:393`，说明 NetEase 地址升级 https 的注释）、11 行 `http://` → `https://` 升级或前缀判断：
  - `Track.swift:403-404`（网易地址升 https）、`QueueOrderSelector.swift:688`（`songURL` 结果 `http://` 换 `https://`）、`KugouMusicAPI.swift:2324`（图片地址升 https）、`QQMusicAPI.swift:164`（QQ 图片升 https）、`QQMusicAPI.swift:1296-1302`（见下）、`QQMusicAuth.swift:770`（头像升 https）、`BodianMusicAPI.swift:673-674`（`*.kuwo.cn` 封面升 https）、`QishuiMusicAPI.swift:496`（见下）、`QQMusicAuth.swift:870`（见下）、`CustomSourceStore.swift:229`（用户导入的脚本 URL 行校验：全是 http/https 行才按 URL 列表导入，用户主动导入行为，非 app 自发请求）。
- `custom-sources/`、Tests、plist、docs 内无新增 `http://`（docs 唯一命中是审计报告 §10.5 自身的记录行；LICENSE-LGPL-3.0.txt:4 是 fsf.org 许可证文本）。

### 4.2 条件性明文路径（服务器下发 URL 原样使用，非硬编码端点——只登记）

以下四处不产生新的硬编码明文端点，但服务端下发的 URL 若为 `http://`，会被原样请求；审计的三处清单未覆盖它们，登记在此供协调人知悉，不改：

| 位置 | 行为 |
|---|---|
| `QQMusicAPI.swift:1296-1302`（`qqCDNBases`，:1089 调用） | QQ 下发的 SIP 节点：域名节点统一升 https；**IP 字面量 host 保留 http**（注释原话：「按 IP 下发的节点证书对不上，只能用 HTTP」）。若 QQ 下发 IP 节点，播放流地址走明文 http |
| `Track.swift:398-408`（`remotePlaybackURL`） | 非网易平台的探测地址原样保留 scheme（`http` 或 `https` 均接受）；网易地址才强制升 https。调用点：`PlayerService.swift:1245/1266/1318`、`PlayerServiceIOS.swift:1289/1311/1372/2145/2154/2164` |
| `QishuiMusicAPI.swift:496`（`profileAvatar`） | 服务端头像 URL 原样返回（`https://` 或 `http://` 均放行）；若服务端返回 http 头像，头像请求走明文 |
| `QQMusicAuth.swift:870`（`parsePTUI`） | 从登录 JSONP 回包里取第一个 `https://` 或 `http://` 开头的 URL，不强制升 https（取到后用途未在本腿追踪，登记为止） |

---

## 5. 冷启动 / 列表滚动 profiling（代码追踪估算，非 Instruments 实测）

### 5.1 冷启动：启动路径上的同步工作

| 步骤 | 位置 | 同步/异步 | 估算量级与可度量点 |
|---|---|---|---|
| `@main` 入口 | `App/HAoMusicApp.swift:5-13` | 同步 | 直进 `IOSMainWindow`，无启动动画、无同步网络；可度量点：首帧时间（真机 Instruments / MetricKit，待办） |
| `PlayerService.shared` 首次访问 → `init` | `PlayerServiceIOS.swift:313-436` | 同步（init 内） | UserDefaults 两次读（volume、repeat，可忽略）；`AVAudioSession.setCategory + setActive(true)`（:326-331，同步系统调用，典型数十毫秒量级，估算）；4 个 `NotificationCenter` 注册；0.2s 周期观察器注册（:384）；`timeControlStatus` KVO；`NowPlayingManager.attach`；`offlineScope` 读取；`DownloadManager` 网络 sink；`AudioCache.enforce` 走异步 `Task`，不在关键路径 |
| 状态恢复 `restoreState()` | `PlayerServiceIOS.swift:2662-2702` | **同步读盘 + 解码** | `Data(contentsOf: player-state.json)` + 最多两次 `JSONDecoder`（`RecentsOnly` + `PlaybackState`）；recents 上限 6（`recentContextsLimit` :2463）；`applyPlaybackSession`（:2576）只是内存字段赋值；`NowPlayingManager.updateMetadata`；歌词加载走异步 `Task`。文件在 app 容器内、仓库无样本——可度量点：真机上文件大小 + 解码耗时（估算：队列数十轨 + ≤6 recents 的小 JSON，解码亚毫秒至数毫秒量级，估算） |
| `IOSMainWindow.task` | `IOSMainWindow.swift:135-165` | 异步，首帧之后 | `wallpaperLoader.refresh()`；`DownloadManager.start()` 与 `AccountStore.bootstrap()` 并行（`async let`，注释写明首帧不被阻塞）；免责声明门；`IOSUpdater` 检查（若开自动检查）。可度量点：bootstrap 的 cookie/profile/曲库请求耗时 |
| 首页首次加载 | `HomeView.swift:103-111` `.task(id: sessionRevision/isLoggedIn)` | 异步 | `model.load` + 非网易 `discovery.load` + `loadRecents`，全是网络请求；加载态先出骨架屏。另有分区/喜欢歌手两个独立 `.task(id:)`（:542、:561）。可度量点：首屏可交互时间（真机待办） |

**结论（估算）：** 首帧路径上无同步网络；同步工作只有 UserDefaults、音频会话激活、一次小 JSON 读盘解码。冷启动耗时大头在首帧之后的异步网络（bootstrap + 首页加载），不在同步初始化里。真机实测待办（见 §6）。

### 5.2 列表滚动：cell 重绘触发点

| 触发点 | 位置 | 滚动时是否重绘 | 说明 |
|---|---|---|---|
| 0.2s 进度观察器 | `PlayerServiceIOS.swift:384-425` | **否** | 每 0.2s 回调，但 `progress` 只在移动 >0.45s 时才发布（:403-408），且 `TrackRow` 根本不订阅 `progress`；`lyricsCursor` 只在行号变化时发布（`PlayerService.swift:630-635`） |
| 歌词光标 | 同上 + `NowPlayingLyricsLayout.swift:316/409/474/573/638`、`NowPlayingView.swift:341/1599`、`Panels.swift:74/121`、`DesktopLyrics.swift:141` | **否（列表行）** | 光标只被歌词列/播放页订阅，列表行不订阅 |
| 列表行自身订阅 | `TrackList.swift:39-83`（`TrackRowPlaybackState`）、`:87`（`TrackRow`） | 仅状态变化时 | 行只订阅三项窄状态（`$currentTrack` id 映射 + `removeDuplicates`、 `$isPlaying+$showNowPlaying`、 `$likedTrackIDs` 包含判断）与本轨 `TrackDownloadState`（`Value: Equatable`，变化才发布，`DownloadManager.swift:33-54`）；**别的行下载、别的轨切歌不会使本行重算**；0.2s tick 不触行 |
| 封面取图 | `CachedAsyncImage`（`ImageCache.swift:279-350`）+ `ImageCache` actor（:7） | 滚动经过时按需取，不重复取 | 内存缓存同步命中优先（`.task(id: url)` 内先查）；未命中走 actor：磁盘 → in-flight 去重（同 URL 合并请求）→ `URLSession` → `CGImageSourceCreateThumbnailAtIndex` 按像素上限解码（:129-139，**在 actor 执行器上，不在主线程**）；磁盘写 + 容量清理也在 actor 上；只有预览/最终交付跳回 MainActor。内存上限 iOS 300 项 / 64MB，磁盘 500MB |
| 行内其他动效 | `TrackRow` | 无 | 无逐帧动效；active 行的辉光/模糊只在歌词页（`DistanceLyricRow`），不在列表行 |

**结论（估算）：** 列表滚动时没有逐帧重绘源；行的重绘只发生在：本轨状态变化、封面异步到达、下载状态变化。封面解码不在主线程。滚动卡顿若存在，最可能来自封面批量到达时的主线程交付与 SwiftUI 行重建——需真机 Instruments 的 scroll-hitch 度量确认（待办）。

---

## 6. 待 chen 手机确认清单（非测试项，均未真机验证）

- 卡拉 OK wipe 在真机上的流畅度（R6 未改动，仍是 60fps 上限 + 1/64 门控；120Hz 机与 60Hz 机各看一眼）
- 冷启动到首帧、到首页可交互的体感时长
- 首页/歌单长列表滚动是否掉帧
- 后台播放时切回前台，歌词 wipe 是否与播放时间同步（无滞后）
- 三处明文 HTTP 与 ATS 现状无行为变化（本腿零改动，照常即可）

## 7. 真机 Instruments 实测待办（需 Mac，不在本环境能力内）

- 卡拉 OK wipe：播放逐词歌词时 Instruments Time Profiler + Core Animation FPS，度量单行重绘的实际 CPU 占比与帧率（验证 §1.3 的估算）
- 冷启动：`DYLD_PRINT_STATISTICS` / Instruments App Launch，度量首帧时间与 `restoreState` 解码耗时
- 列表滚动：Instruments Scroll Hitch / FPS，度量长列表滚动 hitch 率
- 以上三项是 Phase 9 立项时即列为「本轮立项时测」的实测工作，本腿只完成了代码追踪估算部分

---

## 8. 改动清单

| 文件 | 改动 |
|---|---|
| （无） | **零生产代码改动**：R6 定夺不动；R7 不提案；ATS 与三处 HTTP 只记录不改 |
| `docs/0.3.0/phase-9c-r6-profiling-report.md`（新增） | 本报告 |

## 9. 给协调人的问题（拿不准的带推荐回来问，不擅自拍板）

1. **条件性明文路径（§4.2）是否要补进审计 §10.5 的清单？** 推荐：只登记、不改行为、不扩清单口径——它们是服务端下发 URL 的原样使用，不是 app 硬编码的明文端点；若协调人认为应并入清单，下一腿再补记。
2. **R6 的 30fps 降级是否彻底关闭？** 推荐：关闭——无 Instruments 证据、收益不到 1% 单核、观感变差；以后若真机实测证明 wipe 是瓶颈，再按 §1.4 的回归检查点重开。
