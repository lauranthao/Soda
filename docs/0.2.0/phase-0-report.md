# HAo Music 0.2.0 Phase 0 — 源码审计报告

- 仓库：HAoMusic2（测试线），分支 `hao-music-0.2.0-deep`
- 基线 commit：`246f5babc07a230486d3f55d4cfbeaf184230dc6`（HAoMusic master HEAD，2026-12-01 21:59 复核 GitHub commits 页，仍为最新，无新提交）
- 审计日期：2026-12-01
- 状态标记说明：`DONE` 已完成并有证据 · `PARTIAL` 部分完成 · `BLOCKED` 被拦下（写明原因和解拦条件）· `NOT STARTED` 未开始。本报告不把计划写成已实现。

## 0. 审计方法与限制（先读这节）

- **分支/commit 核对方式**：未跑任何 git 命令（任务硬限制）。读 `.git/HEAD`（指向 `refs/heads/hao-music-0.2.0-deep`）与 `.git/refs/heads/hao-music-0.2.0-deep` 文件内容（`246f5ba…`），再用 GitHub commits 页复核 master HEAD 仍是 `246f5ba`。**工作区是否干净无法验证**——须主 agent 用 `git status` 亲自确认（状态：`BLOCKED`，解拦条件：主 agent 跑 git）。
- **执行风险检查拦下的验证**：审计中一次 `exec` 调用结果被执行风险检查标记，此后本子 agent 不得对仓库内容做任何运行/构建/测试类操作。因此以下两项**未做**，不是已通过：
  - 本地 `swiftc -parse` 抽查 — `BLOCKED`（解拦：主 agent 亲自跑，或解除标记后重派）。
  - 磁盘与工程一致性审计 `~/workspace/.tmp/disk-phase-audit.py` — `BLOCKED`（同上）。
  - 作为替代，本报告用纯文件查看做了：全部文件存在性核对、pbxproj 尾部配置段人工通读、测试 target 的 9 个文件与磁盘逐个对上。
- **主 agent 复核（2026-12-01 22:05）**：上面两项被拦的验证已由主 agent 亲自跑完，结果见 §9——`swiftc -parse` 抽查 40 个文件 0 失败；磁盘审计 267 个文件，2 个 NO_FILEREF 均为 `+` 文件名误报（见 §9），实际 0 缺失；`git status` 已确认工作区干净（仅本报告目录未追踪）；音量 grep 已确认（见 §9）。
- **策划书全文**：主 agent 收到 chen 重发的策划书全文后逐项核对，实施计划已按全文补齐遗漏（首页占位/失败/空状态与不重复请求、播放器逐项回归清单、可视化 CPU/内存验收、音乐库 8 分类与交互、SearchViewModel 定位、设置分组与危险操作突出、锁屏停止后清理、Phase 10 按 §16 十二项交付、Phase 1 交付含首页/播放器视觉初版、不复制 Apple 商标/专属素材）。本报告的 11 阶段结构、约束与设计方向与全文一致（状态：`DONE`）。
- **8 条参考链接已全部实测读完**（见 §7 设计方向）。
- **测试基线**：Bitrise primary 基线 **#50 SUCCESS，117/117 通过**（主 agent 填，见 §9）。

## 1. 基线核对 — DONE

| 项 | 结果 |
|---|---|
| 分支 | `hao-music-0.2.0-deep`（`.git/HEAD`） |
| 基线 commit | `246f5babc07a230486d3f55d4cfbeaf184230dc6`（分支 ref 文件 + GitHub master HEAD 一致） |
| GitHub master HEAD | 仍是 `246f5ba`（2026-12-01 21:59 抓 commits 页；最近一条即 build 10 提交，无新提交） |
| 工作区干净 | 未验证（见 §0，须主 agent `git status`） |
| 基线内容 | 0.1.8 build 10 代码（featured row 改法已合入，见 §8 P2 提醒） |

## 2. 工程与 Scheme — DONE

