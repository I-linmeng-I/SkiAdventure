# Repository Guidelines

This template bootstraps a Genshin-TS project. Maintain it with user workflow and compile outputs in mind.

## Memory (READ THESE FILES FIRST)

持久化记忆在 `D:\SourceCode\genshin\genshin-memo\`（与 `/memories/repo/gsts` 同一份，junction）。
**repo memory 不会自动注入上下文，必须主动读**：

| 文件 | 何时读 |
| --- | --- |
| `gsts-collaboration.md` | **每次开工前必读** —— 协作习惯、文档分工、查资料规则 |
| `gsts-code-style.md` | 写代码前 —— 注释与常量规范 |
| `verify-workflow.md` | 验证时 —— 命令、输出路径、平台坑 |

## Efficiency Rules (CRITICAL)

用户很在意速度，曾多次打断过长的查证流水线。

- **正常实现、一般讨论、设计讨论 —— 不查团队资料（`teamai-genshin`）**。只有节点图**报错或行为异常**时才查，且先查 `symptoms-zh.md` 索引。
- **权威顺序：官方文档站 > `teamai-genshin` > GSTS 文档 + 本仓库文档**。官方站 `https://act.mihoyo.com/ys/ugc/tutorial` 是**落地页**（目录/更新日志，按版本列条目 + `detail/<id>` 深链）⇒ 只记落地页、按需跳转。触发条件：GSTS 文档与团队 Lua 文档**都没写**，或用户指名。
- **动手写代码前不要做长查证链**。先读当前文件 → 直接写 → `npm run typecheck` → `npx gsts --noinject`。错了再修。
- **需要探索多个文件 / 不确定能找到东西时，用 `Explore` subagent**，不要在主对话里串十几次 Grep。
- **并行发起独立工具调用**（同一轮里多个读文件 / 搜索），不要一个一个来。
- **不要在记忆文件里堆砌内容**。三个文件职责不重叠：协作 / 代码规范 / 验证。

## Read First
- `README.md`: full usage flow, constraints, and global function cheat sheet.
- `README_ZH.md`: Chinese template guide and terminology reference when working in Chinese.
- `docs/EDITOR_BOUNDARIES.md`: English decision rules for code-vs-editor responsibilities.
- `docs/EDITOR_BOUNDARIES_ZH.md`: Chinese boundary rules and preferred editor terminology.

## Layout
- `src/main.ts`: default entry example
- `gsts.config.ts`: compile config (entries/outDir/inject)
- `dist/`: build outputs (generated)
- `LuaUI/`: 客户端 Lua（统一放这里；`LuaUI/test/` 是本地跑测工具，**不建脚本映射**）
- `README.md`: user guide
- `CLAUDE.md`: AI rules
- `.agents/skills/`: 技能链接（Windows junction，指向本地技能库，不复制文件）

## Skills

`.agents/skills/` 下全部是 junction，指向 `D:\SourceCode\skills` 的各个技能仓库。
改技能请直接改源仓库，项目内立即生效；不要在这里复制或编辑。

| 源仓库 | 技能 |
| --- | --- |
| `skills\skills\skills\engineering` + `productivity` | `ask-matt` `code-review` `codebase-design` `diagnosing-bugs` `domain-modeling` `grill-with-docs` `implement` `improve-codebase-architecture` `prototype` `research` `resolving-merge-conflicts` `setup-matt-pocock-skills` `tdd` `to-spec` `to-tickets` `triage` `wayfinder` `wizard` `grill-me` `grilling` `handoff` `teach` `to-questionnaire` `wait-what` `writing-for-agents` |
| `agent-skills-hub\skills` | `clean-code` `error-handling-patterns` `lint-and-validate` `modern-javascript-patterns` `systematic-debugging` `typescript-expert` `verification-before-completion` |
| `simplify-codebase`（仓库根） | `simplify-codebase` |

注意：`ask-matt` `grill-with-docs` `triage` `improve-codebase-architecture` `setup-matt-pocock-skills`
`to-spec` `to-tickets` `implement` `wayfinder` `grill-me` `handoff` `teach` `to-questionnaire` `wait-what`
带 `disable-model-invocation: true`，**模型不会自动调用**，只能手打 `/技能名`。

重建或新增链接：见全局 skill `catalog-skill-linker`。

## Typical Workflow
1. Update the NodeGraph ID in `src/main.ts`
2. Add `inject` in `gsts.config.ts` when needed
3. Run `npm run dev` for incremental compile

## Hard Rules
- Prefer implementing gameplay logic in code, but do not assume editor-authored resources already exist.
- Separate every substantial feature into `code changes` and `editor setup required`.
- Call out blockers clearly when a requested feature needs editor work first.
- When responding in Chinese, prefer the wording and domain terms from `README_ZH.md` and `docs/EDITOR_BOUNDARIES_ZH.md`.
- Update `entries` when adding new entry files.
- Entry events use `g.server({ id }).on(...)`; same ID entries merge automatically.
- `gstsServer*` must be top-level and only allow a single trailing `return`.
- Avoid Promise/async/recursion/JSON/Object in graph scope.
- Conditions must be `boolean`; use `bool(...)` when needed.
- Use `bigint` for integer ops; avoid modulo/bitwise on `number`.
- `while(true)` is capped; use timers or explicit counters.
- Empty arrays must have inferable element types.
- Logging: use `print(str(...))` or `console.log(x)` (single argument).
- Use type helpers when needed: `int/float/str/bool/vec3/configId/prefabId/entity`.

## Node Graph Variables
- Declare with `g.server({ variables: { ... } })`.
- Read/write via `f.get` / `f.set`, keep types aligned.

## Debugging Outputs
- `.gs.ts`: verify compiled node calls
- `.json`: verify connections and types
- `.gia`: final injectable output

## Common Scripts
- `npm run dev`
- `npm run build`
- `npm run maps`
- `npm run backup`
- `npm run lua -- <脚本> [帧数]`: 本地跑客户端 Lua（fengari，不进游戏，只验逻辑）

## Reference Definitions
- Search function/event comments in `node_modules/genshin-ts/dist/src/definitions/`.
