---
name: qianxing-design-analysis
description: Use when the user asks for a Miliastra / 千星奇域 gameplay design analysis (feasibility, duration, complexity, playability, fun), when an editor version update needs to re-check existing ❌/🔶/❓/⚠️ conclusions, or when real-machine feedback / user corrections must be persisted.
whenToUse: 千星奇域玩法策划案的五维分析；编辑器版本更新后复查不可实现/实现困难/待验证结论；用户给出实机反馈或修正需要沉淀到结论库。
---

# 千星奇域策划案分析

> ⚠️ **Beta**：能力结论库随每次分析与实机修正持续积累，尚未覆盖全部编辑器能力。未覆盖项按工作流询问用户，不臆断。

## Overview

对千星奇域（原神 UGC 编辑器/千星沙箱）玩法策划案做五维分析：**可行性（重点）/ 预期时长 / 复杂程度 / 可玩性 / 乐趣点**。配套经实机验证的能力结论库。

**核心原则：不臆断。** 可行性结论只允许三个来源，按序使用：

1. **能力速查表**：`references/capability-table.md`（本仓维护的实机验证 + 官方文档调研结论）。
2. **官方文档**：用 `miliastra-knowledge` skill 做两跳检索——`teamai recall` 命中卡片 → 卡片 `source` 从 Gitea raw 取原文。唯一来源是 Gitea 镜像 `miliastra/miliastra-knowledge`；本仓不保存原文。
3. **用户确认**：前两处都覆盖不到时直接问用户，不猜；确认结果写入 `docs/design-analysis/user-corrections.md`。

EK/EP 规则（`gsts-editor-knowledge`）优先于官方文档；冲突时以 EK/EP 为准。测试服资料与第三方 GSTS 说明只作非权威参考，结论暂不写入能力表。

## 工作流（每份策划案严格按序执行）

1. **澄清先行**：策划案规则不明确 → 先问用户；编辑器能力不确定 → 先查速查表，再查官方文档，仍不确定 → 问用户，不猜。
2. **拆解与映射**：把策划案拆成最小功能点（机制/系统/表现/交互）；每个功能点先查 `references/capability-table.md`，未覆盖再走 `miliastra-knowledge`。
3. **输出五维分析**（框架见下）。
4. **先交付，后落盘（流程铁律）**：分析结论必须先发给用户确认/修正；确认前禁止写入任何文件。
5. **收到用户反馈后落盘（两层：团队仓薄卡 + 归档仓全文）**：
   - 能力结论变化 → `references/capability-table.md`（能力结论的唯一落点；也是普通成员唯一允许改的 skill 文件）
   - 本案薄卡 → `docs/design-analysis/handoff.md`（4~6 行/案）、`docs/design-analysis/analysis-history.md`（2~3 行/案）
   - 用户修正先验 → `docs/design-analysis/user-corrections.md`（只写先验本身，1~2 行/条）
   - ❌ / 🔶 / ❓ / ⚠️ 项 → `docs/design-analysis/version-tracking.md`
   - 全文（规则细节、完整评估、决策过程与反转）→ 归档仓 `history/*.md`；原文与完整评估 → 归档仓 `cases/<案例代号>/`
   - **同一结论只在一处详细写**，其余位置一行 + 指针；粒度与取用见「落盘粒度与归档仓」节
6. **版本追踪**：收到编辑器更新日志时，逐项复查 `docs/design-analysis/version-tracking.md`；有结论变化的回写 `references/capability-table.md`，并在日志中记录复查日期与版本。
7. **自动入库（PR）**：用户确认入库后，按「自动入库」节执行，**不要让用户手工操作 git**。

