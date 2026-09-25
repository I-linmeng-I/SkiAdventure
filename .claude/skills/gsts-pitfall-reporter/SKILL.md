---
name: gsts-pitfall-reporter
description: Use when a GSTS / Miliastra (千星奇域) problem was just solved but is not covered by the EK/EP rules or the miliastra-knowledge docs, when an existing rule's measured values drift from observed behavior, or when the user asks to report / feedback a pitfall to the genshin team.
whenToUse: After resolving an undocumented GSTS / Miliastra knowledge pitfall, on doc-vs-reality mismatch (including drifted "实测" values), or on explicit request like "上报/反馈这个问题".
---

# GSTS Pitfall Reporter

## Overview

Files a templated Gitea issue to the genshin team repo `miliastra/teamai-genshin` when a NEW GSTS / Miliastra knowledge pitfall is found. The content maintainer triages the issue and decides whether it becomes an EK/EP rule or an errata. **Never edit the knowledge base yourself** — your write path is an issue in this repo, nothing else.

This skill is only for GSTS / Miliastra knowledge pitfalls. A teamai-cli 产品 bug / feature request belongs in `agent/teamai-cli` and 不进入本流程.

## Route Before You Report

Classify the problem before running the reporter:

| Problem | Destination |
|---|---|
| GSTS DSL/toolchain or Miliastra editor/platform behavior not covered by EK/EP or the knowledge cards | This skill → `miliastra/teamai-genshin` issue |
| `teamai-cli` 产品 bug / feature request | `agent/teamai-cli` issue tracker: http://lzxsvn:3000/agent/teamai-cli/issues/new |
| Raw business proposal, secret, project-specific one-off, or design-analysis question | Not this workflow |

If the problem is a `teamai-cli` 产品 bug / feature request, report it to `agent/teamai-cli` and stop. Do not file it in `miliastra/teamai-genshin`.

## Hard Gates — no exceptions

1. **Route first.** Use the table above. The reporter only accepts GSTS / Miliastra knowledge pitfalls.
2. **Dedup and record evidence before anything.** Search in this fixed order:
   - (a) EK/EP 规则库: the §0 symptom index and cited rule text of the installed `gsts-editor-knowledge` skill;
   - (b) 本仓已有 issue (open issues): `tea api 'repos/miliastra/teamai-genshin/issues?state=open&type=issues&limit=50'` — inspect titles and bodies;
   - (c) miliastra-knowledge 卡片: `teamai recall "<关键词>"` when the skill/cards are installed.
   Record 每一跳 in the issue's `## 查重记录` section with the query used, 命中/未命中 result, and the 证据. A hit means cite the existing rule, issue, or card and do NOT file. For an open issue on the same problem, ask whether to add a comment there instead.
3. **Explicit user approval before POST.** Render and 展示完整标题、正文和标签, then wait for a clear `明确同意` (`提交` / `可以`). Posting leaves the local machine — never submit silently. For one solved pitfall, ask 最多询问一次; if the user declines, do not ask again.
4. **Three elements required.** Symptom + root cause (or an honest `未定位`) + fix/workaround, reproducible. If any is missing, complete it with the user first. One-off flukes that cannot be reproduced stay in the project's own docs.

Violating the letter of these gates is violating their spirit.

## Red Flags — STOP

- "这是 teamai-cli 的问题，但先报到这里吧" → wrong tracker; route to `agent/teamai-cli`.
- "查重太麻烦，直接报吧" → duplicates waste maintainer time. Run all three hops and record evidence.
- "内容很明显，先提交了再给用户看" → POST without `明确同意` is the violation this skill exists to prevent.
- "根因还没查清，先报了再说" → mark `未定位` honestly, or do not file yet.
- "我给它预分配个 EK 编号方便引用" → numbering is the content maintainer's job; concurrent reporters would collide.

## When to Offer

After you finish fixing a problem, offer ONCE: "这似乎是 EK/EP 未覆盖的新坑，要不要上报到 teamai-genshin？" Offer only when the route is a knowledge pitfall, all three dedup hops found nothing, and the case is reproducible. Do not nag.

## Flow

