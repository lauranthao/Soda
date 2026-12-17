# HAoMusic 0.3.0 — Phase 9 A 腿：R1/R2/R3 回归验证 + R4/R5 回归验证 + 前后度量（估算）

分支 `p9a-r123-metrics`，基线 `e2baa2c`（Phase 8 完成点，360 个测试）。
**不 rebase、不合 master、不发版**——合入由协调人 cherry-pick 到新 HEAD 上。
本机无 Swift 工具链（`swiftc` 不存在，与 Phase 8 三腿相同）；本地 `swiftc -parse`
没跑成，真正的门是 Bitrise（见 § 未验证项）。

**基线变化（协调人 2026-12-03 15:01 通知，已核实，不改任务范围）：**
主 clone 在我开工后多了 `04d8e49`（Phase 7 下载腿，+4 测试）与 `123bd5d`
（P9 B 腿 print→Logger）。我只读 fetch 核实过：新 HEAD `123bd5d` 的测试总数确为
**364**；`04d8e49` 与 `123bd5d` 改的文件与我腿的 4 个文件**零重叠**（见 § 合并核对），
且我腿没新建测试文件、不碰 pbxproj，cherry-pick 预期干净。
通知里写的“C 腿 / KaraokeLyricLine / R6”与我腿（A 腿，R1–R5）不符，疑似串腿——
我按原任务书继续做 A 腿，范围未变，特此说明。
**预期总数：我 clone 内 360 + 4 = 364；cherry-pick 到 `123bd5d` 后 364 + 4 = 368。**

## 适用铁律（动手前复述，逐项执行）

1. 安全 patch 已拒收，不许再提、不许顺手改：ATS 与明文 HTTP 不在腿上，本腿没碰。
2. 先想逻辑再动手：每项先列检查过的上下文（见 § 上下文清单），再列同类位置逐个核对。
3. 慢可以，全部做完是底线：R1–R5 逐项清零；本腿发现的 R3 真缺口当场修掉，不挪到下一版。
4. 验过才算做完：新测试放在已有文件 `AudioSpectrumUITests.swift`（已接 pbxproj，
   无需新接线）；`XCTAssert` 里无 await（全腿 grep 为 0）；新写的调用逐个 grep 过真声明；
   纯函数标 `nonisolated`（`bucketBounds`）；`XCTAssertEqual` 的 accuracy 只用于已解包的
   Float，不用于可选值；无新 `static var` 计数。
5. 度量要诚实：全部写“估算”（代码追踪/算术），绝不写成“实测”；无真机验证的项单列
   § 待 chen 手机确认。
6. 不发问题卡片；拿不准的选择带推荐交回（见 § 开放选择）。

## 结论总览

| 项 | 结论 |
|---|---|
| R1 直接分桶 | 通过。live 分支确已调 `waveformBucketRanges`，全仓 `waveformSnapshot` 零调用方（仅定义+转发，Phase 2 决定保留的公开 API，不删）。边界数学逐行对照一致；本腿把它抽成共享纯函数并补 4 个测试 |
| R2 背景模糊 | 通过。`applyArtwork` 每首歌第一次到达 bump 一次；背景四分之一尺寸 + blur 20 + scale 4×1.24，等效半径与改前一致（算术见 § R2） |
| R3 装饰降帧 | **发现 1 处真缺口，已修**：`VisualizerBandFrame`（Phase 2 已改）之外，`SpectrumWaveformView` 的 decorative 分支仍在 30fps tick。本腿改成 decorative 0.1s、live/flat 保持 30fps |
| R4 scrub 节流 | 通过。`seek(to:)` 的 `!isScrubbing` 守卫还在；两处 scrub UI 都是先清 flag 再 seek；暂停/中断/后台检查点仍写盘；Phase 8 的 5 个测试只做代码复核，未重跑、未改 |
| R5 单份 1024 | 通过。五处 1024 取图全在；剩余 768 仅歌单封面两处；ImageCache 不跨尺寸去重的前提仍成立（逐项重核） |

## 改动清单（本腿，4 文件，+109/−12）

