# 0.3.0 阶段 9（性能与安全）报告

## 概述

阶段 9 做五件事：① R1–R5 回归验证 + 前后度量（R1/R2/R3 在 Phase 2 落地、R4/R5 在 Phase 8 落地，本阶段不重做，只验证它们还在、行为正确，并补度量）；② R3 发现 1 处真缺口并当场修掉（波形视图 decorative 分支仍在 30fps）；③ R6 profiling 与定夺（维持 60fps，不动）；④ R7 记录（不提案）；⑤ 全仓 `print(` 换 Logger（B9 的全仓版）+ ATS 与三处明文 HTTP 现状记录（不改）+ 冷启动/列表滚动 profiling（代码追踪估算）。

工作分支 `hao-music-0.3.0-deep`，基于阶段 8 之后 HEAD e2baa2c；合入时主 clone 已多出 04d8e49（Phase 7 下载跟进，Bitrise #97 364/364 已过）。三腿各在独立 clone 里做（`HAoMusic2-p9a-r123-metrics` / `p9b-logger` / `p9c-r6-profiling`），由协调人逐条验过（关键断言独立重查、机理逐行核对、测试计数、声明逐个 grep）再顺序 cherry-pick 进主 clone；B 腿与 C 腿干净合入，A 腿干净合入；三腿文件零重叠，pbxproj 无冲突（A/B/C 三腿均未新建测试文件）。不合 master，不发版，不动 GitHub Release。

**度量口径（全阶段统一）：本环境无 Mac、无 Instruments、无真机，所有度量均为代码追踪/算术估算，报告中一律写"估算"，绝不写成"实测"；真机 Instruments 实测列为待办，见 § 未验证项。**

## 适用 standing rules（动手前复述）

- **安全 patch 已拒收，不许再提、不许顺手改**：ATS 全开与三处明文 HTTP 只做现状记录，绝不改行为；任何"顺手加固"都不许留。
- **先想逻辑再动手**：每项先列检查过的上下文（播放/切歌/快进/scrub/锁屏/控制中心/动态岛/后台/单曲循环/逐曲播放次数/睡眠定时器/上报/账号切换）与同类位置核对，不只修报出来的第一处；换 Logger 时 `print(` 全仓扫一遍，不只修几处；R1–R7 改动不许改坏播放行为。
- **慢可以，全部做完是底线**：R1–R7 逐项清零，P2 也要修完再报完成；发版前全部清零，不许把真问题悄悄挪到下一版。
- **验过才算做完**：本地 swiftc -parse 查不出类型错/隔离错/可用性错，只有 Bitrise 能验；新测试文件建完必须接进 pbxproj，否则测试数好看但新测试一个没跑——以 Bitrise 日志里的测试总数为准；XCTAssert 里不许写 await；新文件里用到的每个类型必须先 grep 仓库确认真实名字/写法；协调人新写的调用必须逐个 grep 真声明再提交；纯函数标 nonisolated（连同内部调用的同类纯函数一起扫）；XCTAssertEqual 的 accuracy 重载没有可选值版本，先解包再断言。
- **度量要诚实**：模拟器/代码追踪的度量只能写"估算"，真机 Instruments 实测才能写"实测"；没真机验证过的项单独列为"待 chen 手机确认"，不许写成已验过。
- **不要发任何问题卡片或决策组件给 chen**；拿不准的选择带推荐回来问父 agent（见 § 开放选择 + 推荐）。

## 改动清单

### 新增文件（3）

| 文件 | 内容 |
|---|---|
| `docs/0.3.0/phase-9a-r123-metrics-report.md`（335 行） | A 腿完整报告：R1–R5 回归验证 + 全部度量表与核对证据 |
| `docs/0.3.0/phase-9c-r6-profiling-report.md`（188 行） | C 腿完整报告：R6 定夺、R7 记录、ATS/HTTP 现状、冷启动/滚动 profiling |
| `docs/0.3.0/phase-9-report.md`（本文件） | 阶段 9 总报告 |

