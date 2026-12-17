# 0.3.0 Phase 6a — 强调色作文字的对比度缺口（第一腿）

> 只做本腿：强调色 / 破坏性红作文字的对比度缺口逐处清零。不提交、不推送、不触发构建、不合 master，改完由协调人验、提交、推。
> HEAD：fd21545（Phase 5 之后），分支 hao-music-0.3.0-deep，工作地点 `HAoMusic2-p6a-contrast`。

## 铁律确认（动手前逐条复述）

1. 全改动跟主题走、用 theme 变量，绝不写死颜色；浅/深都要验——本腿 token 按 trait collection 解析，浅/深各有推导值，测试断言覆盖白/黑/分组底/12% 淡色底共 6 种背景。
2. 强调色默认红 EC4949，破坏性操作固定默认强调色（破坏性文字只用更深的红，不换色）；无紫色——`destructiveText` 恒由默认红推导，不跟自定义强调色。
3. 加什么删什么逻辑通顺——本腿只换颜色 token，不增删控件、不改布局；无孤儿控件。
4. UI 不许粗糙——只换颜色值，不动字号/字重/间距/圆角/阴影；设计值全部沿用现成 token。
5. 样式以最新 iOS 为准——本腿无动画/手势/玻璃改动，不涉及。
6. 全页面视觉对齐——只换颜色，不动任何几何量。
7. 先想逻辑再动手——上下文清单见 §2；共享代码核对见 §3（根 tint、Menu/对话框、播放器强制深色、两色徽章）。
8. 慢可以，全部做完是底线——63 处 foregroundStyle + 38 处 role-destructive + 19 处 tint 全部枚举分类，无“待定”。
9. 验过才算做完——本机无 Swift 工具链，本地 swiftc -parse 做不了；新测试已接进 pbxproj（fileRef 3 次、buildFile 2 次），以 Bitrise 日志测试总数为准；XCTAssert 里无 await；新文件类型全部先 grep 确认。
10. 不发问题卡片给 chen；拿不准的选择带推荐问协调人——见 §8（根 tint 的副作用、系统菜单/对话框两项）。

## 1. 算数（先算，不照抄审计的 3.7:1）

WCAG 相对亮度 + 对比度，Python 实算（与 Swift 实现逐行对照过的浮点模拟见 §6）：

| 强调色 | 原色 vs 白（浅） | 原色 vs 黑（深） |
|---|---|---|
| 默认红 EC4949 | **3.74**（审计“约 3.7”属实） | 5.62 |
| 橙 F97316 | 2.80 | 7.49 |
| 绿 22C55E | 2.28 | 9.22 |
| 蓝 0EA5E9 | 2.77 | 7.58 |
| 粉 EC4899 | 3.53 | 5.95 |

结论：**缺口只在浅色**——5 个预设 + 默认红在浅色下全部低于 4.5:1；深色下全部已达标。图标（非文字，标准 3:1）同样不过：绿 2.28、蓝 2.77、橙 2.80 在浅色下连 3:1 都不到。

### Token 推导（`Color.textSafeComponents`，纯函数，见 AccentColor.swift）

- 浅色：先 `darker(by: 0.20)` 打底（不让结果停在 4.5 边界线上），再以 5% 复合步进加深，直到 vs 纯白 ≥ **5.6**。
- 深色：以 5% 步进向白提亮，直到 vs 纯黑 ≥ **5.6**；达标即停，不设打底——5 个预设 + 默认红深色下 0 步，**深色外观零变化**。
- 为什么目标是 5.6 而不是 4.5：真实底色不是纯白/纯黑——浅色分组底 #F2F2F7、12% 强调色淡底、深色分组底 #1C1C1E 都比纯色更接近文字色；5.6 vs 纯色才能保证这些真实底色上仍 ≥ 4.5。实测：目标 4.5 时橙/绿/蓝在 #F2F2F7 上只有 4.11–4.15（仍不合格）；目标 5.6 后全部 ≥ 4.5（见下表）。
- 兜底：40 步封顶，仍不达标回退纯黑/纯白（vs 对端 21:1，恒达标）；非法 hex 回退默认红。

### Token 实测值（Swift 浮点模拟，与 Swift 实现同算法，只差末位舍入）

