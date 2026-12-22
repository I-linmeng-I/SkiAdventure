# SkiAdventure

滑雪大冒险复刻（学习性质的搬砖复刻，无技术壁垒）。重点是把**游戏流程总框架**定下来。

- 逻辑用 TypeScript 写，编译成节点图注入地图（`genshin-ts`）
- 表现层用**客户端控件 + 客户端 Lua 控件脚本**软件渲染 2D 场景
- 单客户端，不做联机

## 快速开始

```bash
npm install
npm run dev      # 增量编译（配了 inject 会自动注入）
```

通用语法与节点图文档见 `https://gsts.moe`。**本仓库不再复制那份通用文档** —— 它每次都会被 AI 拉进上下文。
项目约定见 `AGENTS.md`。

## 项目结构

```
src/              节点图源码（TS）
  constant.ts             常量表（ID / 槽位 / 掩码位）
  LocateFunction.ts       跨实体寻址（VariableManager → 管理器 → 列表）
  GameInit/               启动引导
  GameSystemManager/      系统管理器（掩码分发 + 异步回执）
  TaskProcessSystem/      任务栈（推进泵 + step 执行器）
  resources/              编译器从编辑器导出的资源表（prefabs / signals）
LuaUI/            客户端 Lua（== 地图的 external_lua_file，junction）
  WorldConfig.lua         公共配置与地形数学（场景表 / 模板 ID / 常量 / 实体配置 / HeightAt 等）
  Anim/                   动画总目录
    PixelView.lua           序列帧播放器（像素帧 / 控件帧共用：角色 / 坐骑 / 实体 / 特效）
    PixelDefs.lua           像素帧数据入口（按当前场景 pixel 映射加载变体产物）
    CtlBake.lua             控件帧「阅后即焚」烘焙（开局读控件模板）
    <场景>/                 每场景一个文件夹（snow / volcano / desert / night_forest）
      CharAnim.lua          该场景角色原始拟合数据（只有角色走像素帧；改完必须重跑 anim:bake）
      CharBaked.lua         角色烘焙产物（**生成文件**，运行时按当前场景表 require；其余实体都用控件模板）
  FrontLayer/             表现层：编排 + 各层
  StressTest/             压测基准脚本（回归工具）
  Probe/                  一次性探针（验完可删）
  tools/                  网页渲染测试台（beyond-simulator，**不要建脚本映射**）
  sim-workspace/          测试台存档（*.save.json）
工具/             仓库工具（不参与游戏运行）
  anim-bake.mjs           动画烘焙器：二维合并 + 逐帧配槽 + 等价断言
  terrain-check.mjs       地形离线断言（fengari 跑真 Lua）：单调 / 里程缓坡平台 / 窗口外不变 / 曲率护栏
  sim-sync.ps1            把 LuaUI/ 脚本同步进模拟器存档（否则试玩跑的还是旧代码）
.lua-defs/        Lua 类型定义（IDE 补全 / 悬停签名，MIT；**不要放进 LuaUI/**）
  library/                 game / script / Enum / 控件 的 LuaCATS 声明
gsts.config.ts    编译与注入配置
dist/             编译产物（.gs.ts / .json / .gia）
技术文档/         项目专属文档
  地形渲染.md             本项目"画什么、怎么拟合"
  渲染编排.md             层级 / 相机 / 实体分布
  UI层.md                五界面 / 任务栈 / 按钮路由 / 服务表 / 雪崩反向事件
  架构.drawio             模块树可视化
```

> **架构与设计讨论在 memo**（`D:\SourceCode\genshin\genshin-memo\`，跨项目复用）：
> `架构/<模块>.md` 看"怎么落地"，`设计讨论/<模块>.md` 看"为什么这么选"。
> UI 框架的两份是 `架构/UI框架.md` 与 `设计讨论/UI框架.md`。
> 项目专属内容才放本仓库 `技术文档/`。

## 注入配置

```ts
const config: GstsConfig = {
  compileRoot: '.',
  entries: ['./src'],
  outDir: './dist',
  inject: {
    gameRegion: 'China',
    playerId: 100646006,
    mapId: 1073741868
  }
}
```

- 目标节点图必须**已在地图中创建并保存**，且为空图或名称以 `_GSTS` 开头
- `npm run maps` 列出最近保存的地图，帮助定位 `mapId`
- 注入前自动备份，便于回滚

## 常用命令

| 命令 | 说明 |
| --- | --- |
| `npm run dev` | 增量编译（配了 inject 会自动注入） |
| `npm run build` | 全量编译（**会注入到 `gsts.config.ts` 的 mapId**，别随便跑） |
| `npm run typecheck` | 类型检查（首选快速验证） |
| `npm run lint` | ESLint |
| `npm run maps` | 列出最近保存的地图 |
| `npm run backup` | 打开备份目录 |
| `npm run anim:bake` | 烘焙 `LuaUI/Anim/<场景>/*Anim.lua` → 同目录 `<名>Baked.lua`（改动画数据后必须重跑） |
| `npm run anim:test` | 序列帧播放逻辑离线断言（控件帧烘焙字段 / 哨兵 / 最小写入） |
| `npm run terrain:check` | 地形离线断言（改 `WorldConfig.lua` 的地形数学 / 缓坡档位后必须重跑） |
| `npm run mount:check` | 坐骑离线断言（挡伤顺序 / 坐骑空中旋转速度 / 木屋掉落判定） |
| `npm run sim` | 起网页渲染测试台（`http://127.0.0.1:4400`，浏览器直渲染 `LuaUI/` 脚本） |

改完 `LuaUI/` 的脚本后，先 `pwsh -File 工具/sim-sync.ps1 -Port <端口>` 把脚本写进模拟器存档，再试玩。

## 验证顺序

1. `npm run typecheck` —— 干净通过
2. `npx gsts --noinject` —— 只编译不注入（**不动游戏地图**）
3. 读 `dist/**/*.json` 确认节点与连线
4. `npx eslint .` —— 0 错误

细节见 memo 的 `verify-workflow.md`。
