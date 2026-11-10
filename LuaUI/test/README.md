# LuaUI 本地跑测环境

`mock_editor.lua` + `runlua.cjs` 取自官方模板仓 `miliastra/lua-client-template`
（`lua/test/mock_editor.lua`、`tools/runlua.js`），**逐字 vendored，仅加了标注为 `-- [本地]` 的改动**。

## 用途

| 用法 | 说明 |
| --- | --- |
| IDE 引用定义 | `mock_editor.lua` 把 `game` / `script` / `Enum` / `Color` / `typeof` 全定义了一遍，LuaLS 可补全 + 悬停看签名 |
| 本地跑测 | `npm run lua` —— fengari（JS 版 Lua）跑随机脚本，不用进游戏试玩 |

## 命令

```powershell
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8   # 否则中文日志是乱码（一次性）
npm run lua                                              # 跑默认脚本（StressTest/RectStress.lua）
npm run lua -- LuaUI/Some/Other.lua 600                  # 指定脚本 + 帧数
```

跑的是**逻辑**（语法 / 启动 / 状态机 / API 用法 / 日志文案），**不是性能**。
帧率、单帧耗时、承载上限一律以真机为准 —— mock 里 `OnUpdate` 的 dt 是写死的 `1/60`，
所以本地永远看到 60fps。

### 与真机的差异（已知道的）

| 项 | mock 行为 |
| --- | --- |
| `OnStart` | 官方原版**漏掉不调**，本地版已补上（真机有） |
| `dt` | 固定 `1/60`，无抖动 |
| `os.clock` | 真实墙钟（fengari 跑得多快就是多快） |
| `game.GetClientUIRoots` | 未实现（真机也返回空，脚本用 `script.object`） |

## 写新脚本时

脚本要找的控件（模板 / 容器）在真机里由编辑器提供，mock 里没有 ⇒ 在 `run.lua` 的 `MOCK_SETUP`
里用 `game.InstantiateClientUIControl(prefabIndex, script.object)` 造出来，再改 `name`。

## ⚠️ 不要给 `test/` 下的文件建脚本映射

`mock_editor.lua` 里有 `io.open` 和 `assert(load(...))()` —— 编辑器沙箱没有 `io`，它还会去加载
另一份脚本。它只能当 IDE 引用和本地工具。
