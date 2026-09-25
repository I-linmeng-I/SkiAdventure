# 坑点上报模板

填写说明：本模板只用于 GSTS / Miliastra 知识坑点。`teamai-cli` 产品 bug / feature request 路由到 `agent/teamai-cli`，不进入本流程。全部由 AI 代填，与用户确认后提交。「根因」未定位时如实标注，不要编造。不要预占 EK/EP 编号。

提交标签固定为 `pitfall-report` + 恰好一个分类标签（`EK-candidate` / `EP-candidate` / `errata`）+ `needs-triage`。分类变化时替换分类标签，不要叠加两个分类。

---

## 路由结论

GSTS / Miliastra 知识坑点（非 teamai-cli 产品 bug / feature request）

## 症状

<报错原文 / 现象描述，一两句话说清>

## 环境

- GSTS（genshin-ts）版本：
- 编辑器 / 平台版本：
- 项目场景：<简述做什么时触发>

## 最小复现步骤

1.
2.

## 根因

<已定位：… / 怀疑：… / 未定位>

## 修法或规避

## 建议归类

<EK 候选 / EP 候选 / 规则勘误 / miliastra-knowledge 文档勘误>

（勘误类必填：规则编号、文档中的值、实测值、环境信息）

## 查重记录

每一跳都必须记录查询关键词/命令、命中或未命中，以及证据；不能只写“已查重”。

- EK/EP 规则库（`gsts-editor-knowledge`）：<命中/未命中>；查询：<§0 症状索引关键词或规则号>；证据：<命中时写规则号或症状索引条目；未命中时写检索结果>
- 本仓已有 issue（`miliastra/teamai-genshin`）：<命中/未命中>；查询：<`tea issues list --state open --keyword "..."` 或 API 查询>；证据：<命中时写 issue 链接；未命中时写结果>
- `miliastra-knowledge` 卡片/文档（如已安装）：<命中/未命中>；查询：<`teamai recall "..."` 或卡片路径>；证据：<命中时写卡片链接或标题；未命中时写结果>

## 证据

<关键日志摘录 / 截图或文件路径说明；只保留脱敏后的合成或生产证据，不提交 secrets>
