---
name: gsts-editor-knowledge
description: Use when developing or debugging GSTS / genshin-ts node-graph projects on the Miliastra (千星奇域) platform — gstsServer constraints, silent execution-flow cutoff, triggerEvent handshake failures, switch case limits, editor injection, scene-entry crashes, UI control/effect pitfalls, editor-side variable configuration.
whenToUse: Writing or reviewing node graph code (g.server / gstsServer* / timers / variables), or debugging symptoms like code-not-running, listener-not-firing, crash on scene entry, UI visibility lost, effect residue, score overflow.
---

# GSTS Editor Knowledge

## Overview

Numbered rule base for GSTS (genshin-ts) node-graph development on the Miliastra / 千星奇域 platform. `EK-x.y` = DSL / toolchain usage rules; `EP-x.y` = editor / platform behavior pitfalls. Cite rules by number (e.g. "violates EK-4.2") instead of paraphrasing.

## Maintenance

This skill is maintained in this repository as the canonical source. The four files under `references/` are the rule base; this `SKILL.md` is the teamai adapter.

The thin symptom-index cards under `docs/ek-ep-symptom-index/` are generated from the §0 tables and indexed by `teamai recall`. They contain only symptom-to-rule-entry routing, never rule text; do not edit them by hand.

This skill is not declared in `publicSkills`; external publication and this repo's LICENSE choice are out of scope.

## References (read on demand)

| File                                        | Contents                                           |
| ------------------------------------------- | -------------------------------------------------- |
| `references/EDITOR_KNOWLEDGE.md`            | EK rules — English canonical                       |
| `references/EDITOR_KNOWLEDGE_ZH.md`         | EK Chinese mirror — prefer when working in Chinese |
| `references/EDITOR_PLATFORM_PITFALLS.md`    | EP rules — English canonical                       |
| `references/EDITOR_PLATFORM_PITFALLS_ZH.md` | EP Chinese mirror                                  |

Resolve these paths relative to the directory containing this `SKILL.md`. Do not rely on tool-specific environment variables.

## How to Use

1. For a symptom query, start from the §0 symptom index of the relevant file (EK for DSL/compile/runtime-logic symptoms, EP for editor/platform behavior), locate the rule number, then read only that rule's body. Do not read the whole rule base. This repository does not use `teamai recall`.
2. Read only the cited rule, then answer with the rule number.
3. Editor-side setup can never be injected by code — always split deliverables into "code changes" + "editor setup" (EK-11.3).
4. Numbers are stable: never renumber. English files are canonical; mirrors must be updated together.

**Related skill:** if a symptom is not covered by EK/EP and concerns the editor itself (UI features, official capabilities, community-known issues), consult the `miliastra-knowledge` skill when installed. EK/EP rules take precedence on conflict.

## Contributing Rules

A new pitfall earns a number only with symptom + root cause + fix, reproducible. One-off observations stay in project docs. Measured values (node cap 3000, tick intervals, delays) may drift with platform versions — re-measure before relying on them.

## Checking for Updates

Members update by running `teamai pull`. Maintainers with a team repo checkout run:

```bash
python3 scripts/build-symptom-index-cards.py --build   # after editing §0
python3 scripts/check.py                               # before opening the PR
```

`check.py` validates the rule base (required files, frontmatter, EK/EP numbering, English/Chinese parity, symptom-index references) and that the generated recall cards match the §0 tables. There is no upstream sync; content changes are made in this repository.

## Canonical Source

This repository is the canonical source for `gsts-editor-knowledge`. `references/` is the rule base and this `SKILL.md` adapts paths and checks. English files are canonical; mirrors must be updated together.