| 文件 | 改动 | 行 |
|---|---|---|
| `Sources/HAoMusic/Core/Player/AudioSpectrum.swift` | 新增 `nonisolated static func bucketBounds(sampleCount:bucketCount:bucket:)`（R1 共享边界数学，纯函数、不碰 `shared`）；`SpectrumStore.waveformBucketRanges` 改调它，删本地 `perBucket` 重复计算 | :105–130、:363–378 |
| `Sources/HAoMusic/Features/Player/VisualizerStyle.swift` | `waveformBuckets` 改调同一 `bucketBounds`，两处分桶由构造一致，不再靠复制粘贴 | :129–149 |
| `Sources/HAoMusic/Features/Player/SpectrumWaveformView.swift` | R3 缺口修复：`WaveState` 加 `Equatable`；TimelineView 间隔改成 `waveState() == .decorative ? 0.1 : tickInterval` | :18、:35 |
| `Tests/HAoMusicTests/AudioSpectrumUITests.swift` | +4 测试（见 § 测试）；无新文件，pbxproj 不动 | :115–183 |

生产行为变化只有两处，且都是同值/同义改动：① 分桶边界函数共享化（输出值与改前逐字相同，
Python 镜像复核过 9 组参数）；② 波形 decorative tick 30fps→10fps（正弦漂移，10fps 足够，
与 band 视图 Phase 2 的改法一致）。其余全是回归核对，零行为变化。

## R1：直接分桶（回归验证 + 可测性修复）

**核对（通过）：**
- `SpectrumWaveformView.swift:75` live 分支调 `spectrum.waveformBucketRanges(sampleCount:
  VisualizerStyle.waveformWindowSamples, bucketCount: bucketCount)`，无 `waveformSnapshot`
  调用。全仓 grep：`waveformSnapshot` 只剩 `AudioSpectrum.swift:97`（转发）与 `:331`
  （store 实现），零调用方——保留是 Phase 2 的公开 API 决定，不删。
- 边界数学逐行对照（改前）：`waveformBuckets`（`VisualizerStyle.swift:129`）与
  `waveformBucketRanges`（`AudioSpectrum.swift:363`）的 `count = min(bucketCount, n)`、
  `perBucket = Double(n)/Double(count)`、`lo = Int(Double(b)*perBucket)`、
  `hi = min(Int(Double(b+1)*perBucket), n)`、钳制到 `-1...1`、`min` 初值 1 / `max` 初值 −1、
  空桶 `(0, 0)` 七处全一致；唯一差别是空输入的返回（`[]` vs `[]`，同义）。
- `bucketCount = max(24, min(160, Int(size.width / 3)))`（`:69`），24,000 样本下桶数恒
  ≤160，恒小于样本数，`min(bucketCount, count)` 分支恒取 bucketCount——无截断歧义。

**Phase 2 遗留的测试缺口（本腿修掉）：** 报告说“R1 无测试是因为 store 实例方法绕不开
singleton”。修法不是硬编一个假测试，而是把两处复制的边界数学抽成一个纯函数
`AudioSpectrum.bucketBounds`（`nonisolated static`，与同文件已有的
`nonisolated static let bandCount` 同款写法；测试调它不碰 `shared`），两处实现都改调它——
一致性由构造保证，测试再钉住这个函数本身。`VisualizerStyle.waveformBuckets` 调它不新增
分层边：Features→Core 是既有方向（同文件已调 `AudioSpectrum.bandCount`）。

**新增 4 个测试**（`AudioSpectrumUITests.swift:118–183`，与 Phase 2 的文件原则一致：纯函数，
不碰 singleton，不播音频）：
- `testBucketBoundsPartitionCoversSamplesExactly`：6 组参数
  `[(24000,130), (10,3), (7,7), (5,1), (1,1), (100,160)]`，逐桶断言无缝衔接
  （`lo(b) == hi(b−1)`）、首桶从 0 起、末桶恰好到 `count`、无空桶。
- `testBucketBoundsClampWhenMoreBucketsThanSamples`：(4, 8) → 4 桶各 1 样本。
- `testBucketBoundsGuards`：0 样本 / 0 桶 / 越界桶号（含 −1）→ 空范围 `(0, 0)`，不崩。
- `testWaveformBucketsFollowBucketBounds`：样本 0..<10、3 桶 → `[0,3), [3,6), [6,10)`，
  min/max 恰为 (0,2)、(3,5)、(6,9)——把数组分桶钉在共享边界上。

