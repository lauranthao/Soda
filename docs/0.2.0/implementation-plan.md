# HAo Music 0.2.0 — 实施计划（11 阶段）

- 基线：`hao-music-0.2.0-deep` @ `246f5babc07a230486d3f55d4cfbeaf184230dc6`（HAoMusic master HEAD，2026-12-01 复核无新提交）
- 结构来源：chen 策划书 11 阶段版（Design System 单列 Phase 1）；约束沿用 10 阶段规格书（五平台、PlaybackEngine、PlayerService、测试门等）全部适用。
- 配套文档：`docs/0.2.0/phase-0-report.md`（源码审计报告；文件存在矩阵、版本配置、五平台基线、问题清单见该报告）。
- 状态标记：`DONE` / `PARTIAL` / `BLOCKED` / `NOT STARTED`。**计划不是实现**：每阶段只有编译+测试通过才标 DONE。
- 交付流程：Phase 0 交回后，主 agent 把审计+计划发 chen 看过，**Phase 1 等 chen 点头再开始**。做完发 chen 测试 IPA，测试好再合并到 HAoMusic 仓库——不许先合并、不许先发版。

## 通用规则（每阶段都适用）

1. **每阶段单独提交**；先编译，再跑相关测试，通过才进下一阶段；没通过测试的功能不许标完成。
2. **改播放核心前先分析调用链**（PlayerService / PlayerServiceIOS / PlaybackEngine / NowPlayingManager）；**改数据模型前先评估兼容性**（旧数据必须能读，新字段必须有默认值/迁移）。
3. 发现源码与本计划不一致时，**按真实代码调整方案并在阶段报告中说明，不许编造文件或函数**。
4. 新增文件必须进 PBXFileReference、PBXBuildFile、PBXGroup、PBXSourcesBuildPhase，提交前用磁盘审计脚本核对。
5. 中英文本地化都要更新（en.lproj 为全量表，zh-Hans 为补充表；新字符串两边都加）。
6. 新设置必须有默认值和旧版本迁移策略，照 `SettingsManager` 现有模式（`UserDefaults` 的 `settings.*` 键 + `init` 默认值，迁移先例：`showRomaji` → `lyricsAnnotation`）。
7. 五平台能力不削弱；不重写 PlaybackEngine；不破坏 PlayerService/PlayerServiceIOS 的状态/队列/解析/切歌；不删缓存/下载/断点续传/本地音乐；不破坏歌词/评论/均衡器/音效/CarPlay/后台播放；不用模拟数据；不假设未确认的类/方法；不照抄参考项目代码；不复制密钥；不导入 lx-music-source 的 JS 音源脚本；署名只在应用内许可页。
8. 音乐播放器只用 AVPlayer；**音乐播放器里不许有音量调节**（Apple Now Playing 参考有音量滑杆，但 chen 铁律优先，不抄）。
9. 设计：Apple Music 风格 + HAo 红 `#EC4949`；不许紫色；全页面视觉对齐；最新 iOS（27.2.1）为准；Liquid Glass 只用于功能层（tab bar/侧栏/导航），不进内容层；SF Symbols 按 HIG 用；**视觉参考图仅作设计方向，不复制 Apple 的 Logo、品牌标识或专属素材**。
10. 加什么删什么要逻辑通顺：不许孤儿控件、死胡同、通向 nowhere 的流程；每个阶段报告列出本阶段的共享代码/同类位置检查结果。
11. 测试构建只留分支；不碰 GitHub Release、不合并 master；版本号统一到 0.2.0 是 Phase 10 的事，之前只记录现状。

## Phase 0 — 源码基线审计（本计划的前提）

- 状态：**DONE**（审计完成；Bitrise primary 基线 #50 SUCCESS，117/117 通过；本地两项验证由主 agent 亲自跑完，见审计报告 §9）
- 交付物：`docs/0.2.0/phase-0-report.md`（本文件配套）、`docs/0.2.0/implementation-plan.md`（本文件）。
- 验收标准：基线 commit 核对无误；工程/scheme/版本配置/五平台基线/文件矩阵/设计方向/问题清单齐全；不能验的项写清原因和解拦条件。
- 风险：基线含 build 10 的 featured row 改法（chen 已叫停，定 build 2 为正式版）——Phase 2 前须定方向（审计报告 §8 P2）。

## Phase 1 — Design System

