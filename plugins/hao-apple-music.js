// @name Apple Music 登录
// @version 1.0
// @description 系统授权登录 Apple Music，同步资料库歌单与收藏
// @tool apple-music
// 用法：导入后在「设置 → 工具与个性化 → 插件」里点这个插件的
// 「打开工具」，点「使用 Apple Music 登录」走系统授权窗，
// 登录后点同步，资料库歌单和已添加歌曲会逐首在网易匹配，
// 存成本地歌单播放。资料库读取需要 MusicKit 权益，自签包
// 剥掉权益时授权会失败，页面会如实显示。
function onTrackChange(track) {
  if (!hao.store.get("welcomed")) {
    hao.store.set("welcomed", "1");
    hao.log("Apple Music 登录已就绪，在插件页点「打开工具」登录同步");
  }
}
