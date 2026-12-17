# Phase 4 报告 — Audio Visualizer（音频可视化）

- 分支：`hao-music-0.2.0-deep`（HAoMusic2），基于 Phase 3 提交 `e128d65`
- 状态：**DONE — Bitrise primary #56 SUCCESS（2026-12-01 23:42，1m59s，127/127，0 失败）。**
- 规则复述：开工前已按任务书复述 8 条适用规则 + Phase 3 三条教训；无规则冲突，未就地决定任何冲突项。

## 0. 结论

- 新增 **4 种可视化模式（频谱 / 波形 / 环形 / 简约）**，全部用 AudioSpectrum 真实采样；波形走新增的采样接口（真实 PCM），**零伪造数据**。
- 新增 **4 个播放器文件 + 1 个测试文件**，改动 8 个已有文件（全是加法，0 行删除——`git diff --stat`：177 行新增，0 行删除）。
- **零行为改动（播放侧）**：Audio Tap 只装一次（PlayerServiceIOS 原有接线未动）；均衡器/解析/队列/切歌/歌词/评论/CarPlay/后台播放一律未碰。唯一动到音频线程代码的是往波形环里多一次 memcpy（见 §2）。
- 本地检查：`swiftc -parse` **10/10 通过**（9 个改动文件 + 测试文件；仅语法筛查）；磁盘审计 277 个 Swift 文件、缺失 2 个（已知 `+` 文件名误报，Phase 0–3 同款）；pbxproj 严格解析通过（667 个对象，657 + 10）。
- 默认开（`visualizerEnabled` 默认 true），开关在设置 → 外观和播放器 "…" 菜单里，关了整条 strip 消失、tick 停、CPU 停。
- 待主 agent：提交、Bitrise primary（9 个旧测试文件 + 10 个新测试），然后派 Phase 5。

## 1. 改动清单

### 1.1 新增文件（5 个）

| 文件 | 行数 | 内容 |
|---|---|---|
| `Features/Player/VisualizerStyle.swift` | 141 | `VisualizerMode`（4 模式 + 显示名 + 条带高度）+ `VisualizerDrive`（live / decorative / flat 三态）+ `WaveformBucket` + `VisualizerStyle`（tick 30fps、波形窗口 24_000 采样、镜像频段顺序、装饰正弦、波形分桶——全是纯函数，可测） |
| `Features/Player/SpectrumBarsView.swift` | 78 | `VisualizerSpectrumBarsView`（4 频段左右镜像成 8 条细圆角柱，HAo 渐变红）+ `SpectrumRingView`（4 条弧线围成圆环，随频段伸缩） |
| `Features/Player/SpectrumWaveformView.swift` | 125 | `SpectrumWaveformView`（真实采样波形：min/max 分桶 + 中点二次曲线平滑，圆润不锯齿） |
| `Features/Player/NowPlayingVisualizerView.swift` | 97 | `NowPlayingVisualizerView`（模式分发 + 双重开关守卫 + VoiceOver 隐藏）+ `SpectrumMinimalView`（一根随最响频段伸缩的细 pill）+ `VisualizerBandFrame`（三个频段视图共用的 30fps tick 驱动） |
| `Tests/HAoMusicTests/AudioSpectrumUITests.swift` | 120 | 10 个新测试（模式持久化往返、驱动数学、波形分桶——全是纯逻辑，不碰音频单例） |

### 1.2 修改的文件（8 个）

