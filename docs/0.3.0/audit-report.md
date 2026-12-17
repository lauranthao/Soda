# HAoMusic 0.3.0 深度升级 — Phase 0 源码审计报告

> **审计范围（基线）**
> - 仓库：HAoMusic2（测试线仓库，`~/workspace/deploy/HAoMusic2`）
> - 分支：`hao-music-0.3.0-deep`
> - 基准提交：`b8af13b`（"官网渲染图换成真实截图…"，即 HAoMusic master 0.1.8 build 3）
> - 审计期间分支纯度自查：`git log` HEAD = b8af13b，下方 1888a4d、5ba8710；`git status --porcelain` 干净（审计开始时）；未混入其他分支代码。审计结束时对比见 §15。
> - 审计方式：**只读静态审计**。未改任何业务代码，未跑构建，未跑测试，未在真机/模拟器上复现任何问题。本报告所有 Bug / 性能项凡未实际复现的，一律标注 **疑似 / 待验证**，绝不写成已确认。
> - 任务书：0.3.0 "Ultimate Experience Upgrade"（Deep 改造，Apple Music 风格 + HAo 品牌，目标 0.3.0，Phases 0–10）。任务书未附视觉参考图，只有 apple.com/apple-music 与 Apple iPhone 用户指南两个链接；本报告不假设任何图片内容。
> - 审计日期：2026-12-03。审计员：Phase 0 协调人 + 4 名只读审计员（UI/设计系统、存储/网络/缓存/下载、五平台能力矩阵、播放器/播放引擎）。

---

## 0. 执行摘要

- **项目规模**：301 个 Swift 文件，110,947 行（Sources 107,903 行 / Tests 3,044 行）；377 个文件。10 个任务书点名文件全部存在（见 §1.3）。
- **版本一致性**：基本一致（0.1.8 build 3）——Info.plist、docs/version.json、pbxproj（MARKETING_VERSION ×4 / CURRENT_PROJECT_VERSION ×4）、README 第 66 行一致；**唯一不一致：README 第 6 行徽章仍写 `version-0.2.0`**（0.2.0 测试线残留）。
- **功能盘点结论**：五平台核心能力（登录/搜索/播放/歌词/歌单）静态上全部存在；但"接口存在"与"完整功能可用"是两档——下载、评论写入、搜索建议、最近播放、会话过期处理在多平台上只有接口或部分能力（见 §7 矩阵）。
- **最值得注意的三项发现**：
  1. **P1 疑似：跨平台 id 可能落入网易接口**（`PlayerServiceIOS.swift:1196`）——QQ/酷狗/汽水/波点曲目在自有解析失败后会走 `MusicAPI.preferredSongURL(ids: [track.id])`，可能静默失败或解析成另一首同 id 的歌；同仓 `QueuePrefetcher.swift:236-244` 已明确防了这一点，播放解析器没防。
  2. **iOS 播放器没有 crossfade**（`PlayerServiceIOS.swift` 中 "crossfade" 出现 0 次；`engine.actionAtItemEnd = .pause`）。自动切歌是硬切，下一首 URL 在当前曲目结束之后才开始解析——慢网下曲间有可感知的空隙。Crossfade / AutoMix / 双卡座只存在于 macOS 的 `PlaybackEngine`（`Core/Player/Engine/` 全是 macOS-only）。
  3. **"4 套主题"在 HAoMusic 里不存在**。应用内外观只有自动/浅色/深色（`SettingsManager.swift:33`）；4 主题体系是商店网站的。任务书若指 4 套应用内主题，那是**新功能**，不是缺口，需 chen 定夺。
- **P0**：无已确认项；P0 级均为"疑似/待验证"或观察项（见 §13）。
- **不做的事**：本报告不改业务代码；安全加固 patch（`~/workspace/user/files/HAoMusic-fixes.patch`）chen 已拒收，不应用、不重提，只记录现状（ATS 全开、三处明文 HTTP 请求，见 §10）；音乐播放器不加音量控制（铁律，见 §14）。

---

## 1. 项目结构

### 1.1 规模（实测命令与结果）

| 指标 | 结果 | 命令 |
|---|---|---|
| Sources Swift 文件 | 283 | `find Sources -name '*.swift' \| wc -l` |
| Sources 代码行数 | 107,903 | `find Sources -name '*.swift' -exec cat {} + \| wc -l` |
| 全部 Swift 文件（含 Tests） | 301 | `find . -name '*.swift' \| wc -l` |
| Tests 代码行数 | 3,044 | （301 文件总计 110,947 − Sources 107,903） |
| 仓库文件总数 | 377 | |

### 1.2 顶层目录

```
HAoMusic2/
├── HAoMusic.xcodeproj/        # Xcode 工程（pbxproj 1979 行，323 个 PBXFileReference）
├── Sources/HAoMusic/          # App 源码（283 个 Swift 文件）
│   ├── App/                   # 入口 HAoMusicApp.swift
│   ├── Core/                  # API / Player / Storage / Sync / CarPlay / ...
│   ├── DesignSystem/          # Theme.swift, Components.swift 等（10 文件，2,173 行）
│   ├── Features/              # Home / Player / Pages / Detail / Shared / ...
│   └── Resources/             # Info.plist, entitlements, 本地化 strings
├── Tests/HAoMusicTests/       # 18 个测试文件，204 个测试函数（见 §11）
├── ThirdPartyNotices/         # 第三方声明（打进包内许可页解析显示）
├── custom-sources/            # LX 自定义音源脚本
├── docs/                      # docs/0.2.0/ 审计与回归文档；docs/0.3.0/ 本报告
├── bitrise.yml                # primary / qa-artifacts / ipa 三个 workflow
└── package_ipa.py             # IPA 打包脚本
```

磁盘审计（`~/workspace/.tmp/disk-phase-audit.py`，以仓库 + pbxproj 为参数）：283 个 Sources Swift 文件全部有 pbxproj 引用，0 缺失；2 个 NO_FILEREF 是已知 `+` 文件名误报（`CachingAudioResourceLoader+Delegates.swift`、`SyncRecord+Presentation.swift`），非真实缺失。

### 1.3 任务书点名的 10 个文件 — 全部存在

| 文件 | 行数 | 状态 |
|---|---|---|
| DesignSystem/Theme.swift | 329 | 存在 |
| DesignSystem/Components.swift | 727 | 存在 |
| Features/Home/HomeView.swift | 585 | 存在 |
| Features/Home/HomeViewModel.swift | 481 | 存在 |
| Features/Player/NowPlayingView.swift | 1,679 | 存在 |
| Features/Pages/SearchView.swift | 942 | 存在 |
| Core/Player/PlayerServiceIOS.swift | 2,454 | 存在 |
| Core/API/PlatformMusicAPI.swift | 1,839 | 存在 |
| Core/Storage/ImageCache.swift | 350 | 存在 |
| Core/Storage/AccountStore.swift | 525 | 存在 |

### 1.4 Xcode 工程配置

- 部署目标 iOS 16.0；SWIFT_VERSION 5.0；Bundle ID `com.haostudio.music`（测试 `com.haostudio.music.tests`）。
- 单一共享 scheme `HAoMusic.xcscheme`；Info.plist + entitlements 已接线，唯一 entitlement 为 `com.apple.developer.carplay-audio`。
- bitrise.yml：primary / qa-artifacts / ipa 三个 workflow，stack `osx-xcode-26.2.x`。**ipa 产物名仍是 `HAoMusic-v0.1.8.zip`**，发 0.3.0 时必须改成 `HAoMusic-v0.3.0.zip`。
- 后台音频：`UIBackgroundModes: audio`（`Sources/HAoMusic/Resources/Info.plist:80-83`）。
- **平台修正（影响整份报告）**：`Core/Player/PlayerService.swift`（4,446 行）及 `Core/Player/Engine/` 下全部文件均为 **macOS-only**（整文件 `#if os(macOS)` 包裹；`PlaybackEngine.swift:1` → `:5661`）。iOS 播放器是 `Core/Player/PlayerServiceIOS.swift`（2,454 行，单 `AVPlayer`）。共享 UI 调用的 `PlayerService` 方法必须在两个文件里都存在（`PlayerService.swift:1-8` 头注释有说明）。

### 1.5 版本 / Build 一致性检查

| 位置 | 值 | 状态 |
|---|---|---|
| Info.plist（CFBundleShortVersionString / CFBundleVersion） | 0.1.8 / 3 | ✅ |
| docs/version.json | 0.1.8 / 3 | ✅ |
| pbxproj MARKETING_VERSION ×4 | 0.1.8 | ✅ |
| pbxproj CURRENT_PROJECT_VERSION ×4 | 3 | ✅ |
| README 第 66 行 "当前版本：0.1.8 build 3" | 0.1.8 build 3 | ✅ |
| **README 第 6 行徽章 `version-0.2.0`** | **0.2.0** | ❌ **不一致（0.2.0 测试线残留）** |

