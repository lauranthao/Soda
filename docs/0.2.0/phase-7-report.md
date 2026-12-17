# Phase 7 报告 — Settings（设置分组 + 可视化位置 + 智能歌单排序）

- 分支：`hao-music-0.2.0-deep`（HAoMusic2），基于 Phase 6 提交 `8ab41c6`
- 状态：**DONE — Bitrise primary #62 SUCCESS（2026-12-02 01:15，2m08s，176/176，0 失败）。**

## 0.1 Bitrise primary #61 FAILED（2026-12-02 01:06，8 个编译错，0 测试）

- 8 处 `Missing argument for parameter 'id' in call`，全在 `Tests/HAoMusicTests/SettingsTests.swift`：62:41、62:65、63:41、63:65、64:41、64:65、64:89、78:69。
- 根因：8 次 `HAoTestSupport.track()` 调用都没传参，但 `TestHelpers.swift:13` 的声明是 `static func track(id: Int, name: String = "Song") -> Track`——`id` 没有默认值。协调人写测试时凭记忆当成了无参调用（Phase 3/5 教训同款：新 helper 先 grep 确认签名再调用）。
- 修复（主 agent）：8 处调用各补一个不同的 `id:`（1–7 与 1），测试逻辑不变；parse 已过。教训已记进 AGENTS.md：调用测试 helper 前先读它的声明，`id` 这类必填参数不能凭记忆省略。
- **重跑 primary #62 SUCCESS（2026-12-02 01:15，2m08s，176/176，0 失败；结果已记进本报告，提交待补）。Phase 7 正式 DONE。**
- 规则复述：开工前已按任务书复述 7 条适用规则 + Phase 3/4/5/6 教训；无规则冲突，未就地决定任何冲突项（拿不准的选择全在 §6/§11）。

## 0. 结论

- **设置页重分组**：`SettingsView` 的 Form 从“播放 / 杂项 / 外观 / 存储”改成“播放设置 / AutoMix（macOS）/ 音乐来源 / 外观设置 / 智能歌单 / 存储设置 / 通用（macOS）/ 同步 / 关于”。“杂项”整个解散——播放页常亮、允许与其他应用同时播放是播放行为，进“播放设置”；灰色歌曲解锁 + 音源是来源，进“音乐来源”。零孤儿设置：原“杂项”的两个开关都有了归属，没有任何一行被删掉不留去处。
- **可视化位置（新设置）**：`VisualizerPosition`（`.belowTitle` 标题下方 / `.bottom` 底部），默认 `.belowTitle` = Phase 4 行为。开关 + 模式 + 位置三行都在外观设置里，位置 Picker 随开关禁用。播放器三处落点（iOS classic、macOS classic、regular 左栏）各有两个放法，共 6 个落点，抽成一个 `visualizerStrip` helper，不再三处重复写同一块。`.bottom` 时 strip 在 transport 下面、整列最底，读全屏歌词时仍可见；MiniLyrics 照旧 flex（SE 矮屏 + ring 模式下 MiniLyrics 可缩向 0，Phase 4 已接受的 graceful 行为）。
- **智能歌单排序（新设置）**：`SmartPlaylistSortOrder`（`.created` 创建时间 / `.name` 名称 / `.matchCount` 匹配数），默认 `.created` = Phase 5 的保存顺序。排序是纯函数 `SmartPlaylist.sorted(_:by:matches:)`，放在模型上（不是 `@MainActor` 的 Store 上——放 Store 上测试调不到，Phase 5 #57 同款隔离错）；两个列表入口（智能歌单页、`我的`页）都调它。`.matchCount` 按匹配数降序，同数按名称排，顺序在刷新之间不抖动；没有 matches 条目算 0。
- **智能歌单刷新配置：零新增**（Phase 5 §6.7 的决定不变）：刷新发生在视图出现与增删改之后，不需要用户配的就不加。
- **LoginSheet 两处 `.system(size: 34)`：不改**（见 §5.2）——核实后是 QR 覆盖层的状态图标（过期 / 已扫），不是标题；改读 `pageTitle` 会把图标渲染成粗体，是视觉改动 + token 误用。Phase 2 的认领是误数。
- **`settings.volume` 死键：评估完，不删**（见 §5.3）——全仓再确认只有声明一行，零读取、零 UI 绑定；删除要 chen 先点头，不塞进本阶段提交。
- 新增 **1 个测试文件（10 个测试）**，总数 166 → **176**。改动 9 个已有文件 + pbxproj（+4）。
- 本地检查：`swiftc -parse` **8/8 通过**（仅语法筛查）；磁盘审计 282 个 app 文件、缺失 2 个（已知 `+` 文件名误报，Phase 0–6 同款，本阶段未碰）；pbxproj 严格解析通过（687 个对象，685 + 2）。
- 待主 agent：提交、Bitrise primary #61，然后派 Phase 8。

