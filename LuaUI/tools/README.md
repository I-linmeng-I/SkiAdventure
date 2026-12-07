# LuaUI/tools —— 网页渲染测试台（vendored）

`beyond-simulator/` 是 [duduk233/miliastra-beyond-simulator](https://github.com/duduk233/miliastra-beyond-simulator)
的源码快照（`git clone --depth 1` 后删掉 `.git`），**只作参考、不在这里构建**。

- 许可：**GPL-3.0-only**。我们只把它当工具用、不抄代码；只有「改源码后对外分发」才触发开源义务。
- 实际运行的是 npm 包：`npm run sim` = `npx beyond-simulator-web@0.7.1 --workspace LuaUI/sim-workspace --host 127.0.0.1 --port 4400`
- 升级：改 `package.json` 里 `bytes-simulator-web@<版本>`；要同步源码就重新拉一份覆盖本目录。
- ⚠️ **不要给本目录建脚本映射**：这是 Node 工程，不是千星脚本；它也不在 `external_lua_file` 的脚本列表里。

用途：地形生成函数与常量还在调（见 `技术文档/渲染编排.md`），用它把 `LuaUI/FrontLayer/` 的脚本
在浏览器里直接跑起来看画面，省掉「改一行 → 进游戏试玩」的往返。