> 路径说明：`docs/design-analysis/` 是团队仓里的路径；成员机器上对应 `<teamai 数据目录>/docs/design-analysis/`（teamai 数据目录：project scope 为 `<工程目录>/.teamai`，user scope 为 `~/.teamai`；下文成员机器路径同此）。落盘不需要成员有本地 checkout：AI 按落盘清单准备 staging，交给 `scripts/submit-design-case.py` 推分支、开 PR；检索一律用 `teamai recall`（只索引团队仓的 `docs/` 与 `skills/`，归档仓不在索引内）。团队仓里本 skill 位于角色命名空间下（`skills/<namespace>/<skill>/`，本 skill 为 `skills/design/`），成员机器上安装为 `<各 AI 工具的 skills 目录>/qianxing-design-analysis/`。

## 自动入库（PR）

用户说一声同意，剩下全部由你完成：准备 staging 目录 → 运行脚本 → 回传两个 PR 链接。用户只需要在 Gitea 上评审合并，**不要让用户手工操作 git**。

**分层（薄卡 + 全文）**：原始策划案、完整评估与各案全文只进**归档仓**（维护者个人仓：`cases/<案例代号>/`、`history/*.md`）；团队仓只进**脱敏薄卡**（`docs/design-analysis/*` 与 `references/capability-table.md`）。粒度与权限边界见「落盘粒度与归档仓」节。

脚本随本 skill 分发，位于 skill 目录下的 `scripts/submit-design-case.py`（维护者 checkout 即 `skills/design/qianxing-design-analysis/scripts/`；成员也可直接用 `<teamai 数据目录>/team-repo/skills/design/qianxing-design-analysis/scripts/` 下的同一份）。

**前提**：成员机器要有 **Python 3**（脚本只用标准库，不需要装依赖）。没有 Python 的环境只能手工落盘——手工时**必须人工执行同一套闸门**（脱敏形态、`cases/` 路径、skill 写权限、归档仓命名），并在 PR 描述里注明「本机无 Python，闸门为人工复核」，否则容易出现台账滞后与未过闸门的落盘。

```bash
# 1) 准备 staging（脚本只搬运，不改内容）
#    <staging>/archive/cases/<案例代号>/{策划案.md,可行性分析.md,meta.yaml}
#    <staging>/archive/history/{handoff,analysis-history,user-corrections}.md    ← 全文（可选）
#    <staging>/team/docs/design-analysis/*.md                                    ← 薄卡
#    <staging>/team/skills/design/qianxing-design-analysis/references/capability-table.md
# 2) 执行
python3 <skill 目录>/scripts/submit-design-case.py --case-id <案例代号> --staging <staging 目录>
```

脚本行为：clone 目标仓（临时目录，不污染本地）→ 建分支（归档 `design-case/<案例代号>`、团队 `teamai/design-case/<案例代号>`）→ 提交 → 推送 → 开 PR → 回传 PR 链接。评审人默认：归档仓 = 仓库 owner（提交者本人时不重复添加，Gitea 不允许给自己设评审），团队仓 = `@xwhsasd`、`@qinyuanj`。幂等：同一案例重复执行时**从 base 重落一笔提交并覆盖原分支**（不追加第二笔同名提交，保持直线单提交），原 PR 自动更新；`--dry-run` 只打印计划。对目标仓没有写权限时**自动走 fork**，从 fork 开跨仓 PR（`--force-fork` 可强制演练）。

闸门：团队仓内容命中「敏感标签 + 取值」形态（把客户名、内部代号、商业机密之类直接写成字段值）或 `--deny-list` 词表即中止；出现 `cases/` 路径直接拒绝——原始材料只能走归档仓；单文件 > 5 MB 拒绝；**改动 skill 目录里 `references/capability-table.md` 以外的文件（`SKILL.md`、`scripts/**`）时，非维护者直接拒绝**。归档仓侧要求 `cases/<YYYY-MM-DD-短名>/` 命名。

凭证：`GITEA_URL` + `GITEA_TOKEN`（别名 `GITEA_ACCESS_TOKEN` / `GITEA_PAT`），与 teamai 的 Gitea 约定一致。合并后提醒用户跑 `teamai pull`，脱敏摘要才会进入 `recall` 索引。