## 1. 改动清单

### 1.1 新增文件（1 个）

| 文件 | 行数 | 内容 |
|---|---|---|
| `Tests/HAoMusicTests/SettingsTests.swift` | 82 | 10 个测试：可视化位置 3 / 排序枚举 2 / `SmartPlaylist.sorted` 5（纯逻辑，不碰单例、不碰网络、不碰 UserDefaults） |

### 1.2 修改的文件（9 个）

- `Features/Pages/SettingsView.swift`：重分组 + 位置 Picker + 排序 Picker（见 §1.2.1）。
- `Core/Storage/SettingsManager.swift`（+19）：两个新键 + 两个 `@Published` 属性 + init 里两行（见 §1.2.2）。
- `Features/Player/VisualizerStyle.swift`（+20）：`VisualizerPosition` 枚举。
- `Core/Models/SmartPlaylist.swift`（+45）：`SmartPlaylistSortOrder` 枚举 + `SmartPlaylist.sorted` 纯函数。
- `Features/Player/NowPlayingView.swift`：`visualizerStrip` helper + 6 个落点（见 §1.2.3）。
- `Features/Pages/SmartPlaylistView.swift`：列表页读排序后的数组。
- `Features/IOSLibraryView.swift`：`我的`页智能歌单行读排序后的数组。
- `Features/Pages/SettingsView.swift` 之外：`Resources/zh-Hans.lproj/Localizable.strings`（+11 键）、`Resources/en.lproj/Localizable.strings`（+11 键）。
- `HAoMusic.xcodeproj/project.pbxproj`（+4 行，687 对象）：新测试文件四项引用（FileReference + BuildFile + 组内引用 + Tests Sources 段引用）。

#### 1.2.1 SettingsView.swift 改动明细

- 新顺序：`MusicAccountsSection`（顶部身份卡，不动）→ `Section("播放设置")` → `#if os(macOS) AutoMixSettingsSection()` → `Section("音乐来源")` → `Section("外观设置")` → `Section("智能歌单")` → `Section("存储设置")` → `#if os(macOS) Section("通用")` → `SyncSettingsSection()` → `AboutSections`。
- “播放设置”：音质 Picker + caption、音效 link（iOS）、播放页常亮 + caption（iOS，原“杂项”）、允许与其他应用同时播放 + caption（iOS，原“杂项”）。
- “音乐来源”：灰色歌曲解锁 Toggle + 新 caption“需要已导入的自定义音源”、音源 link。
- “外观设置”：原内容全留；可视化三行连在一起——开关、模式 Picker、位置 Picker（`.disabled(!settings.visualizerEnabled)`，与模式 Picker 同款）。
- “智能歌单”：单行，排序 Picker。
- “存储设置”：存储空间 link（原“存储”改名）。
- “通用”（macOS）、同步、关于：**一行没动**。
- 旧分组名全仓零残留：`Section("杂项")` / `Section("播放")` / `Section("外观")` / `Section("存储")` 在 SettingsView 里是 0 处（grep 验证，§9）。

#### 1.2.2 SettingsManager.swift 改动明细

- 新键：`settings.visualizerPosition`、`settings.smartPlaylistSort`（`Keys` 内，与 `visualizerMode` 相邻）。
- 新属性（照现有模式：`settings.*` 键 + `@Published` + `didSet` 写盘）：
  - `visualizerPosition: VisualizerPosition`，init 读 `defaults.string(...).flatMap(VisualizerPosition.init) ?? .belowTitle`。
  - `smartPlaylistSort: SmartPlaylistSortOrder`，init 读 `defaults.string(...).flatMap(SmartPlaylistSortOrder.init) ?? .created`。