- **工程**：`HAoMusic.xcodeproj`，显式文件引用（objectVersion 56，Xcode 26 时代），`project.pbxproj` 1880 行。
- **Scheme（唯一共享 scheme）**：`HAoMusic.xcscheme`。BuildAction 编两个 target：`HAoMusic.app`（可跑/可测/可归档）+ `HAoMusicTests.xctest`（仅可测）；TestAction 在 Debug 下跑 `HAoMusicTests`；Launch/Profile/Archive 均为常规配置。**没有其他 scheme**。
- **Targets**：`HAoMusic`（app，`com.haostudio.music`）+ `HAoMusicTests`（`com.haostudio.music.tests`，`TEST_HOST` 指向 app）。
- **Bitrise（`bitrise.yml`，stack osx-xcode-26.2.x，trigger_map 为空，手动触发）**：
  - `primary`：Debug 模拟器编译（target HAoMusic）+ 单元测试（scheme HAoMusic，iPhone 17，OS=latest，`CODE_SIGNING_ALLOWED=NO`）。
  - `qa-artifacts`：模拟器 .app.zip（Appetize）+ 设备 .xctest.zip（Firebase Test Lab）。
  - `ipa`：Release 设备构建 + `package_ipa.py` 打包（Info.plist 放第 3 项，LCSign 浅层扫描要求），产物上传为 `HAoMusic-v0.1.8.zip`（IPA 改名 zip 躲 Bitrise 的 mobileprovision 检查）。**产物名仍是 v0.1.8，Phase 10 须改成 v0.2.0**。
- **部署目标**：iOS 16.0（工程级、app target、tests target 三处一致）。规格书 Phase 9 要求的 iOS 16+ 兼容即以此为准。
- **Swift**：`SWIFT_VERSION = 5.0`。`SWIFT_INCLUDE_PATHS` 含 `Core/Player/DSP` 与 `Core/ObjC`。
- **Info.plist 与 entitlements 已接线**：`INFOPLIST_FILE = Sources/HAoMusic/Resources/Info.plist`，`CODE_SIGN_ENTITLEMENTS = Sources/HAoMusic/Resources/HAoMusic.entitlements`。

## 3. 版本配置报告 — PARTIAL（四处不一致，须 Phase 10 统一）

| 事实源 | 版本 | Build | 备注 |
|---|---|---|---|
| `docs/version.json` | 0.1.8 | 2 | GitHub Pages 对外发布；`ReleaseChecker.versionInfoURL` 读它；规则要求每次 bump 同 commit 改它 |
| `Sources/HAoMusic/Resources/Info.plist`（硬编码字符串） | 0.1.8 | 10 | **实际生效的出货版本**：`ReleaseChecker.currentVersion/currentBuild` 读 `Bundle.main.infoDictionary`，即读它 |
| `project.pbxproj` 工程级（Debug/Release） | **0.1.3** | **2** | 死配置：静态 Info.plist 优先，`MARKETING_VERSION`/`CURRENT_PROJECT_VERSION` 不生效 |
| Tests target（Debug/Release） | 1.0 | 1 | 与 app 无关，但同样陈旧 |

**结论**：同一仓库存在 3 个版本号（0.1.8 / 0.1.3 / 1.0）与 3 个 build 号（2 / 10 / 1）。当前出货版本以 Info.plist 为准，是 0.1.8(10)；`docs/version.json` 的 build 2 落后于 Info.plist 的 10——按 `ReleaseChecker` 的比较逻辑，装了 build 10 的测试机永远不会被提示“更新”到 build 2（已知测试构建 quirks，Phase 10 必须一次对齐）。统一方案（Phase 10 执行）：定 pbxproj 的 `MARKETING_VERSION` + `CURRENT_PROJECT_VERSION` 为唯一事实源（0.2.0 + 新 build 号），Info.plist 字符串同步改到一致，`docs/version.json` 同步，`ipa` 产物名改 `HAoMusic-v0.2.0.zip`，最后以**实际 Archive 产物**验证版本号（不只看文件）。

