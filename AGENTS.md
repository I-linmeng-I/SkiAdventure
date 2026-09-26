# Repository Guidelines

This template bootstraps a Genshin-TS project. Maintain it with user workflow and compile outputs in mind.

## Read First
- `README.md`: full usage flow, constraints, and global function cheat sheet.
- `README_ZH.md`: Chinese template guide and terminology reference when working in Chinese.
- `docs/EDITOR_BOUNDARIES.md`: English decision rules for code-vs-editor responsibilities.
- `docs/EDITOR_BOUNDARIES_ZH.md`: Chinese boundary rules and preferred editor terminology.

## Layout
- `src/main.ts`: default entry example
- `gsts.config.ts`: compile config (entries/outDir/inject)
- `dist/`: build outputs (generated)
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

## Reference Definitions
- Search function/event comments in `node_modules/genshin-ts/dist/src/definitions/`.