- 状态：**NOT STARTED**（等 chen 看过审计+计划后开始）
- 改动文件（均已确认存在）：
  - `Sources/HAoMusic/DesignSystem/Theme.swift`（设计 token：颜色/圆角/间距/字阶；HAo 红 `#EC4949` / 深色 `#C92929`；圆角 4/6/8/12/16/20；间距 2/4/8/12/16/20/24）
  - `Sources/HAoMusic/DesignSystem/Cards.swift`（卡片组件）
  - `Sources/HAoMusic/DesignSystem/Components.swift`、`ButtonStyles.swift`、`ArtworkPalette.swift`、`ShelfEdgeClip.swift`、`LayoutSizeClass.swift`（按需，只动与视觉升级直接相关的）
- 目标：Apple Music 风格的视觉基座，全 app 共用；Liquid Glass 只用于功能层；禁紫色；禁硬编码颜色（全部走 token）；全页面视觉对齐（边距/间距/标题大小位置/安全区 inset 统一）。交付：统一设计规范、可复用组件，以及首页、播放器的视觉初版（token 与组件先行，页面落地在 Phase 2/3）。
- 验收标准：编译通过；现有 9 个测试通过；逐页视觉对齐检查表（标题 34 粗、区块 22 粗、卡片 headline、歌名 17 半粗、歌手 15）无回归；grep 确认零紫色、零新增硬编码颜色；深浅色 + 跟随系统 8 种组合可读。
- 风险：Theme 改动波及全 app，一处 token 改错全页受影响——改 token 前先列出所有引用位置逐个检查。

## Phase 2 — Home

- 状态：**NOT STARTED**
- 改动文件（均已确认存在）：
  - `Features/Home/HomeView.swift`、`HomeCards.swift`、`HomeDiscoverySections.swift`、`HomeToplistsSection.swift`、`HomeViewModel.swift`、`HomeDiscoveryModel.swift`、`QishuiHomeView.swift`
- 目标：Apple Music 风格首页视觉升级；人工精选打头（编辑歌单 + 上下文）；保留现有推荐 API、平台差异（`HomeDiscoverySlot` 各平台栏目）、登录状态、失败恢复逻辑；统一标题/间距/字号与卡片圆角/封面比例；推荐歌单用大封面卡片，最近播放横向滑动，榜单统一样式；按内容是否存在展示不同状态；加入加载占位视图、网络失败与空数据状态；避免页面每次返回都重复发起相同请求；优化图片加载和滚动性能。
- 前置决策（必须先定，见审计报告 §8 P2）：featured row 保留 build 10 的改法还是回退到 build 2 的行——chen 定。
- 验收标准：编译通过；9 个旧测试通过；五平台首页栏目各自正确（网易/QQ/酷狗/汽水/波点按 `homeDiscoverySlots` 分）；登录/游客切换后推荐变化；断网/失败恢复行为不变；**内容层次清晰、滚动流畅、图片不频繁闪烁、加载失败不致整页空白、不改变首页数据来源**；真机验（Appetize 额度已空，chen 手机或 AWS Device Farm）。
- 风险：首页是改动面最大的页面之一，平台差异逻辑集中在 `HomeDiscoveryModel`/`HomeViewModel`，改 UI 时别动取数逻辑。

## Phase 3 — Player

- 状态：**NOT STARTED**
- 改动文件（均已确认存在）：
  - `Features/Player/NowPlayingView.swift`、`PlayerBar.swift`、`NowPlayingPresentation.swift`、`NowPlayingLyricsPager.swift`、`LyricText.swift`、`KaraokeLyricLine.swift`
  - `Features/IOSMiniPlayerBar.swift`
  - `Features/Shared/DetailArtworkBackground.swift`
  - `DesignSystem/ArtworkPalette.swift`
  - `Features/Shared/TrackList.swift`、`Core/Player/PlaybackState.swift`（策划书 §4.1 同列，拆分时一并核对）
- 新增文件（均不存在，创建前先确认对应功能是否已有可复用实现）：
  - `NowPlayingArtworkView.swift`、`NowPlayingBackdropView.swift`（先确认 `DetailArtworkBackground` / `NowPlayingArtworkStore` 能否复用）、`NowPlayingControlsView.swift`、`NowPlayingMetadataView.swift`、`NowPlayingCompactLayout.swift`、`NowPlayingLyricsLayout.swift`、`NowPlayingQueuePresentation.swift`（先确认 `IOSPlaybackQueueView` 能否复用）