## 4. 五平台基线 — DONE（盘点，未改代码）

能力总开关：`Core/Storage/MusicProvider.swift` — `enum MusicProvider: netease, qq, kugou, qishui, bodian`，当前平台存 `UserDefaults["music.provider"]`，默认网易。能力位：`supportsFavoriteChanges / supportsDownloads / supportsPlaylistRename`（**网易不可改歌单名**，其余按平台能力）。

| 平台 | 搜索 | 播放/解析 | 登录 | 首页差异 | 关键文件 |
|---|---|---|---|---|---|
| 网易云音乐 | `MusicAPI`（eapi/web）+ `PlatformMusicAPI` | `MusicAPI` + `PlatformMusicAPI`（NetEase 调用走 `MusicAPI`） | QR 扫码 + 短信（`MusicAPI.qrKey/qrCheck/loginCellphone/logout`），Cookie 由 `MusicClient` 吸收 | 推荐歌单/近期热播/分地区热门 | `Core/API/MusicAPI.swift`（1300 行）、`MusicClient.swift`、`Upstream.swift`、`NeteasePlaybackLog.swift` |
| QQ 音乐 | `QQMusicAPI` | `QQMusicAPI` + `QQMusicPlaybackCache` + `AudioQualityCheck` | `QQMusicAuth` + `QQMusicAdditionalLogin`；收藏走 `QQMusicCollectionTransport` | 推荐歌单/近期热播/新歌速递/电台（**电台需登录**） | `Core/Sources/QQ/`（9 文件） |
| 酷狗音乐 | `KugouMusicAPI` | `KugouMusicAPI` | `KugouMusicAuth` | 推荐歌单/近期热播/专属好歌/新歌速递/小众宝藏 | `Core/Sources/Kugou/`（4 文件）+ `KugouPlaybackLog/Reporter` |
| 汽水音乐 | `QishuiMusicAPI` | `QishuiPlayback` | `QishuiPassportSession` | 听歌模式 + 排行榜 + 电台；独立首页 | `Core/Sources/Qishui/`（4 文件）+ `Features/Home/QishuiHomeView.swift` |
| 波点音乐 | `BodianMusicAPI` | `BodianMusicAPI` | （见 `BodianMusicAPI`；发现页 `similarSongs` 需登录） | 发现页模块映射 `HomeDiscoverySlot.bodian(moduleType:)`：个性化歌单/偶遇心动单曲/宝藏歌单库/心动收藏相似推荐/主题歌单 | `Core/Sources/Bodian/BodianMusicAPI.swift`、`BodianCatalog.swift` |

- 首页栏目契约：`Core/API/HomeDiscovery.swift` — `HomeDiscoverySlot`（playlists/trending/newSongs/regional/radios/forYou/hiddenGems + 5 个波点专属 slot），各平台按 slot 取内容，登录门控写在 `requiresLogin(on:)`。
- 跨平台边界：`Core/API/PlatformMusicAPI.swift`（1840 行）——厂商模型转换、稳定负 ID（与网易 ID 隔离，队列/缓存/离线文件都靠它）、`platform-catalog.json` 持久化。**未移植项（无 UI 入口，故不移植）**：云端上传/删除、酷狗专属下载、单曲音质探测。
- **本地能验 vs 只能真机验**：9 个现有单元测试全是离线逻辑（见 §6），不触任何真实平台接口；五个平台的搜索/播放/登录/切歌/歌词/下载回归**只能真机验**（需真网 + 真账号），CI 无法覆盖。Phase 10 回归须列真机检查表，不能只看 CI 绿。

## 5. 文件存在矩阵 — DONE

逐个核对规格书 Phase 1–8 提到的每一个文件 + `Core/Player/AudioSpectrum.swift`。结论：**规格书点名的全部已有文件都存在，无一缺失；全部“新增”文件都不存在（符合预期，待 Phase 2–5/9 创建）**。

