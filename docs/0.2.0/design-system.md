# HAo Music 0.2.0 — 统一设计规范（Phase 1）

- 基线：`hao-music-0.2.0-deep` @ `12c9ddb` + Phase 1 改动（Theme / Cards / Components）
- 来源：`Sources/HAoMusic/DesignSystem/`（`Theme.swift`、`Cards.swift`、`Components.swift`、`ButtonStyles.swift`、`ArtworkPalette.swift`、`ShelfEdgeClip.swift`、`LayoutSizeClass.swift`）+ 审计报告 §7（8 条参考链接实测提炼）
- 状态：`DONE`（token 与组件层；页面落地在 Phase 2/3）

## 1. 颜色

| Token | 值 | 用途 |
|---|---|---|
| `Theme.accent` | `#EC4949` | 品牌红：填充、选中态、tint |
| `Theme.accentDeep` | `#C92929` | 深红：小字白字填充（VIP/品质徽章，~5.5:1）、深色模式强调 |
| `Theme.accentGradient` | `#F85B5B → #C92929` | 封面缺失时的 hero 回退 |
| `Theme.success` | `Color.green` | 成功态 |
| `Theme.destructive` | = `accent` | 错误/删除——用品牌红，不用系统红 |

规则：

- **全部颜色走 token**：DesignSystem 内除 token 定义本身（`Theme.swift` 的 accent/accentDeep/gradient）与 `ArtworkPalette` 的取色数据（封面取色回退值、按色相算出的主/副色）外，零硬编码颜色；全仓 grep 确认零紫色。
- **accent 作文字时对比度不足**：`#EC4949` 文字在浅色底上约 3.7:1，低于小字 4.5:1。全仓仍有 24 处 `foregroundStyle(Theme.accent)` 文字（登录页、账号页、下载页等）。Phase 1 不动它们（在 Phase 2–7 的文件里）；后续阶段碰到这些位置时，文字改用 `accentDeep`（深红字在浅色底上可达 4.5:1），填充/选中态继续用 `accent`。已验证的范式：VIPBadge / QualityTag（白字 + accentDeep 实底，~5.5:1，双模式）。
- accent 与 accentDeep 是固定 RGB，不随深浅色变；白字压在上面是设计既定值，不改。

## 2. 圆角与间距

| Token | 值 |
|---|---|
| `Radius.badge / small / standard / large / detail / panel` | 4 / 6 / 8 / 12 / 16 / 20 |
| `Spacing.micro / tight / small / control / component / section / group` | 2 / 4 / 8 / 12 / 16 / 20 / 24 |

- 封面卡片圆角 `standard`（8）；hero 封面 `large`（12）；宽头图 `detail`（16）；面板 `panel`（20）。
- 例外（有意，不许“统一”掉）：`FeaturedCard` 本地 18pt（`Radius.detail` 16 被 detail Hero / Explore / 汽水首页共用，不能动）；`ArtistCard` 的 10pt 图文间距是光学间隙，不在 8/12 尺度上，见 §6。

## 3. 字阶（iOS / macOS）

| Token | iOS | macOS | 用途 |
|---|---|---|---|
| `pageTitle` | 34 粗（`.largeTitle.bold()`） | 28 粗 | 页内大标题 |
| `sectionTitle` / `homeSectionTitle` | 22 粗（`.title2.bold()`） | 22 粗 | 区块标题 |
| `detailTitle` / `detailHeroTitle` | 22 粗 | 22 粗 | 详情页标题 / hero 标题 |
| `cardTitle` | `.headline`（17 半粗） | 15 半粗 | 卡片标题 |
| `homeCardTitle` | 17 半粗 | 13 半粗（`.headline`） | 首页封面卡片标题 |
| `trackTitle` | 17 半粗 | 13 半粗 | 列表/队列/播放器里的歌名 |
| `artistName` | 15 中粗 | 15 中粗 | 圆形艺人卡下的艺人名 |
| `body` | 17 | 13 | 正文 |
| `secondary` | 15（`.subheadline`） | 12 | 歌手、副文案 |
| `caption` | 13（`.footnote`） | 11 | 说明 |
| `badge` | 11 中粗（`.caption2`） | 10 中粗 | 徽章 |

