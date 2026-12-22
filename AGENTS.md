# Repository Guidelines

This template bootstraps a Genshin-TS project. Maintain it with user workflow and compile outputs in mind.

## Memory (READ THESE FILES FIRST)

持久化记忆在 `D:\SourceCode\genshin\genshin-memo\`（与 `/memories/repo/gsts` 同一份，junction）。
**repo memory 不会自动注入上下文，必须主动读**。**按触发条件只读那一份，不要全读**：

| 文件                            | 什么时候读                                                                                                                                                |
| ------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------- |
| `doc-structure.md`            | 不知道内容该写哪份文件 / 要加新踩坑 / 要新建架构或设计文档时 —— 文档分工、标题与命名规范                                                                |
| `gsts-code-style.md`          | 写代码前 —— 注释与常量规范                                                                                                                              |
| `verify-workflow.md`          | **报错先看这张表** —— `typecheck`/`gsts`/`eslint` 失败、产物不对、验证命令、工具链坑                                                        |
| `node-graph-pitfalls.md`      | 能编译但节点图**行为不对** —— 内联展开、列表引用语义、实体与 GUID、多入口图名                                                                     |
| `client-platform-pitfalls.md` | **真机没反应** / 控件建不出来 / 看不见 / 不显示 / 卡 / 掉帧 / 编辑器操作不生效 / 本地跑测 / Lua 性能 —— Lua 与编辑器侧（已合并原 Lua+编辑器两份） |
| `架构/<模块>.md`              | **实现某模块前必读** —— 可复用机制：协议、约束、流程（任务栈 / 系统管理器 / 启动引导 / 表现层-渲染框架）                                          |
| `设计讨论/<模块>.md`          | 想知道「为什么这么选」时 —— 学名、优劣、候选对比、被推翻的假设                                                                                          |

> **现有模块**：`任务栈` / `系统管理器` / `启动引导` / `表现层` —— 前三个两份同名；
> 表现层是 `设计讨论/表现层.md` ↔ `架构/表现层-渲染框架.md`（名字不同，别找错）。
>
> 项目专属内容在仓库 `技术文档/`，**不写进 memo** —— 具体该读哪份见 `## Layout` 的 `技术文档/` 条目。
> 通用语法与常用命令见 `README.md`（**不在本仓库维护，见 `https://gsts.moe`**）。

## Efficiency Rules (CRITICAL)

**切到 `Plan` / `Coder` agent 时，这些规则在 agent 文件里，此处不再重复。**
用默认 agent（未切）时按同一条走：**不做长查证链**、**多文件探索用 `Explore` subagent**、
**独立调用并行发起**。权威顺序、官方落地页用法、drawio 规范见 `Plan` agent。

- **不要在记忆文件里堆砌内容**。memo 各文件职责不重叠：协作 / 代码规范 / 验证。

## Layout

- `src/`: 节点图源码（`constant.ts` 常量表 · `LocateFunction.ts` 寻址 · `GameInit/` 引导 ·
  `GameSystemManager/` 管理器 · `TaskProcessSystem/` 任务栈 · `resources/` 编译器导出的资源表）
- `工具/`: 仓库级工具脚本（不参与游戏运行）：`anim-bake.mjs` 动画烘焙器、`sim-sync.ps1` 把 `LuaUI/` 脚本同步进模拟器存档
- `gsts.config.ts`: compile config (entries/outDir/inject)
- `dist/`: build outputs (generated)
- `技术文档/`: 项目专属文档，**不写进 memo**。**动手前按主题只读那一份**（不登记在这里的文件 = 没人读得到）：

  | 文件 | 什么时候读 |
  | --- | --- |
  | `角色运动与碰撞.md` | **转向 / 速度模型 / 碰撞惩罚 / 坐骑挡伤的唯一权威**。改角色移动、野生坐骑、落地、撞石头**必读** |
  | `角色状态黑板.md` | 三块黑板的字段与归属、跨脚本只读 `Invoke` 契约、每帧数据流 |
  | `奖励与倍率.md` | **改奖励/倍率、调分数参数、接新奖励事件时读**。唯一奖励函数契约、公式、config 字段、当前空挂项 |
  | `渲染编排.md` | 层级、坐标系、地形块几何与列数、判定层、对象池、实体管理器注册 |
  | `UI层.md` | **UI 层唯一权威**：五界面 / 状态表 / 任务栈 / 按钮路由 / 服务表 / 雪崩反向事件；改 UI、接商店、做结算**必读** |
  | `架构/UI框架.md` | **通用 UI 框架实现规范**：容器层级 / 内容根创建销毁 / 主界面与次级菜单 / 任务栈 / 全局加载层；实现或改 UI 框架前必读 |
  | `设计讨论/UI框架.md` | **UI 框架设计理由**：为什么用内容根、掩码 / index 路由、单遮罩、单写者、原子替换、加载层用完销毁；做架构取舍前读 |
  | `动画呈现.md` | **所有实体像素序列帧动画的唯一权威**：数据格式、离线烘焙、共用池、逐帧影子比较、图元、给美术的交付规范；改动画、加动作、接美术交付、动实体外观**必读** |
  | `地形渲染.md` | 地形高度函数与常量表 |
  | `测试目标与验收清单.md` · `边界与压力测试报告.md` · `性能分析报告.md` | 验收口径、压力测试结论、性能实测数据（调参前看） |
  | `架构.drawio` | 整体架构图 |
