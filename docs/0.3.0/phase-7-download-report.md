# Phase 7 跟进腿：酷狗 + 波点下载恢复（0.3.0）

> chen 2026-12-03 拍板“按策划来”：按策划书推荐做——恢复 A 腿的下载实现，
> 酷狗先查清试听字段再恢复。本腿在 `HAoMusic2-p7dl-download` 上做，基线
> `hao-music-0.3.0-deep` @ `e2baa2c`（阶段 8 之后）。只改文件，未提交。

## 0. 动手前复述的 standing rules（逐条 + 遵守方式）

1. **绝不伪造数据**：试听字段以真实 v5/url 响应为准。已实测三通道全被挡
   （见 §2），探不到就如实报“探不到”，不编字段、不猜结构；酷狗分支不靠
   字段，靠已有校验链兜底（见 §3），不把猜测写进代码。
2. **各平台只用自己真实数据，严格隔离（B1）**：酷狗只走自家 v5/url →
   tracker → web 播放流，波点只走自家 audioUrl；不碰网易端点、不跨平台
   兜底；解锁 race 仍是用户自有自定义源（未动）。
3. **加删逻辑通顺**：恢复两分支后，酷狗/波点行内按钮点下去真能下；
   目录行同步改成真实方法名；歌单“下载全部”对两平台曲目真实生效。
   汽水仍无下载步（目录 nil，按钮点下去仍是明确失败文案，行为与腿前
   一致，见 §7 未决项 2，不在本腿动 UI 门控——门控要异步读自定义源
   状态，半吊子同步门控会把有解锁源的用户也挡在外面）。
4. **不动播放逻辑**：只改 `songPlaybackDownloadResource` 分发内的酷狗/
   波点分支 + 注释 + 目录行；不碰 `resolveAndLoad` / `PlayerService` /
   播放器文件；`SongURLResult` 不加字段；`KugouMusicAPI.playback` 未动。
5. **慢可以，全部做完是底线**：P2 已修完（见 §5）；不能修的（试听字段
   实测）单列未决 + 推荐，不擅自决定（见 §7）。

## 1. 改了什么（文件清单）

| 文件 | 改动 |
|---|---|
| `Sources/HAoMusic/Core/API/MusicAPI.swift` | 恢复酷狗分支（自有 playback 流作 provisional 资源，云盘曲目排除）与波点分支（自有 audioUrl 流 + `previewOnly` + `downloadDurationAgrees`）；两处实现与 A 腿提交 `797325a` 逐字一致（`diff` 对照后仅注释不同，见 §4）；`songPlaybackDownloadResource` 的文档注释把“暂缓”改成恢复说明 + 试听兜底说明；`downloadDurationAgrees` 的注释去掉“仅测试在用”一句 |
| `Sources/HAoMusic/Core/API/MusicServiceCatalog.swift` | `.downloads` 行：酷狗 `"downloadResource / v5/url"`（幻影方法名）→ `"songPlaybackDownloadResource (v5/url)"`；新增波点 `"songPlaybackDownloadResource (audioUrl)"`；QQ 的 `nil` → `"songPlaybackDownloadResource (vkey)"`（顺手纠正：QQ 下载本就走 vkey，目录一直写错；零行为影响，`supportsDownloads` 全仓无调用方） |
| `Tests/HAoMusicTests/DownloadTrialGuardTests.swift`（新，4 个测试） | 校验器试听防护双向测试（§3）+ 目录一致性测试（§5） |
| `HAoMusic.xcodeproj/project.pbxproj` | 新测试文件接线：fileRef `C13B6286CCDB4689802787AF`（3 次）、buildFile `862F2B7B5F1F46D1A7388C0A`（2 次） |
| `docs/0.3.0/phase-7-download-report.md`（本文件） | 报告 |

未动：`KugouMusicAPI`、`BodianMusicAPI`、`Track`、`DownloadManager`、
`TrackDownloadButton`、`PlaylistContent`、播放器任何文件。

## 2. 试听字段：没查清（实测记录，不是猜测）