**结论：版本基本一致，唯一不一致是 README 徽章。** 0.2.0 报告里的版本分裂问题（P0）已解决。
**0.3.0 升版触点（获批后才动）**：Info.plist（0.1.8→0.3.0，build 3→1）、pbxproj MARKETING_VERSION ×4 + CURRENT_PROJECT_VERSION ×4、docs/version.json、bitrise.yml ipa 产物名、README 徽章 + 当前版本行 + changelog 条目、docs/index.html 版本/下载链接（发版时）。ReleaseChecker 从 `https://lauranthao.github.io/HAoMusic/version.json` 读版本，失败时回落 GitHub releases API。

---

## 2. 功能盘点（按区域 × 已实现 / 部分实现 / 未实现 / 存在问题）

> 分类标准：**已实现** = 方法 + 分发器 + 调用链静态存在；**部分实现** = 接口存在但调用链不完整、被门控、或只覆盖部分平台/场景；**未实现** = 无方法或无调用；**存在问题** = 实现存在但有疑似缺陷（详见 §4）。所有"已实现"均为静态结论，**待真机验证**。

### 2.1 首页（Home）

| 功能 | 状态 | 证据 |
|---|---|---|
| 推荐歌单 / 雷达歌单 / 排行榜（竖排榜单行，前三首预览）/ 新碟上架 / 推荐歌手（方案 C） | 已实现 | HomeView.swift / HomeViewModel.swift；顺序按方案 C |
| 每平台独立首页栏目（homeDiscoverySlots 分流） | 已实现 | 五平台各走自己的栏目；无跨平台混填（见 §7） |
| 精选卡片行 | 未实现（已删除） | chen 2026-12-02 决定删除，0.1.8 已删；勿恢复 |
| 首页问候语下昵称 | 未实现（已删） | 按规则不显示 |
| 最近播放实时更新 | 已实现 | 播歌/切歌后实时更新；点歌不再顶到列表最上面（0.1.8 已修"乱跳"） |
| 首页加载骨架屏 | 已实现 | Home 有骨架；Daily/Search 仍是裸 spinner（见 §6 P2） |
| 首页 1800 秒重载保护 | 已实现 | HomeViewModel 状态机 idle/loading/loaded/error + 1800s guard |
| 大标题页面去小标题（7 处） | 已实现 | 0.1.8 已做；但 `HomeToplistsSection.swift:233` 的 TrendingSongsView 仍有未设门 `.navigationTitle("近期热播")`（见 §6 P1） |

### 2.2 播放器（Player）

| 功能 | 状态 | 证据 |
|---|---|---|
| 播放 / 暂停 / 上一首 / 下一首 / 进度条 / 队列 | 已实现 | PlayerServiceIOS.swift（§9 调用图） |
| 4 种播放器布局 vinyl / classic / immersive / minimal | 已实现 | iOS compact 布局四种全可达（NowPlayingView.swift:597-616）；默认 immersive（SettingsManager.swift:534）；macOS compact 只处理 vinyl、其余默认 classic（设计如此） |
| 两种横屏样式 classic / immersive | 已实现 | NowPlayingView.swift:104-114 |
| 随机 / 循环模式 | 已实现 | FM 下上一首/随机/循环均 early-return（设计如此） |
| 音频可视化 4 种模式（spectrum/waveform/ring/minimal），默认开 | 已实现 | VisualizerStyle.swift:6-40；NowPlayingVisualizerView.swift:13-26 全分支可达；默认 `visualizerEnabled = true`（SettingsManager.swift:537）；仍为 4 频段 |
| 锁屏第 N 首 / 共 M 首 | 已实现 | NowPlayingManager.swift |
| 睡眠定时器（15/30/45/60/90 分钟） | 已实现 | SleepTimer.swift；截止时间持久化到 UserDefaults，进程死亡后可恢复 |
| 播放队列页（跳播/删除/上移） | 已实现 | IOSPlaybackQueueView.swift；但 FM upcoming 行点按疑似静默无操作（§4 B5） |
| 歌词在封面后（点封面出歌词，点空白回封面，点行跳转） | 已实现 | 见 §2.3 |
| 音量调节 | **未实现（铁律禁止）** | 无音量 UI；`PlayerServiceIOS.swift:148-152` 的 `volume` 属性存在但 iOS 无任何 UI 绑定；macOS 快捷键路径除外（§4 B8、§14） |
| Crossfade / 无缝切歌 | **未实现** | iOS 无 crossfade（0 次出现）；自动切歌硬切，下一首 URL 在当前曲目结束后才解析（§4 B3） |
| 播放器壁纸 | 未实现（已决定不要） | 播放器里不要壁纸；壁纸只做背景层 |
| 逐字卡拉 OK（TextRenderer） | 未实现（已砍掉） | 0.2.0 试验失败三轮后删除；回落原生逐词 wipe；以后想做须先拿真 iOS 18 SDK 声明逐项核对 |

### 2.3 歌词（Lyrics）

| 功能 | 状态 | 证据 |
|---|---|---|
| 歌词显示 / 行跟随（0.2s 提前量，单行回退保持） | 已实现 | LyricsCursor（PlayerServiceIOS.swift:600-610） |
| 卡拉 OK 逐词 wipe（单行，CADisplayLink 30–60fps） | 已实现 | KaraokeLyricLine.swift；仅当前行跑 display link |
| 点歌词行跳转 | 已实现 | |
| 离线歌词预取 | **存在问题** | QueuePrefetcher.keepPlaybackData + OfflineMetadataStore.fetchDisplayData 对任意曲目都调只支持网易的 `MusicAPI.lyric`（首行 `requireNetease`，MusicAPI.swift:1044）；非网易曲目抛错后被 `try?` 吞掉，离线预取里歌词静默缺失；在线歌词不受影响（§7 另述） |
| 歌词翻译（酷狗） | 未实现 | 0.2.0 遗留待办 |

### 2.4 音乐库（Library）

| 功能 | 状态 | 证据 |
|---|---|---|
| 本地音乐导入（iCloud 文件先下载完再拷，最长 90 秒） | 已实现 | 2026-11-30 重开后重建，build 13+ 已发 |
| 本地音乐格式（AVFoundation 原生：mp3/m4a/aac/m4b/mp4/flac/wav/aiff/caf/amr） | 已实现 | 不另接解码器（ape/ogg/opus/wma/dsf/dff 永不做） |
| 下载管理（后台会话、断点续传、2 并发、计量网络 1 并发） | 已实现 | 后台会话 `sb.moe.kumone.offline-downloads.v1`；见 §10 |
| 智能歌单（本地数据模式） | 已实现 | SmartPlaylistEvaluator/Model/Store；**但逐曲播放次数存储不存在**（SmartPlaylist.swift:13-19 注释明确拒绝；只有 6 个字段）——与 0.2.0 implementation-plan Phase 5 的文字矛盾，以代码为准 |
| 收藏 / 我喜欢 | 部分实现 | 网易 A；QQ 被门控（仅 App 扫码登录可写，cookie 导入登录永远不可写）；酷狗经"我喜欢"歌单；汽水/波点 A（见 §7） |
| 私人漫游 / 心动模式（本地版） | 已实现 | 本地种子（本地喜欢 + 最近播放），无登录 |
| 删除语义三分 | 已实现 | 歌单删除 = 服务器 + 快照；下载页删除 = 下载文件；本地音乐删除 = 导入文件；智能歌单删除 = 仅规则（已确认分离） |
| 歌单 / 专辑 / 艺人详情页 | 已实现 | |

### 2.5 搜索（Search）

| 功能 | 状态 | 证据 |
|---|---|---|
| 合并搜索（网易 + QQ 并行、去重；QQ 5 秒超时） | 已实现 | SearchViewModel（SearchView.swift:65） |
| 搜索建议 | 部分实现 | 网易 A、QQ A；酷狗/汽水/波点 B——UI 明确返回空（SearchView.swift:298-332），不伪造 |
| 搜索页热门搜索 + 分类筛选芯片 | 已实现 | （Movie 2.0 的是另一 app；Music 搜索页有热门搜索与筛选） |
| 无限滚动 | 已实现 | |
| 搜索首结果 ~1 秒 | 存在问题（待验证） | 性能目标，未实测；见 §5 |

### 2.6 设置（Settings）

| 功能 | 状态 | 证据 |
|---|---|---|
| 外观：自动 / 浅色 / 深色 | 已实现 | SettingsManager.swift:33；**无 4 套主题**（见 §0、§14） |
| 强调色自定义（默认红 EC4949，破坏性操作固定红） | 已实现 | 预设红/橙/绿/蓝/粉，无紫色 |
| 壁纸（设置 → 壁纸，选图存 Documents/wallpapers，只做 background 层） | 已实现 | 不动 mini/底栏布局；播放器里无壁纸 |
| 关于页（Coda AboutSections 结构 + 现有更新器） | 已实现 | 真机渲染待 chen 手机确认（历史遗留） |
| 应用内开源许可与致谢页 | 已实现 | ThirdPartyNotices/README.md 打进包解析成组显示；仅应用内提 Kumone/Coda，公开文本不提 |
| 底栏选中色调色板 | 已实现 | |
| 播放内核选择器 | 部分实现 | **仅视频/直播有效；音乐永远 AVPlayer，不跟选择器**（铁律） |
| 音质选择（Master/Hi-Res/无损 FLAC/320k/128k，默认 hires） | 已实现 | 目标档位决定尝试顺序，绝不拖延可播 URL；只有真实全长 Master URL 才算 Master |
| `settings.volume` 死键 | 存在问题 | SettingsManager.swift:134 仍在，零引用、无 UI 绑定；chen 未决定删还是留（§14） |

