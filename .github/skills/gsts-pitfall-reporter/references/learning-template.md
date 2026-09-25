# Learning 模板

填写说明：本模板只用于内容维护者已接受的 `pitfall-report` issue，文件名 `learnings/<YYYY-MM-DD>-<slug>.md`。`issue` 必须链接原工单；`rule_id` 只有在维护者给出编号并已写入 EK/EP 时才填，否则留空。frontmatter 的 `title` / `date` / `tags` 是 `teamai recall` 索引所需，`scripts/check.py` 会检查。

---

```markdown
---
title: "<症状一句话，不超过 60 字符>"
author: <gitea-login>
date: <YYYY-MM-DD>
tags: [pitfall, gsts, <category-label>]
issue: "http://lzxsvn:3000/miliastra/teamai-genshin/issues/<n>"
rule_id: ""
---

## 症状

<用户可观察到的现象、报错原文或触发结果>

## 环境

- GSTS（genshin-ts）版本：<版本>
- 编辑器 / 平台版本：<版本>
- 项目场景：<做什么时触发>

## 最小复现

1. <步骤>
2. <步骤>

## 根因

<已定位的根因；未定位时写清当前掌握的范围和不确定性>

## 修法 / 规避

<可执行的修法或规避方式>

## 建议归类

<EK 候选 / EP 候选 / 规则勘误 / miliastra-knowledge 文档勘误>

## 查重记录

- EK/EP 规则库（`gsts-editor-knowledge`）：<命中/未命中>；查询：<关键词或规则号>；证据：<结论>
- 本仓已有 issue（`miliastra/teamai-genshin`）：<命中/未命中>；查询：<查询方式>；证据：<结论>
- `miliastra-knowledge` 卡片/文档：<命中/未命中>；查询：<查询方式>；证据：<结论>

## 证据

<脱敏后的日志摘录、截图说明或文件路径说明；不得包含 secrets 或真实敏感数据>
```

## 分类对照

- `EK-candidate` → EK 候选
- `EP-candidate` → EP 候选
- `errata` → 规则勘误或 `miliastra-knowledge` 文档勘误

## `rule_id`

维护者给出编号并在同一 PR 里写入 EK/EP 后，填 `rule_id: "EP-4.2"` 这样的编号，并在正文末尾加一行 `见规则 EP-4.2`。编号只能来自维护者，写 learning 的人不得自拟或预占。
