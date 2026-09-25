# Miliastra / Genshin-TS Usage Knowledge Base (AI Reference)

> **Language note**: This English file is the canonical version; [EDITOR_KNOWLEDGE_ZH.md](EDITOR_KNOWLEDGE_ZH.md) is the Chinese mirror. Always update both together — rule numbers and rule count must stay in sync.
> **Audience**: AI coding assistants. Scope: GSTS / node-graph DSL usage guidance and troubleshooting (build artifacts, language subset, switch limits, variables and cross-graph communication, timers, performance model, workflow conventions).
> **Boundary**: Miliastra editor / platform behavior issues (graph load congestion, structs, input keyframes, UI control behavior, etc.) live in [EDITOR_PLATFORM_PITFALLS.md](EDITOR_PLATFORM_PITFALLS.md) (`EP-x.y`). Project-specific lessons are maintained by each project's own docs and do not belong here.
> **Compatibility**: this file is written against the genshin-ts template and measured on the Miliastra platform. Toolchain specifics — script names, the `mode` default, the `node_modules/genshin-ts` path — follow the template in use (when embedding into another project, check the local `package.json` / `gsts.config`). Values marked as measured (node cap, error-count ratio, tick intervals, etc.) may drift with platform versions; re-measure before relying on them.
> **Citation**: cite rules as `EK-x.y` (e.g. "violates EK-4.2"); prefer citing a rule number over paraphrasing it. The symptom index in §0 is the troubleshooting entry point.
> **Relationship with quick-reference rules**: the host repo's quick-reference rules file (e.g. `AGENTS.md`) holds the mandatory condensed rules; this file expands the same rules with causes, consequences, and debugging methods. On conflict, the quick-reference file wins.
> **Inclusion bar**: a pitfall needs all three of symptom — root cause — fix, and must be reproducible, before it earns a numbered rule. One-off observations go to project docs first.
> Content marked "example" is real-project evidence for illustration only — it is not part of the platform rule itself.

## 0. Symptom Index (check here first)

| Symptom | First suspect | Rule |
|---|---|---|
| Code written but never runs / tail of a flow goes missing / busy deadlock / crash-and-restart | Single execution flow silently cut off | EK-6.1 |
| Variable changed but listeners don't react (no error at all) | `triggerEvent` not passed as true | EK-4.2 |
| `whenCustomVariableChanges` configured but never fires | Not pinned / asType type mismatch | EK-4.3 |
| Same variable listened to; fires sometimes but not always | Type mismatch — split bool/int/str into separate `.on` | EK-4.3 |
| In-function state differs from expectation; button needs two presses | Parameter inlined and re-evaluated | EK-4.4 |
| Input dead during a busy pipeline; works on second press | App-level gate dropping input; no in-chain callback or fixed-delay re-dispatch | EK-2.2 / EK-5.6 |
| Save variable/struct has no expressible type in GSTS; struct nodes have no pins | Structs unsupported - use request-response bridging | EK-4.6 |
| Extra switch branches can't be wired in the editor | Over the 10-case limit | EK-3.1 |
| GIA generation fails; IR contains `"101n"` | bigint literal used as list element | EK-2.3 |
| Runtime `Generic parameter not matched` | dict/list value not pinned with `list('int',...)` | EK-2.4 |
| UI visibility set but has no effect | Set before switching layout — got reset | EK-7.2 |
| Invisible button still clickable | Used Hidden instead of Off | EK-7.1 |
| Effect stays forever | The two clear-effect APIs mixed up | EK-8.1 |
| After swap/spawn: logic has a cell but no visual block, then deadlock | createPrefab phantom entity | EK-8.3 |
| Score/counter goes negative | int32 overflow | EK-10.1 |
| Injected changes don't take effect / injected content overwritten | Map not reloaded / map saved after injection | EK-1.3 |
| Feature complete in code but nothing happens at runtime | Missing editor-side configuration | EK-11.3 |
| Crash on scene entry / at start; zero-event crash log | Same-frame graph load congestion | EP-1.1 |
| New entity's graphs slow to run; its timers fire "early" | Async graph loading after createPrefab | EP-1.2 |
| Long copy / tips cut off | Textbox width truncation | EP-4.1 |

> `EP-x.y` rules are editor/platform behavior pitfalls — see [EDITOR_PLATFORM_PITFALLS.md](EDITOR_PLATFORM_PITFALLS.md).

## 1. Compilation and Injection

