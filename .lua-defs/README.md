# .lua-defs —— LuaLS 类型定义（IDE 补全 / 悬停签名用）

`library/` 是 [haminpants/miliastra-lua-api](https://github.com/haminpants/miliastra-lua-api)
的 LuaCATS 声明（**MIT**，见 `LICENSE`），拉取于 2026-12-08，上游 commit `4817bce`。
它给 `game` / `script` / `Enum` / `Color` / `typeof` / `printerr` 以及各类客户端控件提供类型，
VS Code 的 LuaLS（sumneko.lua）读它就能补全字段、悬停看签名。

- **不要放进 `LuaUI/`**：那是地图 `external_lua_file` 的 junction，定义文件会被编辑器当成脚本列出来。
  本目录在仓库根下，编辑器看不见。
- 升级：重新下载上游 `library/` 覆盖即可，别手改（改了下次覆盖就没了）。
- 生效方式：`.luarc.json` 的 `workspace.library` 指向本目录；**改完要重载 VS Code 窗口**。
- 它是声明文件（`.d.lua`，首行 `---@meta`），不参与编译、不参与上传，也不会被 ESLint 检查。