- `Core/Player/AudioSpectrum.swift`（536 → 614 行，+78）：波形采样接口。`SpectrumStore` 新增预分配波形环（48_000 采样 ≈ 1 秒）+ `waveformHead`；`process` 里 mono 块落进 `ring` 后多一次 memcpy 进波形环；`AudioSpectrum.waveformSnapshot(sampleCount:)` 主线程取最新采样；`reset()` 同时清零波形环。**Tap 安装逻辑、FFT、频段窗口、均衡器一字未动。**
- `Core/Storage/SettingsManager.swift`（+16）：`settings.visualizerEnabled`（默认 true）+ `settings.visualizerMode`（默认 `.spectrum`），键 + `@Published + didSet` + init 读值，全照 `nowPlayingMode` 的 pattern。
- `Features/Pages/SettingsView.swift`（+9）：外观区加“显示可视化”开关 + “可视化模式”选择器（关了禁用选择器）。最小条目，Phase 7 统一重分组。
- `Features/Player/NowPlayingMetadataView.swift`（+15）：`TrackMoreMenu` 加“可视化”子菜单（模式选择器 + 开关），放在“音效”之后；`TrackMoreMenu` 补 `@EnvironmentObject settings`。
- `Features/Player/NowPlayingView.swift`（+24，3 处）：可视化条带落进 classic artwork layer（iOS + macOS）与 regular `leftColumn`，都在标题与 MiniLyrics/控制台之间（见 §4）。
- `Resources/en.lproj/Localizable.strings` / `zh-Hans.lproj/Localizable.strings`（各 +7）：频谱/波形/环形/简约/可视化/显示可视化/可视化模式。
- `HAoMusic.xcodeproj/project.pbxproj`（+20 行，667 对象）：5 个新文件各加 FileReference + BuildFile + 组内引用 + Sources 段引用（Player 组 + app Sources 段各 4 个；Tests 组 + Tests Sources 段各 1 个）。

### 1.3 未碰的文件（明确）

PlayerService / PlayerServiceIOS（Tap 接线原有，未动）、PlaybackEngine、全部平台代码、缓存/下载/断点续传/本地音乐、歌词解析、评论、均衡器/音效、CarPlay、后台播放、Home/Search/Library。`bandEdges` 未改（见 §6.2）。`settings.volume` 死键未动（仍只有声明）。

## 2. 音频数据流（改动前画出，改动后未变，除了波形环）

单一事实来源仍是 **PlayerServiceIOS（AVPlayer）+ AudioSpectrum.shared + SettingsManager**。Tap 只装一次（PlayerServiceIOS:1547 `makeAudioMix`，每首歌一次；`beginPreparing` / `markUntappable` / `reset` 的调用点全是原有的）。

| 谁 | 读 | 写 | 线程 |
|---|---|---|---|
| 音频实时线程（tap `process` / macOS `ingest`） | PCM 缓冲 | 4 频段 `levels`（原有）+ 波形环（新增：每 512 采样块一次 memcpy） | 实时线程：预分配、无锁、不分配；head 单次存储推进，读者只看到旧 head 或新 head，永不看到半截块 |
| `AudioSpectrum`（@MainActor） | `store.level(at:)` / `store.waveformSnapshot` | `tapState`（@Published） | 主线程 |
| 可视化视图（30fps TimelineView tick） | `level(at:)` / `waveformSnapshot` + `tapState` + `isLive` + `player.isPlaying` | —（不写任何播放/音频状态） | 主线程；视图不在层级里时 tick 不存在，CPU 为零 |
| 设置 | `visualizerEnabled` / `visualizerMode` | 用户开关（设置页 / "…" 菜单） | 主线程，UserDefaults 持久化 |

结论：没有第二个 Tap，没有第二个播放状态，没有音频线程调 SwiftUI。波形环与 `levels` 同一套容忍度：撕裂读最多一帧旧采样。

## 3. 视觉对齐（HAo 红 + 主题变量）

- 颜色：频段柱/波形线/圆环弧/简约 pill 全用 `Theme.accent` / `Theme.accentGradient`（#EC4949）；静止基线与圆环底轨用 `.white.opacity(0.15–0.25)`——与播放器现有白色半透明 palette 一致（NowPlayingView 全篇同款），不是硬编码主题色；零紫色（grep 验证，§9）。
- 尺寸：频谱/波形条带 64pt，环形 96pt（圆环直径 ~72pt + 边距），简约 28pt。条带高度按模式取自 `VisualizerMode.height`，调用点只写 `.frame(height: settings.visualizerMode.height)`。
- 波形线条：min/max 分桶 + 中点二次曲线平滑，圆润不锯齿；填充是 accent 18% 透明度，中心线 2pt accent。
- 四主题 × 深浅色：播放器底是封面 tint 的深色背景，accent 红 + 白色半透明在深浅模式下都成立（与播放器标题/控件同款做法）；无新增硬编码颜色（§9）。

## 4. 落点决定（模式 → 布局映射）