### 5.1 已有文件（全部存在）

| 阶段 | 文件 | 实际位置 |
|---|---|---|
| 1 | HomeView.swift / HomeCards.swift / HomeDiscoverySections.swift / HomeToplistsSection.swift / HomeViewModel.swift / HomeDiscoveryModel.swift / QishuiHomeView.swift | `Features/Home/` |
| 1 | Theme.swift / Cards.swift | `DesignSystem/` |
| 2 | NowPlayingView.swift / PlayerBar.swift / NowPlayingPresentation.swift / NowPlayingLyricsPager.swift / LyricText.swift / KaraokeLyricLine.swift | `Features/Player/` |
| 2 | IOSMiniPlayerBar.swift | `Features/` |
| 2 | DetailArtworkBackground.swift | `Features/Shared/` |
| 2 | ArtworkPalette.swift | `DesignSystem/` |
| 3 | PlayerServiceIOS.swift / PlayerService.swift | `Core/Player/`（见 5.3 架构说明） |
| 3 | SettingsManager.swift | `Core/Storage/` |
| 3 | SettingsView.swift | `Features/Pages/` |
| 3 | AudioSpectrum.swift | `Core/Player/` |
| 4 | IOSLibraryView.swift | `Features/` |
| 4 | LibraryPages.swift / CollectionsView.swift / LocalMusicView.swift / DownloadedMusicView.swift | `Features/Pages/` |
| 4 | TrackList.swift | `Features/Shared/` |
| 4 | LocalMusicStore.swift | `Core/Storage/` |
| 5 | SearchView.swift | `Features/Pages/` |
| 5 | ListSearch.swift | `Features/Shared/` |
| 5 | MusicAPI.swift / PlatformMusicAPI.swift / MusicServiceCatalog.swift | `Core/API/` |
| 6 | MusicAccountsSection.swift / AudioSourcesPage.swift / CustomSourcesSection.swift | `Features/Pages/` |
| 6 | SoundEffectsView.swift | `Features/Player/` |
| 7 | NowPlayingManager.swift / PlaybackState.swift | `Core/Player/` |
| 7 | PlaybackLifecycle.swift | `Features/Player/` |
| 7 | HAoMusicApp.swift | `App/` |
| 7 | Info.plist | `Resources/` |
| 8 | PlaybackEngine.swift | `Core/Player/Engine/` |
| 8 | TransitionPlanner.swift | `Core/Player/Analysis/`（不在 Engine/，注意路径） |
| 8 | ImageCache.swift | `Core/Storage/` |

### 5.2 新增文件（全部不存在，待创建，共 23 个）

- Phase 2（7）：NowPlayingArtworkView / NowPlayingBackdropView / NowPlayingControlsView / NowPlayingMetadataView / NowPlayingCompactLayout / NowPlayingLyricsLayout / NowPlayingQueuePresentation（均为 `.swift`，位置待 Phase 2 定）。
- Phase 4（4）：NowPlayingVisualizerView / SpectrumBarsView / SpectrumWaveformView / VisualizerStyle。
- Phase 5（5）：SmartPlaylist / SmartPlaylistStore / SmartPlaylistEvaluator / SmartPlaylistView / SmartPlaylistEditor。
- Phase 10（7 个测试）：SmartPlaylistModelTests / SmartPlaylistEvaluatorTests / SmartPlaylistStoreTests / AudioSpectrumUITests / NowPlayingMetadataTests / ImageCachePerformanceTests / LibraryRegressionTests。
- **创建前置条件**：每个新文件必须进 PBXFileReference、PBXBuildFile、PBXGroup、PBXSourcesBuildPhase（规则 11），以磁盘审计脚本核对（当前审计被拦，见 §0）。

### 5.3 规格书假设核实（逐个 grep/读文件核实，非假设）