> 为什么不用 `teamai push`：teamai 的 push 只处理 skills/rules/env/agents/hooks/mcp（docs 的 push 是空实现）；且 recall 只索引「所绑仓」的 `docs/`、`learnings/`、`rules/`、`skills/`，所以摘要必须落到团队仓 main 才可被全队检索。

## 落盘粒度与归档仓（薄卡 + 全文两层）

团队仓只放**薄卡**（会被 `teamai recall` 索引、全队可检索）；一切细节放**归档仓**。归档仓不在 recall 索引内，需要时按指针去取。

| 层 | 位置 | 粒度 | 谁能改 |
|---|---|---|---|
| 能力结论 | 团队仓 `references/capability-table.md` | 一行一能力，带证据类型与日期 | 普通成员可提 PR |
| 案例薄卡 | 团队仓 `docs/design-analysis/handoff.md`、`analysis-history.md` | 4~6 行 / 2~3 行 | 普通成员可提 PR |
| 先验与追踪 | 团队仓 `docs/design-analysis/user-corrections.md`、`version-tracking.md` | 1~2 行/条 | 普通成员可提 PR |
| 全文 | 归档仓 `history/{handoff,analysis-history,user-corrections,version-tracking}.md` | 不限：规则细节、完整评估、决策过程与反转、复查记录 | 归档仓 PR |
| 原文与完整评估 | 归档仓 `cases/<案例代号>/` | 原文照录 + 完整五维评估 | 归档仓 PR |
| 方法论与脚本 | 团队仓 skill 目录 `SKILL.md`、`scripts/**` | — | **仅维护者**（脚本拒绝普通成员的这类改动） |

薄卡每案写：案例代号 + 日期 + 可行性/复杂度/工期 + 关键能力结论一行（指向 `capability-table.md` 的对应行）+ 待验证项数 + 一行指针到归档仓。**不写**逐条角色/机制效果、完整规则复述、长段论证过程——那些进归档仓。

**取用全文（两跳）**：`teamai recall` 命中薄卡 → 按薄卡里的指针去归档仓取全文。归档仓在同一 Gitea 上且对成员可读（地址见团队仓 `docs/design-analysis/README.md`）：

```bash
# 首次：缓存一份浅克隆（后续只 pull）
git clone --depth 1 <归档仓 URL> "<teamai 数据目录>/design-archive"
git -C "<teamai 数据目录>/design-archive" pull --depth 1
```

单文件也可直接取 raw：`<Gitea>/<归档仓>/raw/history/handoff.md`。**薄卡是指针，不是副本**——团队仓不重复归档仓的长文。

## 输出框架（五维度）

1. **可行性（重点）**：逐项功能 → 分级 + 实现路径与代价
   - ✅ 直接可实现：有现成组件/节点/系统支持
   - 🔶 可实现但有代价：需节点图组合、迂回方案或大量手工配置
   - ❓ 不确定：速查表与官方文档均未覆盖 → 问用户
   - ❌ 不可实现：当前版本无能力 → 入 `version-tracking.md`
   - ⚠️ 实机高风险：路线存在但已实机翻车/不可靠 → 重点评估甚至劝退