| 播放器布局 | 可视化 | 理由 |
|---|---|---|
| classic compact（iPhone 竖屏主播放器，iOS + macOS） | 有，标题与 MiniLyrics 之间 | 主播放器，chen 一定看得到；歌词页打开时整层 artwork 连带滑走，可视化不抢歌词 |
| regular（横屏/iPad/macOS 左栏） | 有，标题与控制台之间 | 同款条带复用；上下 Spacer 吸收高度 |
| vinyl（黑胶） | 无 | 黑胶唱片本身就是视觉主体，不叠加 |
| immersive（沉浸歌词）/ landscapeImmersive（横屏沉浸） | 无 | 歌词占满屏，可视化无处放 |
| minimal（简洁） | 无 | 简洁模式就是 spare，不加东西 |

开关落点（两处，不新开按钮）：设置 → 外观（开关 + 模式选择器）与播放器 "…" 菜单（`TrackMoreMenu` 子菜单，音效之后——EQ 按钮当年也是这么进菜单的）。`MinimalTrackInfoRow` 自己的小菜单**不加**：简洁模式本就不显示可视化，那里的开关会是“拨了屏幕上什么都不变”的死控件；想开可视化先切回经典模式（设置里有）。

## 5. 可复用核查（计划点名的，逐个核实）

| 计划点名的复用候选 | 结论 |
|---|---|
| `AudioSpectrum`（真实采样） | **复用**。Tap 接线、FFT、频段窗口、均衡器共用 Tap 全是现成的；本阶段只在 `SpectrumStore` 里加了一个波形环 + 一次 memcpy，未动任何已有分析逻辑 |
| TrackList 的 `SpectrumBarsView`（行级迷你频段条） | **教义复用，实现不复用**。它是 UIKit CALayer + Timer 的行级小条，不能直接嵌进播放器；但它的 tick 教义被逐字照搬：30fps、`tapped` 须 `isLive` 才动、`untappable` → 装饰正弦（`abs(sin(elapsed * 2.4 + i * 0.9))` 同款公式）、`idle`/`preparing` → 原地不动。`VisualizerDrive` 三态就是这套教义的纯函数版 |
| `DetailArtworkBackground` / `NowPlayingArtworkStore` | 不相关（封面背景/状态，与可视化无关） |
| `bandEdges`（4 频段 → 更细） | **不改**（见 §6.2）。4 频段视觉密度有限是已知风险；改它是音频线程代码，须先评估实时安全，本阶段不擅自改 |
| `SpectrumStore` 的模式（预分配/无锁/不分配） | **照搬**。波形环、head 指针、init 分配 / deinit 释放 / reset 清零，全照 `levels`/`liveFlag` 的写法 |

## 6. 待定事项（本阶段定）

### 6.1 `SpectrumBarsView` 的 SwiftUI 视图改名 — DONE

计划点名的文件是 `SpectrumBarsView.swift`，但模块里已经有一个 UIKit `SpectrumBarsView`（TrackList 的行级迷你条，`final class SpectrumBarsView: PlatformView`，8 处引用）。同名 struct 会直接报重声明。修法：文件仍叫 `SpectrumBarsView.swift`（与计划一致），里面的 SwiftUI 视图叫 `VisualizerSpectrumBarsView`，注释写明原因。`SpectrumWaveformView` / `SpectrumRingView` / `SpectrumMinimalView` / `VisualizerMode` / `VisualizerDrive` 全仓无撞名（grep 验证）。

### 6.2 `bandEdges` 不改，4 频段密度有限 — DONE（不改，报主 agent 定）

频谱只有 4 个频段，8 条柱是同一组 4 个值左右镜像（`mirroredBandOrder = [3,2,1,0,0,1,2,3]`，注释写明“同一组值对称显示，不造新值”）。环形是 4 条弧，简约取最响频段。chen 若要更细的频谱，须改 `bandEdges`（音频线程代码）——请主 agent 定是否另开一腿评估，不要在本阶段顺手改。

### 6.3 设置条目最小化，留给 Phase 7 重分组 — DONE

设置页只加了开关 + 模式选择器（外观区，播放页模式之后），注释注明 Phase 7 统一重分组。`settings.volume` 死键仍只留声明，本阶段不动（Phase 7 定去留时一并报 chen）。