- **AudioSpectrum 真实采样 — 属实**。`Core/Player/AudioSpectrum.swift`（536 行）：iOS 用 `MTAudioProcessingTap` 拼进 player item 的 audio mix + 512 点 FFT；macOS 用引擎输出 sink。`TapState` 4 态（idle / preparing / tapped / untappable），`isLive`、`level(at:)` 是唯一 UI 接口。**关键约束：`bandCount = 4`，只有 4 个频段**；均衡器与分析共用同一个 tap（先塑形再分析，可视化看到的是 EQ 后的声音）。波形模式没有现成数据源（ring buffer 未暴露给 UI），Phase 4 须新增采样接口，**不许用频段值伪造波形**。
- **MPNowPlayingSession + MPRemoteCommandCenter — 属实**。`Core/Player/NowPlayingManager.swift`（323 行）：iOS 16+ `MPNowPlayingSession` 绑定 AVPlayer；用 session 自己的 info/command center；激活失败 2 秒重试，失败后回落共享 center（先注销旧 center 全部命令再切换，防双重响应）。Phase 8 复用它，不另起一套。
- **PlaybackEngine — 属实，但只在 macOS 编译**。`Core/Player/Engine/PlaybackEngine.swift`。架构真相：`PlayerService.swift`（4400+ 行）是 macOS 专属（`#if os(macOS)`，双 Deck + AutoMix + stems）；iOS 用 `PlayerServiceIOS.swift`（2455 行，纯 AVPlayer，“与 AutoMix 前的文件保持一致”）。**两个文件恰好一个参与编译**，共享调用点必须两边都有或用 `#if os` 守住。`RepeatMode`/`PlaySource`/`PlayContext` 在两文件里各有一份。Phase 3/8 改播放核心前必须先画调用链（规格书要求）。
- **PlayerService 播放状态/队列/解析/切歌 — 属实，文件在**。切歌、队列、解析、失败记忆（`UnblockFailureMemoryTests` 覆盖）、`PlaybackClock`（高频进度隔离，只重绘进度条/歌词）均在 `PlayerServiceIOS.swift` 内。
- **缓存/下载/断点续传/本地音乐 — 文件全在**。`AudioCache`、`DownloadManager`、`BackgroundDownloadTransport`、`OfflineAudio*`、`LocalMusicStore`（均在 `Core/Storage/`）；`DownloadResumeTests` 覆盖断点续传。
- **歌词/评论/均衡器/音效/CarPlay/后台播放 — 文件全在**。歌词：`LyricsParser`、`LyricText`、`KaraokeLyricLine`、`NowPlayingLyricsPager`、`LyricsScrollTracking`；评论：`SongCommentsView/Content`、`NowPlayingCommentsColumn`；均衡器/音效：`SoundEffects.swift`、`SoundEffectsView`、`GraphicEqualizerDSP`（在 AudioSpectrum 的 tap 里）；CarPlay：`Core/CarPlay/`（Connector/ContentStore/TemplateFactory）+ `HAoMusicApp.swift` 的 `CarPlaySceneDelegate`；后台播放：`UIBackgroundModes = audio`（Info.plist）+ `DownloadAppDelegate` 后台会话。
- **CarPlay 旧结论已过时（重要更正）**：2026-11-30 的“根本连不上（无 SceneManifest、无 entitlements、无 carplay-audio）”在当前基线已不成立——Info.plist 已有 `CPTemplateApplicationSceneSessionRoleApplication`（`CarPlaySceneDelegate`），entitlements 已有 `com.apple.developer.carplay-audio = true` 且已接线进工程（`CODE_SIGN_ENTITLEMENTS`），`CarPlayConnector` 转发连接/断开。**代码侧接线齐全；真车连接与 TrollStore 是否认该权限仍未验**（待真机检查）。
- **Settings 存储方式 — 已确认**。`SettingsManager`：`UserDefaults`，键前缀 `settings.*`，`@Published + didSet` 写回，`init` 里读旧值给默认值；**已有迁移先例**：`showRomaji` 旧开关迁移到 `lyricsAnnotation`（有 romaji 就沿用）、`audioCacheSizeMB` 未设置时走自动。Phase 7 新设置照此模式：新键 + 默认值 + 旧值迁移。
- **可复用实现（Phase 2/4 创建新文件前先确认，别重复造）**：`Features/Shared/NowPlayingArtworkStore.swift`（封面状态，非视图）、`Features/Player/IOSPlaybackQueueView.swift`（现有队列 UI，`NowPlayingQueuePresentation` 的候选复用）、`Features/Shared/DetailArtworkBackground.swift`（现有封面取色背景，`NowPlayingBackdropView` 的候选复用）、`Features/Player/ScrubberLane`（`PlayerBar.swift` 内，进度条已有实现）。
- **音量**：`PlayerBar.swift` 已读完，全文无音量 UI，并有注释“ No volume control in the music player (chen): volume lives in the video/live players only”。`SettingsManager.Keys` 里存在 `settings.volume` 键——**键存在不等于有 UI**，须主 agent grep 确认该键有无 UI 绑定（Phase 3 验收项）。`NowPlayingView.swift` 全文未逐行读，音量最终结论以主 agent grep 为准；0.1.8 全仓扫查（267 文件）曾确认零音量 UI，可作先前证据。

