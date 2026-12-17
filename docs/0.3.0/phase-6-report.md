# 0.3.0 阶段 6（设置 / 设计系统）报告

## 概述

阶段 6 做三件事：① 强调色作文字的对比度缺口逐处清零（新立 `Theme.accentText` / `Theme.destructiveText` 两个 token，63 处 foregroundStyle + 19 处 tint + 38 处 role-destructive 全部枚举有结论）；② 设置页视觉统一复核 + 孤儿/死入口审计（0 死入口，两处数值不变的 token 拼写统一）；③ `settings.volume` 死键核实仍不存在，并清掉 strings 里两行孤儿 key。

工作分支 `hao-music-0.3.0-deep`，基于阶段 5 之后 HEAD fd21545。两腿各在独立 clone 里做（`HAoMusic2-p6a-contrast` 对比度、`HAoMusic2-p6b-settings` 设置页），由协调人逐条验过（对比度数值独立重算、残留 grep、括号平衡、pbxproj 接线计数）再合进主 clone；只改文件，由父 agent 验、提交、推、跑 Bitrise。详细逐处清单见 `docs/0.3.0/phase-6a-contrast-report.md`（82 行逐行表）。

## 适用 standing rules（动手前复述）

- **全改动跟主题走、用 theme 变量，绝不写死颜色**：新 token 是按 trait collection 解析的动态色，浅/深各有推导值；设置页两处改动只是数值不变的 token 拼写。8 种组合（4 主题 × 浅/深）都要能看——对比度在 6 种背景（白/黑/分组底/12% 淡底）上逐项算过。
- **强调色默认红 EC4949，破坏性操作固定默认强调色；不许紫色**：`destructiveText` 恒由默认红推导，不跟自定义强调色；预设仍是红/橙/绿/蓝/粉，无紫。
- **加什么删什么要逻辑通顺**：只换颜色 token，不增删控件、不改布局；strings 两行删前 grep 确认零引用；删后其余 volume key 仍有引用。
- **UI 不许粗糙**：只换颜色值，不动字号/字重/间距/圆角/阴影；设置页改动的值与 token 完全相同（16=Radius.detail，40=emptyStateIconSize）。
- **样式以最新 iOS 为准**：本阶段无动画/手势/玻璃改动，不涉及。
- **全页面视觉对齐**：只换颜色，不动任何几何量；设置页 11 个文件逐页扫过圆角/间距/字号/行高/inset。
- **播放器音量不动，设置页不新增音量入口**：Phase 2 加回的播放器音量未动；设置页无新增音量入口。
- **先想逻辑再动手**：上下文清单（浅/深 × 5 预设 + 默认红 × 任意自定义色、真实底色、播放器强制深色页、详情页跟画作翻 scheme、根 tint 共享代码）与同类位置核对见 § 逻辑地图。
- **慢可以，全部做完是底线**：对比度 63+19+38 处全部有结论、无待定；P2 两项（RoutePicker 注释、.orange）均已闭环。
- **验过才算做完**：本机无 Swift 工具链，本地 swiftc -parse 做不了；新测试已接进 pbxproj，以 Bitrise 日志测试总数为准；XCTAssert 里无 await；新文件类型全部先 grep 确认。
- **不要碰已决事项**：ChipButtonStyle 等有意拆分保持不变（diff 为 0）；`settings.volume` 死键不重加；4 套主题不新立项（品牌色 + 浅/深/跟随，按 Phase 6 原文）。
- **公开文本不提 Kumone/Coda**：报告与注释均未出现这两个名字。

## 改动清单

### 新增文件（3）

| 文件 | 内容 |
|---|---|
| `Tests/HAoMusicTests/AccentTextContrastTests.swift`（167 行） | 13 个新测试，覆盖对比度推导（见 § 测试） |
| `docs/0.3.0/phase-6a-contrast-report.md`（216 行） | 对比度腿详细报告：算数、逐处清单 82 行、决策 |
| `docs/0.3.0/phase-6-report.md`（本文件） | 阶段 6 总报告 |