C 腿唯一不确定项就是“酷狗试听在 v5/url 响应里以何种字段出现”。
本腿按 `playbackParameters` 的签名逻辑（标准 MD5，匿名 appid 1005，
`key`/`signature` 双签）从这台机器实测，结论：**探不到**。

实测记录（2026-12-03，服务器出口；hash 来自 mobilecdn 公开搜索，
与 app 内的 `song_search_v2` 无关）：

| 探测 | 结果 |
|---|---|
| `song_search_v2`（app 内搜索回落端点） | HTTP 200 但 `total: 0, lists: []`——任意关键词都空，应是出口 IP 被过滤 |
| `mobilecdn.kugou.com/api/v3/search/song` | 通（需忽略 TLS 校验，出口代理对该 host 换了证书）。拿到真实 hash：晴天/周杰伦 `b3a52a7a958bf0aed0ebfba2e9a818b7`（`album_audio_id 32100650`，`album_id 966846`，时长 269s，`pay_type 3`）；茉莉花/贝乐虎儿歌（`pay_type 2`） |
| v5/url（晴天，320/flac，mid `-` 与生成 mid 各一） | `{"status": 2, "errcode": 20028, "error": "本次请求需要验证"}`，`data: null` |
| v5/url（茉莉花，320，`IsFreePart` 0 与 1 各一） | 同样 `status 2 / errcode 20028 / 本次请求需要验证`——免费歌也挡，说明是 IP 级验证，与歌曲是否 VIP 无关 |
| tracker v2（晴天，`vipType` 0 与 1） | `{"status": 0, "errcode": 20028}`，`data: null` |
| web getdata（晴天） | `{"status": 0, "err_code": 30020}`，`data` 只有 `SSA-CODE / SSA-HMID / is_publish / privilege`，无 `play_url` |

三条播放取地址通道全部被同一验证墙挡住，复核一次后仍是 20028/
30020——与任务书预判一致（“服务器出口可能被酷狗风控挡，像 QQ
那样”）。**因此 v5/url 响应里试听以何种字段出现，本腿无法确定；
代码里没有、也不会出现任何按猜测字段写的试听判断。**

## 3. 酷狗分支为什么可以上船：试听兜底已在校验链里

试听字段没查清，不等于酷狗分支带试听风险上船。逐项核对后，试听
片段存成“已下载”的路是被现有校验链堵死的：

1. **恢复的酷狗分支产出的是 provisional 资源**（`provisionalDownloadResource`，
   与 QQ vkey / 解锁源同款）：描述子里的 `duration` 取自曲目元数据
   （整首歌的时长，如晴天 269s），`byteCount` 取自 HEAD 探针，
   `contentMD5` 是 URL 占位值（`md5Provisional == true`）。
2. **下载完成、入库之前必过 `OfflineAudioValidator.validate`**
   （`OfflineStore.verify` → `validateAudio`，默认实现就是该校验器，
   `OfflineStore.swift:25-26,170`）：全文件解码（`AVAudioFile` 逐帧），
   实测时长 = 解码帧数 / 采样率；与描述子时长比较。
3. **provisional 描述子的容差带是 `max(5s, 10%)`**（`OfflineAudioValidator.swift`）：
   `mismatch > max(5, duration * 0.10)` 即抛 `.invalidAudio`。60s 试听
   对 269s 的歌：偏差 209s ≫ 26.9s 上限，必抛；30s 试听对 60s 的歌：
   偏差 30s > 6s 上限，必抛。抛错后 `DownloadManager.fail` 把任务标为
   `.failed`（终态，`invalidAudio` 不是连通性错误，不重试、不等待网络）。
4. **残留边角**：试听覆盖超过整首歌 90% 时才可能通过该容差带——
   对 20s 的歌，15s 试听偏差 5s 恰等于上限 `max(5, 2)`，不抛。此类
   极短歌的“试听”已接近整首歌，危害极小，列为已知残留（见 §7）。