| 强调色 | 浅色 token | vs 白 | vs #F2F2F7 | vs 12% 淡底 | 深色 token | vs 黑 | vs #1C1C1E | vs 12% 淡底 |
|---|---|---|---|---|---|---|---|---|
| 默认红 | #B33737 | 5.97 | 5.35 | 5.12 | #EC4949（= 原色） | 5.62 | 4.55 | 5.14 |
| 橙 | #A24B0E | 5.92 | 5.30 | 5.23 | #F97316（= 原色） | 7.49 | 6.07 | 6.69 |
| 绿 | #147437 | 5.86 | 5.25 | 5.29 | #22C55E（= 原色） | 9.22 | 7.47 | 8.08 |
| 蓝 | #096C98 | 5.82 | 5.21 | 5.15 | #0EA5E9（= 原色） | 7.58 | 6.14 | 6.77 |
| 粉 | #B33774 | 5.65 | 5.07 | 4.88 | #EC4899（= 原色） | 5.95 | 4.82 | 5.43 |

- 任意自定义色（ColorPicker 自由取色，14 个抽样：FFFF00、FFD700、FF69B4、00FFFF、800080、000080、FFFFFF、CCCCCC、7CFC00、FFA500、8B4513、123456、00FF00、FF0000）：浅/深六种背景最低 4.55，全部 ≥ 4.5。深紫 800080、深蓝 000080 等暗色在深色下会被提亮（如 000080 → #8383C1，vs 黑 5.98），色相不变。
- `Theme.accentDeep`（#C92929）**不能**当文字色：浅色 5.48 但深色只有 3.83，不合格——所以新立 token，不复用它。
- 破坏性文字 `destructiveText` = 同推导、恒以默认红为底：浅 #B33737 / 深 #EC4949。

## 2. 检查过的上下文（铁律 7）

- 浅/深 × 5 预设 + 默认红 × 任意自定义色（ColorPicker 自由取色，SettingsView:171 已确认是 ColorPicker + 5 预设）。
- 真实底色：系统底（白/黑）、分组底（#F2F2F7 / #1C1C1E，Form 行）、12%/10%/7% 强调色淡底（图库 tile、接续胶囊、退出登录胶囊）、玻璃（mini 播放器、Tab 栏、Hero 胶囊）、画作底（播放器黑纱 + 模糊封面）。
- 按钮白字不受影响：白字在强调色填充上（ChipButtonStyle、borderedProminent、渐变按钮）一律不动；`Theme.accent` 作填充/描边/阴影/进度条/频谱处一律不动。
- 播放器是强制深色页：`NowPlayingView:211 .preferredColorScheme(.dark)` + 黑纱 0.20–0.79，浅色系统下播放器内仍是深底——`accentText` 按 trait collection 解析，在播放器内自动取深色值（= 原色），与 `.primary` 在播放器内显白是同一机制。
- 详情页跟画作走：`DetailArtworkBackground` 按画作亮度翻 scheme，token 跟着翻，与底色一致。
- 共享代码：根 tint（IOSMainWindow ×3、HAoMusicMacApp ×3）同时驱动工具栏按钮、borderless 按钮、Link、Toggle、Slider、进度条——见 §3 决策。

## 3. 枚举与决策

### 3.1 foregroundStyle 强调色/破坏性红：63 处，全部有结论

分类：文字（真字形）35 处、图标（SF Symbol）26 处、两色徽章（白字在强调色圆点上）2 处。图标同样换 token：绿/蓝/橙原色在浅色下连非文字 3:1 都不到（2.28/2.77/2.80），且同一组件内文字与图标须同色。

### 3.2 `.tint(Theme.accent)`：19 处

