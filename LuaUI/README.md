# LuaUI —— 客户端 Lua 脚本

按官方约定：**业务脚本放 `LuaUI/` 根下**（`test/` 是本地工具，不参与上传）。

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

## ⚠️ `test/` 下的文件不要建映射

`test/mock_editor.lua` 是官方模板仓 vendored 的编辑器 API 模拟，里面有 `io.open` 和
`assert(load(...))()` —— 编辑器沙箱没有 `io`，它还会去加载另一份脚本。
它只当 IDE 引用 + 本地跑测用，见 `test/README.md`。