**复核手段：** 除 Swift 逻辑外，用 Python 镜像复核新旧两套边界公式在 9 组参数下输出逐字相同，
分区精确无缝；改动文件括号平衡在剥离字符串/注释后逐项核对无误。

### R1 度量（估算，代码追踪/算术，非 Instruments 实测）

| | 改前（审计基线） | 改后 |
|---|---|---|
| 每帧分配 | 24,000 Float 快照 = **96,000 B**（93.75 KiB） | bucket ranges：桶数×8 B；另有视图 `.map` 成 `[WaveformBucket]` 同尺寸一份 |
| 每帧拷贝 | 快照 memcpy 96KB，环绕时两次 | ring 内原地读，无快照拷贝 |
| 典型帧（390pt 宽 → 130 桶） | 96,000 B + 桶数组 ~1,040 B | 1,040 + 1,040 ≈ **2,080 B** |
| 每秒 @30fps | 分配约 **2.88 MB/s**，memcpy 流量最多约 5.76 MB/s | 分配约 **62 KB/s** |
| 节省 | — | 约 **46×**（按典型桶数；桶数 24–160 时每帧 384–2,560 B） |

注：`waveformBucketRanges` 本身仍每帧分配一次 ranges 数组（`reserveCapacity`），
这是视图帧数据的正常开销，与改前 96KB 快照不在一个量级。

## R2：背景模糊（回归验证）

**核对（通过）：**
- `NowPlayingView.swift:434–452` `applyArtwork`：`loadedArtwork.finish` + 调色板提取 +
  `lastArtworkImage` 每次到达都更新；`artworkGeneration += 1` 只在
  `displayedArtworkTrackID != player.currentTrack?.id` 时（即每首歌第一次到达）。
  seeded / preview / full 三次到达只 bump 一次；full 图失败时第三次调用不发生，
  背景留 preview，不回上一首的旧背景——与 Phase 2 报告的故意偏差一致。
- 触发：`.task(id: currentArtworkURL)`（`:225`）每首歌重跑 `loadArtwork`；无图曲目走
  `:407–419` 清空分支（`displayedArtworkTrackID = nil`），下一首首次到达仍能 bump。
  陈旧到达被 `:435` 的 `currentArtworkURL == url` 守卫挡掉，不误 bump。
- `NowPlayingBackdropView.swift:38–48`：`.frame(w/4, h/4)` → `.blur(radius: 20)` →
  `.saturation(0.92)` → `.scaleEffect(4 * 1.24)` → 外框全尺寸；`.id(imageID)` 在
  `NowPlayingView.swift:390` 以 `artworkGeneration` 驱动，动画由 `:395` 的
  `AppAnimation.quick` 驱动。Reduce Motion 时动画为 nil（`:393–395`），不闪。

**等效性算术（估算）：** 屏幕等效模糊半径 = 20 × 4.96 ≈ 99.2pt；改前 = 80 × 1.24 ≈ 99.2pt，
两者相等（1.24 是两边共有的放大系数）。渲染像素 = (w/4)×(h/4) = **1/16**；图层空间内的
blur 半径也是改前的 1/4。观感等效、成本约 1/16——像素数是主导项，故度量表按 1/16 计。

### R2 度量（估算，非实测）

| | 改前 | 改后 |
|---|---|---|
| 每换歌背景重渲染 | 最多 **3 次**（seeded/preview/full 各 bump 一次） | **1 次**（首次到达） |
| 每张背景 blur 像素量 | 全屏 W×H @ radius 80 | (W/4)×(H/4) = **W×H/16** @ radius 20（等效 80） |
| 每换歌 blur 总工作量（估算） | 3 × 全屏 blur | 1 × 1/16 全屏 blur ≈ 改前 **1/48** |

**观察（未改，见 § 开放选择 2）：** 三路全失败（seeded/preview/full 一个都没到达）时
`applyArtwork` 一次不调，旧背景保留——这是 Phase 2 既有行为，不在本腿改。

## R3：装饰降帧（回归验证 + 1 处真缺口修复）