| 位置 | 驱动对象 | 决策 |
|---|---|---|
| IOSMainWindow:115/128/219、HAoMusicMacApp:25/124/139（根 tint） | 全 app tint 驱动的文字：工具栏“完成/取消/保存/选择”、borderless 按钮、Link、SettingsView “恢复默认” | 改 `accentText`——逐处改 15+ 个工具栏按钮是打地鼠且必漏，根 tint 一处改即全类达标；见 §8 副作用说明 |
| MusicAccountsSection:291/296 | 账号操作 Menu 标签文字（与 :290/:295 的 foregroundStyle 成对） | 改 `accentText`，与标签前景保持同色 |
| CommentShareCard:222（分享 sheet） | `.bordered` 保存按钮文字（tint 驱动） | 改 `accentText`；同 sheet 的 borderedProminent 分享按钮填充变深红，白字对比度反而更高 |
| Cards:185、HomeDiscoverySections:138、FMView:191 | borderedProminent 按钮填充（白字） | 不动（非强调色文字） |
| DownloadedMusicView:370、StemModelsSettingsSection:35 | ProgressView（转圈/进度条，非文字） | 不动 |
| SoundEffectsView:232 | Toggle 开关填充（非文字） | 不动 |

### 3.3 `role: .destructive` 按钮：38 处

- 系统拥有渲染（`.alert` / `.confirmationDialog` 内，约 15 处；`Menu` / `contextMenu` 内，约 10 处）：颜色由系统对话框/菜单渲染，app token 够不着，加 foregroundStyle 会被系统忽略——**不动**，逐处见 §7 表。
- 页内可见的 borderless / Form 行按钮 6 处：强制 `.foregroundStyle(Theme.destructiveText)`——DownloadedMusicView:121“移除下载”、LocalMusicView:252“移除”/258“清空全部”、SmartPlaylistEditor:90“删除智能歌单”、WallpaperSettingsView:40“关闭壁纸（保留照片）”/44“删除壁纸及照片”。（注：role-destructive 的系统红 #FF3B30 vs 白只有 3.55，同样不合格；显式指定 token 后不再依赖系统红。）
- 其余：IOSLibraryView:211/302 的“退出登录”已有显式前景（:211 改 destructiveText；:302 在 Menu 内，不动）；MusicAccountsSection:131 的移除按钮图标已是 `.secondary`，不动。

### 3.4 其余强调色使用（已核对，不动）

- 填充：ChipButtonStyle / LargeChipButtonStyle（ButtonStyles.swift:98/116/147/165，另一腿禁区）、渐变按钮、播放圆钮（Components.swift:241 白字在强调色圆上）、RoutePickerButton:280 选中圆点填充（白字在上）、进度条/频谱/波形/阴影/描边（MusicAccountsSection:106/126/170/194 描边与白字圆点徽章成对，留原色保一致；SoundEffectsView:322 频响曲线描边；ShortcutSettingsView:86 录制中背景）。
- 白字在强调色上：MusicAccountsSection:111/175 `.foregroundStyle(.white, Theme.accent)`（白勾在红圆点上，非强调色文字）不动。
- `Color.accentColor` 1 处：AutoMixDebugPanel:222（选中候选值 10pt 粗体等宽文字）→ `Theme.accentText`。
- QishuiHomeView:117 描边与 :106 图标成对 → 同改 `accentText.opacity(0.6)`，选中态图标与边框同色。
- `settings.volume` 死键：另腿事项，未碰。ChipButtonStyle：未碰。SettingsView.swift：未碰（布局一字未动；其“恢复默认”按钮靠根 tint 改色，见 §3.2）。

## 4. 逐处清单（改后行号；对比度为默认红实测值，预设最差见 §1 表）

说明：种 = 文（真字形）/ 图（SF Symbol 图标）/  tint（tint 驱动的文字）；改前浅/深 = 原色 vs 白/黑；改后浅/深 = token vs 白/黑。系统底：3.74/5.62 → 5.97/5.62；12% 淡底：约 3.4/约 5.3 → 5.12/5.14；播放器（强制深色页，黑纱+画作，变量底）：token 取深值 = 原色 5.62（vs 黑）。

### 4.1 改 `Theme.accent` → `Theme.accentText`（54 处）