1. Route the problem (knowledge pitfall vs `teamai-cli` 产品 bug / feature request).
2. Dedup in the fixed order (gate 2) and save the three-hop `查重记录`.
3. Fill `references/issue-template.md` together with the user. Resolve the path relative to the directory containing this `SKILL.md`; do not rely on tool-specific environment variables.
4. Render the complete issue title, body, and labels. Check by eye that every template section is filled and the label set matches the rule below. Nothing is POSTed at this step.
5. Show the rendered issue and wait for `明确同意` (gate 3). Save the approved body to `/tmp/pitfall-issue-body.md`.
6. Check auth, then submit with the exact label set below.
7. Report the created issue URL to the user.

## Authentication and Degradation

- Check: `tea api user` — exit 0 means logged in to `http://lzxsvn:3000`.
- If not logged in, ask the user to run `tea login add` once (bare `tea login` only lists existing logins; address `http://lzxsvn:3000`, token from Gitea → 设置 → 应用 → 生成令牌, scope `issue` enough).
- If auth or network cannot be restored, **降级**: write the filled issue to `pitfall-report.md` in the project root, give the manual new-issue link http://lzxsvn:3000/miliastra/teamai-genshin/issues/new, and state clearly that submission was degraded. Never claim success.

## Submitting (tea CLI)

```bash
tea issues create -r miliastra/teamai-genshin \
  -t "[坑点上报] <症状一句话>" \
  -d "$(cat /tmp/pitfall-issue-body.md)" \
  -L "pitfall-report,EP-candidate,needs-triage"
```

The label set is always `pitfall-report` + 恰好一个 category label (`EK-candidate` / `EP-candidate` / `errata`) + `needs-triage`. Replace `EP-candidate` with the one matching category; never add two categories.

`-L` takes label NAMES (comma-separated) — no label-id lookup needed. Do NOT use `tea api ... -F "labels=[...]"` — on tea 0.12 both the inline array and the `@file` form send the labels as a string and Gitea rejects them.

On failure (network/permission): save the filled issue locally as `pitfall-report.md`, tell the user it can be retried or pasted manually, and state clearly that the workflow is 降级. Never silently drop it.

## Dry-run / Test

- **Dry-run**: do not POST. Save the filled body locally as `/tmp/pitfall-issue-body.md` (or `pitfall-report.md` when degraded) and give the manual new-issue link.
- **End-to-end test**: only for pipeline verification. Prefix the title with `[坑点上报][测试]`, state `测试工单` in the first line, use synthetic content (never a real pitfall), and close the issue after the content maintainer/verifier confirms the template and labels. The test record belongs in the resolution of the task that asked for it.
- Never commit synthetic report bodies or test issue artifacts to `main`.

## Errata (an existing rule went stale)

Same flow, category `规则勘误` (EK/EP) or `miliastra-knowledge 文档勘误`, label `errata`. Required: rule number, documented value, observed value, environment. Measured values (node caps, tick intervals, delays) drift with platform versions — re-measure before reporting.

## After Filing (triage)

New pitfall issues enter `needs-triage`. The content maintainer (`xwhsasd`; backup `qinyuanj`) decides:

- **Accepted**: 移除 `needs-triage`，保留恰好一个分类标签。The maintainer (or an AI the maintainer asks) then writes `learnings/<YYYY-MM-DD>-<slug>.md` from `references/learning-template.md` and opens a PR on a branch. If the pitfall meets the EK/EP bar (symptom + root cause + fix, reproducible), the same PR edits the English canonical, the Chinese mirror and §0, then runs `python3 scripts/build-symptom-index-cards.py --build` and `python3 scripts/check.py`. The rule number comes from the maintainer only.
- **`needs-info`**: wait for the reporter; no learning or rule is written.
- **`wontfix`**: close the issue; no learning or rule is written.

Label vocabulary: `needs-triage` / `needs-info` / `ready-for-agent` / `ready-for-human` / `wontfix`, plus `pitfall-report` and exactly one of `EK-candidate` / `EP-candidate` / `errata`. Reporters never number rules and never edit `references/`.

## Related Skills

- `gsts-editor-knowledge` — the EK/EP rule base; dedup target (a) and where accepted reports eventually land.
- `miliastra-knowledge` — knowledge cards; dedup target (c) when installed.

## Maintenance

This skill is maintained in this repository; the literal repo slug in the commands above must match `teamai.yaml` (`python3 scripts/check.py` verifies it). Not declared in `publicSkills`.