- **旧 init 一行没动**：diff 证据——init 区域只加了 2 行，其余行零改动（见 §9）。旧键缺失时走默认值（新键本来就没有旧数据）；存过非法 rawValue 时 `flatMap` 得 nil → 走默认值，不崩。

#### 1.2.3 NowPlayingView.swift 改动明细

- 新 helper（`classicCompactLayout` 之前）：
  ```swift
  @ViewBuilder
  private var visualizerStrip: some View {
      if settings.visualizerEnabled {
          NowPlayingVisualizerView()
              .frame(height: settings.visualizerMode.height)
      }
  }
  ```
  关了就是空视图、无间隙——Phase 4“关了 strip 消失”的行为不变。
- 6 个落点（`visualizerStrip` 全仓共 7 处引用 = 1 定义 + 6 落点，grep 验证）：
  | 落点 | `.belowTitle` | `.bottom` |
  |---|---|---|
  | iOS classic（`classicCompactLayout` iOS 分支） | artwork 层内，标题下方（原 Phase 4 位置） | transport 之后、整列最底 |
  | macOS classic（同函数 `#else` 分支） | artwork 层内，标题下方 | transport 之后、整列最底 |
  | regular 左栏（`leftColumn`） | 标题下方（原 Phase 4 位置） | scrubber + controls 之后、底部 Spacer 之前 |
- 每处落点的 Phase 4 注释都已更新，写明位置由 Phase 7 的设置决定。
- 黑胶 / 沉浸 / 简约：仍无 strip（Phase 4 的决定不变）；迷你播放器：仍无（Phase 4 的后续候选，不动）。

#### 1.2.4 排序接线明细

- `SmartPlaylist.sorted(_ playlists:by:matches:)`：`.created` 原样返回；`.name` 用 `localizedCaseInsensitiveCompare`（与 `LocalMusicView.swift:30` 同款比较器）；`.matchCount` 按匹配数降序，同数按名称排；无 matches 条目算 0。
- `SmartPlaylistListView`：加 `@EnvironmentObject private var settings: SettingsManager`，`ForEach(store.playlists)` → `ForEach(SmartPlaylist.sorted(store.playlists, by: settings.smartPlaylistSort, matches: store.matches))`。视图在 body 求值时读 `settings.smartPlaylistSort`，SwiftUI 因此订阅 SettingsManager——改排序立即重排，不用等 Store 刷新。
- `IOSLibraryView`：同款——加 `@EnvironmentObject private var settings: SettingsManager`，`:184` 的 `smartPlaylistList(smartPlaylists.playlists)` 改调 `SmartPlaylist.sorted(...)`。空态判断仍用 `store.playlists.isEmpty`（顺序无关）。
- 故意没在 Store 上加 `sortedPlaylists` 计算属性：Store 读 `SettingsManager.shared` 的话，设置变了 Store 不发 `objectWillChange`，界面会 stale 到下次 Store 刷新才变。视图层直接调静态函数是唯一正确的接线。
- `SmartPlaylistStore.swift`：**零改动**。

### 1.3 未碰的文件（明确）

`MusicAccountsSection.swift`、`AudioSourcesPage.swift`、`CustomSourcesSection.swift`、`SoundEffectsView.swift`、`Theme.swift`（无新 token 需求）、`StorageSpaceView.swift`、`AboutView.swift`、PlaybackEngine / PlayerService / PlayerServiceIOS、全部平台 API、缓存/下载/断点续传、歌词/评论/均衡器/CarPlay/后台播放、五平台能力。`settings.volume` 死键未动（仍只有声明，§5.3）。`LoginSheet` 两处 `.system(size: 34)` 未动（§5.2）。

## 2. 新设置一览

| 设置 | 键 | 类型 | 默认值 | 生效方式 |
|---|---|---|---|---|
| 可视化位置 | `settings.visualizerPosition` | `VisualizerPosition` | `.belowTitle` | 立即——`@Published` + 视图读 `settings.visualizerPosition`，切了就换位 |
| 智能歌单排序 | `settings.smartPlaylistSort` | `SmartPlaylistSortOrder` | `.created` | 立即——同上，改了就重排 |

- 可视化开关 / 模式：Phase 4 已有，本阶段只收进分组，不改行为。开关立即生效（关了 strip 消失，tick 停）——Phase 4 的行为不变。
- 智能歌单刷新配置：**不加**（§0）。刷新仍在视图出现与增删改之后。