| 文件:行 | 内容 | 种 | 改前浅/深 | 改后浅/深 |
|---|---|---|---|---|
| Detail/PlaylistDetailHero.swift:600 | “随机播放”Label（文字+图标，玻璃胶囊） | 文 | 3.74/5.62 | 5.97/5.62 |
| GlassTabBar.swift:84 | 选中 Tab 图标+标题（23pt 图标+11pt 标题，玻璃栏） | 文+图 | 3.74/5.62 | 5.97/5.62 |
| Home/QishuiHomeView.swift:106 | 场景 tile 图标（选中态） | 图 | 3.74/5.62 | 5.97/5.62 |
| Home/QishuiHomeView.swift:117 | 同 tile 选中描边（与 :106 成对） | 描边 | — | 与图标同色 |
| IOSLibraryView.swift:518 | 智能歌单 wand 图标（12% 淡底 tile） | 图 | 约 3.4/约 5.3 | 5.12/5.14 |
| Pages/DisclaimerView.swift:58 | 盾牌图标 28pt | 图 | 3.74/5.62 | 5.97/5.62 |
| Pages/DownloadedMusicView.swift:386 | “使用当前网络下载”按钮（11pt badge） | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/DownloadedMusicView.swift:518 | 下载图标 | 图 | 3.74/5.62 | 5.97/5.62 |
| Pages/IOSUpdater.swift:212 | 下载图标 40pt（大字，3:1 亦可，但统一换 token） | 图 | 3.74/5.62 | 5.97/5.62 |
| Pages/IOSUpdater.swift:225 | “下载 IPA”按钮 15pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/IOSUpdater.swift:235 | 下载完成图标 40pt | 图 | 3.74/5.62 | 5.97/5.62 |
| Pages/LocalMusicView.swift:600 | 选中勾图标 20pt | 图 | 3.74/5.62 | 5.97/5.62 |
| Pages/LocalMusicView.swift:605 | 播放中喇叭图标 12pt | 图 | 3.74/5.62 | 5.97/5.62 |
| Pages/LocalMusicView.swift:617 | 播放中歌名 17pt 半粗 | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/LoginSheet.swift:171 | 二维码失效图标 34pt | 图 | 3.74/5.62 | 5.97/5.62 |
| Pages/LoginSheet.swift:215 | 登录失败文案 12pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/LoginSheet.swift:354 | “获取验证码”按钮 15pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/LoginSheet.swift:364 | 短信文案 12pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/LoginSheet.swift:464 | Cookie 文案 12pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/MusicAccountsSection.swift:119 | 会员标题 15pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/MusicAccountsSection.swift:184 | “登录”按钮 13pt 半粗 | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/MusicAccountsSection.swift:290/295 | 账号操作 Menu 标签（文字+图标，两分支） | 文 | 3.74/5.62 | 5.97/5.62 |
| Player/IOSPlaybackQueueView.swift:105 | 播放中歌名 17pt 半粗 | 文 | 3.74/5.62 | 5.97/5.62 |
| Player/Panels.swift:283 | 播放中歌名 17pt 半粗 | 文 | 3.74/5.62 | 5.97/5.62 |
| Player/PlayerBar.swift:170 | 私人漫游图标 12pt（mini 栏玻璃） | 图 | 3.74/5.62 | 5.97/5.62 |
| Player/PlayerBar.swift:325 | PlayerIconButton 激活图标（mini 栏玻璃） | 图 | 3.74/5.62 | 5.97/5.62 |
| Player/RoutePickerButton.swift:138 | AirPlay 图标（路由中；播放器深底 / mini 栏玻璃两处共用，token 按环境解析） | 图 | 3.74/5.62 | 5.97/5.62 |
| Player/RoutePickerButton.swift:306 | 路由选中勾 11pt（路由表，系统底） | 图 | 3.74/5.62 | 5.97/5.62 |
| Player/SoundEffectsView.swift:181 | 选中勾图标 17pt 半粗 | 图 | 3.74/5.62 | 5.97/5.62 |
| Shared/SongCommentsView.swift:440 | 点赞图标+计数 11pt | 文+图 | 3.74/5.62 | 5.97/5.62 |
| Shared/TrackDownloadButton.swift:38 | 下载图标 24pt | 图 | 3.74/5.62 | 5.97/5.62 |
| Shared/TrackList.swift:196 | 播放中歌名 17pt 半粗 | 文 | 3.74/5.62 | 5.97/5.62 |
| Shared/TrackList.swift:460 | 喜欢心 12pt | 图 | 3.74/5.62 | 5.97/5.62 |
| Shared/TrackList.swift:491 | 榜单前三名次 12pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Shared/TrackList.swift:510 | 涨跌幅文字+三角 11pt | 文+图 | 3.74/5.62 | 5.97/5.62 |
| Shared/TrackList.swift:516 | “NEW” 11pt 半粗 | 文 | 3.74/5.62 | 5.97/5.62 |
| Shared/TrackList.swift:528 | 名次变化数 11pt | 文+图 | 3.74/5.62 | 5.97/5.62 |
| Shared/TrackList.swift:896 | 选中勾图标 20pt | 图 | 3.74/5.62 | 5.97/5.62 |
| SidebarView.swift:261 | “黑胶 VIP” 11pt | 文 | 3.74/5.62 | 5.97/5.62 |
| SidebarView.swift:331 | “退出登录” 13pt（10% 淡底胶囊） | 文 | 约 3.5/约 5.4 | 5.26/5.24 |
| SidebarView.swift:361 | 侧栏导航图标 17pt | 图 | 3.74/5.62 | 5.97/5.62 |
| Sync/PlaybackHandoffBanner.swift:26 | 设备图标 13pt（12% 淡底圆） | 图 | 约 3.4/约 5.3 | 5.12/5.14 |
| Sync/PlaybackHandoffList.swift:20 | 设备图标 13pt（12% 淡底圆） | 图 | 约 3.4/约 5.3 | 5.12/5.14 |
| Sync/PlaybackHandoffList.swift:45 | “接续” 12pt 半粗（12% 淡底胶囊） | 文 | 约 3.4/约 5.3 | 5.12/5.14 |
| Player/NowPlayingControlsView.swift:51/77/116 | 喜欢/队列顺序/循环激活 tint（播放器强制深色） | 图 | 5.62（vs 黑） | 5.62（= 原色） |
| Player/NowPlayingControlsView.swift:432 | 次级行激活图标 21pt（播放器强制深色） | 图 | 5.62（vs 黑） | 5.62（= 原色） |
| Player/NowPlayingMetadataView.swift:103/371 | 喜欢心 20pt（播放器强制深色，两处） | 图 | 5.62（vs 黑） | 5.62（= 原色） |
| Player/NowPlayingView.swift:168 | 歌词开关图标 14pt（播放器强制深色） | 图 | 5.62（vs 黑） | 5.62（= 原色） |
| Player/NowPlayingView.swift:523 | 队列按钮激活 tint（播放器强制深色） | 图 | 5.62（vs 黑） | 5.62（= 原色） |
| Player/NowPlayingView.swift:587 | 喜欢心 22pt（播放器强制深色） | 图 | 5.62（vs 黑） | 5.62（= 原色） |
| Player/AutoMixDebugPanel.swift:222 | 选中候选值 10pt 粗体等宽（原 `Color.accentColor`） | 文 | 3.74/5.62 | 5.97/5.62 |