### 6.4 迷你播放器波形不做 — NOT STARTED（留后续）

Dribbble 参考里“波形融进迷你播放器”是一句设计参考，不是 Phase 4 验收项。迷你播放器条（`IOSMiniPlayerBar.swift`）空间极小，波形放进去要另设计；本阶段只做 Now Playing 页，迷你播放器列为后续候选，写进 §10。

### 6.5 短屏 + 环形模式时 MiniLyrics 会收窄 — 已知，优雅退化

classic 布局里 MiniLyrics 是 flex 项；SE（667pt 高）+ 环形模式（96pt 条带）时它可能缩到接近 0——布局不坏（无溢出、无裁剪报错），只是歌词 teaser 条暂时看不到，点一下就进全屏歌词。chen 的 iPhone Air（912pt）空间充足，不受影响。待真机/Appetize 验证。

## 7. 逐项回归检查表（逐项读代码 + 本地检查）

行为代码除波形环外全是新增；播放引擎未碰；下表“代码”列 = 接线正确的证据。真机验证全部列为待 chen 手机检查（Appetize 额度已空，本地无真机）。

| # | 项 | 代码 | 真机 |
|---|---|---|---|
| 1 | 频谱模式实时动 | `VisualizerSpectrumBarsView` 30fps TimelineView 读 `level(at:)`；`tapped + isLive + playing` 才动 | 待真机检查 |
| 2 | 波形模式是真实采样 | `waveformSnapshot` 取 `SpectrumStore` 波形环的 PCM（`process` 里每块 memcpy）；`VisualizerStyle.waveformBuckets` 只做 min/max 分桶，不编数据 | 待真机检查 |
| 3 | 环形模式 | `SpectrumRingView` 4 条弧随频段伸缩 | 待真机检查 |
| 4 | 简约模式 | `SpectrumMinimalView` pill 宽度随最响频段伸缩 | 待真机检查 |
| 5 | 不可采样显示非实时态 | `tapState == .untappable` → 装饰正弦（频段/波形同款教义），不冒充音频 | 待真机检查 |
| 6 | preparing 不闪 | `preparing` → `.flat` 原地不动（基线/细线），装饰态只在 `untappable` 出现 | 待真机检查 |
| 7 | 暂停不动 | `!player.isPlaying` → `.flat`（三处驱动同一判断） | 待真机检查 |
| 8 | 切歌不闪不断 | `beginPreparing`（iOS 换新 store / macOS `reset()`）清零波形环 + 频段；旧 Tap 写旧 store，无人读；`reset()` 同时清零波形环 | 待真机检查 |
| 9 | 开关真的停 | 关了 `NowPlayingVisualizerView` 不在层级里，TimelineView tick 不存在；设置 + "…" 菜单双入口，同一 `settings.visualizerEnabled` | 待真机检查 |
| 10 | 播放连续性 | Tap 只装一次（PlayerServiceIOS 原有接线未动）；波形环每块一次 memcpy，不分配、不加锁；无音频线程调 SwiftUI | 待真机检查 |
| 11 | CPU 下降（关可视化后） | 结构上成立（视图离场 = tick 消失）；本地无 Instruments，**未量化**，待真机/Instruments 测，不编数字 | 待 Instruments |
| 12 | 长时间播放无明显内存增长 | 波形环预分配 192KB 固定大小，不随播放增长；视图层每帧分配只有快照数组（24_000 Float，瞬时）；本地能量化的手段没有，待真机 | 待真机 |
| 13 | 编译通过 | 本地 `swiftc -parse` 10/10；真正的门是 Bitrise（主 agent 跑） | DONE（primary #56，BUILD SUCCEEDED） |
| 14 | 9 个旧测试文件通过 + 10 个新测试 | 旧测试一字未动；新测试 `AudioSpectrumUITests.swift` 10 个用例（纯逻辑）；Bitrise primary 由主 agent 跑 | DONE（primary #56：127/127，0 失败；AudioSpectrumUITests 10/10 全过；Tests 标签页显示 0 是工作流用 script 跑 xcodebuild 未导出报告，以日志为准） |
| 15 | 零紫色 | grep 全部改动文件：零命中 | DONE |
| 16 | 零新增硬编码颜色 | 新文件颜色全是 `Theme.accent` / `Theme.accentGradient` + `.white.opacity`（播放器既有 palette）；无 `Color(red:` / `.red` / `.purple` | DONE |
| 17 | 零音量 UI | grep 新文件 `volume`：零命中；`settings.volume` 仍只有声明（SettingsManager.swift:132） | DONE |
| 18 | 五个平台能力 | 未碰平台代码/登录/搜索/解析；改动只限可视化视图 + 波形环 + 两个设置键 | DONE（代码级） |
| 19 | 本地化 | 7 个新串中英各一份（en + zh-Hans 均 7 处命中） | DONE |
| 20 | Reduce Motion | 三处驱动（`VisualizerBandFrame` + 波形视图）都读 `accessibilityReduceMotion`：开时只画静态帧，不逐帧动 | 待真机检查 |
| 21 | 深浅色 | 播放器底是深色封面 tint，accent 红 + 白色半透明双模式成立；无 light-only 配色 | 待真机检查 |