## 3. 视觉对齐（主题变量 + 现有行形）

- 本阶段**零新增界面元素**：位置 Picker、排序 Picker 都是现有 Picker 行形（`Text(...).tag(...)` + `ForEach(allCases)`），与音质 / 主题 / 播放页模式三行同款。
- 颜色：零紫色（grep 验证，§9）；零新增硬编码颜色；新行没有 `foregroundStyle(Theme.accent)` 小字正文，无需改 `accentDeep`。新增 caption（“需要已导入的自定义音源”）用 `Theme.Typography.caption` + `.secondary`，与同页其他 caption 同款。
- 深浅色：无新配色，无 light-only 代码；新设置行全部走 Form 默认样式，跟随系统。
- 分组标题是 `Section("…")` 字符串，全部进本地化（§4）。

## 4. 本地化

- 新增 11 个键，中英各一份（zh 用 identity 值，en 真翻译；Phase 4 模式）：
  | 键 | en |
  |---|---|
  | 播放设置 | Playback Settings |
  | 音乐来源 | Music Sources |
  | 外观设置 | Appearance Settings |
  | 存储设置 | Storage Settings |
  | 可视化位置 | Visualizer Position |
  | 标题下方 | Below Title |
  | 底部 | Bottom |
  | 智能歌单排序 | Smart Playlist Order |
  | 创建时间 | Date Created |
  | 匹配数 | Match Count |
  | 需要已导入的自定义音源 | Requires imported custom sources |
- “智能歌单”与“名称”两键已在两文件各存在 1 处，**没有重复加**（零重复键：两文件 `sort | uniq -d` 均为空，§9）。
- 枚举 `displayName` 全部走 `String(localized:)`；测试只断言非空与 case 数，**不**断言本地化文案（Phase 5 的 locale 陷阱）。

## 5. 决定事项

### 5.1 分组顺序

播放设置 → AutoMix（macOS，播放行为）→ 音乐来源 → 外观设置 → 智能歌单 → 存储设置 → 通用（macOS）→ 同步 → 关于。账户身份卡仍在最顶（iOS 设置页惯例）。AutoMix 从原来的“杂项之后”挪到播放设置之后——它是播放行为，跟播放设置挨着比跟音乐来源挨着合理。

### 5.2 LoginSheet 两处 `.system(size: 34)` —— 不改（Phase 2 认领是误数）

- 核实：`LoginSheet.swift:170` 与 `:186` 是 `Image(systemName: "arrow.clockwise.circle.fill")` / `"checkmark.circle.fill"`——QR 覆盖层的状态图标（二维码过期 / 已扫码），**不是标题**。
- 改读 `Theme.Typography.pageTitle`（`.largeTitle.bold()` = 34pt 粗体）会把这两个符号渲染成粗体——是状态图标的视觉改动 + token 误用。Phase 2 把它当标题是误数，与 56pt 头像三连误数同款。
- 结论：两处保持原样；本阶段不产生任何改动。

### 5.3 `settings.volume` 死键 —— 评估完，不删

- 再确认（2026-12-02，全仓 grep）：`settings.volume` 只有 `SettingsManager.swift:134` 一处声明。其他 "volume" 命中全是引擎内部（`AVAudioNode.volume`、`masterMixer.outputVolume`、deck 的 `playerNode.volume`），**不是**用户设置键、不是音量 UI。
- 建议（供主 agent 在交付时定，**不**进本阶段提交）：在以后的清理里删掉这一行声明——零读取、删了不留孤儿；但删键要先报 chen（Phase 0 的约定），所以本阶段不动它。
- 音乐播放器里永远不许加音量 UI——chen 的铁律，本阶段零音量 UI。

### 5.4 危险操作

- 清除缓存不在设置页：它在 `StorageSpaceView`（存储页）上，每类一个带确认 alert 的破坏性“清除”按钮——“危险操作单独突出”的要求在那里已满足。设置页本身没有危险操作（退出登录在“我的”页，不在设置里）。本阶段无需改动。

### 5.5 排序函数放哪里

- 放 `SmartPlaylist` 模型的静态纯函数，不放 `@MainActor` 的 `SmartPlaylistStore`——放 Store 上，静态方法默认被主 actor 隔离，测试（同步非隔离上下文）调不了，正是 Phase 5 #57 的坑。模型是普通 struct，无隔离问题，测试可直接调。

