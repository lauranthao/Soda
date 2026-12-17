# Phase 7 C：酷狗下载移植分析（只分析，不决定）

> 分支 `p7c-kugou`（自 `hao-music-0.3.0-deep` @ `9fe7ca1` 切出）。本文件只交事实与利害，
> 不写移植代码；做还是明确不支持，等 chen 定。

## 1. 结论先行

- **目录声称有，代码里没有。** `MusicServiceCatalog` `.downloads` 酷狗栏写的是
  `downloadResource / v5/url`（`MusicServiceCatalog.swift:89`），但全仓库不存在名为
  `downloadResource` 的酷狗方法；`v5/url` 只存在于**播放**取地址链里。
- **“未移植”是误称：0.2.0 分支里同样没有这个方法。** 用 `git show
  origin/hao-music-0.2.0-deep:` 逐项核对过：0.2.0 的酷狗 API、下载解析器、Track
  模型与本分支结构相同，酷狗曲目下载在 0.2.0 同样走不到任何有效分支。
  所以这不是“把 0.2.0 的方法搬过来”，而是**新写一个方法**（复用已有的 v5/url
  播放取地址能力）。
- **今天酷狗曲目的下载行为是：按钮照常出现，点下去必定失败。**
  `TrackDownloadButton` 对所有曲目一视同仁（无平台门控，`supportsDownloads`
  全仓库无调用方）；解析器对酷狗曲目三条路全空，最后抛
  `OfflineAudioError.unavailable`，任务状态 `.unavailable`，界面文案为
  “此歌曲或所选音质暂不可下载”（`DownloadManager.swift:882,915`）。
  唯一例外：用户装了启用的自定义音源（LX 脚本）且解锁链解析出地址，
  那时下载走的是解锁源，不是酷狗。

## 2. 目录到底 claimed 什么

| 来源 | 说法 |
|---|---|
| `MusicServiceCatalog.swift:89`（本分支与 0.2.0 分支逐字相同） | `.downloads: .init(netease: "songDownloadResource", qq: nil, kugou: "downloadResource / v5/url", kugouNote: "仅完整且可校验的曲库音频；不提供云盘下载")` |
| `docs/0.2.0/five-platform-regression.md:19` 能力矩阵 | 下载：网易 ✓ / QQ ✗ / **酷狗 ✓（有限）** / 汽水 ✗ / 波点 ✗；证据栏：“`.downloads`：酷狗仅限完整可验证的本地音频库，不下云盘；QQ/汽水/波点 nil” |
| 同文件 §2.7 D1 | “下一首歌成功，断点续传可用”：酷狗栏 “代码 DONE（仅限完整可验证的本地音频库，不下云盘）/ 待 chen 手机验证” |
| `docs/0.2.0/phase-10-report.md:86-87` | “代码层面不支持（目录里就是 nil…）：QQ/汽水/波点下载”；“有限支持：酷狗下载仅限完整可验证的本地音频库，不下云盘” |
| `docs/0.2.0/chen-test-notes.md:68` | “酷狗下载只下本地音频库里的歌，不下云盘” |

注意：回归报告把目录条目当成了“代码 DONE”的证据——它的证据栏写的是目录本身
（`supports(feature)` = 端点名非空），不是某个 Swift 方法。`supports(.downloads)`
对酷狗返回 true 的唯一原因是目录字符串非空。

## 3. 代码现状到底缺什么（逐项核对）

- **无酷狗下载方法。** `KugouMusicAPI.swift` 全文唯一的 `download` 是歌词下载
  接口 `https://lyrics.kugou.com/download`（`:1853-1866`，取歌词文本，与歌曲
  下载无关）。`grep func.*ownload` 在酷狗三个文件里零命中；无任何方法返回
  `OfflineAudioResource` / `SongURLData`。