## 6. 现有测试 — DONE（存在性逐个确认）

9 个文件全部存在于磁盘 **且** 全部在 pbxproj 测试 target 的 `PBXSourcesBuildPhase` 里（人工逐个对过 fileRef）：

| 文件 | 覆盖方向 |
|---|---|
| AccountSwitchTests.swift | 账号切换 |
| AudioCacheKeyTests.swift | 缓存键 |
| DownloadResumeTests.swift | 断点续传 |
| NowPlayingRateTests.swift | 播放速率/Now Playing |
| PlaybackSessionTests.swift | 播放会话 |
| SleepTimerTests.swift | 睡眠定时 |
| TestHelpers.swift | 测试辅助 |
| UnblockFailureMemoryTests.swift | 解锁失败记忆 |
| UnblockMatchTests.swift | 解锁匹配 |

**不许为通过测试而删除旧测试**（补充指令）。9 个测试全是离线逻辑测试；五平台真实接口无自动化覆盖（见 §4）。当前测试运行结果：**117/117 通过**（Bitrise primary #50，见 §9）。

## 7. 设计方向（8 条参考链接实测提炼）

- **Apple Music 首页**（newsroom 100M songs）：人工精选是核心，编辑歌单 + 艺人故事/背景上下文 + 发现引导，不只是算法列表。落到 Home：推荐歌单/编辑精选打头，每张卡有“为什么推”的上下文。
- **Apple Music 正在播放**（iPhone 用户指南，iOS 27 版）：MiniPlayer 只放当前歌曲 + 播放/暂停 + 下一首，点按打开全屏，标题左右滑切歌；Now Playing：拖进度、点艺人名进艺人/专辑/歌单、动态封面开关、收藏/更多/随机/循环（双击单曲循环）/AutoPlay/AutoMix/Crossfade/翻译发音/上一首（点按回开头、再点上一首、长按倒带）/播放暂停/下一首（长按快进）/歌词/AirPlay/队列。**冲突点**：Apple 的 Now Playing 有音量滑杆，但 **chen 铁律（2026-11-24）音乐播放器不许有音量，以 chen 为准，不抄音量**。
- **可视化**（Videobolt 模板）：音频响应频谱 + 均衡条 + 封面 + 干净播放器 UI（时间线 + 计时），多布局、频谱设置、品牌色定制。落到 Phase 4：4 种模式 + 颜色跟 HAo 红 + 可开关。
- **波形**（Dribbble Audio waves 合集）：细圆角频谱条、平滑波形线、波形融进迷你播放器、有机柔和曲线、音频响应动画。落到 Phase 4：波形线条要圆润平滑，不做尖锐锯齿。
- **HIG 总纲**：遵循苹果平台设计原则与基础概念，不凭感觉编样式。
- **Materials**：Liquid Glass 是**功能层**（tab bar/侧栏/导航）浮于内容之上，**不许用在内容层**，克制使用；regular 保可读（文字多的组件用它），clear 浮于媒体背景上（亮底加 35% 暗层）；标准材质 ultraThin/thin/regular/thick 按语义选；文字用 vibrant 颜色保对比；**按语义选材质，不按颜色选**。
- **SF Symbols**：4 渲染模式（单色/分层/调色板/多色）；9 字重与 SF 字体对齐；3 尺寸；fill/slash/封闭变体表状态（选中用 fill、不可用用 slash）；动画（出现/消失/弹跳/缩放/脉冲/变色/替换/魔法替换/摇摆/呼吸/旋转/描画）要克制、有目的；**符号不许进 app 图标/logo**。
- **Layout**：按重要性排序（上/前优先）；对齐可扫读、缩进表层级；相关项成组；渐进展开（别一次堆满）；控件与内容区分（Liquid Glass + 滚动边缘效果）；尊重安全区；**按 size class 不按设备类型布局**；支持 Dynamic Type；多设备/尺寸/语言/字号预览。
- **落到 HAo 的硬约束**：Apple Music 风格 + HAo 红 `#EC4949`（`Theme.accent`，深色 `#C92929`）；**任何地方不许紫色**；全页面视觉对齐（边距/间距/标题大小位置/安全区 inset 全 app 统一）；以最新 iOS（27.2.1）为样式参照；无启动动画；底栏玻璃保留；现有设计 token 已确认：圆角 4/6/8/12/16/20，间距 2/4/8/12/16/20/24，页标题 34 粗、区块标题 22 粗、卡片标题 headline、歌名 17 半粗、歌手 15（`Theme.swift`）。

