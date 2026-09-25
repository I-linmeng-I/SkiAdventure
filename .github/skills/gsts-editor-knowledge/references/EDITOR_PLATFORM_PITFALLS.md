# Miliastra Editor / Platform Pitfalls (AI Reference)

> **Language note**: This English file is the canonical version; [EDITOR_PLATFORM_PITFALLS_ZH.md](EDITOR_PLATFORM_PITFALLS_ZH.md) is the Chinese mirror. Always update both together — rule numbers and rule count must stay in sync.
> **Audience**: AI coding assistants. Scope: Miliastra (千星奇域) **editor / platform behavior** pitfalls — things that happen in the editor or the runtime platform itself. For GSTS / node-graph DSL usage and troubleshooting rules (`EK-x.y`), see [EDITOR_KNOWLEDGE.md](EDITOR_KNOWLEDGE.md). Project-specific lessons belong to each project's own docs.
> **Citation**: cite rules as `EP-x.y` (e.g. "this is EP-1.1"). The symptom index in §0 is the troubleshooting entry point.
> **Inclusion bar**: a pitfall needs all three of symptom — root cause — fix/mitigation, and must be reproducible, before it earns a numbered rule. One-off observations go to project docs first.
> **Compatibility**: values marked as measured (delays in seconds, tick intervals, character widths, etc.) may drift with platform versions; re-measure before relying on them.

## 0. Symptom Index (check here first)

| Symptom | First suspect | Rule |
|---|---|---|
| Crash when entering the scene / at game start; crash log has zero events | Same-frame graph load congestion | EP-1.1 |
| A newly created entity's graphs don't run for seconds; its timers fire "early" | Async graph loading after `createPrefab` | EP-1.2 |
| Cannot model nested data in editor structs | Structs do not support nesting | EP-2.1 |
| State actions attached to an input keyframe misbehave or stack up | Keyframes should only send signals | EP-3.1 |
| Press handling fires twice / behaves inconsistently | Multiple press signal sources | EP-3.2 |
| Unit-status tick misbehaves at very short intervals | Tick interval set below 0.1s | EP-3.3 |
| Long copy / tips are cut off | Textbox width truncates text | EP-4.1 |
| UI reaction effect never appears | Control-group activation is not an effect player | EP-4.2 |

## 1. Entity Creation and Graph Loading

- **EP-1.1 | Same-frame graph load congestion crashes the scene**: when an entity is created, all node graphs mounted on it load/compile in the same frame. Stacking many graphs on one prefab can exceed the load budget and crash the scene **probabilistically**. Signature: the crash log has zero events — not even the earliest init timer ran — proving the crash happened at graph load/compile time, before any flow executed. Fixes (combine both): (a) **delay creation** — create the heavy prefab from a player-graph one-shot timer instead of an editor-side "create at start" node; (b) migrate non-core graphs to unit-status node graphs so they load only when the status is applied (EP-1.3). (Real-world case: a GameManager prefab with 9 mounted graphs crashed on scene entry; both fixes applied and verified.)
- **EP-1.2 | Graph loading after `createPrefab` is async and delayed**: `createPrefab` returns immediately, but the created entity's graphs load/compile later — under congestion, measured delays reach ~4s. Timers on those graphs may expire during the delay and fire immediately once loaded. Never assume ordering between "prefab created" and "its graphs are running"; cross-graph handshakes must tolerate late starts (e.g. bind by explicit ID variables, not by timing).
- **EP-1.3 | Unit-status node graphs as a batch-loading pattern**: unit statuses (单位状态) can mount node graphs, and the graph loads only when `addUnitStatus` applies the status. Pattern: keep only core gameplay graphs on the entity prefab; apply the rest step by step via a repeating timer (e.g. one status every 0.6s), and after each application write an init command variable with `triggerEvent=true` so the newly loaded graph runs its fallback initialization. `self`, `whenCustomVariableChanges`, and `sendSignal` all work inside status graphs. Editor side: the status needs permanent duration / no auto-removal, and the old entity-mounted graphs must be detached or they load twice and double-listen to commands.

## 2. Data and Structs

- **EP-2.1 | Editor structs do not support nesting**: a struct field cannot itself be a struct. Pattern: **flat structs + struct lists** — e.g. one struct list per save mode, with list indices addressing sub-records. Design save/archive schemas flat from the start instead of refactoring later.

## 3. Input and Keyframes

- **EP-3.1 | Keyframes should only send signals**: do not attach add/remove-status actions to input keyframes (按下/抬起等关键帧); send a signal and let node-graph code perform state changes. Actions on keyframes are unreliable and can stack states when an Up event never arrives.
- **EP-3.2 | A press event must have a single signal source**: exactly one place in the whole project may emit the press signal (example signal names `onCursorClick`/`onCursorClickDown` are project-defined); multiple sources double-fire handlers and corrupt press/hold session state.
- **EP-3.3 | Unit-status tick interval: keep it at 0.1s**: 0.03s measured abnormal in real use. Do not tighten the status tick for responsiveness — detect edges and run follow-up logic in code instead.

## 4. UI and Text

- **EP-4.1 | Textbox width truncates long copy**: a single line of roughly 35 CJK characters exceeded the editor textbox width and was silently cut off. Split long copy into multiple entries (rotate or concatenate them in code). Related DSL-side segment cap for str_list-bound text: EK-7.6.
- **EP-4.2 | Control-group activation is not an effect player**: `activateUiControlGroupInControlGroupLibrary` cannot render effects (verified by measurement) — a control-group "UI reaction effect" scheme based on it silently shows nothing. Unverified candidate alternatives: `playUiAnimationOnControl`, or a message-queue control — measure before adopting either.