## 6. 逐项回归检查表

| 检查项 | 结果 | 证据 |
|---|---|---|
| 旧设置升级后全部保留 | ✅ | `SettingsManager.init` diff：只加了 2 行，旧行零改动（§9）。新键缺失 → 默认值；非法 rawValue → `flatMap` 得 nil → 默认值 |
| 新设置开关立即生效 | ✅（代码层面） | `@Published` + `didSet` 写盘 + 视图在 body 读设置值；排序视图订阅 SettingsManager，改了就重排；位置视图读 `settings.visualizerPosition`，切了就换位。真机目视待验证（§10） |
| 深浅色 + 跟随系统可读 | ✅（代码层面） | 零新配色、零硬编码颜色、零 light-only 代码；新行走 Form 默认样式。真机目视待验证（§10） |
| 分组有层次，无孤儿设置 | ✅ | 旧“杂项”两开关进了播放设置；解锁 + 音源进了音乐来源；“播放/外观/存储”旧名零残留（§9） |
| 危险操作单独突出 | ✅ | 清除缓存在存储页，带确认 alert（§5.4）；设置页无危险操作 |
| 五平台能力 / 播放引擎 / 缓存 / 下载 / 歌词 / 评论 / 均衡器 / CarPlay / 后台播放 | ✅ 未破坏 | 以上文件全部未碰（§1.3）；改动只触及设置页、播放器 strip 落点、智能歌单列表顺序 |
| 现有 166 个测试不删不坏 | ✅（本地计数） | 总数 166 → 176，新增 10 个，旧测试文件零改动。编译 + 通过待 Bitrise（§10） |
| 新设置不控制不存在的功能 | ✅ | 位置控制真实存在的 strip（三处落点）；排序控制真实存在的列表（两处入口）；刷新配置不需要就不加（§2） |
| 音乐播放器零音量 UI | ✅ | 全仓零新增音量 UI；`settings.volume` 未动（§5.3） |
| 全仓零紫色 | ✅ | grep 验证（§9） |

## 7. 发现的问题

- **无新 bug。** 审计时发现的两件事都是“不改”的决定：LoginSheet `.system(size: 34)` 是状态图标不是标题（§5.2）；`settings.volume` 是死键但删键要 chen 点头（§5.3）。
- **磁盘审计的 2 个 NO_FILEREF 是已知误报**：`CachingAudioResourceLoader+Delegates.swift` 与 `SyncRecord+Presentation.swift`——两个文件名都带 `+`，是审计脚本的已知误报类（Phase 0–6 同款）；本阶段未碰这两个文件。`SettingsTests.swift` 不在缺失列表里，说明四项 pbx 引用都对上了。

## 8. 测试

- 新文件 `Tests/HAoMusicTests/SettingsTests.swift`（82 行，10 个测试）：
  - `VisualizerPosition`：raw 往返、case 数 == 2、displayName 非空（3 个）。
  - `SmartPlaylistSortOrder`：raw 往返、case 数 == 3（2 个）。
  - `SmartPlaylist.sorted`：`.created` 保持保存顺序、`.name` 大小写不敏感排序（英文名 "Banana"/"Apple"/"Cherry"，避 locale）、`.matchCount` 降序 + 同数按名称、空进空出、无 matches 条目算 0（5 个）。
- **SettingsManager 的默认值测不了**：private init + 单例，无从在测试里构造——靠 §6 回归表 + init diff 证据覆盖，不写假测试充数。
- 旧测试文件：**零改动**。总数 166 → 176（`grep -rh "func test" Tests/ = 176`）。

## 9. 本地验证证据