### 修改文件（8）

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Features/Player/SpectrumWaveformView.swift` | A 腿：R3 缺口修复——`WaveState` 加 `Equatable`（:18）；TimelineView 间隔 decorative 0.1s、其余 30fps（:35） |
| `Sources/HAoMusic/Core/Player/AudioSpectrum.swift` | A 腿：新增 `nonisolated static func bucketBounds(...)`（:118–130，R1 共享边界数学）；`SpectrumStore.waveformBucketRanges` 改调它 |
| `Sources/HAoMusic/Features/Player/VisualizerStyle.swift` | A 腿：`waveformBuckets` 改调同一 `bucketBounds`（:129–149），两处分桶由构造一致 |
| `Tests/HAoMusicTests/AudioSpectrumUITests.swift` | A 腿：+4 测试（:118–183），无新文件，pbxproj 零改动 |
| `Sources/HAoMusic/Core/Player/CachingAudioResourceLoader.swift` | B 腿：17 处 `print(` → `Self.log.error`（category `audio-cache`） |
| `Sources/HAoMusic/Core/Storage/AudioCache.swift` | B 腿：11 处 `print(` → `Self.log`（2 `.error` + 9 `.info`，category `audio-cache`） |
| `Sources/HAoMusic/Core/Storage/PlayCountStore.swift` | B 腿：1 处 `print(` → `Self.log.error`（category `play-count`） |
| `Sources/HAoMusic/Core/Storage/PlaylistSnapshotStore.swift` | B 腿：1 处 `print(` → `Self.log.info`（category `playlist-snapshot`） |
| `Sources/HAoMusic/Core/Storage/SmartPlaylistStore.swift` | B 腿：1 处 `print(` → `Self.log.error`（category `smart-playlist`） |

### 未改动（有意）

- `KaraokeLyricLine.swift`：R6 定夺不动（见 § 决策）。
- `PlayerServiceIOS.swift`：R7 不提案；R4 守卫 Phase 8 已落地，本阶段只复核。
- `Sources/HAoMusic/Resources/Info.plist`：ATS 全开只记录，一字不改。
- `Core/Sources/Qishui/QishuiPlayback.swift`、`Core/Sources/Kugou/KugouMusicAPI.swift`、`Core/Sources/Kugou/KugouPlaybackLog.swift`：三处明文 HTTP 只记录，一字不改。
- `MusicClient.swift`、`AutoMixFeedbackLog.swift`、`PlayerService.swift`（macOS-only）、`AccountStore.swift`：0 处真 `print(`，未动（见 § 决策：42 处之辨）。

## R1–R7 逐项结论

| # | 结论 | 证据 |
|---|---|---|
| R1 直接分桶 | 通过（回归验证 + 测试缺口补齐） | live 分支确走 `waveformBucketRanges`；`waveformSnapshot` 全仓零调用方（仅定义+转发，Phase 2 保留的公开 API，不删）；边界数学抽成共享纯函数 `bucketBounds` 并补 4 个测试 |
| R2 背景模糊 | 通过（回归验证） | `applyArtwork` 每首歌首次到达 bump 一次；背景四分之一尺寸 + blur 20 + scale 4×1.24，等效半径与改前一致 |
| R3 装饰降帧 | **发现 1 处真缺口，已修** | Phase 2 只改了 `VisualizerBandFrame`；`SpectrumWaveformView` decorative 分支仍在 30fps tick，本腿改成 0.1s（live/flat 保持 30fps） |
| R4 scrub 节流 | 通过（回归验证） | `seek(to:)` 的 `!isScrubbing` 守卫还在；两处 scrub UI 先清 flag 再 seek；暂停/中断/后台/20s 检查点/单曲循环仍写盘 |
| R5 单份 1024 | 通过（回归验证） | 五处 1024 取图全在；剩余 768 仅歌单封面两处；ImageCache 不跨尺寸去重的前提逐项重核 |
| R6 wipe 帧率 | **定夺：维持 60fps，不动** | 仅当前行跑 link、门控无绕过、两处 deinit 兜底都在；压到 30fps 至多省 <1% 单核，代价是 wipe 步进翻倍 |
| R7 TaskGroup | 不提案（记录） | 每首歌一次 TaskGroup + 2 子任务；2s 睡眠任务挂起不占线程，删掉等于删掉 2 秒超时 |

## 决策

### R3 真缺口：波形视图 decorative 漏降帧（A 腿修了）

机理（协调人逐行核对过）：审计 R3 原文明确点名 `SpectrumWaveformView`，但 Phase 2 只改了 `VisualizerBandFrame`（`NowPlayingVisualizerView.swift:79`），波形视图的 TimelineView 仍以固定 `VisualizerStyle.tickInterval`（30fps）重绘——decorative 正弦分支每秒 30 次重建波形路径。修法与 band 视图同款：`waveState() == .decorative ? 0.1 : tickInterval`（`WaveState` 补 `Equatable`，与 `VisualizerDrive: Equatable` 同款）。`waveState()` 读的是与 body 相同的 observable 源（`player.isPlaying` / `spectrum.tapState` / `isLive`），状态翻转时 body 重算、TimelineView 重建、间隔跟随。flat/暂停/Reduce Motion 不受影响（flat 保持 30fps 静止帧，与 band frame 一致；Reduce Motion 走单帧静态分支）。

### R1 测试缺口：边界数学抽成共享纯函数再钉住（A 腿）

Phase 2 报告说"R1 无测试是因为 store 实例方法绕不开 singleton"。修法不是硬编假测试，而是把两处复制的边界数学抽成 `AudioSpectrum.bucketBounds`（`nonisolated static`，与同文件已有的 `nonisolated static let bandCount` 同款写法，测试调它不碰 `shared`），`waveformBucketRanges` 与 `VisualizerStyle.waveformBuckets` 都改调它——一致性由构造保证，测试再钉住这个函数本身。协调人验过等价性：两处调用点的 `buckets = min(bucketCount, count)` 与函数内的钳制一致，`perBucket` 计算相同；Python 镜像复核新旧公式 9 组参数输出逐字相同。`Features → Core` 不新增分层边（同文件已调 `AudioSpectrum.bandCount`）。

### "42 处 print("实为 31 处真 print（B 腿核实）

全仓重扫 `grep -rn "print(" Sources/ Tests/` 原始命中 42 行，但其中 11 行是 `*Fingerprint(` 标识符（`fingerprint(` / `configFingerprint(` / `snapshotFingerprint(` 含子串 `print(`），不是 print 调用。真 print 共 31 处，分布在 5 个文件；Tests/ 里 0 处；`Swift.print` / `debugPrint` / `print (` 均为 0。换完后全仓真 `print(` 为 0（naive 残留 11 行全是 fingerprint 标识符）。级别按语义：清理失败/写盘失败/直通回落 → `.error`；例行清理动作 → `.info`；无 `.debug`。写法照既有先例逐字抄（`Logger(subsystem: "sb.moe.kumone", category: ...)` + `import os.log` + `Self.log.error/info(...)`），未发明新 subsystem；文案原样保留，只换通道。凭证核查逐条重验：31 处插值无 token/cookie/密码/密钥/手机号/身份证号，审计结论"无凭证值进日志"复核成立。两点如实记录（未擅自改动）：① CachingAudioResourceLoader 693 行 `error.localizedDescription` 在个别分支会带入远端音频 URL（原 print 已有内容，审计已核对过，非凭证）；② Logger 插值在统一日志里默认按 private 处理，与全仓既有写法一致，未加 `privacy: .public`（见 § 开放选择）。

### R6 定夺：维持 60fps，不动（C 腿）

核对（协调人抽查关键项属实）：两处 `startDisplayLink`（macOS :228、iOS :349）均为 (30, 60, 60)；两处 `deinit` 兜底都在（:174、:265，B13 注释）；逐帧触发点只有 `step()`，必先过 `wipeHasMoved` 门控（1/64 alpha 步进量化），其余重绘点全是事件驱动，门控无绕过；全仓唯一调用点 `NowPlayingLyricsLayout.swift:248`，条件 `isActive && verbatim && words 非空`，同一时刻最多 1 个 link（布局切换过渡期短暂 ≤2 个）；`playing` 门在 iOS 上实际只剩 `isPlaying`（`isVisible` 恒 true）。算术估算：唱词进行中约 55–60 次重绘/秒、词间空隙 0 次、整首歌平均约 40–55 次/秒；单次重绘为一行约 10–40 字形的 Core Text 重建，不触发布局，估算不到 1% 单核。压到 30fps 至多省约 25 次/秒小重绘（<1% 单核），代价是每帧 alpha 步进翻倍、wipe 前缘更顿，ProMotion 机上仅为刷新率 1/4。审计条件"无 profiling 证据则不动"未满足（本环境无 Instruments/真机/Mac），故不动。

**对 Phase 3 报告一处说法的订正：** Phase 3 称"把上限压回 30fps 会重蹈半速覆辙"。该说法不精确：旧手工节流是 display link 之上的第二个 pacer（回调稍早到就被丢，导致 wipe 按回调计数推进才半速），而 `preferredFrameRateRange` 上限只是以 30Hz 采样绝对播放时间（`alphas` 是时间的纯函数），不会滞后、不会半速，只会步进变粗。结论仍是不动，理由改为"无证据 + 收益微小 + 观感变差"。30fps 若以后重开，回归检查点已写入 C 腿报告 §1.4（四布局逐字/逐行观感、同步性、启停）。

### R7：不提案（C 腿记录）

审计行号已漂移：`PlayerServiceIOS.swift:1813-1826` → 实际 `loadAudioTrack(from:timeout:)` 在 :1982–1996（TaskGroup 在 :1983），唯一调用点 :1676（`timeout: 2`，每安装一轨一次）。定量依据：每首歌一次 TaskGroup + 2 子任务；**2s 睡眠任务是挂起、不占线程、不占 CPU**，加载先赢时 `cancelAll()` 立即取消；删掉它等于删掉 2 秒超时。另有一处易混淆的 12 秒睡眠 Task（:1817，`waitForItemOutcome` 内，每 item-outcome 等待一个），同样挂起，已登记。

### ATS 与三处明文 HTTP：现状记录，一字不改（C 腿）

| 项 | 现状 |
|---|---|
| ATS（Info.plist:56–60） | `NSAppTransportSecurity` dict 内 `NSAllowsArbitraryLoads = true`，无例外域名、无其他 ATS 键 |
| QishuiPlayback.swift:30 | 无漂移：`http://103.236.75.83:8899/sign` |
| KugouMusicAPI.swift | **漂移至 :2784**：`legacyCommentJSON` 内 `http://m.comment.service.kugou.com/index.php`；审计的 :2742 现为同一函数内网关 POST `/mcomment/v1/cmtlist` 的调用行 |
| KugouPlaybackLog.swift:166 | 无漂移：`http://d.kugou.com\(path)` |

全仓 `http://` 扫描：Swift 内 15 行，无新增硬编码明文端点；其余 12 行全是 `http→https` 升级/前缀判断或注释；`custom-sources/`、Tests、plist、docs 无新增。另登记四处条件性明文路径（服务端下发 URL 原样使用，非硬编码端点，见 § 开放选择）：QQ `qqCDNBases`（IP 字面量 host 保留 http）、`Track.remotePlaybackURL`（非网易地址原样保留 scheme）、汽水 `profileAvatar`、QQ `parsePTUI`。

## 度量（全部是估算——代码追踪/算术，绝非 Instruments 实测）

### R1：每帧分配 96,000 B → 约 2,080 B（约 46×）

| | 改前（审计基线） | 改后 |
|---|---|---|
| 每帧分配 | 24,000 Float 快照 = **96,000 B** | bucket ranges：桶数×8 B；另有视图 `.map` 成 `[WaveformBucket]` 同尺寸一份 |
| 每帧拷贝 | 快照 memcpy 96KB，环绕时两次 | ring 内原地读，无快照拷贝 |
| 典型帧（390pt 宽 → 130 桶） | 96,000 B + 桶数组 ~1,040 B | 1,040 + 1,040 ≈ **2,080 B** |
| 每秒 @30fps | 分配约 **2.88 MB/s**，memcpy 流量最多约 5.76 MB/s | 分配约 **62 KB/s** |

注：`waveformBucketRanges` 本身仍每帧分配一次 ranges 数组（`reserveCapacity`），这是视图帧数据的正常开销，与改前 96KB 快照不在一个量级。

### R2：换歌背景重渲染 3→1 次，blur 总工作量约改前 1/48

| | 改前 | 改后 |
|---|---|---|
| 每换歌背景重渲染 | 最多 **3 次**（seeded/preview/full 各 bump 一次） | **1 次**（首次到达） |
| 每张背景 blur 像素量 | 全屏 W×H @ radius 80 | (W/4)×(H/4) = **W×H/16** @ radius 20（等效 80） |
| 每换歌 blur 总工作量（估算） | 3 × 全屏 blur | 1 × 1/16 全屏 blur ≈ 改前 **1/48** |

等效性算术：屏幕等效模糊半径 = 20 × 4.96 ≈ 99.2pt；改前 = 80 × 1.24 ≈ 99.2pt，两者相等（1.24 是两边共有的放大系数）。

### R3：decorative tick 30→10/s

| 驱动 | 改前 tick | 改后 tick |
|---|---|---|
| band 视图 decorative（spectrum/ring/minimal） | 30/s | **10/s**（Phase 2 已做，本阶段确认） |
| 波形视图 decorative | 30/s | **10/s**（本阶段补修） |
| live（全部视图） | 30/s | 30/s，不变 |
| flat / 暂停 | 30/s（静止帧） | 30/s，不变 |
| Reduce Motion | 单帧 | 单帧，不变 |

### R4：沿用 Phase 8 的表（代码追踪 + 算法模拟，非实测）

| 场景 | 改前调用/写盘 | 改后调用/写盘 |
|---|---|---|
| 20 次 scrub 中 seek（100ms 间隔） | 20 / 10 | **0 / 0** |
| 20 次 scrub 中 seek（burst） | 20 / 1 | **0 / 0** |
| 20 次 scrub 中 seek（20ms 间隔） | 20 / 3 | **0 / 0** |
| 一次真实 scrub（拖动 + 抬起） | 1 / 1 | **1 / 1（抬起那次仍写，不变）** |
| 显式 seek（歌词点、锁屏 seek） | 1 / 1 | **1 / 1（不变）** |
| 暂停 / 后台切出（scrub 中途） | 写盘 | **写盘（不变）** |

### R5：每首歌下载 2→1 次、磁盘 2→1 份、解码内存 −36%

| | 改前 | 改后 |
|---|---|---|
| 每首歌下载（网易封面） | 2 次（768 + 1024） | **1 次（1024）** |
| 磁盘文件 | 2 份 | **1 份** |
| 内存条目 | 2 条 | **1 条** |
| 解码内存（`width×height×4`） | 768²×4 + 1024²×4 = 6,553,600 B | 1024²×4 = 4,194,304 B，**−36%** |
| 锁屏全屏画质 | 1024 | 1024，不变 |

### R6：60fps 下实际重绘率（算术估算）

唱词进行中重绘率 ≈ 55–60 次/秒；词间空隙 0 次/秒；整首歌平均（唱词覆盖约 75–90% 时长）≈ 40–55 次/秒；单次重绘量级为每帧数十微秒，不到 1% 单核。

### 冷启动 / 列表滚动 profiling（代码追踪估算，非实测）

- **冷启动**：首帧路径无同步网络；同步工作只有 UserDefaults、音频会话激活（估算数十毫秒量级）、一次小 JSON 读盘解码（`restoreState()`，队列 + ≤6 recents，估算亚毫秒至数毫秒）；`IOSMainWindow.task` 与首页加载全是首帧之后的异步网络。耗时大头在异步部分。
- **列表滚动**：行不重绘于 0.2s tick——`progress` 只在移动 >0.45s 时发布且 `TrackRow` 不订阅它，`lyricsCursor` 只在行号变化时发布且只被歌词页订阅；`TrackRow` 只订阅三项窄状态（均 `removeDuplicates`）与本轨下载状态；封面经 `ImageCache` actor 解码（`CGImageSourceCreateThumbnailAtIndex` 加像素上限，**不在主线程**），内存 300 项/64MB、磁盘 500MB，in-flight 去重。滚动卡顿若存在，最可能来自封面批量到达时的主线程交付与 SwiftUI 行重建——需真机 Instruments 的 scroll-hitch 度量确认（待办）。

## 逻辑地图（改动触到的上下文）

- **R1 共享边界函数**：输出值与改前逐字相同（Python 镜像复核 9 组参数）；live 波形值不变；band 视图 live 保持 30fps。
- **R3 波形 decorative 降帧**：只改 decorative 分支的 tick 间隔；live/flat/Reduce Motion/暂停均不变；`waveState()` 与 body 同源，状态翻转时 TimelineView 重建。
- **Logger 全仓换**：只换输出通道，文案与级别语义不变；`Self.log` 在各调用点均可达（含 `Task {}`、`delegateQueue`、`defer` 内）；5 文件均无既有 `log` 标识符冲突；actor（AudioCache、PlaylistSnapshotStore）与 @MainActor 类（PlayCountStore、SmartPlaylistStore）均已核对。
- **R6/R7/ATS/HTTP**：零生产代码改动，无行为变化。
- **同类位置核对**：TrackList 行内迷你条 decorative 仍 30fps Timer（CALayer 缩放、无布局失效、仅当前播放行，见 § 开放选择）；macOS `DesktopLyrics.swift:201` 的 TimelineView 是歌词行（已是 30fps），与可视化无关；三路封面全失败时旧背景保留是 Phase 2 既有行为（见 § 开放选择）。

## 测试（新增 4，预期总数 368）

| 文件 | 新增 | 内容 |
|---|---|---|
| `Tests/HAoMusicTests/AudioSpectrumUITests.swift`（已有文件） | 4 | 分区精确覆盖、桶数截断、越界守卫、数组分桶钉在共享边界上 |

铁律遵守：全仓 `XCTAssert(... await ...)` 为 0（协调人复核：A 腿 diff 里 2 处命中全在 md 报告文件内，Swift 代码为 0）；`bucketBounds` 是 `nonisolated static` 纯函数（`AudioSpectrum` 本身是 `@MainActor` 类，测试调它不碰 `shared`）；`XCTAssertEqual` 的 accuracy 只用于已解包的 Float；无新 `static var`；无新测试文件，pbxproj 零改动——不存在"总数好看但新测试没跑"的接线风险。

### 接线（pbxproj）

无新测试文件，零改动。04d8e49 的 pbxproj 改动（DownloadTrialGuardTests 接线）已在主 clone HEAD 链内。

## 合并（协调人）

三腿提交 cherry-pick 进主 clone（`hao-music-0.3.0-deep`），基线 e2baa2c 之上已有 04d8e49（Phase 7 下载跟进）：

| 腿 | 腿分支提交 | 主 clone 提交 | 合入情况 |
|---|---|---|---|
| B（Logger） | `d199a25` | `123bd5d` | 干净合入（需先从腿 clone fetch 对象；三腿文件与 04d8e49 零重叠） |
| C（R6 profiling） | `7f0ce6e` | `856ac11` | 干净合入（唯一文件为新增报告） |
| A（R1–R5） | `5e2aa02` | `242ad0b` | 干净合入（5 文件，+444/−12，含两腿报告） |

合后复核（协调人独立做过）：

- R3 缺口在基线 e2baa2c 确实存在（波形 TimelineView 固定 30fps），修复与 band 视图同款；`bucketBounds` 等价性逐项核对（两处调用点的钳制与函数内一致）；`VisualizerStyle.swift` 注释中的 em-dash 是合法 UTF-8，非乱码（`cat -A` 核实为 U+2014）。
- 全仓 `grep "func test"` 计数 **368**（364 + 4）；全仓 `XCTAssert(... await ...)` 为 0；全仓真 `print(` 为 0（naive 残留 11 行全是 `*Fingerprint(` 标识符，已逐行看过）；`git diff --check` 干净。
- 三腿 clone（`HAoMusic2-p9a-r123-metrics` / `p9b-logger` / `p9c-r6-profiling`）保留在原地，含各腿原始提交，供追溯。
- 协调人失误记录：发给 A 腿的基线通知里误写了"C 腿工作"（复制粘贴串词）；A 腿 worker 发现后仍按原任务书正确做了 A 腿，无影响。教训：群发通知逐条核对腿名再发。

## 本地验证（已做）

- **本机无 Swift 工具链**（三腿与协调人均无 `swiftc`，`swiftc -parse` 没跑成）。本地 parse 本来就查不出类型错/隔离错/可用性错，真正的门是 Bitrise，见 § 未验证项。
- 替代验证（协调人独立做过）：
  - A 腿 R3：基线波形 TimelineView 固定 `tickInterval` 逐行看过，缺口属实；修复与 `VisualizerBandFrame` 同款写法。
  - A 腿 R1：`bucketBounds` 两处调用点的钳制与函数内一致；Python 镜像复核结论已读报告；`AudioSpectrum` 是 `@MainActor` 类，`bucketBounds` 标 `nonisolated static`，测试可调。
  - B 腿：合入后主 clone 真 `print(` = 0；5 文件 `import os.log` + `log` 声明逐个核对；多行 517 处改写合法。
  - C 腿：R6 两处 `startDisplayLink` / `deinit` 行号逐项核对属实；ATS 三行逐行核对属实；三处 HTTP 逐一核对属实（酷狗 legacy URL 漂移至 :2784 已用 grep 确认，:2777 为 `x-router` header 行）；R7 TaskGroup 在 :1983 已确认。

## 未验证项

- **Bitrise primary（下一次构建，待父 agent 触发——见下）**：预期 **368/368**（364 + 4）。重点看：4 个新测试是否真的跑了（日志里的测试总数必须等于 368）；SwiftUI 文件与平台 API 文件只在 Bitrise 编译；macOS 分支（`PlayerService.swift` 的门）iOS 构建不编译。
- **Bitrise 触发方式（协调人未完成，需父 agent 接手）**：本环境无 Bitrise CLI、无触发 token（`which bitrise` 无结果，workspace 内无 token 文件），且子 agent 不能用 live browser——协调人无法自行触发构建。触发条件：HAoMusic2 应用，primary workflow，分支 `hao-music-0.3.0-deep`（不要用 commit hash），HEAD `242ad0b` + 本报告提交。Bitrise #97（04d8e49）已于 2026-12-03 15:03 查为 364/364 全过，分支基线是绿的。
- **真机 Instruments 实测待办（需 Mac，不在本环境能力内）**：卡拉 OK wipe 的 Time Profiler + Core Animation FPS；冷启动 `DYLD_PRINT_STATISTICS` / Instruments App Launch；列表滚动 Scroll Hitch / FPS。
- **真机验证清单**（chen 手机，Phase 9）：
  1. 波形观感（R1 同值改动后应无变化；R3 波形 decorative 降到 10fps 后肉眼是否仍平滑）。
  2. 背景模糊观感（四分之一渲染 + radius 20，等效 80）与换歌时背景只闪一次（不再闪三次）。
  3. 锁屏 / 播放器 / morph / FM 封面清晰度（预期播放器略有提升，锁屏不变）与换歌后只下一次（流量侧）。
  4. R4：拖动结束抬起后最终位置落盘、锁屏 seek 存进度、scrub 中途切后台/杀进程恢复进度。
  5. 卡拉 OK wipe 真机流畅度（60Hz/120Hz 各看一眼）、冷启动体感时长、长列表滚动是否掉帧、后台切回后 wipe 与播放时间同步性。
  6. 锁屏/控制中心/动态岛上一曲/下一曲回归；点 Now Playing 不打开 app。

## 已知缺口 / 后续腿（不属于本阶段）

- **度量说明**：全部度量是代码追踪 + 算术估算，不是真机 Instruments 实测；R5 下载次数是代码证据 + Phase 8 注入式测试（StubURLProtocol 计数），不是真机流量实测。
- **汽水下载按钮仍是必败按钮**（Phase 7 遗留，目录 nil、无下载步、按钮无门控）：建议另开一腿给下载入口加门控（按 `ownPlatformDownload(for:) != .none` 或有启用自定义源决定可见性，须异步读源状态）。
- **macOS R4 对齐**：`PlayerService.swift`（macOS-only）的 `seek` 仍有无条件 `persistState`，Phase 8 已列为后续腿，本阶段未碰。
- **CarPlay repeat 门控观察**：`changeRepeatModeCommand` 直接赋值 `player.repeatMode`，绕过 FM 门控；FM 内无功能影响，未修（Phase 8 已记）。

## 开放选择 + 推荐（交父 agent 定，不发问题卡片）

1. **"42 处 print("按 31 处真 print 结算**：推荐按 31 处结算，登记表已覆盖全部 42 行 naive 命中。
2. **Logger 插值是否加 `privacy: .public`**：推荐不加（与全仓既有 Logger 写法一致，且 693 行 URL 在默认 private 下更稳妥）；如需 Console 可见性，另开一腿统一处理。
3. **C 腿 §4.2 四处条件性明文路径是否补进审计 §10.5 清单**：推荐只登记、不改、不扩清单口径（它们是服务端下发 URL 的原样使用，不是硬编码端点）。
4. **R6 的 30fps 降级是否彻底关闭**：推荐关闭（无 Instruments 证据、收益不到 1% 单核、观感变差）；以后若真机实测证明 wipe 是瓶颈，再按 C 腿报告 §1.4 的回归检查点重开。
5. **TrackList 行内迷你条 decorative 仍 30fps Timer，要不要统一降到 10fps**：推荐不动（CALayer 缩放、无布局失效、仅当前播放行、不在 R3 点名的两个文件内；降它要重建 Timer 以切换间隔，收益小）。
6. **三路封面全失败时旧背景保留，要不要清掉**：推荐不动（Phase 2 既有行为；改它须另定"无图时清背景"规则，超出本阶段范围）。