所以：字段缺失的代价只是**没有 fail-fast**（VIP 试听会先完整下载，
再在校验时失败，用户看到一次失败任务而不是提前拒绝），不是数据
完整性风险。字段查清后可再补前置判断（见 §7 推荐 1）。

波点分支是双重防护：`playback` 内 `checkRight` status 3 即抛
`previewOnly`（`BodianMusicAPI.swift:552`，下载前就挡），外加
`downloadDurationAgrees`（服务端 `duration` 与曲目时长 3% 容差，
与网易严格 builder 同款）。

## 4. 移植核对（A 腿 diff 为准，不凭记忆重写）

- 以 `git diff 9fe7ca1 797325a` 的 `MusicAPI.swift` 为准，恢复酷狗/
  波点两个 `case` 分支；恢复后我这个 clone 的 `MusicAPI.swift` 与
  A 腿文件再 diff，只剩 37 行注释差异（文档改写 + 一处行内注释），
  可执行代码逐字一致。
- 逐项 grep 核对调用的真实声明（当前 HEAD）：`KugouMusicAPI.playback(song:quality:)`
  （`KugouMusicAPI.swift:1443`）、`BodianMusicAPI.playback(_:quality:)`
  （`BodianMusicAPI.swift:543`）、`ProviderSong.kugouCloud` /
  `ProviderSong.bodian`（`ProviderModels.swift:138,140`）、
  `PlaybackResource.durationMS/.quality`（`BodianMusicAPI.swift:525-531`）、
  `ProviderAudioQuality` 五档（`ProviderModels.swift:50-55`）、
  `ConnectivityFailure.matches`（`DownloadModels.swift:167`）。
- `SongURLResult` 不带时长（`KugouMusicAPI.swift:1398-1402`：只有
  `url/quality/title`）——酷狗分支因此没有前置时长检查，见 §3 兜底。
- 路由表与 `downloadDurationAgrees` 本就保留在 HEAD（阶段 7 未撤），
  本腿只恢复了两个分支体，未重建路由表。
- `provisionalDownloadResource` 要求 `track.duration > 0`（缺时长曲目
  直接 `unavailable`），酷狗云盘曲目由 `song.kugouCloud == nil` 门控
  排除（与 `Track.isCloud` 同一条件，`Track.swift:158`）。

## 5. 测试（新增 4，预期总数 364）

新文件 `Tests/HAoMusicTests/DownloadTrialGuardTests.swift`：

| 测试 | 内容 |
|---|---|
| `testProvisionalTrialLengthFileIsRejected` | 合成 60s WAV，描述子时长 269s、provisional → 抛 `.invalidAudio`（试听片段入库被拒） |
| `testProvisionalFullLengthFileIsAccepted` | 合成 10s WAV，描述子时长 10s、provisional → 通过，返回 32 位 hex 校验和（整首歌不误杀） |
| `testNonProvisionalDurationMismatchIsAcceptedWithMatchingChecksum` | 合成 10s WAV，描述子时长 269s、真实 MD5、非 provisional → 通过（可信校验和分支：时长不符只记日志，不拒收） |
| `testCatalogDownloadSupportMatchesRestoredBranches` | 目录一致性：网易/QQ/酷狗/波点 `supportsDownloads` 为真，汽水为假 |

WAV 由测试内合成（8kHz 单声道 16-bit PCM 静音，无 fixture、无网络）。
已有覆盖（未动）：`DownloadIsolationTests` 13 个（路由表 + 时长一致性，
含 `testDownloadDurationRejectsTrialLength`）；`DownloadResumeTests` 回归面未动。

本地验证：三处改动文件 `swiftc -parse` 全过（本地 parse 本来就查不出
类型错/隔离错，真正的门是 Bitrise）；新测试文件括号平衡 0 差；
`XCTAssert.*await` 与数组 `accuracy:` 全仓 grep 为 0；pbxproj 接线
fileRef 3 次、buildFile 2 次已数过。

## 6. 全仓扫查（同类点）