- 前置确认：7 个新组件与现有 `NowPlayingMode`（黑胶/经典/沉浸/简洁）+ `LandscapeNowPlayingStyle`（经典双栏/沉浸歌词）的映射关系，先定映射再拆文件。
- 目标：大型播放器 UI 拆为独立组件；**禁止创建第二套播放状态管理**（状态只留在 PlayerService）。
- 验收标准：编译通过；9 个旧测试通过；播放状态/队列/切歌/解析逻辑零行为变化；**逐项回归：播放/暂停、上一首/下一首、拖动进度、播放队列、随机播放、单曲循环与列表循环、歌词显示与同步、收藏、音效与均衡器、切歌、播放失败后恢复**；歌词/评论/均衡器/切歌不闪（留住上张封面）不变；**grep 确认零音量 UI 新增**（`NowPlayingView.swift` + `IOSMiniPlayerBar.swift` 全文 grep，`settings.volume` 键绑定一并确认）；真机验切歌/锁屏/控制中心。
- 风险：`PlayerServiceIOS.swift` 2455 行、`NowPlayingView.swift` 是大文件，拆分只动结构不动算法；逐词 wipe 保留，逐字卡拉 OK 已砍（TextRenderer 全家 iOS 18+），不许再凭记忆写 iOS 18 API。

## Phase 4 — Audio Visualizer

- 状态：**NOT STARTED**
- 复用（已确认存在）：`Core/Player/AudioSpectrum.swift`（真实采样：iOS `MTAudioProcessingTap` + 512 点 FFT；`TapState` 4 态；`level(at:)` + `isLive`）。
- 改动文件（均已确认存在）：`Core/Player/PlayerServiceIOS.swift`、`Core/Player/PlayerService.swift`（仅确有必要时）、`Core/Storage/SettingsManager.swift`、`Features/Pages/SettingsView.swift`、`Features/Player/NowPlayingView.swift`。
- 新增文件（均不存在）：`NowPlayingVisualizerView.swift`、`SpectrumBarsView.swift`、`SpectrumWaveformView.swift`、`VisualizerStyle.swift`。
- 目标：频谱 / 波形 / 环形 / 简约 4 种模式；必须用 AudioSpectrum 真实采样；禁止重复安装 Audio Tap；禁止在音频实时线程调用 SwiftUI；禁止可视化影响播放连续性；不可采样的音源正确显示非实时状态（`TapState.untappable` → 装饰态，`preparing` → 保持不动不闪）。
- **硬约束（审计发现）**：AudioSpectrum 只给 **4 个频段**；波形模式没有现成数据源（ring buffer 未暴露）——须新增采样数据接口，**不许用频段值伪造波形**；新增接口须走音频线程安全设计（预分配、无锁、不分配），照 `SpectrumStore` 的模式。
- 验收标准：编译通过；9 个旧测试通过；4 种模式真机验（可采样音源实时动、不可采样显示非实时态、切歌不闪不断）；性能：可视化开关前后播放连续性无变化，**关闭可视化后 CPU 占用下降，长时间播放无明显内存增长**；新增 `AudioSpectrumUITests.swift`（Phase 10 一并交付，此处先写用例骨架或留待 Phase 10，阶段报告写明）。
- 风险：频段只有 4 个，频谱视觉密度有限——如 chen 要更细频段，须改 AudioSpectrum 的 `bandEdges`（音频线程代码，改前评估实时安全）。

## Phase 5 — Library + Smart Playlist

- 状态：**NOT STARTED**
- 改动文件（均已确认存在）：
  - `Features/IOSLibraryView.swift`、`Features/Pages/LibraryPages.swift`、`CollectionsView.swift`、`LocalMusicView.swift`、`DownloadedMusicView.swift`、`Features/Shared/TrackList.swift`、`Core/Storage/LocalMusicStore.swift`、`Core/Models/Track.swift`
- 音乐库目标（策划书 §6）：分类清晰——歌曲/专辑/歌手/歌单/本地音乐/已下载/最近播放/智能歌单，**具体入口按现有功能实际情况安排，不得显示没有实现的入口**；支持排序、筛选、列表与网格展示（适用页面）、多选与批量操作（现有架构可支持时）、删除与移除时二次确认；统一歌曲列表样式与封面缺失占位图；本地歌曲与在线歌曲明确区分。
- 新增文件（均不存在）：`SmartPlaylist.swift`、`SmartPlaylistStore.swift`、`SmartPlaylistEvaluator.swift`、`SmartPlaylistView.swift`、`SmartPlaylistEditor.swift`。
- 目标：智能歌单第一版采用**本地数据模式**；规则：歌曲名称、歌手、专辑、添加时间、歌曲时长、最近播放、播放次数（仅用真实可取得的数据）；支持 AND/OR 条件、保存、编辑、删除、动态匹配。
- 约束：**不得假设五个平台支持相同的远程智能歌单接口**；不得修改或删除现有云端普通歌单；新数据模型须兼容旧数据（旧歌单/收藏/下载记录不受影响；新字段有默认值/迁移）。
- 验收标准：编译通过；9 个旧测试通过；**音乐库：本地歌曲正确读取、已下载音乐正常播放、列表刷新无重复数据、删除不误删本地音频文件、歌曲详情与播放入口正常、页面切换不丢关键状态**；智能歌单：规则全覆盖单元测试（`SmartPlaylistModelTests` / `SmartPlaylistEvaluatorTests` / `SmartPlaylistStoreTests`，Phase 10 交付，此处随功能同提交）；旧数据（现有收藏/歌单/下载）回归无变化；AND/OR 边界（空规则、无匹配、全匹配）有测试；**新建规则保存后关闭应用重开仍在，修改规则后匹配结果正确更新，空结果有明确提示**。
- 风险：播放次数/最近播放的数据来源须先核实真实可取得的字段，不许凭空假设字段存在；动态匹配的刷新时机（Phase 7 的刷新配置联动）。