### 2.7 五个平台（总览；明细见 §7）

| 平台 | 总体 | 备注 |
|---|---|---|
| 网易云 | 已实现（最完整） | 登录/搜索/播放/歌词/歌单/榜单/最近/评论读全 A；评论写只有点赞（B）；下载 A |
| QQ 音乐 | 部分实现 | 核心全 A；下载 B（无官方端点，经 vkey 临时资源）；评论写 C；收藏写被门控；会话过期自动续期 A（唯一） |
| 酷狗音乐 | 部分实现 | 核心全 A；下载 B（目录有名无方法，未移植）；搜索建议 B；评论写 C |
| 汽水音乐 | 部分实现 | 核心全 A；下载 C；评论写 C；会话过期 B |
| 波点音乐 | 部分实现 | 核心全 A；下载 C；评论写 C；最近播放时间戳为合成值（`now - offset` 秒，PlatformMusicAPI.swift:1498-1505） |

---

## 3. 重复 / 重叠功能

> 原则：只报告"在哪里、为什么重复、是否值得合并"；不为减少文件数而重构；审计不删除任何代码。

| # | 重复内容 | 位置 | 为什么重复 | 是否值得合并 |
|---|---|---|---|---|
| D-1 | `CoverCard`（0 调用点）vs `CoverCardBody`（14 调用点） | DesignSystem/Cards.swift:5 | 旧封装残留，调用已全部迁移到 `CoverCardBody` | **删前者，不合并**（死代码，见 §13 P2） |
| D-2 | 两个登录 sheet 各写了一份完全相同的 208×208 二维码白底 tile | LoginSheet.swift（两处） | 两处登录流程各自复制 | **值得合并**（抽公共组件；P2） |
| D-3 | `ChipButtonStyle` 一对、骨架屏、错误/空白态拆分 | 多处 | 有意的变体拆分 | **不合并**（有意设计，留着） |
| D-4 | `QueuePrefetcher.completedTrackIDs` 疑似只写不读 | QueuePrefetcher.swift:41、:91、:168 | 记账残留 | 待验证：grep 无读者则删（§4 B12） |
| D-5 | 锁屏封面 1024px 与播放器封面 768px 各下一份 | NowPlayingManager.swift:343 vs NowPlayingView.swift | 两处各自取图 | 待验证 ImageCache 是否跨尺寸去重；若不去重则合为一份（§5 R5） |
| D-6 | 直接 material（绕过 `compatGlass`）共 6 处 | LoginSheet.swift:198、IOSPlaybackQueueView.swift:55、TrackList.swift:343、PlaybackHandoffBanner.swift:79、IOSLibraryView.swift:68、SidebarView.swift:203、IOSMiniPlayerBar.swift:183（仅 legacy） | 各处自行写 material，未走统一样式 | 值得统一走 `compatGlass`（P2） |
| D-7 | 跨平台回退链（播放/下载经网易兜底） | PlayerServiceIOS.swift:1255-1257、:1278-1281；MusicAPI.swift:873-935 | 注释称是设计行为 | **需裁决**：与"各平台只用自己真实数据"的铁律有张力（§14） |
| D-8 | macOS `PlayerService.swift` 与 iOS `PlayerServiceIOS.swift` 双份播放器实现 | Core/Player/ | 双平台架构（macOS 双卡座引擎 vs iOS 单 AVPlayer） | 不合并（架构使然；但共享 UI 调用的方法须两边同名，见 §1.4） |

---

## 4. 已知 Bug（仅代码阅读；未复现的一律"疑似 / 待验证"）

> 严重度：P0 = 崩溃/丢数据类；P1 = 用户会命中的错误行为；P2 = 轻微/卫生/边界。**本节无任何已确认 Bug。**

| # | 严重度 | 问题 | 复现条件（未验证） | 影响范围 | 相关文件 | 建议修复 |
|---|---|---|---|---|---|---|
| B1 | **P1** | 跨平台曲目 id 可能落入网易接口，静默失败或播错歌 | QQ vkey 无 URL 且无拒绝，或酷狗/汽水/波点自有 `songURLs` 无结果 | 播放（四平台非网易曲目） | PlayerServiceIOS.swift:1148-1196（QQ 分支 :1148-1167，平台分支 :1168-1190，网易调用 :1196）；对照 QueuePrefetcher.swift:236-244（已有防护） | 在 `resolveAndLoad` 的 `preferredSongURL` 调用前，若曲目带非网易平台身份（`qqMid` 非空，或 `platformSong?.source != .netease` 且无网易 id）则跳过网易分支，走解锁链 / `handleUnplayable`；照抄 `QueuePrefetcher.resolveSongURL` 已有的 guard |
| B2 | P2 | `isPlaying` 在音频出现前就置 true | 慢网下点歌 | mini 播放器与控制条显示暂停图标但无声（妆容错位）；锁屏一致（rate 0 发布） | PlayerServiceIOS.swift:976-1063；IOSMiniPlayerBar.swift；NowPlayingControlsView.swift | 如需修：在 `startPlaying` 引入独立 `isResolving` 发布标志，mini/控制条据此渲染 spinner；不动锁屏 rate-0 路径（需 chen 定） |
| B3 | P2 | 曲间空隙：下一首 URL 在当前曲目结束后才解析 | 慢网 + 下一首未缓存，连续播放 | 曲间可感知停顿 | PlayerServiceIOS.swift:939、:895、:1064；QueuePrefetcher 只填字节缓存，不预解析 URL | 在 `advanceToNext` 加预解析（当前曲目最后 ~10s 解析下一首候选 URL，结束时才安装；保留 `resolveGeneration` 保护）；**不要加 crossfade**（macOS 专属，另立项） |
| B4 | P2 | `qishuiFeedState` 强制解包 ×2 | 目前安全（同同步 `@MainActor` 作用域内先判空，`!` 在 `await` 前求值）；未来编辑在检查与使用间插入 `await` 即崩 | FM 汽水场景 | PlayerServiceIOS.swift:846、:875（`fmAdvance` :836） | 两处改 `if let feedState = qishuiFeedState` 绑定后传参 |
| B5 | P2 | FM upcoming 行点按疑似静默无操作 | 点 FM 队列页的 upcoming 行 | FM 队列页 | PlayerServiceIOS.swift:700-713、:715-726（`.fm` 直接 return）；IOSPlaybackQueueView.swift 待核对 | 先核对队列页是否把 FM 行渲染成可点；若是，改为不可点或路由到 `fmAdvance` |
| B6 | P2 | `SleepTimer.schedule` 非正数输入触发 precondition 崩溃 | 目前不可达（唯一调用方只传 15/30/45/60/90） | 未来调用方 | SleepTimer.swift:113；SleepTimerMenu.swift:21 | `precondition` 改 `guard minutes > 0 else { return }` |
| B7 | P2 | 黑胶滑动用不可取消的延迟闭包；快速双滑可能落脏状态 | 220ms 内连滑两次 | 黑胶布局 | VinylTurntableView.swift:105、:118（`asyncAfter` +0.22s）；:75-80（`Task.sleep(320ms)` 同样不可取消） | 把待重置存为可取消 `Task<Void, Never>`（同 NowPlayingView.swift `lyricsRecenterTask` 模式），下次滑动/切歌时取消 |
| B8 | P2（观察，非缺陷） | iOS 音乐播放器无音量 UI（合规），但 `volume` 属性活着 + macOS 快捷键路径存在 | — | 无 iOS 影响 | PlayerServiceIOS.swift:148-152、:276-277；PlayerBar.swift:254-255（铁律注释）；ShortcutManager.swift:324-327（macOS-only） | **不改**：不加音量控制（铁律），不删属性（macOS 共用 key）；Phase 2 如动，只动 macOS 快捷键处理 |
| B9 | P2 | 播放器代码残留 `print(` 调试日志（release 也打印） | — | 控制台噪音 | PlayerServiceIOS.swift:286、:1131、:1463、:1512、:1794；CachingAudioResourceLoader.swift 17 处（:213、:220、:256、:380、:517、:569、:575、:600、:693、:710、:932、:946、:962、:980、:988、:1003、:1016） | 前者换现有 `Logger`（`Self.resolveLog` :214）；后者同模式加 `Logger(subsystem:category:)`；无行为变化 |
| B10 | P2 | FM 汽水 feed 错误被 `try?` 吞掉，用户看到通用文案 | FM 场景下网络失败 | FM 错误提示误导（"此场景暂无更多推荐"） | PlayerServiceIOS.swift:846、:875、:854 | `do/catch` 捕获 `feedPage` 错误，网络错走 `reportFMFailure`（:825）+ `PlaybackFailure.describe`；仅真正空页才用"暂无更多推荐" |
| B11 | P2 | `waitForItemOutcome` 轮询 `item.status`（100ms 睡眠，最长 12s），而同 item 上已有 KVO | 第三方音源打开时 | 冗余唤醒 | PlayerServiceIOS.swift:1652-1664；installResolvedAsset :1517（已有 `itemStatusObservation`） | 改 `CheckedContinuation` 由现有 KVO 回调恢复（12s 超时保留作 fallback） |
| B12 | P2 | `QueuePrefetcher.completedTrackIDs` 疑似只写不读 | — | 无（若真无读者，仅死记账） | QueuePrefetcher.swift:41、:91、:168 | grep 读者；无则删属性与两处写点 |
| B13 | P2 | 卡拉 OK 行视图 `CADisplayLink` 保留环（已有缓解，需核对） | 视图在未走 window-nil 回调时被拆 | 60fps 空转泄漏风险 | KaraokeLyricLine.swift（iOS :255、:347、:355-358、:283-293、:303-308；macOS :169、:231-251、:212-218） | 两处 `KaraokeLineView` 加 `deinit { displayLink?.invalidate() }` 作兜底；保留现有停止路径 |

