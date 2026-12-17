// @name 歌单去重清理
// @version 1.0
// @description 扫描歌单里的重复歌曲，勾选后一键清理
// @tool playlist-dedupe
// 用法：导入后在「设置 → 工具与个性化 → 插件」里点这个插件的
// 「打开工具」，选一个歌单扫描，同名同歌手的重复歌曲会分组
// 列出来，默认每组保留第一首，勾哪首删哪首。自己建的歌单
// 和本地歌单可删；收藏的别人的歌单只能看不能删。
function onTrackChange(track) {
  if (!hao.store.get("welcomed")) {
    hao.store.set("welcomed", "1");
    hao.log("歌单去重清理已就绪，在插件页点「打开工具」扫描歌单");
  }
}
