<div align="center">

<img src="docs/icon.png" width="120" alt="Soda 应用图标">

# Soda

**简洁的 iPhone 音乐播放器**

无需登录，打开就能搜、能播、能收藏。

[English](README.en.md) · [官网](https://lauranthao.github.io/Soda/) · [下载最新版](https://github.com/lauranthao/Soda/releases) · [功能](#功能) · [安装](#安装)

![iOS 16+](https://img.shields.io/badge/iOS-16.0%2B-black)
![Version](https://img.shields.io/badge/version-0.1.0%20build%20132-22b8cf)
![License](https://img.shields.io/badge/license-AGPL--3.0-blue)

</div>

## 简介

Soda 是一款为 iPhone 设计的音乐播放器。它不要求注册或登录任何账号：搜索全网歌曲、播放、收藏、下载，都在一个简洁的界面里完成。收藏与歌单保存在本地，不依赖云端账号。

## 播放器样式

六种样式，在「设置 → 外观 → 播放器样式」中随时切换。切换后歌词页与播放列表随之呈现同一风格，播放功能完整保留。

| 经典 | 全屏封面 | 海报 |
| --- | --- | --- |
| ![经典](docs/screenshots/classic.jpg) | ![全屏封面](docs/screenshots/fullscreen.jpg) | ![海报](docs/screenshots/poster.jpg) |

| 唱机俯视 | 黑胶唱片 | 毛玻璃卡片 |
| --- | --- | --- |
| ![唱机俯视](docs/screenshots/turntable.jpg) | ![黑胶唱片](docs/screenshots/vinyl.jpg) | ![毛玻璃卡片](docs/screenshots/glass.jpg) |

## 界面

| 搜索 | 漫游 | 资料库 | 设置 |
| --- | --- | --- | --- |
| ![搜索](docs/screenshots/search.jpg) | ![漫游](docs/screenshots/roam.jpg) | ![资料库](docs/screenshots/library.jpg) | ![设置](docs/screenshots/settings.jpg) |

| 我喜欢的音乐 | 最近播放 | 已下载 / 本地 | 导入歌单 |
| --- | --- | --- | --- |
| ![我喜欢的音乐](docs/screenshots/liked.jpg) | ![最近播放](docs/screenshots/recent.jpg) | ![已下载](docs/screenshots/downloads.jpg) | ![导入歌单](docs/screenshots/import-playlist.jpg) |

| 首次引导 | 歌单 | 离线 | 截取铃声 |
| --- | --- | --- | --- |
| ![首次引导](docs/screenshots/onboarding.jpg) | ![歌单](docs/screenshots/playlist.jpg) | ![离线](docs/screenshots/offline.jpg) | ![截取铃声](docs/screenshots/ringtone.jpg) |

| 歌词海报 | 深色搜索 | 锁屏动态封面 |
| --- | --- | --- |
| ![歌词海报](docs/screenshots/lyric-poster.jpg) | ![深色搜索](docs/screenshots/search-dark.jpg) | ![锁屏动态封面](docs/screenshots/lock-screen.jpg) |

## 六套歌词

同一首歌，六种歌词排版。

| 经典 | 全屏逐字 | 海报字幕 |
| --- | --- | --- |
| ![经典歌词](docs/screenshots/lyrics-classic.jpg) | ![全屏逐字歌词](docs/screenshots/lyrics-karaoke.jpg) | ![海报字幕歌词](docs/screenshots/lyrics-poster.jpg) |

| 唱机时间线 | 毛玻璃 | 唱片内页 |
| --- | --- | --- |
| ![唱机时间线歌词](docs/screenshots/lyrics-turntable.jpg) | ![毛玻璃歌词](docs/screenshots/lyrics-glass.jpg) | ![唱片内页歌词](docs/screenshots/lyrics-vinyl.jpg) |

## 功能

### 找歌

- **统一搜索**：一个搜索框同时检索全网歌曲，单曲、歌手、专辑、歌单分类呈现。
- **热门搜索**：搜索页提供实时热门词，点击直接搜索；搜索历史自动保留，可随时清空。
- **歌手与专辑**：点击歌手名进入歌手页，全部歌曲先呈现前一百首、其余并行补齐；专辑可整张收藏、整张下载。
- **漫游**：根据播放习惯生成推荐列表，打开应用就有歌听。

### 播歌

- **五档音质**：母带、Hi-Res、无损、高音质、标准，播放页内直接切换；当前档位不可用时自动降档，实际档位如实显示。下载音质可单独设置。
- **多线竞速**：一首歌多条线路并行解析，先通的先播；播放失败自动换线，也可手动一键换线。
- **AutoMix**：下一首提前备好，结尾交叉混音衔接，连续播放不停顿。
- **歌词**：整行同步，点击歌词行跳转；翻译与罗马音在有数据时一并显示；字号可调；长按可取词，或生成歌词海报分享。
- **音效**：均衡器与十种预设，音量均衡可选。
- **动态封面**：锁屏与灵动岛显示封面和进度，支持动态封面。
- **环境色**：主界面背景随正在播放的封面变色，强度可调，关闭即恢复。
- **车载模式**：大封面、大按钮、当前歌词，横竖屏自适应。
- **睡眠定时**：十五分钟、三十分钟、一小时，或播完当前歌曲后停止。
- **耳机与锁屏控制**：播放/暂停、上一首/下一首、收藏，在锁屏、控制中心与耳机上均可操作。

### 歌单与导入

- **我喜欢的音乐**：本地收藏，不依赖任何账号。
- **本地歌单**：新建、改名、更换封面、批量下载、编辑播放队列。
- **一键导入**：粘贴分享链接即可导入歌单，支持主流音乐服务分享链接；短链接自动识别。
- **导入的歌也能播**：多线路同歌匹配，繁简转换、歌手别名与版本后缀均已处理；大陆曲库没有的歌曲还有兜底线路。
- **数据不丢**：歌单数据可导出为备份文件，换机时合并导入，不覆盖现有数据；长时间未备份时会提醒。

### 下载与本地

- **下载**：单曲、整张专辑、整个歌单均可下载，进度在歌曲行、批量条与已下载页均可见；失败原因如实显示。
- **本地音频导入**：从文件导入 mp3、flac、m4a、wav 等格式，进入已下载列表直接播放；缺失的封面、歌词、专辑与歌手信息自动匹配补齐。
- **离线模式**：无网络时自动切换，仅显示已下载内容，不弹出错误提示。
- **截取铃声**：选择开始位置与长度，试听后导出铃声文件到文件 App。
- **存储空间**：封面缓存、动态封面缓存与已下载内容分别统计，可分别清理。

### 记录

- **听歌报告**：本地统计播放次数与时长，可生成分享图片。
- **听歌周报**：每周一推送上周听歌小结，可在设置中关闭。
- **最近播放**：实时更新，重启后恢复上次播放进度。

### 界面

- 底栏与迷你播放器可收放；迷你播放器带进度条，无歌曲时自动隐藏。
- 设置分组收放并带图标；全应用自适应不同屏幕尺寸，横竖屏均可正常排布。
- 深色模式跟随系统。

### 线路配置更新

在设置中点击「更新线路配置」，即可拉取最新线路配置并检测七条线路延迟，无需重新安装。匹配容差与竞速参数随配置下发。

## 安装

1. 前往 [GitHub Releases](https://github.com/lauranthao/Soda/releases) 下载最新版 `Soda.ipa`。
2. 使用 TrollStore 直接安装；或使用自签工具签名后安装。
3. 自签时请保留应用扩展，以免锁屏与灵动岛相关功能受影响。
4. 首次打开无需登录，搜索歌曲即可播放。

**系统要求**：iOS 16.0 或更高版本。更新版本时直接覆盖安装，收藏、歌单与下载内容会保留。

## 许可

本项目以 [AGPL-3.0](LICENSE) 许可开源。