- `swiftc -parse`（Linux Swift 6.2，**仅语法筛查，不是编译证明**）：8/8 通过，零输出——`VisualizerStyle.swift`、`SettingsManager.swift`、`SmartPlaylist.swift`、`SmartPlaylistView.swift`、`IOSLibraryView.swift`、`NowPlayingView.swift`、`SettingsView.swift`、`SettingsTests.swift`。
- 磁盘审计：`python3 ~/workspace/.tmp/disk-phase-audit.py`——282 个 app 文件，缺失 2 个（§7 的已知 `+` 误报）；`SettingsTests.swift` 已注册。
- pbx 严格解析：`python3 ~/workspace/.tmp/pbx_strict_parse.py`——PARSE OK，687 个对象（685 + 2：FileReference + BuildFile）。pbx diff 目视过：4 行插入，tab 缩进正确，无 `);` 错位。
- 关键 grep：
  - `visualizerStrip`：7 处 = 1 定义 + 6 落点。
  - 旧分组名：`Section("杂项")` / `Section("播放")` / `Section("外观")` / `Section("存储")` 在 SettingsView 里 0 处；新分组 6 处（播放设置 / 音乐来源 / 外观设置 / 智能歌单 / 存储设置 / 通用）。
  - `func test` 总数：176（166 + 10）。
  - strings 零重复键：zh / en 各 `sort | uniq -d` 为空。
  - 零紫色：无 `purple` / `Color.purple` 新增（本阶段零新增颜色）。
  - `settings.volume`：仅 `SettingsManager.swift:134` 声明一行。
- `git diff --stat`：10 个文件改动（202 insertions / 43 deletions）+ 1 个新文件（`SettingsTests.swift`，untracked）。`SettingsManager.swift` diff：init 只加 2 行。

## 10. 尚未完成的任务（待验证，勿写成通过）

- **Bitrise primary #61**：编译 + 166 个旧测试 + 10 个新测试（176 个）全过。本地 parse 只是语法筛查——类型 / 隔离 / 可用性错误只有 xcodebuild 能验。特别注意两处本地验不到的：`SmartPlaylist.sorted` 在 `@MainActor` 视图里的调用（`sorted` 本身是模型静态纯函数，应无隔离问题，但以 Bitrise 为准）；`VisualizerPosition` / `SmartPlaylistSortOrder` 的 `String(localized:)` 在 iOS 16 部署目标下的可用性（与 `VisualizerMode` / `SmartPlaylistMatchMode` 同款写法，Phase 4/5 已过 Bitrise）。
- **真机目视**：设置页新分组在 iPhone 上的层次（各组标题、行高）；可视化位置切到底部后 strip 是否确实在 transport 下面、读全屏歌词时是否可见；智能歌单排序三档切换是否立即重排（`我的`页 + 列表页）；深浅色 + 跟随系统。
- **macOS 目视**：macOS classic 底部 strip 落点、AutoMix 在播放设置之后的位置、通用组——Bitrise 验不到（工程纯 iOS 目标），需 Mac 目视。
- **旧设置升级保留的真机验证**：已装旧版的设备升级后，全部设置值不变（代码证据是 init diff，设备证据待 chen 手机）。

## 11. 需要主 agent 决定的事

- **`settings.volume` 死键的去留**：建议在以后清理时删掉一行声明（§5.3），但删之前要报 chen——请主 agent 在交付时定，不要塞进本阶段提交。
- **提交 + Bitrise primary #61**：本阶段不提交、不触发 Bitrise（任务书规定），请主 agent 接手。
- **Phase 8 派发**：本阶段完成后可派 Phase 8（锁屏）。

## 附：完整改动文件清单

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Features/Pages/SettingsView.swift` | 重分组 + 位置 Picker + 排序 Picker |
| `Sources/HAoMusic/Core/Storage/SettingsManager.swift` | +2 键、+2 属性、init +2 行 |
| `Sources/HAoMusic/Features/Player/VisualizerStyle.swift` | +`VisualizerPosition` 枚举 |
| `Sources/HAoMusic/Core/Models/SmartPlaylist.swift` | +`SmartPlaylistSortOrder` 枚举、+`SmartPlaylist.sorted` |
| `Sources/HAoMusic/Features/Player/NowPlayingView.swift` | +`visualizerStrip` helper、6 个落点 |
| `Sources/HAoMusic/Features/Pages/SmartPlaylistView.swift` | 列表页调排序后数组 |
| `Sources/HAoMusic/Features/IOSLibraryView.swift` | `我的`页智能歌单行调排序后数组 |
| `Sources/HAoMusic/Resources/zh-Hans.lproj/Localizable.strings` | +11 键 |
| `Sources/HAoMusic/Resources/en.lproj/Localizable.strings` | +11 键 |
| `Tests/HAoMusicTests/SettingsTests.swift` | 新文件，10 个测试 |
| `HAoMusic.xcodeproj/project.pbxproj` | +4 行（新测试文件四项引用） |
