---
name: miliastra-knowledge
description: Use when the user asks about 千星奇域 / Miliastra editor capabilities, node graphs, components, official guides/tutorials/FAQ, or community Q&A that the EK/EP rules do not cover. Searches the team's local knowledge-card catalog by grepping it, then fetches the full upstream document on demand.
whenToUse: Questions about Miliastra editor features, node graphs, components, official tutorials/FAQ, or BBS Q&A not covered by gsts-editor-knowledge; also when a catalog card points to a miliastra-knowledge document.
---

# Miliastra Knowledge

## Overview

Two-hop retrieval over the official Gitea mirror `miliastra/miliastra-knowledge`:

1. A local index card is located by grepping the installed catalog
   (`<teamai data dir>/docs/miliastra-knowledge/cards/`, where the teamai data
   dir is `<project>/.teamai` under the default project scope and `~/.teamai`
   under user scope; maintainers see the same files in this repo under
   `docs/miliastra-knowledge/cards/`).
2. The card's `source` raw URL fetches the full document on demand.

> This repository does **not** use `teamai recall` (the forced recall chain has
> been stripped). The catalog is a plain directory tree — grep it directly.

The team repo stores only cards (metadata + summary + H1–H3 TOC), never the
4.86MB source text. EK/EP rules from `gsts-editor-knowledge` take precedence
when sources conflict.

## When to use

- 千星奇域 / Miliastra editor capabilities, node graphs, components, entities,
  UI controls, official tutorials, FAQ, or BBS Q&A.
- EK/EP rules do not cover the question, or the question is about editor
  behavior rather than the GSTS DSL/toolchain.
- A catalog card under `docs/miliastra-knowledge/cards/**` matches the question.

## 过渡源：客户端 Lua 控件脚本（2026-09-23 上线）

千星奇域 7.1 的「客户端控件 + Lua 客户端脚本」文档**不在上游镜像里**——镜像同步的是外网源仓，
源仓当前没有这套文档。因此团队仓用 `docs/lua-client-script/` 承接：

- 3 张**手写**索引卡（`客户端控件API文档.md`、`千星沙箱客户端脚本使用指南.md`、`能力边界与通用坑.md`），
  第二跳的原文留在 `xwhsasd/miliastra-lua-client-template`（public）。
- 这批卡片**不是生成器产物**：`docs/miliastra-knowledge/cards/**` 严禁手写、由 `--build` 生成；
  `docs/lua-client-script/**` 手写维护，`--build` / `--check` 都不管它，删掉也不会报错。
- 上游源仓补齐客户端脚本文档、镜像同步并重新生成卡片后，**删除 `docs/lua-client-script/` 整目录、删掉本节**即可，
  不需要改生成器。**但要让成员也手动删本地 `<teamai 数据目录>/docs/lua-client-script/`**——`teamai pull`
  对 docs 只增不删，团队仓删掉的目录会留在成员机上，残留卡片会变成取不到原文的死链（详见该目录 README）。
- 卡片自带 `content_hash`（sha256）与 MD5；业务仓/本地副本可能更新，**以本地版本为准**并回写卡片指纹。
- 策划案可行性结论不写在这里，写 `skills/design/qianxing-design-analysis/references/capability-table.md`
  的「客户端 Lua 控件脚本」节。

## Workflow

1. Locate matching cards by grepping the catalog with concrete terms from the
   question (feature names, node names, error symptoms):

   ```bash
   grep -ril "<keywords>" "<teamai data dir>/docs/miliastra-knowledge/cards/"
   ```

   The catalog mixes Chinese and English — search both. `manifest.json` in the
   same directory lists every card with its metadata if you prefer to scan it
   whole. If the first term is too broad, retry with a narrower one.

2. Read the matched card(s). Every card carries:

   | Field                         | Meaning                                          |
   | ----------------------------- | ------------------------------------------------ |
   | `source`                      | Gitea raw URL for the full document (second hop) |
   | `html`                        | Gitea web URL for citation                       |
   | `path`                        | Upstream relative path                           |
   | `upstream_commit`             | Pinned mirror commit                             |
   | `summary`, `keywords`, `tags` | Deterministic index metadata                     |
   | `section`, `parent_card`      | Present on section cards only                    |

   The card body carries the H1–H3 table of contents; use it to pick the
   relevant section before fetching.

3. Fetch the full document:

   ```bash
   curl -sS "<source>"
   ```

   The mirror is readable anonymously. If the request returns 401/403, retry
   with the team token:

   ```bash
   curl -sS -H "Authorization: token $GITEA_TOKEN" "<source>"
   ```

4. Read only the relevant section. Cite `html` (or `source`) + `path` +
   `upstream_commit`, and quote the minimum needed. Do not paste the whole
   document.
5. If no card matches, fall back to:
   - Gitea web search:
     `http://lzxsvn:3000/miliastra/miliastra-knowledge/search?q=<urlencoded>`
   - `git/trees` + `raw` API to locate and read a file directly.

## Rules

- Cards are an index, not the source of truth: fetch the full document before
  making a factual claim.
- Prefer `official/**` over `bbs/**` when they conflict; `derived/**` is
  generated from `official/**`.
- EK/EP rules win over both. Cite the rule number (e.g. `EK-4.2`) when
  applicable.
- Never edit `docs/miliastra-knowledge/cards/` by hand; regenerate with
  `python3 scripts/build-knowledge-cards.py --build`.
- Cards are refreshed by maintainers running `--build` + `--check` weekly. See
  `docs/miliastra-knowledge/README.md` for the catalog governance, schema, and
  commands. **Do not run `teamai pull` here** — it would re-install the forced
  recall chain that this repository deliberately stripped.