**强制解包全仓核查**：`try!` 0 处，`as!` 0 处；`!` 共 57 处——51 处在 macOS-only 的 PlaybackEngine.swift（iOS 不编译），4 处在 StemTechniqueLayer.swift，酷狗/网易播放上报日志各 1 处（`KugouPlaybackLog.swift:229`、`NeteasePlaybackLog.swift:68`，key 取自字典自身 keys，构造上安全）。TODO/FIXME/HACK 真实标记 0 处（唯一命中是 QQ 评论 doc 里的 `eXXXXXX` emoji 码 pattern）。`print(` 全仓残留 46 处。

**未找到代码根因的历史问题（仍待验证）**：切平台崩溃——只加固了 4 处酷狗强制解包并前置 validator，代码根因仍未定位，需真机特征化；QQ 点赞/加歌单——0.1.8 的 guard 只覆盖 cookie 登录形态，App 扫码登录持久性待真机验证。

---

## 5. 性能风险（全部疑似 / 待验证——未跑 Instruments）

| # | 严重度 | 风险 | 相关文件 | 建议 |
|---|---|---|---|---|
| R1 | P2 | 波形视图每帧复制 24,000 个 Float 并分桶（30fps） | SpectrumWaveformView.swift:78-83；VisualizerStyle.swift:96-99、:130-158（`waveformWindowSamples` 24,000，tick 1/30s）；AudioSpectrum.swift `waveformSnapshot` 每调用分配新鲜 `[Float]`（96KB）+ 两次 memcpy | AudioSpectrum 加复用预分配缓冲 / 只返回已分桶 min/max 的快照 API；或波形视图直接从 ring 分桶，省掉 24k 中间复制；改前后用 Instruments 度量 |
| R2 | P2 | 全屏背景 blur radius 80，每换歌最多重渲染 3 次 | NowPlayingBackdropView.swift:38-41（`.blur(radius: 80)` + `.saturation(0.92)`）；NowPlayingView.swift `applyArtwork` 每次到达（种子/预览/完整）都 bump `artworkGeneration`，背景 `.id(imageID)` 强制重渲染 | 只在最终完整图到达时 bump；或先把背景图降到 1/4 分辨率再 blur |
| R3 | P2 | 可视化条在纯装饰 fallback 时仍 30fps tick | NowPlayingVisualizerView.swift:56-94（`VisualizerBandFrame`）；SpectrumWaveformView | `.decorative`（正弦，2.4 rad/s）时降到 ~10fps；`.live` 保持 30fps |
| R4 | P2 | 每次 seek 与播放中每 20s 都写盘 | PlayerServiceIOS.swift `seek(to:)` :612-628 调 `persistState()`；0.2s 观察器每 20s 持久化（:342-380）；`persistState` JSON 编码整个 session + recents 写 `player-state.json` | scrub 进行中跳过 `persistState`（只在拖动结束/显式 seek 时存），依赖现有 20s 检查点 + 暂停路径 |
| R5 | P2 | 锁屏封面 1024px 与播放器 768px 各下一份 | NowPlayingManager.swift:343（1024）vs NowPlayingView.swift（768） | 先核对 ImageCache 是否跨尺寸去重下载；若不去重，锁屏复用播放器 768px 图 |
| R6 | P2 | 卡拉 OK wipe 每行最高 60fps 重绘 | KaraokeLyricLine.swift:347-350（preferredFrameRateRange 30–60）；:358-361（`wipeHasMoved` 门控空帧） | 仅当前行跑 link，已有门控；无 profiling 证据则不动；若 profiling 显示问题，目标是 `startDisplayLink` 上限 30fps |
| R7 | P2（可忽略） | 每个安装的 asset 建一个 TaskGroup（含 2s 睡眠任务） | PlayerServiceIOS.swift:1813-1826 | 每轨开销微小；不提案 |

**已核对、不是风险的**：AudioSpectrum FFT 512 采样、预分配缓冲、音频线程零分配（AudioSpectrum.swift:200-260）；黑胶旋转走 `CABasicAnimation`（CALayer），不是 SwiftUI timer；`ArtworkPalette.extract` 先降到 10×10 再采样并按 key 缓存（ArtworkPalette.swift:25-55）；预取有界且只在免费网络跑（QueuePrefetcher.swift:74-76；PlayerServiceIOS.swift:1939）。
**冷启动 / 列表重绘**：本轮未做启动耗时与列表滚动 profiling；列为 Phase 9 待验证项（见 §8、§13）。

---

## 6. UI 一致性（逐页）

### 6.1 设计系统现状（DesignSystem，10 文件，2,173 行）

- **Token 已集中**：Theme.swift——强调色 #EC4949 / 深 #C92929 / 浅 #F75959，自定义强调色走 UserDefaults，破坏性操作固定默认强调色；预设红/橙/绿/蓝/粉，**无紫色**；Radius 4/6/8/12/16/20；Spacing 2/4/8/12/16/20/24；Typography 分 iOS/macOS（pageTitle iOS 34 bold / macOS 28；trackTitle iOS 17 semibold）；Shadow、Layout token（contentInset 24、cardSize 160、coverShelfHeight iOS 218 / macOS 226）；AppAnimation 两条曲线；`compatGlass`（iOS 26/macOS 26 用 glassEffect，低版本回 ultraThinMaterial）。
- **调用点纪律不均**：约 89 处数字 `.padding(`、约 150 处 `font(.system(size:` 未走 token。
- **强调色作文字的对比度缺口仍在**：约 25 处（0.2.0 记 24 处），对比度约 3.7:1，低于 4.5:1；需逐处定夺（改色或加字重/尺寸补偿）。
- **无启动动画**；壁纸只做背景层，永不在播放器；mini 播放器 30/12/11（封面/歌名/歌手）在标准呈现下成立。

### 6.2 逐页问题

| 页面 / 组件 | 问题 | 文件:行 |
|---|---|---|
| 近期热播区 | 未设门的 `.navigationTitle("近期热播")`——大标题页又带小导航标题 | HomeToplistsSection.swift:233（TrendingSongsView） |
| 智能歌单页 | 两处未设门标题 + 无 PageTitleHeader | SmartPlaylistView.swift:64、:141 |
| 歌单详情 Hero | ~~Hero 标题 24pt，token 是 22pt~~（误判，Phase 1 已划掉：:620/:633/:656 是 60pt 圆形玻璃按钮里的 SF Symbol 图标，不是标题；真标题在 :63/:359，早已用 `detailHeroTitle` 22pt token） | Features/Detail/PlaylistDetailHero.swift |
| 登录 Sheet | 直接 material 绕过 `compatGlass` | LoginSheet.swift:198 |
| 播放队列页 | 直接 material 绕过 `compatGlass` | IOSPlaybackQueueView.swift:55 |
| 曲目列表 | 直接 material 绕过 `compatGlass` | TrackList.swift:343 |
| 播放接力横幅 | 直接 material 绕过 `compatGlass` | PlaybackHandoffBanner.swift:79 |
| 音乐库页 | 直接 material 绕过 `compatGlass` | IOSLibraryView.swift:68 |
| 侧边栏 | 直接 material 绕过 `compatGlass` | SidebarView.swift:203 |
| Mini 播放器 | legacy 路径直接 material；内联标题 11pt vs 标准 12pt | IOSMiniPlayerBar.swift:183、标题字号处 |
| 每日推荐 / 搜索页 | 裸 spinner，无骨架屏（首页有骨架） | DailySongsView / SearchView |
| 自定义音源区 | `.orange` ×2，无语义 token | CustomSourcesSection.swift:70 |
| 更新器 | `.orange`，无语义 token | IOSUpdater.swift:252 |
| 播放器 | RoutePickerButton.swift:115 有过期注释，提到不存在的 `VolumeControl` 类型 | RoutePickerButton.swift:115（P2，删注释即可） |
| 全 app | 字面圆角/间距散落（未走 Radius/Spacing token） | 约 89 处 `.padding(` + 约 150 处 `font(.system(size:`（见 §6.1） |

**逐页核对过的上下文**：浅色/深色/跟随系统 × 五平台 × 登录/未登录 × 在线/离线——token 本身覆盖双模式；上述问题多为调用点未走 token，而非 token 缺失。

---

## 7. 五平台能力矩阵（重新核实，非照抄 0.2.0）