**核对：**
- `VisualizerBandFrame`（`NowPlayingVisualizerView.swift:79`）：decorative 时 `0.1`（10fps），
  live/flat 保持 `tickInterval`（1/30）——Phase 2 已落地，本腿确认还在。spectrum /
  ring / minimal 三个模式都走这个 frame（`SpectrumBarsView.swift:14, 48`、
  `NowPlayingVisualizerView.swift:38`），三者同享。
- **缺口（本腿修掉）：** `SpectrumWaveformView.swift:29` 的 TimelineView 在 Phase 2 没动过，
  decorative 分支仍以 `tickInterval`（30fps）重绘波形路径——审计 R3 原文明确点名了
  `SpectrumWaveformView`，Phase 2 只修了 band 视图，波形视图漏了。修法与 band 视图同款：
  `:35` 改成 `waveState() == .decorative ? 0.1 : VisualizerStyle.tickInterval`
  （`WaveState` 补 `Equatable`，与 `VisualizerDrive: Equatable` 同款）。
  `waveState()` 读的是 `player.isPlaying` / `spectrum.tapState` / `isLive`——与 body 相同的
  observable 源，状态翻转时 body 重算、TimelineView 重建、间隔跟随（与 band frame 注释的
  机理相同）。
- flat / 暂停 / Reduce Motion 不受影响：flat 保持 30fps tick（与 band frame 一致，画的是静止
  发丝线）；暂停 → `waveState()` 为 flat；Reduce Motion 走 `:31` 的单帧静态分支，
  没碰 TimelineView。

### R3 度量（估算，非实测）

| 驱动 | 改前 tick | 改后 tick |
|---|---|---|
| band 视图 decorative（spectrum/ring/minimal） | 30/s | **10/s**（Phase 2 已做，本腿确认） |
| 波形视图 decorative | 30/s | **10/s**（本腿补修） |
| live（全部视图） | 30/s | 30/s，不变 |
| flat / 暂停 | 30/s（静止帧） | 30/s，不变 |
| Reduce Motion | 单帧 | 单帧，不变 |

每次 tick 的工作量不变（band：算 4 个 level + 重布条；wave：算 ≤160 个装饰桶 + 重建 path），
省的是 tick 次数本身：decorative 下每秒回调 30→10。

**同类位置核对（已查，未改）：** TrackList 行内迷你条 `SpectrumBarsView`
（`TrackList.swift:674–800`）的装饰正弦也以 30fps Timer 跑——但它是 UIKit `CALayer`
缩放（无 SwiftUI 布局失效，注释写明 profiling 约 30% 单核是 TimelineView 版的教训）、
且只在当前播放行 `animating`，不在 R3 点名的两个文件内，见 § 开放选择 1。
`DesktopLyrics.swift:201` 的 TimelineView 是歌词行的，与可视化无关，未动。
卡拉 OK wipe（R6）不在本腿范围，未动。

## R4：scrub 节流（回归验证，只复核不重跑）

**核对（通过，逐项）：**
- `PlayerServiceIOS.swift:685`：`seek(to:)` 内 `if !isScrubbing { persistState() }` 守卫还在，
  注释（:676–684）完整说明了为什么不守 `persistState()` 本体。
- 两处 scrub UI 先清 flag 再 seek：`NowPlayingControlsView.swift:609–615`
  （`player.isScrubbing = false` → `player.seek(to: dragProgress)`）、
  `PlayerBar.swift:459–465`（同款）。`onChanged` 只写本地 `dragProgress` +
  `isScrubbing = true`，拖动中不调 `seek`——与 Phase 8 报告一致。
  全仓 iOS UI 置 `isScrubbing` 的只有这两处（macOS `PlayerService.swift:490` 是 macOS
  引擎自己的 flag，本腿未动）。
- 暂停仍写盘：`pause()`（`:605–611`）无条件 `persistState()`，未动。
- 中断仍写盘：`.began` 分支（`:581`）无条件写盘，未动。
- 后台仍写盘：`checkpointPlayback()`（`:2593`）无条件写盘；调用方
  `HAoMusicApp.swift:27`、`IOSMainWindow.swift:172`、`PlaybackLifecycle.swift:11,16`
  均未动。