- **v5/url 存在，但只是播放取地址。** `KugouMusicAPI.swift:1598-1657`
  `upstreamSongURLOnce` 调 `GET /v5/url`（`gateway` + `x-router:
  trackercdn.kugou.com`），返回 `(url, quality, title)`；调用链是播放的
  `songURL` 三通道（`:1470` 注释：“上游 v5/url → 旧 tracker v2 → 网页播放接口”）。
  它只读 `bitRate`，**不读 md5 / fileSize**（全文无 `fileSize` / `md5` 字段读取），
  所以下载不能沿用网易那套“响应自带 md5/size”的校验，只能走
  `provisionalDownloadResource` 的路子（HEAD 探大小、占位 md5、下载时验真 md5，
  与 QQ vkey 路径同款，`MusicAPI.swift:954-971`）。
- **解析器里无酷狗分支。** `MusicAPI.songPlaybackDownloadResource`
  （`MusicAPI.swift:873-935`）的三段是：① `track.qqMid` 非空 → QQ vkey；
  ② `track.id > 0 && track.isNetEaseResolvable` → 网易请求档 + 标准档；
  ③ 有启用自定义音源 → 解锁链；否则抛 `unavailable`。
- **酷狗曲目三段全空（已逐段验算）：**
  ① `Track.init(kugouSong:)`（`Track.swift:191-218`）置 `qqMid = nil`；
  ② `id` 是 `stableNegativeID(key: "kugou:<hash>")` 的**负数**，`id > 0` 为假，
  且 `isNetEaseResolvable`（`Track.swift:83-87`）要求
  `platformSong?.source == .netease`，酷狗曲目为 `.kugou`，亦为假——
  B1 严格隔离下这条路是被铁律封死的，不是疏忽；
  ③ 只有用户自装 LX 脚本并解析成功时才有地址。
- **云盘曲目有独立播放路，但下载不在其中。** 酷狗云盘歌
  （`Track.isCloud`，即 `kugouSong.kugouCloud != nil`，`Track.swift:212`）
  播放走 `userCloudURL`（`KugouMusicAPI.swift:2958`）；目录备注“不提供云盘下载”
  意味着即使建下载方法，也须把 `isCloud` 排除在外。
- **试听（trial）检测在酷狗代码里不存在。** 全文 grep `trial / freeTrial /
  试听` 零命中。网易下载靠 `freeTrialInfo == nil` 拒试听
  （`MusicAPI.swift:1021`）；酷狗 v5/url 响应里试听以何种字段出现，
  现有代码完全没读过——移植腿须先对着真实响应查清，否则可能把试听片段
  存成“已下载”。

## 4. 移植（新写）要做哪些事

1. **酷狗侧方法（复用播放能力，不新接端点）：** 以 `upstreamSongURLOnce`
   （v5/url，已含 3116/1005 双 profile、签名参数 `playbackParameters`、分档
   回落、实测音质 `verifiedPlaybackQuality`）取地址；或复用上层 `songURL`
   三通道。入参：`track.kugouHash / kugouAlbumAudioId / kugouAlbumId`（`Track`
   上已有）+ 请求音质；出参：可下载的直链 + 实际 serving 音质。
   须排除：云盘曲目（`track.isCloud`）、HLS（`isStreamURL` 已有）、
   试听（字段待查，见 §3）。
2. **分发器接线：** `songPlaybackDownloadResource` 增加酷狗分支，位置在
   QQ 分支之后、解锁链之前（酷狗官方源优先于解锁源，与播放链顺序一致）；
   门控：`track.kugouHash` 非空且 `!track.isCloud`。全程只用酷狗自己的
   v5/url，不碰网易端点（B1 隔离）。
3. **下载资源接线：** 复用 `provisionalDownloadResource`（`MusicAPI.swift:954`）：
   HEAD/Range 探大小、占位 md5、实际音质标注为 v5/url 实际 serving 的档
   （不许标注请求档）；`source` 标 “酷狗音乐”。v5/url 地址是签名短效地址，
   与 QQ vkey 同款——解析后立即开始传输（`DownloadManager` 现有行为），
   不许先缓存地址再下。