2. **预期时长（2026-09-21 重写：先定证据等级，再给数字）**：
   - **证据分级**：**E1 实耗**（项目已交付、有真实投入，程序/美术分列）> **E2 实机验证**（有实机结论但无完整工期）> **E3 分析估值**（含一切未交付项目）。
   - **只有 E1 能当参照系**（见 `references/capability-table.md`「时长估算校准基准（实耗数据）」）；E2 只用于风险说明、不给数字；**E3 禁止作为新案估算依据**，只能做同一项目内部的版本增删比较（如「16 张版 → 21 张版 +1 周」）。
   - **报数口径**：按「程序 + 美术」两列报，注明并行 / 串行；量级参考 = 轻结算单人 **2.5~4 周**、重型结算或系统量大 **7~7.5 周**。
   - **没有 E1 可比案例时**：写明「无实耗参照，以下为分析推断」，不要用区间数字冒充经验。**旧分析估值一律不得复述为新案基准**——已证实系统性高估（实耗比当时估值低 20%~125%）。
   - **未交付案例禁止入参照链**：《战术扫雷》《雨夜谋杀》《情书》均**未制作**，工期只写「未制作·暂估」；分析新案时只读当事人交付的那一份策划案，**同批其它待分析 / 未制作案例的评估一律不读**（它们只是预判，会把工期与结论一并带偏）。**已交付但「工时被返工拉长」的项目同样不计入锚点**（如表现为返工主体的项目），只作风险教训。
   - **Lua 路线另立口径（2026-09-23 起）**：2D/UI 类玩法若走客户端 Lua 脚本，"无 GSTS 的重型结算上浮"不再适用（结算是普通代码、不吃节点总数上限），但**尚无实机工期数据，不得外推**；3D 实体层与服务器节点图部分仍按原口径估算（详见 `references/capability-table.md` 的「客户端 Lua 控件脚本」节）。
   - **适合 Lua 的形态必须单独提示（2026-09-21 用户口径）**：判定本案适合客户端 Lua 路线（UI / 2D 承载信息的棋盘、卡牌、列表类）时，**工期结论里要加一条提示——该路线上 AI / agent 可直接读写与迭代代码，实际推进会更快**。但**不给数字、不给系数**：① 没有 Lua 路线的实耗数据；② 加速幅度**高度依赖使用者能力（人 + AI 的熟练度），当前不确定**。收尾一律写「**具体时长需实际工作验证**」。
3. **复杂程度**：低 / 中 / 高。
4. **可玩性**：简要评价；观战/自动战斗类玩法，信息传达可行性是一级评估项。
5. **乐趣点**：简要列举。

## 实机教训（分析前先自查）

| 容易犯的误判 | 实机结论 |
|--------------|----------|
| 用**服务器** UI 控件做棋盘/动画 | ❌ 服务器控件仅显隐类控制、无控件运动能力；**但客户端控件 + Lua 从 2026-09-23 起是正解**——可逐帧驱动控件、可整容器运动（1208 画块实测），棋盘不必再走 3D 实体 + 光标/选项卡路线。⚠️ 引用时必须写明是「服务器控件」还是「客户端控件」，否则会得出相反结论 |
| 把客户端 Lua 控件脚本当成能改 3D 实体 | ❌ 它只管 UI / 2D 层。投射运动器参数、实体缩放、自建 3D 模型导入、本地分屏、逐镜电影化演出等 **3D/实体层结论一条都不变** |
| 拿「客户端能做了」把联机延迟问题一笔勾销 | ❌ 联机下服务器→客户端信号**延迟最低 100ms**，跨端实时动作类玩法依旧受限；棋盘/消除/放置/回合制等低频交互无感 |
| 重型结算单张节点图写完 | 必超节点/服务器性能上限；多图多链 + 定时器分步是默认架构 |
| 拿**未交付项目**的估值当参照系 | 估值 ≠ 经验：只有已交付项目的实耗能当锚点；未交付案例（含未制作的策划案）工期一律标「未制作·暂估」并**排除出参照链**。实测偏差：四个已交付项目的实耗比当时估值低 20%~125% |
| 怪物默认走复杂造物 | 反馈简单的敌人用元件模型 + 实体节点图即可 |
| 运行时修改投射运动器参数 | ❌ 实机坐实不可行（参数创建时固定，销毁重建误差极大） |
| 观战类玩法只评估机制可玩性 | 信息传达失败 = 玩家不知道在玩什么；展示方案是生死线，当前无可靠路线，应倾向劝退 |
| 「单项简单 × 数量多」很便宜 | 工程量与测试成本单列评估；机制数量克制，宁简勿繁 |
| 编辑器瓶颈靠程序硬扛 | 优先考虑策划案层简化（旋转剑法移除换向、原了个神不做空行，均为正向取舍） |

## 策划案与 handoff 约定

