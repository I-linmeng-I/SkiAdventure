# LuaUI/sim-workspace —— 测试台存档

`npm run sim` 启动的模拟器以本目录为工作区，存档（`*.save.json`）放这里。

- 存档可以导出 / 导入，但**不要提交包含本机绝对路径的存档**。
- 真机脚本同步的目录绑定也在模拟器里配置，指向 `LuaUI/` 本身即可。
- `terrain-demo.save.json`：地形滚动演示存档（`FrontRoot` + `TerrainChunk1/2/3` + 三个块的脚本映射 + 索引 `1073741852` 的列矩形模板）。
  在 `/editor` 里「工作区存档 → 打开」它再点「试玩」即可。
  ⚠️ 存档里**内嵌了脚本源码快照**，改完 `LuaUI/FrontLayer/*.lua` 后存档不会自动跟着变，需重新导入或走「Lua 脚本 → 实机脚本同步」。
