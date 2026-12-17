// @name 音质检测
// @version 1.0
// @description 频谱截止分析，识别假无损
// @tool audio-quality
// 用法：导入后在「设置 → 工具与个性化 → 插件」里点这个插件的
// 「打开工具」，可检测已下载、本地文件，或选一个音频文件。
// 看频谱截止：有损转无损的文件高频会在 16kHz 附近陡然截止。
// 频谱只能提示不能百分百证明，结果如实标。
function onTrackChange(track) {
  if (!hao.store.get("welcomed")) {
    hao.store.set("welcomed", "1");
    hao.log("音质检测已就绪，在插件页点「打开工具」开始检测");
  }
}