- **原始策划案只进归档仓与业务仓/本地**，不进入团队仓，也不贴进本 skill；归档仓路径为 `cases/<案例代号>/`（原文 + 完整评估）。
- 团队仓只存**脱敏后的薄卡**：去掉客户名、原始策划案全文、未公开商业数据；保留案例代号、日期、机制摘要、结论、工期与实机反馈。
- 交接格式见 `docs/design-analysis/handoff.md` 顶部模板（薄卡）。
- **案例代号统一为 `<YYYY-MM-DD>-<短名>`**（例 `2026-09-20-love-letter`）；同一案例多轮分析在同一目录内用日期小标题区分。`meta.yaml` 最小字段见归档仓 `cases/README.md`：`case_id` / `title` / `analyzed_at` / `type` / `verdict` / `complexity` / `eta` / **`eta_basis`**（`measured`=已交付实耗 / `estimate`=估值 / `none`=未制作）/ `contributors` / `real_machine_feedback`。
- 原始策划案路径由业务仓自己管理；团队仓不记录业务仓绝对路径。

## 文件结构

本 skill 涉及三个根，别混：**skill 目录**、**团队仓文档目录**、**归档仓**。

**1. skill 目录**（团队仓 `skills/design/qianxing-design-analysis/`；成员机器 `<各 AI 工具的 skills 目录>/qianxing-design-analysis/`，整目录随 `teamai pull` 安装）

- `SKILL.md` — 本文件：方法论与工作流。
- `references/capability-table.md` — 能力速查表 + GSTS 工具背景 + 时长校准基准。
- `scripts/submit-design-case.py` — 自动入库脚本（归档仓 + 团队仓各开一个 PR；无写权限时自动走 fork）。

**2. 团队仓文档目录**（团队仓 `docs/design-analysis/`；成员机器 `<teamai 数据目录>/docs/design-analysis/`，只增不删地同步）——**只放薄卡**

- `analysis-history.md` — 历史分析记录（薄卡：2~3 行/案）。
- `user-corrections.md` — 用户修正先验（只写先验本身）。
- `version-tracking.md` — 版本更新追踪清单（❌/🔶/❓/⚠️ 项）。
- `handoff.md` — 各案交接薄卡（4~6 行/案）+ 格式模板。
- `README.md` — 存放/交接/脱敏/recall/更新约定（含归档仓地址）。

**3. 归档仓**（维护者个人仓 = 原文与全文正本；不进团队仓，也不进 recall 索引）

- `cases/<案例代号>/` — `策划案.md`（原文）+ `可行性分析.md`（完整评估）+ `meta.yaml`；`<案例代号>` = `YYYY-MM-DD-短名`。
- `history/{handoff,analysis-history,user-corrections,version-tracking}.md` — 各案全文（规则细节、完整评估、决策过程与反转、复查记录），团队仓薄卡按指针取用。

## 相关 skill

- `miliastra-knowledge`：官方文档两跳检索（卡片 + 按需取文）。
- `gsts-editor-knowledge`：EK/EP 规则，优先级最高。
- `gsts-pitfall-reporter`：发现新的编辑器坑点时上报本仓。

## 维护与校验

- 内容维护者：`@xwhsasd`；治理/配置把关：`@qinyuanj`（角色见团队仓 README 的「维护」段）。
- 修改后运行：`python3 scripts/check.py`。
- **权限边界**：普通成员只允许改 `references/capability-table.md`；`SKILL.md` 与 `scripts/**` 仅维护者改动，脚本会对非维护者的这类提交直接报错。
- 交付前自查粒度：薄卡超长（`handoff.md` > 8 行/案、`analysis-history.md` > 4 行/案）或把规则细节/长段论证写进团队仓 → 先精简，细节移归档仓。
- 能力表与日志/handoff 变更统一走「自动入库」节：`scripts/submit-design-case.py` 建分支 + 开 PR（归档仓 + 团队仓各一个）。
- 本 skill 不声明 `publicSkills`；对外公开与 LICENSE 选型不在当前范围。