- **EK-1.1 | Three-layer artifact debugging**: `TS → .gs.ts (expanded node calls) → .json (IR nodes and connections) → .gia (injectable output)`. To doubt compilation results, read `.gs.ts` first; to doubt connections/types, read `.json`; `.gia` is generally not read directly.
- **EK-1.2 | Two scopes**: top level = full compile-time TS (can read files, use npm, precompute; runs multiple times under incremental compile / multiple entries — no side effects allowed). Node-graph scope = runtime TS subset (see §2). Anything the graph doesn't support goes to top-level precompute as constants; the graph only references them.
- **EK-1.3 | Injection rules**: the target graph must be empty or named with a `_GSTS` prefix; a newly created graph must be saved once with the map before it is recognized; "inject → save map in editor" overwrites injected content (create a batch of graphs first, then inject once); the map must be reloaded after injection to take effect.
- **EK-1.4 | mode**: default `beyond` (full capabilities); `classic` has fewer nodes and forbids `type:'class'`. Don't change it in new projects.
- **EK-1.5 | Multiple entries with the same ID merge automatically**; outputs are named `name_ID.gia`.

## 2. Node-Graph Language Subset

- **EK-2.1 | `gstsServer*` constraints**: top-level declaration; identifier-only parameters (no destructuring/defaults/rest); only a single trailing `return` in the body; callable only inside `g.server().on()` or another `gstsServer*`; `gsts.f` is directly usable inside.
- **EK-2.2 | Forbidden**: in node-graph scope — recursion, `async/await`, Promise, `Object.*`, `JSON.*` — move to top-level precompute or work around with `raw(...)`. Cause of the recursion ban: `gstsServer*` calls are inlined into the IR (dist `.json` is flat nodes, no function names), so the call graph must be acyclic — a cycle means infinite expansion. Note that `setTimeout`/`setInterval` **callbacks are inlined too**, so a relay chain can close an implicit cycle: re-calling the input handler from the tail-beat callback is recursion. `startTimer` + `whenTimerIsTriggered` is runtime event dispatch (each trigger is an independent entry, absent from the compile-time call graph) and is immune — event-style timer pipelines avoid this trap entirely.
- **EK-2.3 | Numbers**: `number` = float, `bigint` = int; modulo/bitwise must use bigint; bigint indices need `idx(...)`. **List element literals must be number**: bigint literals serialize as `"101n"` strings in IR and break GIA generation.
- **EK-2.4 | Collections**: lists/dicts must be homogeneous; empty arrays can't infer a type — pin with `list('int', [...])`; `dict(...)` literals are read-only — use graph variables for mutable dicts; integer-list values in dicts must be pinned with `list('int', [...])` or the runtime throws `Generic parameter not matched`.
- **EK-2.5 | `let` vs `const`**: `let` forces a local variable node; `const` may be optimized into direct wiring. Use `let` when you need consistent reads of the same value.
- **EK-2.6 | Conditions must be `boolean`** (same for `if`/`!`/ternary); convert explicitly with `bool(...)` when needed.
- **EK-2.7 | `while(true)` has a loop cap** and truncates silently beyond it — use timers or explicit counters.
- **EK-2.8 | Use `entity(0)` as the entity placeholder**.

## 3. switch Limits (frequent pitfall)