## Phase 6 — Search

- 状态：**NOT STARTED**
- 改动文件（均已确认存在）：
  - `Features/Pages/SearchView.swift`、`Features/Shared/ListSearch.swift`、`Core/API/MusicAPI.swift`、`Core/API/PlatformMusicAPI.swift`、`Core/API/MusicServiceCatalog.swift`
- 目标：优化搜索界面、搜索建议、历史、并发、请求取消、错误恢复。
- 前置确认：先定位 `SearchViewModel` 的实际定义位置（策划书 §8.1 要求），再动手。
- 约束：**必须保留五个平台现有搜索能力和平台能力判断**（`MusicProvider` 能力位 + `PlatformMusicAPI` 边界）；搜索首结果 ~1 秒的标准不变；取消链完整（切平台/退页/重搜不留孤儿请求）。
- 验收标准：编译通过；9 个旧测试通过；五平台搜索真机验（各平台结果、去重、网易+QQ 优先顺序不变）；取消/重搜/断网恢复行为有测试或真机用例；历史记录不丢。
- 风险：并发与取消是既有坑（搜索逐路出结果已做过一轮优化），改动前先读现有取消链再动手。

## Phase 7 — Settings

- 状态：**NOT STARTED**
- 改动文件（均已确认存在）：
  - `Features/Pages/SettingsView.swift`、`MusicAccountsSection.swift`、`AudioSourcesPage.swift`、`CustomSourcesSection.swift`、`Features/Player/SoundEffectsView.swift`、`Core/Storage/SettingsManager.swift`、`DesignSystem/Theme.swift`
- 新增设置：可视化开关、可视化模式、可视化位置、智能歌单排序、智能歌单刷新配置。
- 页面结构（策划书 §9.2/§9.3）：按播放设置、外观设置、音乐来源、存储设置、关于分组；统一分组、标题/副标题、开关/选择器/按钮样式；危险操作单独突出；不要把所有设置塞在一个长页面里而没有层次。
- 约束：兼容旧设置数据；新设置照 `SettingsManager` 模式（`settings.*` 键 + 默认值 + 迁移）；中英文本地化都更新；`settings.volume` 键的去留本阶段评估（先 grep 确认绑定，不擅自删）。
- 验收标准：编译通过；9 个旧测试通过；旧设置升级后全部保留（逐项对照 `SettingsManager.init` 默认值表）；新设置开关立即生效；深浅色 + 跟随系统可读。
- 风险：设置项增多后页面信息架构——按逻辑分组，不许孤儿设置（加什么删什么逻辑通顺）。

## Phase 8 — Lock Screen

- 状态：**NOT STARTED**
- 复用（已确认存在）：`Core/Player/NowPlayingManager.swift`（`MPNowPlayingSession` + `MPRemoteCommandCenter`，含激活失败回落共享 center）。
- 改动文件（均已确认存在）：
  - `Core/Player/NowPlayingManager.swift`、`PlayerServiceIOS.swift`、`PlaybackState.swift`
  - `Features/Player/PlaybackLifecycle.swift`
  - `App/HAoMusicApp.swift`、`Resources/Info.plist`