> 分档：**A = 方法 + 分发器 + 调用链静态存在（仍待真机验证）**；**B = 端点存在但无可调用方法 / 无分发 / 被门控 / 返回空**；**C = 不支持**。
> **"接口存在"与"完整功能可用"是两档**：A 只证明静态链路完整，不证明真机可用；B/C 明确标出缺口。
> 审计员未打开 0.2.0 回归文档，全部逐项重查。**与 0.2.0 目录的出入（4 处）**：网易 `audioQualities` 是目录里的幻影方法（代码中无）；QQ `audioQualities` 为 nil 但 QQ 有分档播放（`qqBR`/`fallbackBRs`）；酷狗下载是目录里的幻影（有名无方法，未移植）；网易 `commentChanges` 的发送/删除是幻影（只有点赞）。

### 7.1 核心能力（9 × 5）

| 能力 | 网易云 | QQ 音乐 | 酷狗音乐 | 汽水音乐 | 波点音乐 |
|---|---|---|---|---|---|
| 登录 | A | A | A | A | A |
| 搜索 | A | A | A | A | A |
| 播放 | A | A | A | A | A |
| 歌词 | A | A | A | A | A |
| 歌单 | A | A | A | A | A |
| 排行榜 | A | A | A | A | **A**（与 0.2.0 目录的 nil 矛盾：波点 `charts` BodianCatalog.swift:59 / `chartSongs` :79 + 分发器存在；汽水 `charts` QishuiMusicAPI.swift:578 / `chartEntries` :606 + 分发器存在——**目录疑似过时，首页 UI 接线待验证**） |
| 下载 | A | **B**（无官方端点，经 vkey 临时资源） | **B**（目录有名，无方法，未移植） | **C** | **C** |
| 评论读 | A | A | A | A | A |
| 评论写 | **B**（只有点赞；`sendSongComment`/`deleteSongComment` 全仓无方法） | C | C | C | C |
| 最近播放 | A | **C** | A | A | A（时间戳合成：`now - offset` 秒，PlatformMusicAPI.swift:1498-1505） |

### 7.2 扩展能力（15 项）

| 能力 | 网易云 | QQ 音乐 | 酷狗音乐 | 汽水音乐 | 波点音乐 |
|---|---|---|---|---|---|
| 账号状态 | A | B | B | A | B |
| 搜索建议 | A | A | B（UI 明确返回空） | B（UI 明确返回空） | B（UI 明确返回空） |
| 专辑 | A | A | B | A | A |
| 艺人 | A | A | B | A | A |
| 收藏（喜欢） | A | B（被门控，见下） | A（经"我喜欢"歌单） | A | A |
| 会话过期处理 | B | **A**（唯一：自动续期，提前 6h，播放中每 10 分钟检查） | B | B | B（401/11012 时静默登出） |

**QQ 点赞/加歌单门控**：方法 + 调用链完整，受 `supportsCollectionWrites` 门控（`collectionCredential != nil && canRenewCredential`，QQMusicAuth.swift:566）；cookie 导入登录永远不可写；App 扫码登录持久性待真机验证。
**酷狗强制解包**：21 处，全部是常量 URL / 同函数字典 key / zlib 指针，无网络解析 Optional 解包；`QishuiPassportSession.swift:328` 的 `raw!` 待验证。
**未交叉混填**：评论有 provider guard；搜索/歌词/`songURLs` 分发器有 guard；搜索建议返回空而不伪造；首页各平台只出自己的栏目（汽水只有电台等自有栏目；波点 5 个 slot）。
**离线歌词预取缺口（真实缺失分支）**：见 §2.3——非网易曲目离线预取无歌词。
**待验证项**：网易 `userDetail`（收听统计）方法是否存在；酷狗独立 profile API；波点/汽水专辑/艺人 UI 调用细节；全部 A 格的真机行为。

### 7.3 需裁决的跨平台回退链（两处）

1. **播放回退**：酷狗/汽水/波点解析失败后落到网易 `preferredSongURL` + 解锁链（PlayerServiceIOS.swift:1255-1257、:1278-1281），注释称是设计行为；与"各平台只用自己真实数据"的铁律有张力（也是 §4 B1 的根因）。
2. **下载解析**：`songPlaybackDownloadResource`（MusicAPI.swift:873-935）对**任意**曲目跑 QQ vkey → 网易 → 解锁，不论曲目所属平台。

---

## 8. 分阶段改造清单（Phases 1–10）

> 每阶段：具体文件、修改目标、依赖、风险、验收标准。**不写"优化播放器"这类笼统表述。**

### Phase 1 — 首页（Home）

| 文件 | 修改目标 |
|---|---|
| Features/Home/HomeView.swift | 方案 C 顺序固化核对；首页栏目按平台分流复核 |
| Features/Home/HomeViewModel.swift | 状态机 + 1800s 重载保护复核；加载失败重试路径 |
| Features/Home/HomeToplistsSection.swift:233 | 删未设门的 `.navigationTitle("近期热播")`，或包进 PageTitleHeader 门控 |
| Features/Home/SmartPlaylistView.swift:64、:141 | 两处标题加 PageTitleHeader 门控 |
| ~~Features/Detail/PlaylistDetailHero.swift:620、:633、:656~~ | ~~Hero 标题 24pt → token 22pt~~（误判，已取消：三处是按钮图标；标题已用 22pt token） |
| DesignSystem/Theme.swift、Components.swift | 首页用到的 token 缺口补齐（若有） |
| 新增：Tests/HAoMusicTests/HomeViewModelTests.swift（如无） | 首页状态机单测 |

依赖：无（可先行）。风险：低；标题门控改动面小。验收：大标题页无小导航标题（逐页扫）；方案 C 顺序与五平台栏目分流在真机上与 0.1.8 一致；单测通过（Bitrise）。

### Phase 2 — 播放器（Player）

| 文件 | 修改目标 |
|---|---|
| Core/Player/PlayerServiceIOS.swift | B1 回退 guard（:1196 前）；B3 下一首预解析；B4 `if let` 绑定；B10 feed 错误 `do/catch`；B11 `waitForItemOutcome` 改 continuation；B9 五处 `print` → Logger；B2 `isResolving` 标志（若 chen 定） |
| Features/Player/NowPlayingView.swift | `applyArtwork` 只在最终图 bump generation（R2）；4 布局复核 |
| Features/Player/NowPlayingBackdropView.swift | 背景图降分辨率再 blur（R2） |
| Features/Player/NowPlayingVisualizerView.swift | `.decorative` 时 tick 降 ~10fps（R3） |
| Features/Player/SpectrumWaveformView.swift | 波形快照复用缓冲/直接分桶（R1） |
| Core/Player/AudioSpectrum.swift | 快照 API 复用预分配缓冲（R1） |
| Features/Player/Vinyl/VinylTurntableView.swift | 滑动重置改可取消 Task（B7） |
| Features/Player/KaraokeLyricLine.swift | 两处 `deinit { displayLink?.invalidate() }` 兜底（B13） |
| Features/Player/RoutePickerButton.swift:115 | 删提到不存在 `VolumeControl` 的过期注释 |
| Core/Player/SleepTimer.swift:113 | `precondition` 改 `guard`（B6） |
| Core/Player/QueuePrefetcher.swift | `completedTrackIDs` grep 无读者则删（B12）；离线歌词预取分平台（§2.3 缺口） |
| Features/Player/IOSPlaybackQueueView.swift | FM 行可点性核对（B5） |

依赖：Phase 1 无依赖；B1/B3 需 §7 矩阵结论。风险：中——`resolveGeneration` 门控与失败记忆语义**绝不能动**（见 §9.3 不变量）；预解析不得引入 crossfade。验收：B1 场景（QQ vkey 失败的非网易曲目）不再落入网易接口；曲间空隙在慢网可复现场景下缩短（Instruments/真机度量）；全部 15 条引擎不变量回归通过；Bitrise 全绿。
**冲突**：任务书 Phase 2 第 7 条"音量"与铁律冲突——**音乐播放器不加音量控制**（见 §14，需 chen 定）。

### Phase 3 — 歌词（Lyrics）

| 文件 | 修改目标 |
|---|---|
| Core/Player/QueuePrefetcher.swift:249 | 离线预取歌词按平台分发（非网易走各平台 lyric 接口，不再调 `MusicAPI.lyric`） |
| Core/Storage/OfflineMetadataStore.swift:57 | 同上（`fetchDisplayData` 分平台） |
| Features/Player/NowPlayingLyricsLayout.swift | 歌词布局与封面后切换复核 |
| Features/Player/KaraokeLyricLine.swift | wipe 帧率上限复核（R6 profiling 后定） |

依赖：Phase 2 的 QueuePrefetcher 改动。风险：低。验收：非网易曲目离线预取后有歌词；在线歌词行为不变。

### Phase 4 — 音乐库（Library）

| 文件 | 修改目标 |
|---|---|
| Core/Player/SmartPlaylist.swift | 逐曲播放次数存储（Phase 5 遗留，见 §12）：新增本地 play-count store（SmartPlaylist.swift:13-19 注释明确拒绝过——**需 chen 重新定夺**，不是直接做） |
| Features/Pages/LibraryPages.swift、DownloadedMusicView.swift、LocalMusicView.swift | 删除语义复核（三分已分离，回归即可）；下载页/本地页加载态统一骨架屏 |
| Core/Storage/OfflineStore.swift 等 | 离线库 schema v1 复核（不升级 schema） |