注：播放器 9 处换 token 后深色值与原色完全相同（token 在强制深色下取深值），换色只为任意自定义暗色（如深蓝）在播放器内也被提亮达标，且与 mini 栏共用的 RoutePickerButton:138 在浅色玻璃上能取浅值。无大字 3:1 例外——全部按 4.5:1 做，无一处拿“大字”蒙混（40pt/34pt 图标本就可用 3:1，仍统一换了 token）。

### 4.2 改 `Theme.destructive` → `Theme.destructiveText`（12 处）

| 文件:行 | 内容 | 种 | 改前浅/深 | 改后浅/深 |
|---|---|---|---|---|
| IOSLibraryView.swift:214 | “退出登录” 17pt（已有显式前景） | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/CustomSourcesSection.swift:65 | 失败原因文案 12pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/CustomSourcesSection.swift:180 | “检测失败” 12pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/ShortcutSettingsView.swift:55 | “恢复默认”按钮（分组 Form） | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/StemModelsSettingsSection.swift:30 | 失败状态文案 12pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Pages/StorageSpaceView.swift:203 | “清除”按钮 15pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Player/SoundEffectsView.swift:143 | 警告三角图标 | 图 | 3.74/5.62 | 5.97/5.62 |
| Sync/SyncSettingsSection.swift:60 | 错误文案 12pt | 文 | 3.74/5.62 | 5.97/5.62 |
| Player/AutoMixDebugPanel.swift:106 | 可疑倍速值（粗体时） | 文 | 3.74/5.62 | 5.97/5.62 |
| Player/AutoMixDebugPanel.swift:230/469/573 | 强制提示/接缝警告/重规划差异文案 | 文 | 3.74/5.62 | 5.97/5.62 |