## 8. 发现的问题（写代码时抓到的四个坑，均已修）

1. **普通函数的 `switch` 不能返回不同类型的 `some View`（已修）。** `SpectrumWaveformView.waveFrame` 最初是 `private func waveFrame(...) -> some View`，三个分支（flat 是 RoundedRectangle 链，live/decorative 是 ZStack）类型不同，`some View` 要求单一具体类型，编译不过（parse 查不出——又是类型错）。修法：函数标 `@ViewBuilder`，分支由 result builder 接。教训：返回 `some View` 的普通函数里有 `switch`/`if` 返回不同视图时，必须加 `@ViewBuilder`（或包进 `Group`）。
2. **`ReversedCollection` 不是 `[CGPoint]`（已修）。** `smoothedPath(through: bottom.reversed())`——`reversed()` 返回 `ReversedCollection`，不是数组，类型错。修法：`Array(bottom.reversed())`。教训同上：parse 查不出。
3. **SF Symbol 名不能凭记忆写（已修）。** "…" 菜单可视化项最初写 `waveform.badge.magnifyingglass`——不确定它存在，无效的 system image 名编译能过、运行时静默空白。修法：改 `waveform.circle`（SF Symbols 3 起就有，与“音效”的 `waveform` 区分开）。教训：新图标名先 grep 全仓确认有人用过，或只用确定的名字。
4. **pbxproj 列表手工插入缩进错了（已修）。** 写 pbx 列表追加的脚本把首个新 ID 写成 7 个 Tab、收尾 `);` 顶格——strict parse 照样通过（空白不敏感），但 diff 难看。修法：四处收尾手工改回 4 Tab 条目 + 3 Tab `);`，diff 现为纯新增（`git diff` 的 `-` 行只剩 `---` 文件头）。教训：pbx 列表追加后必须看 diff，不只看 parse。

另记：`LocalMusicStore.swift:631` 的 main actor 警告（#54 日志里那条，Swift 6 语言模式下会是错误）与本阶段无关，未碰，留待后续阶段处理。

## 9. 本地验证证据