**试听防护分平台**：网易——严格 builder（`freeTrialInfo == nil` + MD5 +
时长一致，`MusicAPI.swift:1171`）；波点——`previewOnly` + 时长一致
（下载前双重）；QQ vkey / 解锁源 / 酷狗——无字段级前置检查，统一靠
`OfflineAudioValidator` 的 provisional 时长带（§3）。结论：没有哪个
平台的下载步是“无防护”的；QQ 与解锁源的防护状态与本腿前完全一致，
本腿未改它们。

**下载入口扫查**（全部汇入 `DownloadManager.enqueue` → 唯一解析器
`songPlaybackDownloadResource`，`DownloadManager.swift:166`）：

| 入口 | 位置 | 门控 | 本腿后行为 |
|---|---|---|---|
| 行内下载按钮 | `TrackDownloadButton`（`TrackList.swift:437,446`、`Panels.swift:297`） | 无平台门控（`isVisible` 只是 hover 可见性） | 酷狗/波点点下去真能下；汽水仍点下去失败（见 §7） |
| 歌单“下载全部” | `DownloadCollectionButton`（`PlaylistDetailView.swift:253,433`，`canDownloadAll` 只看歌单完整性，`PlaylistContent.swift:45`） | 无按平台过滤 | 逐首解析；酷狗/波点成功，汽水逐首失败并显示文案，不中断整批 |
| 下载页单首/批量 | `DownloadedMusicView.swift:432,452,602` | 无 | 同上 |
| CarPlay | — | — | 无下载入口 |

## 7. 未决项 + 推荐（交父 agent 定，不发问题卡片）

1. **v5/url 试听字段仍未知**（§2）。推荐：等有中国网络出口的探测机会
   时再对真实响应查清，届时在酷狗分支补前置判断（字段 + 时长双重），
   让 VIP 试听 fail-fast、不浪费一次完整下载；**在那之前不补、不猜**，
   校验器兜底已保证数据安全。若父 agent 想现在就加一道前置网，也可
   考虑 HEAD 探针字节数 vs 码率×时长，但那是启发式阈值、未经真实响应
   验证，本腿不推荐擅自加。
2. **汽水下载按钮仍是必败按钮**（目录 nil、无下载步、按钮无门控；
   本腿前就如此）。推荐：另开一腿给下载入口加门控——按
   `ownPlatformDownload(for:) != .none || 有启用自定义源` 决定按钮可
   见性（须异步读 `CustomSourceStore.hasEnabledSources`，同步门控会
   把有解锁源的用户也挡在外面）；或保持现状（失败文案明确，无数据风险）。
   注意同一问题也适用于本地/未知曲目。
3. **残留边角**：试听覆盖整首歌 90% 以上的极短歌可能通过校验器容差带
   （§3 第 4 点）。推荐：不动——危害极小（存下的几乎是整首歌），
   收紧容差带会误杀 VBR 文件，得不偿失。
4. **QQ 目录项是顺手纠正**（§1）：`qq: nil` → vkey 流。零行为影响；
   若父 agent 认为超出本腿范围，可 revert 这一行，酷狗/波点两项不受影响。

## 未验证项（需 Bitrise + 真机）

- **Bitrise primary（下一次构建）**：预期 **364/364**（360 + 4）。
  重点看：新测试文件是否真的跑了（日志里的测试总数必须等于 364，
  #79 的教训）；`OfflineAudioValidator` 的 AVAudioFile 解码在模拟器上
  的表现；`MusicAPI.swift` 与目录改动只在 Bitrise 编译。
- **真机验证清单**（chen 手机）：
  1. 酷狗：普通歌下载成功、可离线播；VIP 歌下载——若服务端给试听，
     任务应失败（不存坏数据），文案为校验失败；云盘歌仍不可下载；
     断点续传（暂停/恢复/杀进程后续传）。
  2. 波点：普通歌下载成功；仅可试听的歌（`checkRight` status 3）
     点下载应直接失败、不建任务。
  3. 歌单“下载全部”含酷狗/波点/汽水混排：前两者成功、汽水逐首失败，
     整批不中断。
  4. QQ/网易下载回归（本腿未动其分支，但共享 `provisionalDownloadResource`
     与校验器）。