依赖：Phase 2（播放上报）。风险：中——play-count store 是新增本地数据结构，需定 schema 与迁移。验收：智能歌单可用真实播放次数作规则；删除语义回归通过。

### Phase 5 — 搜索（Search）

| 文件 | 修改目标 |
|---|---|
| Features/Pages/SearchView.swift | 搜索建议：酷狗/汽水/波点接真实建议接口（若平台有）或保持返回空（**不伪造**）；热门搜索 + 筛选芯片复核；裸 spinner → 骨架屏 |
| Core/API/PlatformMusicAPI.swift | 各平台建议方法核对（QQ `GetSmartBoxResult` 已有；其余平台确认有无真实端点） |
| Features/Pages/SearchViewModel（SearchView.swift:65） | 首结果 ~1s 目标的调用链复核 |

依赖：§7 矩阵（各平台建议端点是否存在）。风险：低。验收：有真实端点的平台出建议，无端点的继续返回空；首结果时延真机度量。

### Phase 6 — 设置（Settings）

| 文件 | 修改目标 |
|---|---|
| Core/Storage/SettingsManager.swift:134 | `settings.volume` 死键：删或留，**等 chen 定**（§14），不擅自删 |
| DesignSystem/Theme.swift | 强调色作文字的 ~25 处对比度缺口逐处处理（改色或字重/尺寸补偿） |
| Features/Pages/SettingsView 相关 | 设置页视觉统一复核；`settings.volume` 如删，同步清 strings |
| DesignSystem/Components.swift | ChipButtonStyle 等有意拆分保持不变 |

依赖：chen 对死键与"4 主题"的决定（§14）。风险：低。验收：对比度缺口清零或逐处有 chen 认可的例外；设置页无孤儿控件。

### Phase 7 — 五个平台（Platforms）

| 文件 | 修改目标 |
|---|---|
| Core/API/PlatformMusicAPI.swift、MusicAPI.swift | B1 根因修复的落点复核；下载解析 `songPlaybackDownloadResource`（MusicAPI.swift:873-935）跨平台链路裁决后调整 |
| Core/API/QQMusicAPI.swift、QQMusicAuth.swift | QQ 收藏写门控复核；App 扫码登录持久性真机验证后定 |
| Core/API/KugouMusicAPI.swift | 下载方法移植与否（目录幻影，需 chen 定是否做）；`QishuiPassportSession.swift:328 raw!` 核对 |
| Core/API/QishuiMusicAPI.swift、BodianCatalog.swift | 榜单 UI 接线验证（§7.1 发现的 A 格与目录矛盾） |
| Core/API/PlatformMusicAPI.swift:1498-1505 | 波点最近播放合成时间戳：如平台有真实时间则接真实值，否则标注 |

依赖：Phase 2（B1）、chen 对跨平台回退链的裁决（§14）。风险：高——涉及五平台真实接口行为，全部需真机验证。验收：矩阵每格有真机证据；B/C 格要么升级为 A，要么有 chen 认可的"不支持"结论。

### Phase 8 — 播放引擎（Engine）

| 文件 | 修改目标 |
|---|---|
| Core/Player/PlayerServiceIOS.swift | 引擎不变量回归（§9.3 全 15 条）；`persistState` 写盘节流（R4：scrub 中跳过） |
| Core/Player/NowPlayingManager.swift:343 | 锁屏封面与播放器封面尺寸统一（R5，视 ImageCache 去重结果定） |
| Core/Player/PlaybackState.swift、PlaybackQueuePlan.swift | 队列/状态持久化复核 |

依赖：Phase 2。风险：中——动持久化与上报节流需回归。验收：seek/scrub 写盘次数下降（度量）；锁屏/控制中心/动态岛/ CarPlay 回归通过；15 条不变量全过。
**边界**：不重写 `PlayerServiceIOS.swift`，不把 macOS 双卡座引擎移植到 iOS；crossfade/无缝如要做，另立 chen 批准的专项。

### Phase 9 — 性能与安全（Performance + Security）

| 文件 | 修改目标 |
|---|---|
| Features/Player/ 全 | R1–R7 逐项落地 + Instruments 前后度量（波形、可视化 tick、背景 blur、写盘） |
| 全仓 `print(` 46 处 | 换 Logger（B9 的全仓版） |
| Sources/HAoMusic/Resources/Info.plist:56-60 | ATS `NSAllowsArbitraryLoads = true` 现状记录；**不改**（安全 patch 已拒收，见 §10） |
| Core/API/QishuiPlayback.swift:30、KugouMusicAPI.swift:2742、KugouPlaybackLog.swift:166 | 三处明文 HTTP 现状记录；**不改**（同上） |
| 冷启动 / 列表滚动 | 启动耗时与列表重绘 profiling（本轮未做，Phase 9 立项时测） |

依赖：Phase 2/8 的度量基线。风险：低（度量先行）。验收：每项有 Instruments 前后数据；无回归。

### Phase 10 — 新功能（New features）

> 新功能以 chen 在阶段 0 审核后拍板的清单为准；以下为审计中浮现的候选项，**均未立项**：

| 候选 | 涉及文件 | 备注 |
|---|---|---|
| 应用内 4 套主题（若 chen 要） | DesignSystem/Theme.swift + 全调用点 | 新功能，非缺口；需设计稿 |
| 酷狗歌词翻译 | 酷狗 lyric 链 | 0.2.0 遗留 |
| 酷狗/Qishui/Bodian 搜索建议 | PlatformMusicAPI.swift + SearchView.swift | 需先确认真实端点存在 |
| 逐字卡拉 OK（TextRenderer） | 全新 | 须先拿真 iOS 18 SDK 声明逐项核对；此前连败三轮被砍 |
| 大文件拆分（Phase 9 遗留） | PlayerServiceIOS.swift 等大文件 | 拆分须保持行为一致 |
| macOS 构建验证（Phase 10 缺口） | — | 0.2.0 遗留 |

依赖：Phases 1–9 + chen 拍板。验收：按立项清单逐项验收。

---

## 9. 播放器调用图与引擎不变量

### 9.1 核心对象

`PlayerService`（`@MainActor final class`，PlayerServiceIOS.swift:116），单例 `PlayerService.shared`。拥有：`AVPlayer`（:189）、队列状态（`queue` / `shuffledQueue` / `playNextList` / `currentIndex` / `currentTrack`，:122-158）、`PlaybackClock`（0.2s 观察器，:342）+ `LyricsCursor`（仅行变化时发布，:600-610）、`SleepTimer`（:137）、`QueuePrefetcher`（:261）、上报器（`historyReporter` / `kugouReporter` / `cloudHistoryReporter`，:234-238）。

### 9.2 调用链

- **App 入口**：IOSMainWindow.swift:53（`@StateObject PlayerService.shared`），`player.showNowPlaying` 全屏 cover（:413-481）；HAoMusicApp.swift 在生命周期事件调 `checkpointPlayback()`。
- **播放入口**（`play(tracks:source:startAt:context:)`，PlayerServiceIOS.swift:498）：AlbumDetailView、ArtistDetailView、PlaylistDetailView、DailySongsView、LibraryPages、DownloadedMusicView、LocalMusicView、SmartPlaylistView、SidebarView、CarPlayConnector.swift:357。
- **队列操作**：TrackList.swift → `addToPlayNext`；IOSPlaybackQueueView.swift → `jumpToUpcoming` / `removeUpcoming` / `jumpTo` / `removeFromUpcoming`。
- **CarPlay**：CarPlayConnector.swift:51-52 强制初始化；观察 `$isFMMode` / `$fmErrorMessage` / `$shuffleEnabled` / `$repeatMode` / `$isPlaying` / `$currentTrack`；调 `play` / `startFM` / `toggleShuffle` / `cycleRepeatMode` / `fmTrash` / `resolve(context:)`。
- **锁屏/控制中心/动态岛/CarPlay Now Playing**：NowPlayingManager.swift——`attach(to:avPlayer:)`（:160）绑 `MPNowPlayingSession`（iOS 16+），`automaticallyPublishesNowPlayingInfo = false`；远程命令映射 togglePlayPause/next/previous/seek/like/shuffle/repeat（:187-290）；`updateMetadata`（:306）/`updateElapsed`（:363）。会话激活失败时回落共享 center（:119-146）。
- **账号切换**：AccountStore.swift → `activateAccount(scope:)`（PlayerServiceIOS.swift:2097）；MusicAccountManager.swift → `resetForMusicAccountChange`。
- **同步**：SyncService.swift 读 `playbackSession` 并调 `resume(session)`（:2290）；OfflineMetadataStore.swift 读 `playbackSession`。
- **生命周期**：PlaybackLifecycle.swift——scenePhase 变化 → `checkpointPlayback()`（:2316）+ `SyncService.setForeground`。
- **iOS 解析链**（`resolveAndLoad`，:1064，顺序）：(1) 本地文件 → (2) 下载 lease（`acquireOfflineLease`，:1955）→ (3) 歌曲缓存（仅官方音质，`allowsUnblock: false`）→ (4) 离线队列/回退缓存 → (5) QQ vkey（`qqMid` 曲目）→ (6) 自有平台 `songURLs`（酷狗/汽水/波点）→ (7) 网易 `MusicAPI.preferredSongURL`（目标档 → 仅标准，MusicAPI.swift:825-853）→ (8) 回退缓存 → (9) 解锁链 `resolveAndLoadUnblocked`（:1274，循环试源，12s 打开看门狗 `waitForItemOutcome`，:1652）→ (10) `handleUnplayable`（:1388，5 连败 → 停止）。
- **音频会话**：category `.playback` + `longFormAudio`（混音开关开时降 `.default` + `.mixWithOthers`，`setSessionCategory` :403）；中断只在 `.shouldResume` 时恢复；路由丢失仅在 `.oldDeviceUnavailable` 时暂停；`mediaServicesWereLost/Reset` → 重建会话 / 从 `progress` 重解析。
- **预取**：QueuePrefetcher（窗口 5 首 / 20 分钟 / 100MB），仅播放中、未缓冲、非计量 + 无约束 + 非低电量网络时跑（PlayerServiceIOS.swift:1939）。