- 20s 检查点仍在：0.2s 观察器（`:388`）本身已有 `guard !isScrubbing`，检查点
  （`:413`）只在非 scrub 时触发，未动。
- 锁屏 seek 仍写盘：`NowPlayingManager.swift:207` 调 `player.seek(to:)`，
  `isScrubbing` 为 false，走正常写盘路径。
- 歌词点歌仍写盘：`NowPlayingLyricsLayout.swift:512, 684`、
  `NowPlayingView.swift:1674, 1697`、`Panels.swift:140` 均为显式 seek，
  `isScrubbing` 为 false。
- 单曲循环仍写盘且不重记播放次数：`handleItemEnded`（`:1050`）`repeatMode == .one` 时
  `seek(to: 0)`，`isScrubbing` 为 false，写盘；该路径不经过 `startPlaying`，
  `PlayCountStore.recordPlayed`（`:1087`，只在 `startPlaying` 内）不重记。
- 睡眠定时器：`consumeEndOfCurrentTrack` 后调 `pause()` → 写盘，未动。
- 上报配对：`begin/finishPlaybackReporting` 未动；0.2s 观察器内的
  `samplePlaybackReporting` 在 scrub 时跳过是既有行为（与进度发布同一守卫），未动。
- `persistStateCallCount` 测试 seam（`:2648–2656`）还在；Phase 8 的
  `ScrubPersistThrottleTests.swift`（5 个测试）已通读复核：断言与守卫语义一致，
  `XCTAssert` 里无 await，`@MainActor` + `defer` 恢复隔离正确——**本腿未重跑 Bitrise，
  未改该文件**。

### R4 度量（沿用 Phase 8 B 腿的表，代码追踪 + 算法模拟，非实测）

| 场景 | 改前调用/写盘 | 改后调用/写盘 |
|---|---|---|
| 20 次 scrub 中 seek（100ms 间隔） | 20 / 10 | **0 / 0** |
| 20 次 scrub 中 seek（burst） | 20 / 1 | **0 / 0** |
| 20 次 scrub 中 seek（20ms 间隔） | 20 / 3 | **0 / 0** |
| 一次真实 scrub（拖动 + 抬起） | 1 / 1 | **1 / 1（抬起那次仍写，不变）** |
| 显式 seek（歌词点、锁屏 seek） | 1 / 1 | **1 / 1（不变）** |
| 暂停 / 后台切出（scrub 中途） | 写盘 | **写盘（不变）** |

即：scrub 期间写盘清零；拖动结束与显式 seek 的写盘一次不少，杀进程进度丢失窗口没有变大。

## R5：单份 1024px 封面（回归验证）

**核对（通过）：** 当前曲目大封面五处 1024 全在——
`NowPlayingManager.swift:352`（锁屏）、`NowPlayingView.swift:404`（播放器）、
`IOSMainWindow.swift:354`（morph）、`FMView.swift:63`（FM）、
`NowPlayingArtworkStore.swift:83`（artwork store）。
`DailySongsView.swift:117` 的 1024 是每日推荐首图（非当前曲目），尺寸一致，无冲突。
剩余 768 仅 `PlaylistDetailHero.swift:436, 441` 两处——**歌单封面**，不在 R5 范围；
`ImageCache.swift:182` 的 768 只出现在 `cachedVariant` 的预览回退尺寸表里（见下），
`NowPlayingView.swift:400` 的 768 只在注释里。

**ImageCache 不跨尺寸去重的前提重核（逐项，与 Phase 8 结论一致）：**
- `resizedImageURL`（`Models.swift:540`）：网易 URL 加 `param=1024y1024`、酷狗改 path 段——
  768 与 1024 是两个不同 URL（QQ 去尺寸回原图、iOS 上 ByteDance 不改 URL，这两家不受影响）。
- 内存 key 是完整 URL 字符串（`ImageCache.swift:57`）；磁盘 key 用 `imageSourceURL`
  （`:65`），而它只在 `localImagePixelLimit != nil` 时剥 fragment
  （`Models.swift:586`），fragment 只在 `#if os(macOS)` 下才由 `resizedImageURL` 写上——
  iOS 上 `imageSourceURL == self`，磁盘 key 也是按尺寸分的。