- `swiftc -parse`（Swift 6.2 Linux）：`AudioSpectrum.swift`、`VisualizerStyle.swift`、`SpectrumBarsView.swift`、`SpectrumWaveformView.swift`、`NowPlayingVisualizerView.swift`、`SettingsManager.swift`、`SettingsView.swift`、`NowPlayingMetadataView.swift`、`NowPlayingView.swift`、`AudioSpectrumUITests.swift` —— **10/10 通过**（仅语法筛查，不是编译证明；§8 的 4 个坑有 3 个是 parse 查不出的类型错，已靠人工复查抓到）。
- 磁盘审计：`~/workspace/.tmp/disk-phase-audit.py` —— Swift 文件 277 个（273 + 4 新 app 文件；测试文件不在 Sources 统计内），缺失 2 个：`CachingAudioResourceLoader+Delegates.swift`、`SyncRecord+Presentation.swift`，均为已知 `+` 文件名误报（Phase 0–3 同款），与本阶段无关。
- pbxproj 严格解析：`pbx_strict_parse.py` —— PARSE OK，667 个对象（657 + 10）。逐项核对：5 个新 FileReference 各出现 3 次（定义 + BuildFile 引用 + 组内引用），5 个 BuildFile 各出现 2 次（定义 + Sources 段引用）；新 ID 与旧 ID 零碰撞（生成时校验过）。
- grep：紫色 0、新文件音量 0、`settings.volume` 全仓 1 处（仅声明）、存储属性 `@escaping` 0、新文件无新增硬编码颜色、新串中英各 7 处。
- 人工读过：4 个新文件全文 + 8 个改动文件的全部 diff；`VisualizerMode` / `VisualizerDrive` / `WaveformBucket` / `SpectrumRingView` / `SpectrumMinimalView` / `SpectrumWaveformView` / `NowPlayingVisualizerView` 全仓无同名（`SpectrumBarsView` 有撞名，见 §6.1，已避开）。
- 测试：10 个新用例写进 `AudioSpectrumUITests.swift`（模式往返、驱动数学、分桶包络）；本地未跑测试（无 xcodebuild，Linux 上 `AudioSpectrum` 依赖的 AVFoundation/MediaToolbox 也不存在——与 `NowPlayingRateTests` 同款 Xcode-only 情况，Bitrise 跑）。（主 agent 核对：报告初稿写 9 个，实际 `func test` 10 处，已全改成 10 / 127。）

## 10. 尚未完成的任务

| # | 任务 | 状态 |
|---|---|---|
| 1 | 主 agent 提交 + Bitrise primary（编译 + 117 旧 + 10 新 = 127 测试） | DONE：7e65042；**primary #56 SUCCESS（2026-12-01 23:42，1m59s，127/127，0 失败）** |
| 2 | 真机回归（§7 真机列：4 模式实时/非实时态、切歌、暂停、开关、Reduce Motion、深浅色） | NOT STARTED（待 chen 手机；Appetize 额度 2027-01-01 才恢复） |
| 3 | CPU / 内存量化（关可视化后 CPU 下降、长时间播放无明显内存增长） | NOT STARTED（需 Instruments / 真机，本地无手段；结构上成立，数字待测） |
| 4 | macOS 目视：regular 左栏 + classic macOS 分支的条带（Bitrise 验不到，需 Mac） | NOT STARTED（Bitrise 验不到，需 Mac） |
| 5 | 迷你播放器波形 | NOT STARTED（后续候选，见 §6.4） |
| 6 | `bandEdges` 更细频段 | NOT STARTED（需主 agent 定是否另开一腿，见 §6.2） |
| 7 | Phase 5（Library + Smart Playlist） | 已派（待协调人交回） |
| 8 | `LocalMusicStore.swift:631` main actor 警告 | NOT STARTED（与本阶段无关，#54 日志遗留，留待后续阶段） |

## 11. 需要主 agent 决定的事

1. **提交 + Bitrise**：改动 13 个路径（5 新 + 8 改），无 git 冲突点；请按每阶段单独提交的惯例提交本阶段，触发 Bitrise primary。测试总数将从 117 变为 127（10 个新用例）。
2. **默认开是否接受**：`visualizerEnabled` 默认 true——chen 一打开播放器就能看到可视化；如他觉得吵，设置 → 外观或 "…" 菜单里一键关。默认关则 feature 上线即隐身，不推荐。
3. **`bandEdges` 不改**：4 频段密度有限是已知项（8 条柱是镜像，环形 4 条弧）。如 chen 要更细频段，须另开一腿改音频线程代码并评估实时安全；本阶段不擅自改。
4. **macOS 两处渲染变化 Bitrise 验不到**：regular 左栏 + classic macOS 分支多了可视化条带，工程是纯 iOS 目标，macOS 分支从不参与 CI 编译，需 Mac 目视（与 Phase 3 的 macOS token 改动同款情况）。
5. **无其他决定项**：落点（classic + regular 有、黑胶/沉浸/简约无）、MinimalTrackInfoRow 菜单不加可视化入口、迷你播放器波形留后续，均已按任务书就地定好、证据在 §4–§6；如主 agent 不同意其中任何一项，改动都在 §1 标明了位置，可单点回退。