- `LuaUI/`: 客户端 Lua（规则见「客户端 Lua」节）
- `README.md`: 项目结构、命令与验证顺序
- `.agents/skills/`: 技能链接（Windows junction，指向本地技能库，不复制文件）
- `.github/agents/`: 三个自定义 agent（见 `## Agents`）

## Agents

`.github/agents/` 是 junction，指向 `D:\SourceCode\genshin\genshin-memo\agents\`（不复制文件）。
**源在 memo 是因为它有 git + 远程仓库**；改 agent 就是改 memo。

| agent        | 用途                                          | tools                |
| ------------ | --------------------------------------------- | -------------------- |
| `Plan`     | 架构 / 方案讨论，**只出方案、不改文件** | read, search, agent  |
| `Coder`    | 实现：改代码与文档、编译验证、节点图报错排查  | 上述 + edit, execute |
| `Reviewer` | 只读审查：越界 / 规范 / 验证 / 幽灵引用       | read, search         |

链接断了重跑：`pwsh -File "$HOME\.copilot\skills\gsts-repo-init\scripts\deploy-agents.ps1" -RepoRoot .`
**改 agent 请改源仓库**（`genshin-memo\agents\`），项目内立即生效；不要在这里编辑。

## Typical Workflow

1. 地图里建好目标节点图并保存，把它的 ID 填进入口的 `g.server({ id })`
2. 需要时在 `gsts.config.ts` 的 `inject` 里填 mapId / nodeGraphId
3. `npm run dev` 增量编译（配了 inject 会自动注入）

## Common Scripts

- `npm run dev`: incremental compile (auto inject if configured)
- `npm run build`: full compile（= `gsts`，会**自动注入**到 `inject` 里的地图）
- `npm run maps`: list maps
- `npm run backup`
- `npm run anim:bake`: 读 `LuaUI/*Anim.lua` 原始拟合数据，烘焙出 `LuaUI/AnimBaked.lua`（改动画数据后必须重跑）
- `npm run sim`: 起网页渲染测试台（127.0.0.1:4400，浏览器直渲染 LuaUI 脚本）；
  改完 `LuaUI/` 要跑 `pwsh -File 工具/sim-sync.ps1 -Port <端口>` 把脚本写进模拟器存档，否则试玩还是旧代码

## Hard Rules

- **不做运行期兜底（跨项目铁律，详见 memo `gsts-code-style.md`）**：游戏发出去没有技术支持通道，
  玩家看到 bug 只会退款 ⇒ 运行期的数据校验、降级播放、兜底值、错误日志**收益恒为 0**。
  - 数据缺失/非法 → **什么都不做**，让 bug 以最朴素的样子暴露（角色不动、图案缺块）；
    **禁止**主动「黑屏」、播默认动作、用默认值 —— 那只是替 bug 化妆。
  - 时序不确定 → **把时序定死**，然后删掉试探代码；**禁止**用 `pcall` + `if x == nil then return` 代替顺序设计。
  - 同一逻辑写两遍（如「内联一份以防 `require` 不可用」）→ **先验证，再只留一份**。
  - 唯一例外：平台 API 在部分控件类型/版本不存在（删了会崩且非时序问题）⇒ 可保留探测，
    但必须在注释里写清**怎么验**。
- **提问只答不改**：用户询问「为什么 / 会不会 / 能不能 / 怎么回事 / 帮我解释」时，
  只给解释或方案，**不改任何文件、不顺手修一处**；明确说「改 / 修 / 实现 / 落盘」才动手。
- **给用户看的说明里不许只甩代码变量名**：凡提到配置项、参数、函数、常量，都必须先用大白话说明
  「它是干什么的、单位是什么、改它会怎样」，代码里的原名只放括号里当备注。
  策划调手感只改公共配置文件（`LuaUI/WorldConfig.lua`），逻辑代码里不写死这类数字。
- 改 `memo/` 文档前先读 `memo/doc-structure.md`（写法、来源标记、失效条目怎么搬）。
- **失效的事实搬进该文件末尾 `## 已失效` 节，绝不直接删**；平台版本一变先读对应文件的 `## 复测清单`。
- For any non-trivial feature, state:
  - what can be implemented in code now
  - what still requires manual editor setup
- Call out blockers clearly when a requested feature needs editor work first.
- Components are editor-authored unless verified otherwise.
- Normal timers can be created in node graphs; global timers must be defined in the editor first.
- Prefab creation uses existing authored prefab resources; it does not replace asset authoring.
- Shop, currency, backpack, UI layout/control groups, signal definitions, text bubbles, minimap markers, and ability units usually require editor setup first.
- Do not edit `dist/` outputs by hand.
- Do not infer editor capabilities from API names alone when local editor references are available.
- Provide alternatives for edge semantics (e.g., explicit conversions).
- Update `entries` when adding new entry files.
- Entry events use `g.server({ id }).on(...)`; same ID entries merge automatically.
- When responding in Chinese, prefer the terminology already used in `README.md` and memo's `架构/` docs.
- **每次回复的第一件事：先读本文件**（文档分工表 / 硬规则 / 验证顺序），确认后再动别的。
- **功能默认可实现**：不在制作期质疑编辑器或图元能力（图元可写性、控件种类等），也不预设矩形数等数量上限；
  上线前必过大量实测，真卡了再减数据，不提前砍设计。

## 节点图语法

**语法手册在 `Coder` agent**（作用域 / `gstsServer` 约束 / 语法与类型 / 计时器 / 全局函数偏好 / 图变量），
因为它只在写代码时需要，而本文件每次请求都进上下文。
切到 `Coder` 即可；用默认 agent 时需要时读
`D:\SourceCode\genshin\genshin-memo\agents\coder.agent.md`。

## 客户端 Lua（`LuaUI/`）

- 客户端 Lua 脚本**统一放 `LuaUI/`**；`LuaUI/tools/`（模拟器源码）与 `LuaUI/sim-workspace/`（存档）是测试台目录，不要放业务脚本。
- **`LuaUI/` 就是地图的 `external_lua_file`（junction）**：编辑器**只允许从**
  `%USERPROFILE%\AppData\LocalLow\miHoYo\原神\BeyondLocal\<playerId>\Beyond_Local_Save_Level\<mapId>\external_lua_file`
  里建脚本映射 ⇒ 不链的话**建不了映射、脚本不上传、真机什么都不跑**。
  链接断了（编辑器重存地图可能重建该目录）重跑：
  `pwsh -File "$HOME\.copilot\skills\gsts-repo-init\scripts\link-lua.ps1" -RepoRoot .`（ID 从 `gsts.config.ts` 的 `inject` 读）。
- 编辑器侧三步：新建脚本映射 → 挂到**客户端控件容器画布里的容器节点**（容器控件本身挂不了脚本）→ 容器保持开启。
- 本地跑画面：`npm run sim` 起测试台（`http://127.0.0.1:4400`），导入脚本即可试玩；只验画面与逻辑，性能以真机为准。
- 脚本靠 `script.object` 拿宿主控件（不是 `game.GetClientUIRoots()`，它常返回空）。
- `LuaUI/tools/beyond-simulator/` 是 vendored 的千星沙箱模拟器（GPL-3.0，只当工具用，不抄代码）：
  `npm run sim` 实际跑的是 npm 包，源码只作参考，**绝不建脚本映射**。
- IDE 补全靠仓库根下 `.lua-defs/`（LuaCATS 声明，MIT）+ `.luarc.json` 的 `workspace.library`；
  定义**不要放进 `LuaUI/`**（会被编辑器当成脚本列出），改完要重载 VS Code 窗口。

## Debugging Outputs

1. TS -> `.gs.ts` (node function call form)
2. `.gs.ts` -> IR `.json` (nodes and connections)
3. IR -> `.gia` (injectable output)

If something is wrong, compare `.gs.ts` and `.json` first.
**不要手改 `dist/`**；产物路径含目录名与图 ID，目录重组后会变。

## Reference Definitions

- Search function/event comments in `node_modules/genshin-ts/dist/src/definitions/` with keywords.
- Chinese and English alias keywords are supported.
- If local editor reference docs are available in the workspace, use them as the preferred source for editor-side behavior.