- **EK-3.1 | A single switch allows at most 10 cases** (`default` is an editor built-in branch and doesn't count); branches beyond that can't be wired in the editor. When exceeding, split by domain into multiple switches chained via `default` nesting (the latter switch sits inside the former's `default:`, so a match exits into its handler without idly running later comparisons; example: a button-dispatch handler on `whenUiControlGroupIsTriggered` split into domain chains). Count the remaining case budget of a switch before adding a case.
- **EK-3.2 | String switches are legal but restricted**: the control expression must be `int`/`str`; cases must be literals (or traceable consts); stacked empty cases may share a body; fallthrough with a body is illegal.
- **EK-3.3 | A comment between stacked cases triggers eslint no-fallthrough** — put comments above the case block or inside the body.
- **EK-3.4 | Case blocks cannot be wrapped in `{ }`** (node graphs don't support bare blocks). Hoist declarations above the switch (read-only) or restructure as `if/else`.

## 4. Variables and Cross-Graph Communication

- **EK-4.1 | Graph variables vs entity custom variables**: graph variables declared via `g.server({variables})` are visible only within their own graph; cross-graph sharing always goes through entity custom variables (`f.get`/`f.set`, types aligned). Graph variables suit passing values between timer callbacks and command branches within the same graph.
- **EK-4.2 | `setCustomVariable`'s third parameter `triggerEvent` defaults to `false`**: without `true`, the other side's `whenCustomVariableChanges` silently never fires — no error. Cross-graph handshakes must pass `true` explicitly. Conversely, deliberately omitting it when you don't want listeners to fire is a legitimate technique.
- **EK-4.3 | `whenCustomVariableChanges` type pinning**: the event's type is decided by the `asType` of `postChangeValue`/`preChangeValue` inside the handler; only variable changes of that type trigger it (official convention, `node_modules/genshin-ts/dist/src/definitions/events-payload.d.ts`). If neither value is consumed, the event carries no type information and cannot be listened to — pin it with `print(str(...asType('int')))` and that print must not be deleted. One event can be `asType`d only once; mixed bool/int/str listening needs separate `.on` handlers.
- **EK-4.4 | Function parameters are inlined references to the argument expression — every use re-evaluates it**. When the argument contains `!`/`f.get`/any non-idempotent expression, copy it first with `const x = _x`. Note: rewriting as `=== false` does not fix it; `.asType('bool')` does (the compiler generates a local variable for it). Incident example: a menu button's `!f.get('menuOpen')` was evaluated twice with an `f.set` in between — the button needed two presses.
- **EK-4.5 | Command variable pattern**: write with `triggerEvent=true` → the listener **clears it immediately** after consuming (prevents re-triggering on the same value); the handler early-returns on empty values (absorbs the event self-triggered by the clear write-back, preventing loops).
- **EK-4.6 | GSTS cannot express structs - use request-response bridging for saves**: `setCustomVariable`'s generic whitelist has no `struct`/`struct_list`; `splitStructure`/`assembleStructure`/`modifyStructure` are all declared parameterless and returnless; the compiler's `toVendorBaseTag` has no struct mapping - struct I/O must wait for upstream. Rule of thumb: avoid structs except for saves. Save convention (in-match archives only support struct lists): put the bridge custom variable and the hand-built save/load graph on the player entity (variable-change events only reach graphs on that entity); GSTS writes a plain-type bridge variable `xxx_in` as the request -> the hand-built graph listens via "custom variable changed" -> reads/writes the archive with assemble/split/modify-struct nodes -> writes back `xxx_out` or sends a node-graph signal on completion, with GSTS listening on `xxx_out`. Write archive list entries via "get list item -> modify struct", never "set custom variable" wholesale replacement (official docs say a player's archive variable cannot be modified directly; wholesale replacement is unverified). The hand-built graph only answers requests and never pushes at entity creation (in request-response mode the GSTS graph is necessarily loaded, avoiding EP-1.2-style timing races). Project docs must record the archive struct schema (member names/types/meaning) for AI consumption.

## 5. Timers

- **EK-5.1** | Unit is milliseconds; the compiler builds a timer-name pool automatically, overridable with `// @gsts:timerPool=4`.
- **EK-5.2** | `setInterval ≤ 100ms` triggers a performance warning.
- **EK-5.3** | Callbacks capture by value; dict captures are not supported.
- **EK-5.4 | Timer-dispatch switches are also bound by the 10-case limit** — check the switch's remaining budget before adding a timer (EK-3.1).
- **EK-5.5 | Heavy operations split into timer-relayed execution flows** (clearing/rebuilding/restoring each get their own timer, triggered serially) — see EK-6.1.
- **EK-5.6 | Timer delays are not guaranteed precise (official note)**: node-graph ticks are unstable; `setTimeout`/`setInterval` delays are passed through faithfully but not guaranteed precise (official note in `server_globals.global.d.ts`). Do not rely on a computed fixed delay to order two timers (e.g., a makeup timer set for a pipeline's remaining time can fire before its tail beat); use relay chaining or state checks when ordering matters.

## 6. Performance Model and Debugging Methodology

- **EK-6.1 | Silent cutoff of a single execution flow = the platform's most frequent failure**: when a single flow exceeds its node budget within one tick, the server silently cuts it off with no error. Symptoms: the flow's tail goes missing entirely (layout not switched, command not written, busy deadlock), buffered prints are lost too, severe cases crash and restart. **For any "the code is clearly written but never runs" mystery, troubleshoot against this rule first.** (Load-phase crashes — crashing on scene entry with zero-event logs — are a different failure class; see EP-1.1.)
- **EK-6.2 | Probe bisection**: insert `print` anchors at key points of the flow (use a uniform project prefix, e.g. `print('PROBE_XXX')`); whichever probe the log stops at locks the cutoff region; keep bisecting. Remove probes after the fix is verified; keep only feature-owned anchors.
- **EK-6.3 | Node budget**: editor limit per graph is **3000**; the editor's error count ≈ `.json` count × 1.4 (example: editor reported 3036 when `.json` was 2142). Track `.json` node counts as the daily baseline; record the delta and reason for every change.
- **EK-6.4 | Inline amplification**: adding logic to a hot function with many call sites multiplies node count per call site. New detection/handling logic goes into standalone functions and standalone phases — never merged into hot functions.
- **EK-6.5 | Common cutoff shapes**: full-board loops over dozens of cells (hundreds of nodes per pass); calling heavyweight functions inside loop bodies (inline amplification compounding); multiple heavy jobs serially in one flow. Countermeasures: split execution flows, reduce batch sizes (keep 2× headroom), mark-only on hot paths, defer heavy judgment to a unified later pass.
- **EK-6.6 | Logging**: `console.log(x)` takes a single argument only; prefer `print(str(...))`; `f.printString` pins types explicitly.
- **EK-6.7 | API lookup**: search function/event definitions and their Chinese/English aliases in `node_modules/genshin-ts/dist/src/definitions/`.

## 7. UI and Layouts

- **EK-7.1 | Off ≠ Hidden**: Hidden is invisible but its logic still runs (buttons can be triggered at blind spots); to prevent mis-taps you must use Off.
- **EK-7.2 | Switching layouts resets control state**: you must `switchCurrentInterfaceLayout` first, then set control visibility; the reverse order loses all visibility settings. When debugging, search the whole project for "set before switch".
- **EK-7.3 | Editor button events don't support UI operations**: UI visibility must be driven by code via `modifyUiControlStatusWithinTheInterfaceLayout`.
- **EK-7.4 | Floating interaction pages can't set control visibility directly**: use `updateFloatingInteractionPageListData(pageID, [...])`.
- **EK-7.5 | Image controls can't bind list sub-values**: split an int_list into multiple standalone int variables; text controls can bind str_list sub-values.
- **EK-7.6 | Text boxes bound to str_list to simulate concatenation have a segment cap**: the cap is whatever segment count is configured editor-side — leave headroom when designing copy. A single over-long entry also gets truncated by textbox width; see EP-4.1.
- **EK-7.7 | No "music playback ended" event**: BGM list looping is simulated with one-shot timers set to each track's duration.
- **EK-7.8 | No state-based button switching**: for pause/resume-style needs, use two buttons swapping visibility.
- See also EP-4.2: UI reaction effects cannot be done via control-group activation (`activateUiControlGroupInControlGroupLibrary` verifiably renders no effect).

## 8. Effect and Entity APIs

- **EK-8.1 | The two clear-effect APIs differ semantically and are easily confused**: `clearLoopingSpecialEffect(instanceID)` vs `clearSpecialEffectsBasedOnSpecialEffectAssets(assetID)`. Passing the wrong ID type = no-op = effect stays forever, with no error.
- **EK-8.2 | Looping effects attached to entities disappear automatically when the entity is destroyed** — attach to entities whenever possible instead of managing lifecycles manually.
- **EK-8.3 | `createPrefab` can fail silently**: it produces a phantom state — "logic has the cell, but the entity is `entity(0)`". Entity creation chains must have non-null checks plus a circuit-breaker fallback.
- **EK-8.4 | Call `stopAndDeleteBasicMotionDevice` before adding a motion device** to clear same-named old devices and prevent stacking conflicts.

## 9. Editor-Side Variable Configuration

> Struct-type limitations (no nesting, etc.): see EP-2.1. For GSTS's inability to express structs and the bridging convention, see EK-4.6.

- **EK-9.1 | Migrating variable initialization to editor prefabs saves nodes**: once migrated, code must not initialize them again (say so in comments); keep a fallback initialization branch with logging against misconfiguration (example: a missing config once knocked out a core interaction entirely).
- **EK-9.2 | `-1` sentinel variables** (meaning unset / no target): a misconfigured editor-side default of 0 gets treated as the legitimate index 0, causing mis-targeting / mode misjudgment.
- **EK-9.3 | List-type variables must be pre-filled in the editor**: empty lists go out of bounds at runtime; an N-cell list needs N pre-filled elements.

## 10. Numeric Limits

- **EK-10.1 | Editor int = int32 (~2.1 billion); overflow flips negative**. The general fix is two-segment storage: `trueValue = high * SEG + low` (SEG=1,000,000) — all additions go through one two-segment carry function, comparison/display get their own helpers, and all write points converge to that one place.

## 11. Workflow Conventions

- **EK-11.1 | Common scripts** (defer to the template's `package.json`): `npm run dev` (incremental compile + inject) / `npm run build` / `npm run typecheck` / `npm run lint` / `npm run maps` / `npm run backup`.
- **EK-11.2 | Node baseline**: record the `.json` node-count delta and its reason for every change.
- **EK-11.3 | Every feature must be recorded in two parts — "code changes" + "editor setup"**: code can be injected; editor configuration cannot — missing configuration is the second-largest failure source after cutoffs. When replying to users, mark the editor-setup part explicitly.