- 网络请求直接用带尺寸的 `imageSourceURL`（`:87`）；in-flight key 是完整 URL
  （`:61` 的 `cacheKey(for: url)`），不跨尺寸合并。
- `cachedVariant`（`:176–196`）只把别尺寸的图当 preview 先显示，仍会下载精确尺寸——
  省首屏时间，不省下载次数。尺寸表里的 768 是回退候选，不是下载项。
- 锁屏 `artworkGeneration` 防幽灵逻辑（`NowPlayingManager.swift:346–351`）一行未动。

### R5 度量（估算：下载次数是代码证据 + Phase 8 注入式测试，内存是算术，非真机流量实测）

| | 改前 | 改后 |
|---|---|---|
| 每首歌下载（网易封面） | 2 次（768 + 1024） | **1 次（1024）** |
| 磁盘文件 | 2 份 | **1 份** |
| 内存条目 | 2 条 | **1 条** |
| 解码内存（`width×height×4`，`ImageCache.swift` 计费公式） | 768²×4 + 1024²×4 = 6,553,600 B | 1024²×4 = 4,194,304 B，**−36%** |
| 锁屏全屏画质 | 1024 | 1024，不变 |

## 上下文清单（每项检查过的上下文 + 结论）

| 上下文 | 检查结果 |
|---|---|
| 播放 | live 波形值不变（共享边界函数，输出逐字相同）；band 视图 live 保持 30fps |
| 切歌 | 首达 bump 逻辑与 `currentArtworkURL` 守卫防幽灵；B3 预解析、失败记忆、generation 门控未动 |
| 快进（歌词点 / 锁屏 seek） | 显式 seek，`isScrubbing` false，仍写盘 |
| scrub | 拖动中不 seek、不写盘；抬起先清 flag 再 seek，写盘一次 |
| 锁屏 | seek 写盘；封面 1024；无 15s 快进/快退命令（不变量 #7 未动） |
| 控制中心 / 动态岛 | 上一曲/下一曲走 `startPlaying` → 写盘；点 Now Playing 不打开 app 的行为未动 |
| 后台 | `checkpointPlayback` 三路调用方均未动，仍写盘 |
| 单曲循环 | `seek(to: 0)` 写盘；不重记播放次数 |
| 逐曲播放次数 | 只在 `startPlaying` 记 1 次；单曲循环、scrub、seek 均不经过 |
| 睡眠定时器 | 定时到 → `pause()` → 写盘，未动 |
| 上报 | 每首歌一个 session 的配对未动；0.2s 观察器 scrub 守卫是既有行为 |
| 账号切换 | `suspendForAccountChange` → `pause()` → 写盘；`flush()` 顺序未动 |

## 测试

新增 **4 个**，预期总数 **364**（我 clone 内：360 + 4；cherry-pick 到 `123bd5d`
后：364 + 4 = **368**）。全部在已有文件 `AudioSpectrumUITests.swift` 内，
**无新测试文件，pbxproj 零改动**——不存在“总数好看但新测试没跑”的接线风险。

| 测试 | 内容 |
|---|---|
| `testBucketBoundsPartitionCoversSamplesExactly` | 6 组参数下分区精确覆盖 `[0, count)`，无缝/无空桶 |
| `testBucketBoundsClampWhenMoreBucketsThanSamples` | (4, 8) → 4 桶各 1 样本 |
| `testBucketBoundsGuards` | 0 样本 / 0 桶 / 越界桶号 → 空范围，不崩 |
| `testWaveformBucketsFollowBucketBounds` | 10 样本 3 桶 → `[0,3), [3,6), [6,10)`，min/max 钉死 |

铁律遵守：改动文件 `XCTAssert(... await ...)` grep 为 0；`bucketBounds` 是
`nonisolated static` 纯函数（测试不碰 `shared`）；`XCTAssertEqual` 的 accuracy 只用于
已解包的 Float；无新 `static var`；新调用（`AudioSpectrum.bucketBounds`、
`AudioSpectrum.bucketBounds` 在两处生产调用）均 grep 过真声明；
`AudioSpectrum.bandCount` 的 `nonisolated static` 是同文件先例。