- `trackTitle` 在 Phase 1 由中粗改成半粗：chen 2026-12-01 定“歌名 17 半粗”，token 之前是 `.medium`，落后于决定。14 个调用点全是歌名（另有一处复用：评论者名字，半粗同样合理）。
- iOS 跟随 Dynamic Type；macOS 保持更密的阅读节奏。
- 注意：macOS 的 `homeCardTitle`（13 半粗）比 `cardTitle`（15 半粗）小——调用点主动传参的选择，Phase 2/3 核对首页与详情页时再定，不在 Phase 1 改。

## 4. 布局

| Token | 值 | 说明 |
|---|---|---|
| `Layout.contentInset` | 24 | 内容左右边距；区块标题、封面卡片、行内 artwork 对齐到同一条 24pt 线 |
| `Layout.sectionSpacing` | 28（iOS）/ 34（macOS） | 区块之间 |
| `Layout.sectionHeaderSpacing` | 10 / 14 | 标题与卡片之间 |
| `Layout.trackRowHorizontalInset` / `trackListInset` | 10 / 14（= 24 − 10） | 行内 artwork 落在 24pt 线上 |
| `Layout.shelfVerticalBreathing` | 6 | shelf 内垂直呼吸空间，防阴影/按压裁切 |
| `Layout.cardSize` | 160 | 封面卡片基准尺寸 |
| `Layout.coverShelfHeight` | 218 / 226 | 封面行高（图 + 两行标题 + 一行副标题）；小尺寸卡片行用 `size + coverCardTextHeight`（58）算 |
| `Layout.artistShelfHeight` | 160 / 196 | 艺人行高 |
| `Layout.pageTopPadding` | 4 / 16 | 浏览页顶边距 |
| `Layout.emptyStateInset` / `emptyStateIconSize` | 40 / 40 | 居中空/错状态的边距与图标尺寸 |
| `Layout.avatarSize` | 56 | 共用 56pt 账号头像（首页问候、页标题）；与 `playerBarHeight`（也是 56，但那是播放条）严格区分，不可合并 |
| `Layout.playerBarHeight` / `playerBarBottomMargin` | 56 / 16 | 悬浮播放条 |
| `Layout.FloatingChrome` | — | tabBar 64 / miniPlayer 52 / 间距 8 / 底边距 6 / 额外 12；iOS 专用 |

## 5. 阴影与动效

- `Shadow.card`：黑 0.15、半径 12、y 4（卡片悬停）；`Shadow.elevated`：黑 0.3、半径 8、y 3（播放浮钮）。
- 动效只有两条曲线：`AppAnimation.quick`（0.15s easeOut，反馈）、`AppAnimation.spring`（response 0.35 / damping 0.7，移动）；交错 `staggerDelay` 0.04、上限 0.4。
- 骨架屏刻意静态：30 Hz 闪烁会逼整窗以 30 Hz 合成，加载时不用。

## 6. 材质与玻璃（HIG 实测结论）

- Liquid Glass 只用于**功能层**（tab bar、侧栏、导航、播放条、胶囊/圆形操作按钮），**不进内容层**。
- `compatGlass`：iOS 26+/macOS 26+ 用 `.glassEffect(.regular)`，低版本回退 `.ultraThinMaterial`；regular 保可读（文字多的组件），clear 浮于媒体背景上（亮底加 35% 暗层）；按语义选材质，不按颜色选。
- 全仓 `compatGlass` 调用点已核对：播放条、GlassTabBar、详情 hero 按钮、Panels、MainWindow 均在功能层；`IOSLibraryView` 的四处玻璃圆角卡片属边界情况，Phase 5 定夺。
- SF Symbols：4 渲染模式、9 字重对齐 SF 字体、fill 表选中、slash 表不可用、动画克制有目的；符号不许进 app 图标/logo。