## 8. 现有问题清单

| 级别 | 问题 | 证据 | 影响阶段 |
|---|---|---|---|
| P0 | 版本四处不一致（0.1.8/0.1.3/1.0；build 2/10/1） | §3 | Phase 10 |
| P1 | 大文件：PlayerService.swift（macOS）4400+ 行、PlayerServiceIOS.swift 2455 行、PlatformMusicAPI.swift 1840 行、MusicAPI.swift 1300 行 | 行数实测 | Phase 9 模块化须不改算法 |
| P1 | AudioSpectrum 只给 4 频段 + `level(at:)` 唯一 UI 接口；波形模式缺数据源 | §5.3 | Phase 4 |
| P1 | Phase 2 的 7 个新播放器组件与现有 `NowPlayingMode`（黑胶/经典/沉浸/简洁）+ `LandscapeNowPlayingStyle`（经典双栏/沉浸歌词）的映射未定 | SettingsManager | Phase 3（原规格 Phase 2） |
| P2 | CarPlay 代码接线齐全但真车未验；TrollStore 是否认 carplay-audio 未验 | §5.3 | Phase 8 |
| P2 | `settings.volume` 键存在，需 grep 确认无 UI 绑定 | SettingsManager | Phase 3 |
| P2 | en.lproj 706 行 vs zh-Hans 207 行（中文靠 key 回退）；新增字符串须双语补 | 行数实测 | 各阶段 |
| P2 | ipa 产物名仍是 `HAoMusic-v0.1.8.zip`；bitrise.yml 注释写 Branch: master | bitrise.yml | Phase 10 |
| P2 | 基线含 build 10 的 featured row 改法（卡片自定宽），但 chen 已叫停该腿并定 build 2 为正式版 | 2026-12-01 20:17–20:18 | Phase 2（Home）开始前须先定方向：保留 build 10 的行，还是回退到 build 2 的行 |
| P2 | 0.1.8 全仓扫查结论（零音量 UI、零 `as!`/`try!` 等）是上一个基线的，Phase 2–3 改动播放器/首页文件后须重验 | 历史记录 | Phase 2–3 |
| P3 | 五平台回归无自动化覆盖，只能真机验 | §4 | Phase 10 |
| P3 | `LXHostPreload` 里 `version: '2.0.0'` 是脚本宿主版本号，不是应用版本，留着别动 | 历史记录 | — |