### 9.3 引擎不变量（Phase 2 绝不能碰的 15 条）

1. iOS 引擎是单 `AVPlayer`；macOS 双卡座引擎（crossfade/AutoMix/ stems/EQ）在 iOS 不存在。不移植、不重写 PlayerServiceIOS.swift。
2. Generation 门控：`resolveGeneration` 在 `startPlaying` 递增（:976）；`resolveAndLoad` / `installResolvedAsset` / `loadLyrics` / `advanceOffline` / `handleConnectivityItemFailure` 的每个异步续延都先核对 generation。绝不削弱。
3. 失败 item 只重载一次：`itemRetryGeneration`（:227、:1721）；第二次失败走 `openAnotherSource`，永不无界重载。
4. 失败记忆语义：`UnblockFailureMemory`（UnblockService.swift:268）——`noMatch` 记 10 分钟，`noStream` 记 60 秒（:251-255），超时永不记；手动播放清自定义源记忆，自动切歌保留。
5. 音质降档顺序：目标档 → 仅标准（MusicAPI.preferredSongURL）；平台顺序 QQ vkey → 自有 `songURLs` → 网易 → 缓存回退 → 解锁链；低档 URL 永不标成目标档（`servedQuality` 按实际数据设，:1199、:1293）；试听片段永不缓存。
6. 5 连败 → 停止（`handleUnplayable`，:1388-1420）；`consecutiveFailures` 只在真 ready（`itemBecameReady`，:1708）或非失败切歌时清零。
7. 锁屏契约：`MPNowPlayingSession` 绑 AVPlayer，手动发布；解析中 rate 0，安装后 rate 1；封面取图受 `artworkGeneration` 保护；`clear()` 递增 generation 防幽灵条目；**不注册** 15s 快进/快退命令（会替换锁屏上一首/下一首）。
8. 中断/媒体服务恢复：只在 `.shouldResume` 时恢复；`mediaServicesWereLost` 重建会话，`mediaServicesWereReset` 从 `progress` 重解析；路由丢失仅 `.oldDeviceUnavailable` 时暂停。
9. 离线/账号作用域：下载、缓存写、lease 都盖当前账号戳（`offlineAccountScope`，:1898）；真实作用域切换时停掉 lease 播放并重启离线扫描（`activateAccount`，:2097）；`playbackSyncSuppressed`（:2280）在 `resetForMusicAccountChange` 里先置位、`PlaybackStateStorage.flush()` 后才清除。
10. 播放上报：每首歌一个 session（`beginPlaybackReporting` / `finishPlaybackReporting`，:2134-2162）；本地导入曲目不上报。
11. 睡眠定时器持久化：截止时间存 UserDefaults，进程死亡后可恢复；后台任务窗口仅 ~30s，别当成持久定时器。
12. 频谱 tap 契约：每 item 一个 `MTAudioProcessingTap`，每首歌在 `beginPreparing` 换 store；不可 tap 的源用装饰 fallback，永不伪造电平；音频线程只碰预分配缓冲。
13. 队列顺序：`activeQueue` = 随机开时洗牌否则顺序；`playNextList` 先排空；`upcomingTracks` 上限 200；FM 无上一首/随机/循环。
14. 音量（chen 2026-12-03 08:39 已推翻旧铁律，Phase 8 更新条文）：音乐播放器有音量控制——Phase 2 按任务书加回（NowPlayingControlsView.swift 音量行，`PlayerService.volume` 驱动 `engine.volume`，默认 0.8）；底栏不重复放音量。旧条文"永不在音乐播放器加音量控制"已作废，不再作为不变量；§14 第 1 项同步记为已定。
15. 状态持久化：`player-state.json` 在变更时 + 播放中每 20s 写；恢复时校验账号，永不恢复他人队列；legacy 文件仅登出时恢复。

---

## 10. 网络 + 缓存 + 下载 + 本地音乐

### 10.1 图片缓存（ImageCache.swift，350 行）

两级：内存（iOS 300 项 / macOS 2000 项，64MB）+ 磁盘（500MB，按 mtime 的 LRU）；MD5 作 key。

### 10.2 音频缓存（AudioCache）

500MB，账号作用域，lease 保护，孤儿清理，写会话快照上限。

### 10.3 离线库（OfflineStore，SQLite，schema v1）

降级保护（`user_version > 1` 抛错；高于 v1 的行隔离）；描述符校验；整文件 MD5 + `AVAudioFile` 解码校验；孤儿清理；可用空间保留 1GB（iOS）/ 2GB（macOS）；`isExcludedFromBackup` + `completeUntilFirstUserAuthentication`。

### 10.4 下载

后台会话 `sb.moe.kumone.offline-downloads.v1`；断点续传文件；2 并发（计量网络 1 并发）；退避重试；`NWPathMonitor` 计量门控。

### 10.5 安全现状（只记录，不改——patch 已拒收）

- ATS：`NSAllowsArbitraryLoads = true`（Info.plist:56-60）。
- 三处真实明文 HTTP 请求（P2 疑似）：QishuiPlayback.swift:30（`http://103.236.75.83:8899/sign`）、KugouMusicAPI.swift:2742（legacy 评论 API）、KugouPlaybackLog.swift:166（播放上报）。
- 条件性明文路径（四处，服务端下发 URL 原样使用，非硬编码端点）：QQ `qqCDNBases`（QQMusicAPI.swift:1284，域名节点统一升 HTTPS，仅 IP 字面量 host 保留 http，因证书对不上）；`Track.remotePlaybackURL`（Track.swift:398，仅网易地址 http→https，其余平台按探测到的 scheme 原样保留）；汽水 `profileAvatar`（QishuiMusicAPI.swift:487，服务端头像字段 http/https 原样返回）；QQ `parsePTUI`（QQMusicAuth.swift:857，服务端 JSONP 里首个 http/https URL 原样返回）。
- LX 运行时：ephemeral 会话；超时（init 12s、musicUrl 12s、单脚本 8s、源 25s）；http+https 均允许，无 host 白名单，**无响应大小上限**（P2）；播放 URL 须匹配 `/^https?:/i` 且 ≤4096 字符 + 6s ranged probe + 64kbps 下限；脚本导入 5MB 上限，沙箱先校验。
- 网易会话 cookie（MUSIC_U、`__csrf`）明文 JSON 存在 `Application Support/cookies.json`（MusicClient.swift:88-99、177-185）；多账号保存凭证走 Keychain（service `com.haostudio.music.music-accounts`）。46 处 `print(` 已核对，无凭证值进日志。账号快照文件无 backup-exclusion / 文件保护调用（待验证）。

### 10.6 0.2.0 报告对照（抽查 8 项）

| 0.2.0 说法 | 当前代码 | 结论 |
|---|---|---|
| 版本分裂（P0） | 已一致（§1.5，仅徽章残留） | 已解决 |
| AudioSpectrum 仍 4 频段 | 仍 4 频段 | 一致 |
| `settings.volume` 死键未决 | 仍在 SettingsManager.swift:134，零引用 | 一致，未决 |
| QQ recentPlays 为 nil | MusicServiceCatalog.swift:86 确认 | 一致 |
| commentChanges 仅网易 | :80 确认 | 一致 |
| 酷狗/汽水/波点搜索建议无可调用方法 | 确认（仅 QQ 有 `GetSmartBoxResult`，QQMusicAPI.swift:429） | 一致 |
| 强调色作文字 24 处 | 现为 25 处 | 数量有变，问题仍在 |
| 逐曲播放次数存储（implementation-plan Phase 5 文字） | SmartPlaylist.swift:13-19 注释明确拒绝；无此 store | **代码与 0.2.0 文字矛盾，以代码为准** |

另：0.2.0 design-system.md 里精选行回滚的后续已过时（chen 后来把精选行整个删了，build 13）；chen-test-notes §F（`settings.volume` 死键）仍未决；§G 已知限制除非审计员发现变化否则仍有效；切平台崩溃仍无代码根因；QQ 点赞/加歌单 guard 只覆盖 cookie 登录形态。

---

## 11. 测试清单（仅盘点，**未执行**）

18 个文件，**204 个测试函数**：