### 4.3 根 tint → `accentText`（9 处，驱动的文字见 §3.2）

IOSMainWindow.swift:115/128/219、HAoMusicMacApp.swift:25/124/139、CommentShareCard.swift:222、MusicAccountsSection.swift:291/296。改前 tint 驱动文字 3.74（浅）/ 5.62（深），改后 5.97 / 5.62（默认红）。

### 4.4 页内 role-destructive 按钮加显式 `destructiveText`（6 处）

DownloadedMusicView.swift:126“移除下载”、LocalMusicView.swift:256“移除”/262“清空全部”、SmartPlaylistEditor.swift:93“删除智能歌单”、WallpaperSettingsView.swift:44“关闭壁纸（保留照片）”/51“删除壁纸及照片”。改前依赖系统红（#FF3B30 vs 白 3.55）或 tint 红 3.74，改后 5.97 / 5.62。

### 4.5 未改动（有意，逐项有理由）

- 白字在强调色上：MusicAccountsSection.swift:111/175（白勾在红圆点上）；ChipButtonStyle 等填充按钮；borderedProminent 三处（Cards:185、HomeDiscoverySections:138、FMView:191）。
- 填充/描边/装饰：ButtonStyles.swift 全文件（禁区）；MusicAccountsSection:106/126/170/194 描边（与白字圆点成对）；RoutePickerButton:280 选中圆点填充（白字在上）；SoundEffectsView:322 频响曲线描边；ShortcutSettingsView:86 录制中背景；频谱/波形/阴影/进度条 tint（DownloadedMusicView:370、StemModels:35、SoundEffectsView:232）。
- 系统拥有渲染的 role-destructive：`.alert` 内——PlaylistDetailView:281、AudioSourcesPage:99、DownloadedMusicView:101/303/529、LocalMusicView:118/124/742/872、StorageSpaceView:120、TrackDownloadButton:53、SmartPlaylistEditor:107、SmartPlaylistView:119/205、MusicAccountsSection:330；`.confirmationDialog` 同上；`Menu` / `contextMenu` 内——PlaylistDetailView:239、IOSLibraryView:302、CustomSourcesSection:103、DownloadedMusicView:258、SmartPlaylistView:78/184、TrackList:552/569、MusicAccountsSection:145、SleepTimerMenu:36、SidebarView:137、DownloadedMusicView:418/425（菜单内操作行）。系统对话框/菜单的颜色不受 app token 控制，加修饰会被系统忽略。
- `settings.volume` 死键、ChipButtonStyle、SettingsView.swift 布局：均未碰。

## 5. 新增 token 与纯函数

- `DesignSystem/Theme.swift`：`accentText`、`destructiveText`（按 trait collection 解析的动态色；iOS `UIColor(dynamicProvider:)`、macOS `NSColor(name:dynamicProvider:)`，均为老 API；另补与 AccentColor.swift 同形的 AppKit/UIKit import）；`effectiveAccentHex`（自定义 hex 有效才用，否则默认红）。
- `DesignSystem/AccentColor.swift`：`rgbComponents(ofHex:)`、`relativeLuminance(red:green:blue:)`、`contrastRatio(betweenHex:andHex:)`、`textSafeComponents(for:darkBackground:)`、`textSafeHex(for:darkBackground:)`——全部纯函数，无 UIKit/AppKit 依赖，可离线断言。

## 6. 测试