- 目标：完善歌曲元数据、封面更新、进度同步、播放/暂停、上下首、远程进度拖动、Session 激活失败后的恢复、命令注册和释放；播放结束或停止后正确清理锁屏信息。Info.plist 实际路径为 `Sources/HAoMusic/Resources/Info.plist`（策划书 §10.1 写的 `Resources/Info.plist` 为简称）。
- 约束：**不得混用两套系统 Now Playing 管理 API**（只走 `NowPlayingManager` 的 session/center，不另起 `MPRemoteCommandCenter.shared()` 的第二套）；CarPlay 接线已齐（审计报告 §5.3），本阶段不重做 CarPlay，只保证锁屏改动不破坏 CarPlay。
- 验收标准：编译通过；9 个旧测试 + `NowPlayingRateTests` 通过；**真机验**：锁屏元数据/封面/进度、控制中心、动态岛、耳机线控/蓝牙耳机媒体按键/远程拖动、切歌后封面更新、别的 app 抢占后恢复；激活失败回落有日志/可观测行为。
- 风险：锁屏行为依赖系统与签名身份（重签包可能无法激活 session，代码已有回落逻辑）；模拟器验不准，必须真机。

## Phase 9 — Performance

- 状态：**NOT STARTED**
- 重点文件（均已确认存在）：
  - `Core/Player/Engine/PlaybackEngine.swift`（macOS）、`Core/Player/PlayerService.swift`、`Core/Player/PlayerServiceIOS.swift`、`Core/Player/Analysis/TransitionPlanner.swift`、`Core/Storage/ImageCache.swift`、`Features/Shared/TrackList.swift`、`Features/Home/HomeView.swift`、`Features/Pages/SearchView.swift`
- 目标：**先测量，再优化**。SwiftUI 不必要重绘、图片重复解码、图片缓存内存、网络请求取消、大文件模块化、音频线程实时安全、后台任务生命周期。
- 约束：**不要为了拆分文件改变原有算法行为**；大文件（PlayerService 4400+ 行等）模块化只动结构；音频线程代码（AudioSpectrum tap、DSP）保持预分配/无锁/不分配。
- 验收标准：编译通过；9 个旧测试通过；有测量数据（改前/改后对比，进 Phase 10 性能对比报告）；**每项指标必须记录设备、系统版本、测试场景和实际结果，不得只写“性能已优化”**；工程目标：首页主要内容加载后流畅、搜索输入反馈即时、常规动画 60 FPS、长列表滚动不掉帧、播放不卡顿、连续播放 1 小时无明显内存持续增长、图片加载不阻塞主线程；`ImageCachePerformanceTests.swift`（Phase 10 交付）；播放连续性、切歌、滚动帧率真机验无回归。
- 风险：性能优化最容易引入行为变化——每项优化单独提交、单独测，不批量改。

## Phase 10 — 最终验收发布

- 状态：**NOT STARTED**
- 保留全部 9 个旧测试（不许删）；新增测试（均不存在，Phase 4/5/9 随功能写，本阶段收齐）：
  - `SmartPlaylistModelTests.swift`、`SmartPlaylistEvaluatorTests.swift`、`SmartPlaylistStoreTests.swift`、`AudioSpectrumUITests.swift`、`NowPlayingMetadataTests.swift`、`ImageCachePerformanceTests.swift`、`LibraryRegressionTests.swift`
- 验收清单：
  1. 五平台专项回归（登录、搜索、播放、歌词、下载、切歌、锁屏）——**真机**逐项打勾，写五平台回归报告。
  2. iOS 16 及以上兼容性检查（部署目标 16.0；`MPNowPlayingSession` 需 16+；TextRenderer 类 iOS 18+ API 不许出现）。
  3. **版本统一为 0.2.0**：`MARKETING_VERSION` + `CURRENT_PROJECT_VERSION`、`Info.plist` 字符串、`docs/version.json`、`ipa` 产物名（`HAoMusic-v0.2.0.zip`）、README——五处一致，并以**实际 Archive 产物**验证最终版本号。
  4. 性能对比报告（Phase 9 测量数据）。
  5. 新功能使用说明（Audio Visualizer 4 模式、Smart Playlist 规则、锁屏增强）。
  6. 0.2.0 IPA（测试用）；最终 Git 提交在开发分支。
  7. 发 chen 测试 IPA；**测试好再合并到 HAoMusic 仓库，不许先合并、不许先发版**。
- 最终交付按策划书 §16 的 12 项清单逐项交付（源码改动清单、每个改动文件的说明、新增文件清单、修改文件清单、已修复 Bug 清单、新增功能说明、页面视觉升级说明、测试结果、五个平台兼容性测试结果、性能测试数据、构建结果、未完成事项和已知问题），每项标 DONE / PARTIAL / BLOCKED / NOT STARTED。
- 风险：真机回归依赖 chen 的手机与时间；Appetize 免费额度 2027-01-01 才重置，AWS Device Farm 待激活后重试——回归计划须以 chen 手机为主。