## 9. 测试结果

| 项 | 状态 | 说明 |
|---|---|---|
| Bitrise primary 基线（编译 + 9 个旧测试） | DONE | primary **#50**，分支 `hao-music-0.2.0-deep`，2026-12-01 21:58 触发，2 分 00 秒，Xcode 26.2，**SUCCESS**；xcodebuild 汇总：`Executed 117 tests, with 0 failures`，`** TEST SUCCEEDED **`。注：Bitrise 的 Tests 标签页显示 “All tests (0)”（本次未导出测试报告），以日志为准，不影响基线结论 |
| 本地 `swiftc -parse` 抽查 | DONE | 主 agent 亲自跑：`Sources` 下 40 个文件抽查，0 失败（抽查非全树；全量门是 Bitrise） |
| 磁盘 vs 工程审计 | DONE | 主 agent 亲自跑：267 个 Swift 文件，2 个 NO_FILEREF——`CachingAudioResourceLoader+Delegates.swift`、`SyncRecord+Presentation.swift`，两个都是 `+` 文件名，按已知规则属误报，实际 0 缺失 |
| 工作区干净（主 agent `git status`） | DONE | 分支 `hao-music-0.2.0-deep` @ `246f5ba`；仅 `docs/0.2.0/` 未追踪（即本报告两文件），其余干净 |
| 音量 grep（主 agent） | DONE | `NowPlayingView.swift` 与 `IOSMiniPlayerBar.swift` 全文零 `volume` 匹配；`settings.volume` 键仅在 `SettingsManager.swift:130` 声明，全仓无其他引用、无 UI 绑定（死键，Phase 7 评估清理，不擅自删） |
| 9 个旧测试文件存在性 | DONE | §6，磁盘与 pbxproj 逐个对上 |
| 五平台真机回归 | NOT STARTED | Phase 10，见实施计划 |

## 10. 尚未完成的任务与需主 agent 决定的事

1. **Bitrise primary 基线结果**：已出——primary #50 SUCCESS，117/117 通过，基线绿，Phase 1 可以开（等 chen 看过审计+计划点头）。
2. **工作区干净确认**：已确认（主 agent 22:05）：仅 `docs/0.2.0/` 未追踪，其余干净。
3. **本地两项被拦验证**：已由主 agent 亲自跑完并填进 §9（swiftc 抽查 40 文件 0 失败；磁盘审计 267 文件，2 个 NO_FILEREF 均为 `+` 文件名误报）。
4. **featured row 方向**（§8 P2）：Phase 2 动 Home 前，须 chen 定——保留 build 10 的行还是回退到 build 2 的行。建议：主 agent 把审计+计划发 chen 时顺带问这一句；chen 不点头不开 Phase 2（补充指令已定：Phase 1 等 chen 看过再开始）。
5. **策划书正文**：已解决——chen 重发全文后，主 agent 逐项核对并补齐了实施计划的遗漏处（见 §0），11 阶段与策划书一致。
6. **NowPlayingView 音量最终结论**：已确认（主 agent 22:05）：`NowPlayingView.swift` 与 `IOSMiniPlayerBar.swift` 全文零音量 UI；`settings.volume` 键仅在 `SettingsManager.swift:130` 声明，全仓无其他引用、无 UI 绑定。建议：Phase 3 验收时把 grep 结果写进该阶段报告；死键去留 Phase 7 评估，先报 chen 再动。
7. **`settings.volume` 键**：同上 grep 确认有无 UI 绑定；如无绑定且无他用，Phase 7 评估是否清理（不擅自删，先报 chen）。
