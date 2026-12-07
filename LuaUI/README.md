# LuaUI —— 客户端 Lua 脚本

按官方约定：**业务脚本放 `LuaUI/` 根下**（`tools/`、`sim-workspace/` 是测试台，不参与上传）。

## 与地图的连接（关键）

编辑器**只允许从**这个目录里建「脚本映射」：

```
%USERPROFILE%\AppData\LocalLow\miHoYo\原神\BeyondLocal\<玩家ID>\Beyond_Local_Save_Level\<地图ID>\external_lua_file
```

**该目录已是指向本文件夹的 junction**（不再两边各存一份，改这里编辑器侧直接可见）：

```
external_lua_file  ->  <本仓库>\LuaUI
```

地图在编辑器里重新保存后如果链接没了，重跑一次：

```powershell
pwsh -File "$HOME\.copilot\skills\gsts-repo-init\scripts\link-lua.ps1" -RepoRoot .
```

（玩家 ID / 地图 ID 自动从 `gsts.config.ts` 的 `inject` 读。）

## 编辑器侧要做的事

1. 客户端脚本资源管理器 → **新建脚本映射** → 选 `external_lua_file\` 里的 `.lua`
2. 把脚本挂到**客户端控件容器**画布里的**容器节点**上（容器控件本身挂不了脚本）
3. 该容器必须处于开启状态，否则其中的控件与脚本都不生效

## 网页渲染测试台（`npm run sim`）

用 [千星沙箱模拟器 miliastra-beyond-simulator](https://github.com/duduk233/miliastra-beyond-simulator)
在浏览器里直接渲染脚本，不用进游戏：

```powershell
npm run sim
# = npx --yes beyond-simulator-web@0.7.1 --workspace LuaUI/sim-workspace --host 127.0.0.1 --port 4400
```

打开 <http://127.0.0.1:4400/>（存档预览）或 <http://127.0.0.1:4400/editor>（编辑器 + 试玩）。

- 能力：11 类客户端控件、Lua 运行与日志、暂停 / 单步、控件树与属性检查、PC / 手机画布
- **只验画面与逻辑**：帧率、承载上限以真机为准；模拟器通过 **≠** 真机通过
- `LuaUI/tools/beyond-simulator/` 是 vendored 的源码（只读参考，GPL-3.0，不抄进业务代码）；
  实际运行的是 npm 包，升级只改 `package.json` 里的版本号
- `LuaUI/sim-workspace/` 放测试台存档（`*.save.json`）

## IDE 补全 / 高亮（`.lua-defs/`）

VS Code 里 `game` / `script` / `Enum` / `Color` / `typeof` / `printerr` 的字段补全与悬停签名，
来自仓库根下 `.lua-defs/`（`haminpants/miliastra-lua-api` 的 LuaCATS 声明，MIT）。
`.luarc.json` 的 `workspace.library` 指向它，LuaLS 启动即加载。

- 定义**不能放进 `LuaUI/`**：那是地图 `external_lua_file` 的 junction，定义会被编辑器当成脚本列出来
- 改了 `.luarc.json` 或 `.lua-defs/` 后要**重载 VS Code 窗口**才生效
- 丢了补全：先看 `.luarc.json` 的 `workspace.library` 是不是 `[".lua-defs"]`，再看目录在不在
- 升级：重新拉上游 `library/` 覆盖 `.lua-defs/library/`，别手改

## ⚠️ `tools/` 不要建脚本映射

`LuaUI/tools/` 是 Node 工程，里面的 `.mjs` / `.js` 不是千星脚本。测试台不用建映射，
把 `.lua` 直接导入页面即可。