## 7. 有意保留的非 token 值（不要“修”）

| 位置 | 值 | 原因 |
|---|---|---|
| `FeaturedCard` 圆角 | 本地 18 | `Radius.detail`（16）被多处共用，不能动 |
| `ArtistCard` 图文间距 | 10 | 光学间隙，不在 8/12 尺度上 |
| `ChipButtonStyle` | 12pt 字 + 6pt 纵向内边距 | 保持芯片 ~28pt 高；改成 8 会超 ~30pt |
| `LargeChipButtonStyle` | 15pt 字 + 8pt 纵向内边距 | 保持芯片 ~36pt 高 |
| `SectionHeader` chevron | 15/13pt | 安静的指示符，不是强调操作 |
| `PlayCountBadge` 图标 | 8pt | 徽章内小 glyph |
| `MarqueeText` 默认字号 | 13 | 参数默认值，非设计 token |
| `SkeletonCardView` 占位条 | 12 / 10 高 | 骨架条高度，非字号 |
| `ArtworkPalette` 回退色 | `#292933` / `#17171F` | 取色失败的回退数据 |
| 黑胶 `VinylRecordView` / `VinylTonearmView`  literal 颜色 | 唱片光泽/唱臂红 | 唱片实物颜色，非品牌 token |

## 8. 视觉对齐检查表（Phase 1 验收，逐项已核）

- [x] 页标题 34 粗：`pageTitle` = `.largeTitle.bold()`（iOS 34pt）；但 `LoginSheet` 有两处 `.system(size: 34)` 绕过 token——Phase 7 认领。
- [x] 区块标题 22 粗：`sectionTitle` / `homeSectionTitle` = `.title2.bold()`。
- [x] 卡片标题 headline：`cardTitle` = `.headline`；`homeCardTitle` = 17 半粗。
- [x] 歌名 17 半粗：`trackTitle` 本阶段由中粗改半粗（iOS/macOS 双分支）。
- [x] 歌手 15：`secondary` = `.subheadline`（15pt）；艺人名另有 `artistName`（15 中粗）。
- [x] 零紫色：全仓 grep 0 处。
- [x] 零新增硬编码颜色：DesignSystem 内只剩 token 定义与取色数据（见 §1）。
- [x] 深浅色 + 跟随系统可读：accent 固定值双模式沿用已验证的既定值；VIP/品质徽章已按 ~5.5:1 修过；accent 作文字的对比度缺口见 §1，留给后续阶段按规则认领。

## 9. 后续阶段认领清单（Phase 1 发现，不在本阶段改）

- **Phase 2（Home）**：`HomeView.homeCoverShelfHeight`（218/226）与 `Theme.Layout.coverShelfHeight` 数值重复——回退 featured row 时一并用 token 替换本地值；macOS `homeCardTitle` 13 vs `cardTitle` 15 的大小差；featured row 回退到 build 2（chen 定，目标是 27e519a 树里的行文件）。
- **Phase 3（Player）**：黑胶 literal 颜色不动；`NowPlayingView` 等处的 56pt 头像帧改用 `Layout.avatarSize`。
- **Phase 5（Library）**：`IOSLibraryView` 四处玻璃圆角卡片是否留在内容层；其余 56pt 头像帧改用 token。
- **Phase 7（Settings）**：`LoginSheet` 两处 `.system(size: 34)` 改用 `pageTitle`；`settings.volume` 死键去留（Phase 0 已记）。
- **各阶段通用**：碰到 `foregroundStyle(Theme.accent)` 文字时改用 `accentDeep`（见 §1）；新增 40pt 空/错图标改用 `emptyStateIconSize`（如 `IOSUpdater` 的三处）。
