# Soda 安卓版与 Windows 版

Soda 的安卓与 Windows 版，一套 Flutter 代码，界面照 iOS 版的液态玻璃做：环境色背景、悬浮玻璃胶囊底栏与迷你播放器、红色强调。

## 功能

- 漫游：问候、继续播放、最近播放、我喜欢
- 搜索：三条线路并行搜歌，搜索历史、热门搜索
- 播放：全屏播放页、音质切换（母带 / Hi-Res / 无损 / 高音质 / 标准）、随机、循环、播放列表、下载到本地
- 歌词：同步歌词、点行跳转、翻译开关
- 资料库：我喜欢、最近播放、自建歌单、导入歌单链接
- 设置：音质、深色模式、环境色、歌词翻译

## 构建

```bash
flutter pub get
flutter build apk --release        # 安卓
flutter build windows --release    # Windows
```

CI 在 GitHub Actions 上自动打包 APK 与 Windows zip。

发行人 HAo Studio · 官网 https://lauranthao.github.io/Soda/