- 新文件 `Tests/HAoMusicTests/AccentTextContrastTests.swift`，13 个测试方法（`func test` 计数 13）：原色浅色不合格（默认红 3.74 实测，断言区间 3.7–3.8）、原色深色已达标、浅 token 在白/#F2F2F7/12% 淡底上 ≥ 4.5、浅 token 必深于原色、深 token 对 5 预设与原色完全相同、深 token 在黑/#1C1C1E/12% 淡底上 ≥ 4.5、14 个任意自定义色六种背景全 ≥ 4.5、深蓝自定义深色必提亮、非法 hex 回退默认红、输出恒为合法 hex、contrastRatio 拒非法 hex 且白/黑=21、黑/黑=1。
- 接线（照 Phase 5 模式）：fileRef `171F2A52E06605FD4DF49070`（出现 3 次）、buildFile `8CF30800FBD7AF7837414E74`（出现 2 次），接线前 grep 均为 0。
- 预期测试总数：**263 + 13 = 276**。
- 铁律遵守：`XCTAssert…await` 为 0（grep `XC[A-Za-z]*([^)]*await`）；无浮点数组断言（逐值 `XCTAssertGreaterThanOrEqual`，21/1 两处用 `accuracy: 0.001` 的标量断言）；新文件用到的每个类型先 grep 确认（`Color.textSafeHex` / `contrastRatio` / `rgbComponents` / `Theme.accentPresets` / `Theme.defaultAccentHex` 均真实存在）；测试类无需 `@MainActor`（被测函数是纯 static）。
- 本地替代验证（本机无 Swift 工具链）：按 Swift 实现逐行写的浮点模拟跑过全部断言——13 个测试的每个断言在模拟下均通过；改动文件花括号/圆括号/方括号差值均为 0；`Theme.accent` 作前景残留只剩 Theme.swift 注释里的提及 + 两处白字圆点（有意保留）；`.tint(Theme.accent)` 残留恰为 6 处填色/非文字（§3.2）。

## 7. 改动文件清单（38 个文件 + 1 个新测试文件）

- Token：`DesignSystem/Theme.swift`、`DesignSystem/AccentColor.swift`
- 调用点（35 个 .swift）：PlaylistDetailHero、GlassTabBar、QishuiHomeView、IOSLibraryView、IOSMainWindow、CustomSourcesSection、DisclaimerView、DownloadedMusicView、IOSUpdater、LocalMusicView、LoginSheet、MusicAccountsSection、ShortcutSettingsView、SmartPlaylistEditor、StemModelsSettingsSection、StorageSpaceView、WallpaperSettingsView、AutoMixDebugPanel、IOSPlaybackQueueView、NowPlayingControlsView、NowPlayingMetadataView、NowPlayingView、Panels、PlayerBar、RoutePickerButton、SoundEffectsView、CommentShareCard、SongCommentsView、TrackDownloadButton、TrackList、SidebarView、PlaybackHandoffBanner、PlaybackHandoffList、SyncSettingsSection、HAoMusicMacApp
- 接线：`HAoMusic.xcodeproj/project.pbxproj`
- 新测试：`Tests/HAoMusicTests/AccentTextContrastTests.swift`
- 本报告：`docs/0.3.0/phase-6a-contrast-report.md`
- git diff：38 files changed, 235 insertions(+), 76 deletions(-)（不含新测试文件与本报告；未提交）

## 8. 需协调人定的两件事（带推荐）

1. **根 tint 改色的副作用**：`.tint(Theme.accentText)` 后，浅色下 Toggle 开关、Slider、进度条、 segmented 选中段、文本选区高亮都会由亮红变深红（仍是红色系，深色下完全不变）。推荐接受——这是 tint 驱动文字全类达标的唯一不打地鼠做法；若 chen 觉得开关变深不可接受，替代方案是根 tint 改回原色、逐个给 15+ 工具栏/borderless 按钮加显式前景（且 Menu/对话框项仍修不了）。
2. **系统菜单/对话框里的破坏性红**：`.alert` / `.confirmationDialog` / `Menu` / `contextMenu` 里的“删除/移除”仍由系统渲染（系统红 #FF3B30 vs 白 3.55，低于 4.5），app 侧改不了。推荐接受为系统行为、不列为本腿尾巴；若要动，只能把这些确认框改成自绘 sheet（另立项，不在本腿做）。

## 9. 未验证项（待 Bitrise / 待 chen 手机确认）

- Bitrise 编译 + 测试：263 → 276 预期，待协调人触发后以日志总数为准。
- 真机：浅/深两模式下抽查——默认红与绿预设的歌名、Tab 栏选中态、登录页、设置页开关颜色；播放器内喜欢心在浅色系统下仍为亮红（强制深色页）；自定义一个极浅色（如黄色）后文字仍可读。以上均未真机验过，不写成已验过。