### 修改文件（40）

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/DesignSystem/Theme.swift` | 新增 `accentText`、`destructiveText`（按 trait collection 解析的动态色；iOS `UIColor(dynamicProvider:)`、macOS `NSColor(name:dynamicProvider:)`，均为老 API）+ `effectiveAccentHex` + 私有 `textColor(baseHex:)`；补与 AccentColor.swift 同形的 AppKit/UIKit import |
| `Sources/HAoMusic/DesignSystem/AccentColor.swift` | 新增 5 个纯函数：`rgbComponents(ofHex:)`、`relativeLuminance(red:green:blue:)`、`contrastRatio(betweenHex:andHex:)`、`textSafeComponents(for:darkBackground:)`、`textSafeHex(for:darkBackground:)`（无 UIKit/AppKit 依赖，可离线断言） |
| `Sources/HAoMusic/Features/IOSMainWindow.swift` | 根 tint ×3：`.tint(Theme.accent)` → `.tint(Theme.accentText)`（见 § 决策：副作用） |
| `Sources/HAoMusic/HAoMusicMacApp.swift` | 根 tint ×3：同上 |
| `Sources/HAoMusic/Features/GlassTabBar.swift` | 选中 Tab 图标+标题 → `accentText` |
| `Sources/HAoMusic/Features/Shared/TrackList.swift`（7 行） | 播放中歌名、喜欢心、榜单名次/涨跌幅/NEW/名次变化数、选中勾 → `accentText` |
| `Sources/HAoMusic/Features/Pages/LoginSheet.swift` | 二维码失效图标、登录失败/短信/Cookie 文案、“获取验证码” → `accentText` |
| `Sources/HAoMusic/Features/Pages/MusicAccountsSection.swift` | 会员标题、“登录”按钮、账号操作 Menu 标签 + tint → `accentText` |
| `Sources/HAoMusic/Features/Player/NowPlayingControlsView.swift`、`NowPlayingMetadataView.swift`、`NowPlayingView.swift`、`Panels.swift`、`PlayerBar.swift`、`RoutePickerButton.swift`、`IOSPlaybackQueueView.swift` | 播放器 9 处激活 tint/喜欢心/歌词开关/队列按钮 → `accentText`（强制深色页，token 取深值 = 原色，见 § 决策） |
| `Sources/HAoMusic/Features/Pages/LocalMusicView.swift`、`DownloadedMusicView.swift`、`IOSLibraryView.swift`、`CustomSourcesSection.swift`、`StemModelsSettingsSection.swift`、`StorageSpaceView.swift`、`ShortcutSettingsView.swift`、`SmartPlaylistEditor.swift`、`WallpaperSettingsView.swift`、`DisclaimerView.swift`、`IOSUpdater.swift`、`QishuiHomeView.swift`、`PlaylistDetailHero.swift`、`SyncSettingsSection.swift`、`PlaybackHandoffBanner.swift`、`PlaybackHandoffList.swift`、`SidebarView.swift`、`SongCommentsView.swift`、`CommentShareCard.swift`、`TrackDownloadButton.swift`、`AutoMixDebugPanel.swift`、`SoundEffectsView.swift` | 其余强调色/破坏性红文字与图标 → `accentText` / `destructiveText`；页内 role-destructive 按钮 6 处加显式 `destructiveText`；根 tint 驱动的 Menu 标签/分享按钮 tint → `accentText`（逐处见 6a 报告 §4） |
| `Sources/HAoMusic/Features/Pages/AboutView.swift:171` | 字面圆角 16 → `Theme.Radius.detail`（值相同；同一 struct 的 fallback 分支 :177 已用该 token） |
| `Sources/HAoMusic/Features/Pages/WallpaperSettingsView.swift:91` | `.font(.system(size: 40))` → `.font(.system(size: Theme.Layout.emptyStateIconSize))`（值相同；EmptyStateView 同角色同值在用） |
| `Sources/HAoMusic/Resources/en.lproj/Localizable.strings` | 删 2 行孤儿 key：`"显示音量控制"` / `"关闭音量控制"`（删前全仓 grep 零引用） |
| `HAoMusic.xcodeproj/project.pbxproj` | 新测试文件接线（fileRef `171F2A52E06605FD4DF49070` 出现 3 次、buildFile `8CF30800FBD7AF7837414E74` 出现 2 次，见 § 接线） |

### 未改动（有意）

- `DesignSystem/ButtonStyles.swift`：ChipButtonStyle / LargeChipButtonStyle 全程未碰；`git diff` 中 ChipButtonStyle 相关行 = 0。
- 白字在强调色上（MusicAccountsSection:111/175 白勾在红圆点上、ChipButtonStyle、borderedProminent 三处、渐变按钮）：不是强调色文字，不动。
- 填充/描边/装饰：进度条/频谱/波形/阴影/描边、`.tint(Theme.accent)` 残留恰为 6 处填色/非文字（Cards:185、HomeDiscoverySections:138、FMView:191、DownloadedMusicView:370、StemModels:35、SoundEffectsView:232），不动。
- 系统拥有渲染的 role-destructive（`.alert` / `.confirmationDialog` / `Menu` / `contextMenu` 内约 25 处）：颜色由系统对话框/菜单渲染，app token 够不着，加修饰会被系统忽略——不动，见 § 决策。
- `SettingsView.swift`：布局一字未动（其“恢复默认”按钮靠根 tint 改色）。
- `CustomSourcesSection.swift:70/:200` 两处 `.orange`：原样保留。Theme 只有 `success`（绿）与 `destructive`（红）两个语义 token，无 warning/amber token，不自创 token。
- `IOSUpdater.swift:252` 的 `.orange`（更新器图标）：不在设置页，超出本腿范围，未碰。
- `SettingsView.swift:175` 的 `HStack(spacing: 14)`：14 不在 Spacing token 刻度上（12/16 之间），改 12 或 16 都是猜——未动。
- `RoutePickerButton.swift:115` 的注释：审计所指的 `VolumeControl` 字样 Phase 2 已修掉，当前注释是“为何用 popover 而不用 Menu”的有效说明，未删。
- `settings.volume` 死键、播放器音量：未动（见 § 死键核实）。

## 决策

### 对比度：审计的 3.7:1 属实，缺口只在浅色

协调人独立重算（Python WCAG，与 worker 的 Swift 浮点模拟逐项一致）：默认红 #EC4949 vs 白 **3.74**、vs 黑 5.62；绿 22C55E vs 白 2.28；橙 2.80、蓝 2.77、粉 3.53——5 预设 + 默认红在浅色下全部低于 4.5:1；深色下全部已达标（5.62–9.22）。图标（非文字，标准 3:1）同样不过：绿/蓝/橙在浅色下连 3:1 都不到，故图标与文字同换 token，不分开处理。

### 新 token 的推导：内目标 5.6:1，不是 4.5

- 浅色：先 `darker 0.20` 打底，再 5% 复合步进加深，直到 vs 纯白 ≥ **5.6**；深色：5% 步进提亮，直到 vs 纯黑 ≥ 5.6，达标即停、不设打底——5 预设 + 默认红深色下 0 步，**深色外观零变化**。
- 为什么是 5.6：真实底色不是纯白/纯黑——浅色分组底 #F2F2F7、12% 强调色淡底、深色分组底 #1C1C1E 都比纯色更接近文字色；目标 4.5 时橙/绿/蓝在 #F2F2F7 上只剩 4.11–4.15（仍不合格）；目标 5.6 后全部 ≥ 4.5。
- Token 实测（默认红）：浅 #B33737 vs 白 5.97 / #F2F2F7 5.35 / 12% 淡底 5.12；深 #EC4949（= 原色）vs 黑 5.62 / #1C1C1E 4.55。14 个任意自定义色六种背景最低 4.55，全部 ≥ 4.5。
- `Theme.accentDeep`（#C92929）不能当文字色：浅色 5.48 但深色只有 3.83——所以新立 token，不复用它。兜底：40 步封顶仍不达标回退纯黑/纯白（21:1）；非法 hex 回退默认红。
- 无大字 3:1 例外：全部按 4.5:1 做，无一处拿“大字”蒙混（40pt/34pt 图标本就可用 3:1，仍统一换了 token）。

### 根 tint 改色：接受副作用（协调人定）

`.tint(Theme.accentText)` 后，浅色下 Toggle 开关、Slider、进度条、segmented 选中段、文本选区高亮会由亮红变深红（仍是红色系，深色下完全不变）。接受的理由：tint 驱动的文字（15+ 个工具栏/borderless 按钮、“恢复默认”等）逐处改是打地鼠且必漏，根 tint 一处改即全类达标；开关变深红仍在主题红色系内、无色相变化。替代方案（根 tint 改回、逐个按钮加显式前景）会留下 Menu/对话框项修不了，且多 15+ 处散落修改——不取。真机抽查时重点看设置页开关颜色（见 § 未验证项）。

### 系统菜单/对话框里的破坏性红：接受为系统行为

`.alert` / `.confirmationDialog` / `Menu` / `contextMenu` 内的“删除/移除”仍由系统渲染（系统红 #FF3B30 vs 白 3.55，低于 4.5），app 侧改不了。接受为系统行为、不列为本阶段尾巴；若要动，只能把这些确认框改成自绘 sheet，另立项。

### 设置页视觉统一：只两处数值不变的 token 拼写

11 个设置相关文件逐页扫过字面圆角/间距/字号/颜色：无其余与 token 不一致处。全范围无写死颜色（`.red/.blue/.green/.purple/.pink/.yellow` 均为 0；`Color(hex:)` 仅用于强调色预设色板数据）。其余字面值均为有注释的既定值或无对应 token，逐项见 6b 腿的“检查过但未改”清单（协调人已验）。

### 孤儿/死入口审计：0 个

设置页每一行逐个核对绑定属性在别处的真实读者：播放设置（音质 16 处读者、音效预设真实生效链、常亮/同时播放/灰歌解锁均有读者）、音乐来源（导入/导出/重排/测延迟/删除均有通路，上下文菜单按条件设防）、外观（主题/强调色经 storedCustomAccentHex → Theme.accent 生效、可视化三件套关闭时正确禁用、壁纸选图/删除均有通路）、智能歌单排序、存储空间（已下载行双处理点、清除按钮忙/0 字节时禁用）、iCloud 同步、关于（链接均为有效 https、开源许可带捆绑解析 + 兜底）、macOS 专属（AutoMix/分离模型/菜单栏/快捷键均有读者）、导航完整性（iOS 5 个 case、macOS 4 个 case 全覆盖）。无需修复的观察：“增强过渡”开关在未装人声模型时禁用、无文字说明——但下载按钮就在同一 section 正下方，逻辑通顺，属可发现的修复路径，未加文案（不自创文案）。

### settings.volume 死键核实

- `grep -rn "settings\.volume" Sources/ Tests/` → 0 命中；`SettingsManager.swift` 里 `volume` → 0 命中；`Keys.volume` / `"settings.volume"` → 0 命中；`VolumeControl` 全仓 → 0 命中。审计所指的 `:134` 处死键 Phase 2 已删，本阶段只核实、不重加。
- strings 清理：en.lproj 删 2 行孤儿 key（见 § 改动清单）；保留的 volume key 均有引用，不删（`"音量"` NowPlayingControlsView:203 accessibilityLabel、`"增加音量"/"减少音量"` ShortcutManager:114-115 快捷键文案）。zh-Hans 无“显示/关闭音量控制”key，无需动。
- 播放器音量（Phase 2 的引擎接线）未动。

## 逻辑地图（改动触到的上下文）

- 浅/深 × 5 预设 + 默认红 × 任意自定义色（SettingsView:171 已确认是 ColorPicker + 5 预设）；真实底色：系统底（白/黑）、分组底（#F2F2F7 / #1C1C1E，Form 行）、12%/10%/7% 强调色淡底（图库 tile、接续胶囊、退出登录胶囊）、玻璃（mini 播放器、Tab 栏、Hero 胶囊）、画作底（播放器黑纱 + 模糊封面）。
- 按钮白字不受影响：白字在强调色填充上（ChipButtonStyle、borderedProminent、渐变按钮）一律不动；`Theme.accent` 作填充/描边/阴影/进度条/频谱处一律不动。
- 播放器是强制深色页：`NowPlayingView:211 .preferredColorScheme(.dark)` + 黑纱 0.20–0.79，浅色系统下播放器内仍是深底——`accentText` 按 trait collection 解析，在播放器内自动取深色值（= 原色），与 `.primary` 在播放器内显白是同一机制。
- 详情页跟画作走：`DetailArtworkBackground` 按画作亮度翻 scheme，token 跟着翻，与底色一致。
- 共享代码：根 tint（IOSMainWindow ×3、HAoMusicMacApp ×3）同时驱动工具栏按钮、borderless 按钮、Link、Toggle、Slider、进度条——见 § 决策。
- 新调用逐个 grep 到真实声明：`Color(hex:)` 是 failable `init?(hex:)`（AccentColor.swift:14），`effectiveAccentHex` 里 `Color(hex: hex) != nil` 合法；`UIColor(dynamicProvider:)`、`NSColor(name:dynamicProvider:)` 均为老 API；`Theme.accentPresets` / `Theme.defaultAccentHex` 均真实存在。
- 隔离：`textSafeComponents` 等 5 个新函数是 `Color` 上的纯 static（只碰入参 + `Theme.defaultAccentHex` 常量）；`accentText` / `destructiveText` 是非隔离 static var（读 UserDefaults，不碰 @MainActor 单例，与 `Theme.accent` 同款写法）。

## 测试（新增 13，预期总数 276）

| 文件 | 新增 | 内容 |
|---|---|---|
| `AccentTextContrastTests.swift`（新） | 13 | 原色浅色不合格（默认红 3.74 实测，断言区间 3.7–3.8）、原色深色已达标、浅 token 在白/#F2F2F7/12% 淡底上 ≥ 4.5、浅 token 必深于原色、深 token 对 5 预设与原色完全相同、深 token 在黑/#1C1C1E/12% 淡底上 ≥ 4.5、14 个任意自定义色六种背景全 ≥ 4.5、深蓝自定义深色必提亮、非法 hex 回退默认红、输出恒为合法 hex、contrastRatio 拒非法 hex 且白/黑=21、黑/黑=1 |

铁律遵守：新调用先 grep 到真实声明再写；无 `HAoTestSupport.track` 调用（纯颜色数学不需要）；`XCTAssert*` 里无 await（grep `XC[A-Za-z]*([^)]*await` 为 0）；无浮点数组断言（逐值 `XCTAssertGreaterThanOrEqual`，21/1 两处用标量 `accuracy: 0.001`）；新测试类无需 `@MainActor`（被测函数是纯 static）。

### 接线（pbxproj，两处 × 1）

- AccentTextContrastTests.swift：fileRef `171F2A52E06605FD4DF49070`（出现 3 次）、buildFile `8CF30800FBD7AF7837414E74`（出现 2 次），与 Phase 5 的接线模式一致；两个 ID 在接线前 grep 为 0（无冲突）。文件名本身出现 1 次（PBXFileReference 的 path），与既有模式一致。

## 本地验证（已做）

- **本机无 Swift 工具链**：`swiftc` 不在 PATH，全盘也找不到——本地 `swiftc -parse` 做不了（与 Phase 5 相同）。真正的门是 Bitrise，见 § 未验证项。
- 替代验证（协调人独立做过）：
  - 对比度数值 Python WCAG 独立重算，与 worker 的 Swift 浮点模拟逐项一致：EC4949 vs 白 3.74、vs 黑 5.62；B33737 vs 白 5.97、vs #F2F2F7 5.35；22C55E vs 白 2.28；147437 vs 白 5.86、vs #F2F2F7 5.25；EC4949 vs #1C1C1E 4.55；C92929 vs 黑 3.83；FF3B30 vs 白 3.55。
  - 残留 grep：`foregroundStyle(Theme.accent)` / `foregroundColor(Theme.accent)` 残留只剩 Theme.swift 注释里的提及；`foregroundStyle(Theme.destructive)` 残留 0；`.tint(Theme.accent)` 残留恰为 6 处填色/非文字。
  - 括号平衡：对比度腿全部改动 Swift 文件花括号/方括号/圆括号差值均为 0。
  - 全仓 diff 抽查：每个被删行都含 accent/destructive/foreground/tint（无顺手改动）；除两个 token 文件外只有 TrackList.swift 一个 7/7 换行块。
  - 设置腿复核：diff 与汇报一致（3 文件 +2/−4）；删掉的 strings key 中英文全仓 grep 均为 0 引用；ChipButtonStyle 相关 diff 行 0；`Theme.Radius.detail` = 16、`Theme.Layout.emptyStateIconSize` = 40 已核对。

## 未验证项

- **Bitrise primary（下一次 #91）**：预期 **276/276**（263 + 13）。重点看：新测试文件是否真的跑了（日志里的测试总数必须等于 276，#79 的教训）；SwiftUI 文件（35 个调用点文件 + Theme.swift 的动态色）只在 Bitrise 编译；`UIColor(dynamicProvider:)` / `NSColor(name:dynamicProvider:)` 两处平台分支只在 Bitrise 编译（macOS 分支 iOS 构建不编译）。
- **真机验证清单**（chen 手机，Phase 6）：
  1. 浅色下抽查：默认红与绿预设的播放中歌名、Tab 栏选中态、登录页文案、设置页开关颜色（开关由亮红变深红，仍是红色系——见 § 决策）。
  2. 深色下抽查：同一批位置外观与 0.1.8 一致（深色 token = 原色，零变化）。
  3. 播放器内喜欢心在浅色系统下仍为亮红（强制深色页）。
  4. 自定义一个极浅色（如黄色）后，歌名/Tab 栏/按钮文字仍可读。
  5. 设置页两处 token 改动数值与原来完全相同，预期无任何视觉变化。
  6. 系统对话框/菜单里的“删除/移除”仍是系统红（系统行为，不可改，见 § 决策）。

## 已知缺口 / 后续腿（不属于本阶段）

- **系统菜单/对话框破坏性红**：见 § 决策；如要动，须把确认框改自绘 sheet，另立项。
- **SoundEffectsPage 视觉统一**：设置页“音效”行的目的地（`SoundEffectsView.swift:45`），不在本腿列出的 11 个文件内——本腿只核实了它存在且预设真实生效，未对它做视觉统一；如需做，另派一腿。
- **CustomSourcesSection / IOSUpdater 的 `.orange`**：无 warning 语义 token，原样保留；如以后立 warning token，再统一换。
- **网格骨架 375pt 溢出约 5pt**（Phase 5 遗留）：未动。

## 开放选择 + 推荐（交父 agent 定，不发问题卡片）

1. **根 tint 副作用**：浅色下 Toggle/Slider/进度条变深红。推荐：接受（见 § 决策）；替代方案是根 tint 改回 + 15+ 处逐个加显式前景，且 Menu/对话框项仍修不了。
2. **系统菜单/对话框破坏性红**：推荐接受为系统行为；若要动，另立自绘确认框一腿。
