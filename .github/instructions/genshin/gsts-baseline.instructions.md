---
applyTo: '**'
---

# genshin 团队基线：GSTS / 千星奇域

适用于任何涉及 GSTS（genshin-ts）节点图、千星奇域 / Miliastra 编辑器或玩法策划案的任务。

> 本仓库**不使用 teamai-recall**（强制 recall 链已剥离）。知识检索直接读本地文件。

1. **先查 EK/EP，再回答。** 涉及 GSTS 代码、编辑器行为或排错时，读 `gsts-editor-knowledge` skill 的 `references/EDITOR_KNOWLEDGE_ZH.md`：**§0 是症状索引表，先只读这张表**，定位到规则编号后再读该条正文并引用编号（如 "违反 EK-4.2"）。**不要整份读完**，也不要为一次小改动通读全部规则。
2. **来源优先级固定。** EK/EP 规则 > 官方文档（用 `miliastra-knowledge` skill 两跳检索）> 用户确认。三处都没有就问用户，不臆断。
3. **编辑器侧配置无法用代码注入。** 交付物拆成"代码改动"+"编辑器设置"两部分（EK-11.3）。
4. **发现新坑只提醒一次。** 解决了 EK/EP 与官方文档都未覆盖、且可复现的坑点后，问一次"要不要用 `gsts-pitfall-reporter` 上报"。不重复问，不自己改规则库，不预分配编号。
5. **策划案评估走 `qianxing-design-analysis` skill。** 结论先给用户确认，确认前不写任何文件。