| 文件 | 函数数 |
|---|---|
| AccentColor | 10 |
| AccountSwitch | 15 |
| AudioCacheKey | 12 |
| AudioSpectrumUI | 10 |
| DownloadResume | 13 |
| ImageCachePerformance | 6 |
| NowPlayingMetadata | 7 |
| NowPlayingRate | 10 |
| PlaybackSession | 27 |
| SearchViewModel | 11 |
| Settings | 10 |
| SleepTimer | 8 |
| SmartPlaylistEvaluator | 14 |
| SmartPlaylistModel | 7 |
| SmartPlaylistStore | 7 |
| TestHelpers | 0 |
| UnblockFailureMemory | 12 |
| UnblockMatch | 25 |
| **合计** | **204** |

**未执行**：未跑任何单测/UI 测试；基线 Bitrise 运行由主 agent 后续安排。**本报告不声称任何测试通过。**

---

## 12. 设计系统摘要

见 §6.1。要点：Token 已集中（Theme.swift 329 行：色/圆角/间距/字体/阴影/布局/动画/`compatGlass`）；Components.swift 727 行；调用点纪律不均（~89 处数字 padding、~150 处 `font(.system(size:`）；强调色文字对比度缺口 ~25 处；无紫色；无启动动画；mini 播放器 30/12/11 成立；**应用内无 4 套主题**（只有自动/浅色/深色）。

---

## 13. P0 / P1 / P2 优先级清单

### P0（崩溃/丢数据类）

> 无已确认 P0。以下为 P0 级"疑似/待验证"或观察项，需真机/复现后升级或降级。

| # | 项 | 状态 |
|---|---|---|
| P0-1 | 切平台崩溃——代码根因未定位（仅加固 4 处酷狗解包 + validator） | 待验证（需真机特征化） |
| P0-2 | README 徽章 `version-0.2.0` 与实际 0.1.8 build 3 不符 | 已确认（文本问题，修徽章即可） |

### P1

| # | 项 | 状态 |
|---|---|---|
| P1-1 | B1：跨平台曲目 id 可能落入网易接口（播错歌/静默失败） | 疑似 / 待验证（代码链路明确，行为待真机复现） |
| P1-2 | 大标题页带小导航标题（TrendingSongsView、SmartPlaylistView ×2） | 已确认（静态） |
| P1-3 | ~~Hero 标题 24pt vs token 22pt~~ | **误判，已划掉**（Phase 1 核实：三处 24pt 是 60pt 玻璃按钮里的 SF Symbol 图标，标题已用 22pt token） |
| P1-4 | 离线歌词预取缺口（非网易曲目无歌词） | 已确认分支缺失（静态）；影响待真机验证 |

### P2

B2–B13（§4）、R1–R7（§5）、§6 逐页项、D-1/D-2/D-5/D-6（§3）、三处明文 HTTP + ATS 全开 + LX 无响应上限（§10.5，现状记录）、`settings.volume` 死键（§14）、`CoverCard` 死代码、`print(` 46 处。

---

## 14. 尚未解决的问题与需人工确认事项

| # | 事项 | 现状 | 建议 |
|---|---|---|---|
| 1 | **音量控制冲突** | **已定（chen 2026-12-03 08:39"要音量，按照计划书来"）**：Phase 2 已按任务书把音量加回音乐播放器（NowPlayingControlsView 音量行）；2026-11-24 的"不加音量"铁律作废，§9.3 第 14 条条文已在 Phase 8 同步更新 | 无待定事项；后续腿不许再以旧铁律为由删音量 |
| 2 | **版本号决策** | 目标 0.3.0 在任务书中（chen 批准的升版）；按惯例升版时 build 号重置为 1；ipa 产物名须改 `HAoMusic-v0.3.0.zip`；README 徽章 `version-0.2.0` 无论如何都要修 | 请 chen 确认：0.3.0 build 从 1 开始；升版提交与发版同步 GitHub（铁律） |
| 3 | `settings.volume` 死键 | SettingsManager.swift:134，零引用，无 UI 绑定；chen 从未决定删还是留 | 请 chen 定删/留；不擅自删 |
| 4 | 跨平台播放/下载回退链 | 注释称设计行为；与"各平台只用自己真实数据"铁律有张力（§7.3） | 请裁决：保留兜底，还是严格按平台隔离（B1 修复依赖此决定） |
| 5 | 应用内 4 套主题 | 不存在；4 主题是商店网站的体系 | 如任务书指应用内 4 套主题，请 chen 定是否为新功能立项（含设计稿） |
| 6 | 逐曲播放次数存储 | SmartPlaylist.swift:13-19 注释明确拒绝过；0.2.0 文字与代码矛盾 | Phase 4 立项前请 chen 重新定夺 |
| 7 | 酷狗下载移植 | 目录有名无方法，未移植 | 请 chen 定做还是明确不支持 |
| 8 | 切平台崩溃根因 | 无代码根因；需真机特征化 | 需 chen 手机复现特征（何时崩、哪个平台切哪个平台） |
| 9 | QQ 点赞/加歌单 App 扫码登录持久性 | 静态链路完整，真机未验证 | 需 chen 手机验证 |
| 10 | 波点/汽水榜单 UI 接线 | 静态 A 格与 0.2.0 目录矛盾 | 需首页真机核对榜单是否真实出现 |
| 11 | 网站 home.jpg 过时 | 仍是 11-30 实拍，顶上精选卡片行 0.1.8 已删 | 已向 chen 要新首页截图（2026-12-02 22:44），未收到；不重问 |
| 12 | 安全 patch | 已拒收，不应用、不重提 | 仅记录现状（§10.5） |

---

## 15. 分支与基线对比（Phase 0 应只有审计报告文件新增）

审计开始时：`git status --porcelain` 干净；HEAD b8af13b。
审计结束时（本报告写完后复核，2026-12-03）：

```
$ git status --porcelain
?? docs/0.3.0/
$ git diff --stat HEAD
（无已跟踪文件改动）
$ git log --oneline -3
b8af13b 官网渲染图换成真实截图：首页/播放器/我的用 11-30 实拍，删掉 CSS 模拟手机与歌词模拟图
1888a4d 官网更新到 0.1.8 build 3：版本号与下载链接、新增可视化/智能歌单/壁纸与强调色
5ba8710 0.1.8 build 3: merge 0.2.0 deep upgrade (visualizer, smart playlists, lock screen, titles, wallpaper, accent color, mini player)
```

**结论：Phase 0 只新增了本报告文件（docs/0.3.0/audit-report.md，676 行），未改任何业务代码，未动任何已跟踪文件。**

---

## 附录 A. 验证证据（实际执行过的命令与真实结果）

| 命令 / 检查 | 真实结果 |
|---|---|
| `git rev-parse --abbrev-ref HEAD` / `git rev-parse --short HEAD` | `hao-music-0.3.0-deep` / `b8af13b` |
| `git log`（HEAD 起） | b8af13b、1888a4d、5ba8710 |
| `git status --porcelain`（审计开始） | 干净 |
| `find Sources -name '*.swift' \| wc -l` | 283 |
| `find Sources -name '*.swift' -exec cat {} + \| wc -l` | 107,903 |
| `find . -name '*.swift' \| wc -l` | 301 |
| 磁盘审计 `~/workspace/.tmp/disk-phase-audit.py`（仓库 + pbxproj） | 283 文件全有引用，0 缺失；2 个 NO_FILEREF 为 `+` 文件名误报 |
| pbxproj 检查 | 1979 行，323 个 PBXFileReference；MARKETING_VERSION 0.1.8 ×4；CURRENT_PROJECT_VERSION 3 ×4 |
| Info.plist / docs/version.json / README 核对 | 0.1.8 build 3 一致；README 第 6 行徽章 `version-0.2.0` 不一致 |
| `grep` 强制解包 / `try!` / `as!` / TODO / `print(` | `try!` 0，`as!` 0，`!` 57 处（51 macOS-only + 4 StemTechniqueLayer + 2 上报日志）；TODO/FIXME/HACK 真实标记 0；`print(` 46 处 |
| Theme.swift / Components.swift / 10 个点名文件通读 | 全部存在，行数见 §1.3 |
| docs/0.2.0/ 通读（phase-0-report、five-platform-regression、chen-test-notes、design-system、implementation-plan） | 对照见 §10.6 |
| 五平台矩阵逐项重查（未打开 0.2.0 回归文档） | 见 §7 |
| 播放器全链路通读（PlayerServiceIOS.swift 全文 2454 行等） | 见 §9 |
| **未执行** | **未跑 xcodebuild / Bitrise 构建；未跑任何单测/UI 测试；未跑模拟器/真机；未跑 Instruments；未复现任何 Bug/性能项** |

## 附录 B. 审计员分工

- UI/设计系统：DesignSystem 10 文件通读 + 全仓 token 调用点抽查。
- 存储/网络/缓存/下载：ImageCache、AudioCache、OfflineStore、下载会话、LX 运行时、安全现状 + 0.2.0 抽查 8 项。
- 五平台矩阵：9×5 核心 + 15 项扩展逐项重查（未看 0.2.0 回归文档）。
- 播放器/引擎：PlayerServiceIOS.swift 全文 + NowPlaying 全家 + Engine 目录守卫核对 + 全部 greps（见其附录）。

---

*报告结束。Phase 0 到此停止，不开始 Phase 1，等 chen 审核。*