## 本地验证（已做）

- 本机无 Swift 工具链：`swiftc` 不存在（`which swiftc` 无结果），`swiftc -parse` 没跑成——
  与 Phase 8 三腿相同；本地 parse 本来就查不出类型错/隔离错/可用性错，真正的门是 Bitrise。
- 替代验证：Python 镜像复核新旧边界公式在 9 组参数下逐字相同、分区精确；改动文件在剥离
  字符串/注释后括号逐项平衡；`git diff --check` 干净；全仓 `grep "func test"` 计数 **364**
  （360 + 4）；改动文件 `XCTAssert(... await ...)` 为 0；新 HEAD `123bd5d` 的测试总数用
  `git grep` 核实为 **364**（只读 fetch，未 rebase、未动分支）。
- 未跑：xcodebuild / Bitrise（无 Xcode 环境）。协调人触发 Bitrise primary（分支
  `hao-music-0.3.0-deep`，不要用 commit hash），预期 **368** 个测试（364 + 本腿 4 个），
  重点看总数是否从 364 涨到 368。

## 合并核对（针对协调人 15:01 通知）

- `04d8e49` 改的文件：`MusicAPI.swift`、`MusicServiceCatalog.swift`、
  `DownloadTrialGuardTests.swift`（新）、`phase-7-download-report.md`、pbxproj。
- `123bd5d` 改的文件：`CachingAudioResourceLoader.swift`、`AudioCache.swift`、
  `PlayCountStore.swift`、`PlaylistSnapshotStore.swift`、`SmartPlaylistStore.swift`。
- 我腿改的文件：`AudioSpectrum.swift`、`VisualizerStyle.swift`、
  `SpectrumWaveformView.swift`、`AudioSpectrumUITests.swift`——**零重叠**。
  我腿不碰 pbxproj（无新测试文件），与 `04d8e49` 的 pbxproj 改动（4 行，新测试文件接线）
  也无冲突。cherry-pick 预期干净。
- 通知中“C 腿 / KaraokeLyricLine / R6”的说法与我腿不符（见文件头说明）；我按原任务书
  完成 A 腿，R6/R7 未动（审计：R6 无 profiling 证据则不动，R7 可忽略）。

## 待 chen 手机确认（不是测试项）

1. 波形在真机上的观感（R1 同值改动后应无变化；R3 波形 decorative 降到 10fps 后肉眼是否仍平滑）。
2. 背景模糊观感（R2 四分之一渲染 + radius 20，等效 80）与换歌时背景只闪一次（不再闪三次）。
3. 锁屏 / 播放器 / morph / FM 封面清晰度（预期播放器略有提升，锁屏不变）与换歌后只下一次（流量侧）。
4. R4：拖动结束抬起后最终位置落盘、锁屏 seek 存进度、scrub 中途切后台/杀进程恢复进度。
5. 锁屏 / 控制中心 / 动态岛上一曲/下一曲回归；点 Now Playing 不打开 app。

## 开放选择 + 推荐（交协调人定，不发问题卡片）

1. **TrackList 行内迷你条 decorative 仍 30fps Timer，要不要统一降到 10fps**：推荐不动——
   它是 UIKit `CALayer` 缩放（无 SwiftUI 布局失效）、只在当前播放行跑、不在 R3 点名的两个
   文件内；降它要重建 Timer 以切换间隔，收益小。如后续腿要统一，再另开一腿。
2. **三路封面全失败时旧背景保留，要不要清掉**：推荐不动——Phase 2 既有行为；改它须另定
   “无图时清背景”规则（清调色板还是留渐变），超出本腿范围。
3. **R6/R7**：不在本腿范围；R6 仍无 profiling 证据，按审计“不动”；R7 可忽略。

## 未验证项

- **Bitrise primary（下一次构建）**：预期 **368/368**（364 + 4）。重点看：4 个新测试是否真的
  跑了（日志里的测试总数必须等于 368）；SwiftUI 文件与平台 API 文件只在 Bitrise 编译；
  macOS 分支 iOS 构建不编译。
- **真机验证清单**：见 § 待 chen 手机确认（chen 手机，Phase 9 A 腿）。