4. **测试：** 下载解析器酷狗分支单测（v5/url 有地址 → 资源建成、音质为
   serving 档；无地址 / HLS / 云盘 → `unavailable`；断网 → 等待网络而非
   `unavailable`）；`DownloadManager` 用可注入 `Resolver`
   （`DownloadManager.swift:166` 已有注入点）测任务状态流转；回归现有
   `DownloadResumeTests`。
5. **目录与文档收尾：** 方法建成后目录条目由声称变属实（字符串可保留，
   建议改成真实方法名）；回归报告 D1 行的“代码 DONE”才第一次成立，
   仍须 chen 手机验证 VIP/试听/断点续传。

工作量判断：端点、签名、音质核验、HEAD 探大小、占位 md5、任务状态机全部已有，
新增的是一层薄分支 + 门控 + 测试；真正的不确定项只有试听字段（须对真实响应查）。

## 5. 不移植的后果（现状精确描述）

- **UI 上：** 每首酷狗歌行内都有下载按钮（`TrackDownloadButton`，无平台
  门控），歌单页“下载全部”也不分平台（`canDownloadAll` 只看曲目完整性，
  `PlaylistContent.swift:45`）。点下去任务进入下载列表，随即变为
  `.unavailable`，文案“此歌曲或所选音质暂不可下载”。
- **数据上：** 酷狗曲目永远进不了离线库（除非用户自装 LX 脚本且解锁链命中，
  那是解锁源的功劳）。`DownloadManager.isDownloaded(trackID:)` 对酷狗曲目恒
  为 false；播放器离线 lease 也拿不到它们。
- **目录上：** `.downloads` 酷狗栏继续是幻影——`supportsDownloads` 对酷狗
  返回 true，但没有任何代码能兑现；回归报告 D1 行的“代码 DONE”继续不成立。
- **与铁律的冲突：** 一个永远失败的按钮是孤儿控件，违反“加什么删什么要逻辑
  通顺合理”（chen 2026-11-17 铁律）。不移植就必须同时把按钮藏起来，否则
  每次点击都是一次可预见的失败。

## 6. 两种选择的利害

| | A. 做（新写酷狗下载分支） | B. 明确不支持 |
|---|---|---|
| 优点 | 兑现目录承诺；消灭永远失败的按钮；复用全部已有能力，新增代码薄；酷狗与网易/QQ 下载能力拉平 | 不碰网络行为，零回归风险；工作量最小（只需改目录 + 藏按钮） |
| 代价 | 一条新腿：分支 + 门控 + 测试 + 真机验证 VIP/试听/续传；试听字段须先查真实响应；签名短效地址的过期失败要进现有重试语义 | 酷狗永久无下载；须把目录酷狗栏改成 nil（否则 `supportsDownloads` 继续说谎），并给酷狗曲目藏下载按钮（`TrackDownloadButton` + 歌单“下载全部”都要按平台过滤，这是另一处 UI 改动）；回归报告 D1、phase-10 的“有限支持”措辞要一并更正 |
| 风险 | v5/url 对 VIP 档/试听的真实行为未经真机验证；若酷狗风控收紧，下载先于播放失效 | 藏按钮的改动若漏一处（行内按钮 / 歌单批量 / CarPlay），孤儿入口残留；用户已形成的“酷狗能下载”预期落空 |

## 7. 推荐

**推荐 A：做。** 理由：按钮已经摆在那里了——“做”与“明确不支持”都要动代码，
而 A 动的是兑现承诺的代码，B 动的是收回承诺的代码；A 的不确定项只有一个
（试听字段），且可在动手前用一次真实 v5/url 响应查清；B 看似省事，实则要把
目录、按钮、批量入口、回归文档四处口径统一收回，省下的工作量有限，留下的
却是五平台里唯一一个“有按钮、无功能”的平台。

若 chen 选 B，须同时定两件事：① 目录 `.downloads` 酷狗栏改 nil；
② 酷狗曲目的下载入口全部隐藏（行内按钮与歌单批量），而不是只改目录——
只改目录不藏按钮，失败按钮原地保留，问题一点没解决。
