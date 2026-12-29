# HA1.2 模型侧效率分析（2026-12-30 A/B）

> 状态：第一段分析（2026-12-30）。数据来自 [`report-2026-12-30.md`](report-2026-12-30.md)
> 的 67 条 × 3 次真实运行，以及同次 eikonal 运行保留在
> `.ab/eikonal-root/.eikonal-home/sessions` 的 201 个会话。原始结果未提交；本文
> 只记可复核的聚合与结论。**未改提示、工具描述、compaction 或任务断言**；本切片只
> 修了 A/B runner 的多轮步数累计并扩展了报告。

## 0. 结论

- 双方都是 **201/201**（pass@1 与 pass@3 均 100%，每轮通过率方差 0）。在通过率完全
  相同的条件下，eikonal 的总步数 811 / DSH 772（**+5.1%**），计费口径 tokens
  266,018 / 274,130（**−3.0%**）。每一步的平均计费 tokens 更低，但步数更多。
- 差值不能直接归给模型效率：**两侧工具面不同**。eikonal 的 standard 树挂载 20 个
  工具（含 `present`）；DSH headless 的 base 树没有 `present`，而它的 `tool-fs`
  提供 `apply_patch`。本次 eikonal 调 `present` 47 次（44 次运行），DSH 0 次；
  DSH 调 `apply_patch` 15 次（14 次运行），eikonal 0 次。`present` 的模型可见说明
  要求“创建/更新交付文件后必须 present”，文件类任务因此多一个工具回合；
  `apply_patch` 的说明鼓励“跨文件或分离区域优先用补丁替代多次 edit”。
- 提示与工具描述：eikonal 的 system prompt 在 201 个会话中恒为 3,329 字符（按
  harness `estimate-text-tokens` 约 725 tokens），20 个工具 schema 合计约 4,371
  tokens，其中 `present` 约 226 tokens；**没有任何 compaction 事件**（201/201 会话）。
  静态前缀恒定且被 cache 命中，compaction 不是本次差异的原因。
- 读取回合：eikonal 的 `read` 更少（292 vs 297），`glob` 更多（46 vs 36）；额外步骤
  集中在 `glob`/`edit`/`present`，不是读取本身。
- 任务差异：eikonal 在 `long-context-code`（−1,762 tokens/运行）、`image-compare`
  （−710）、`spec-json-pointer`（−682）更省；在 `long-edit-line-50`（+570）、
  `grep-tool`（+563）、`create-nested`（+450）、`resume-plan`（+442）更贵。
  类别上，eikonal 在 resume（+301 tokens/运行）、tool-use（+208）、hold-out（+94）
  更贵，在 long-horizon（−396）、long-context（−361）、failure-recovery（−135）
  更省。
- 样本仍有波动：修多轮步数累计前，eikonal 侧第一次样本是 784 步 / 275,972
  tokens；修复并重跑后是 811 步 / 266,018 tokens。修复只影响 3 条两轮 resume 任务，
  其余变化来自 3 次重复下的模型采样。±1 步或几百 tokens 的差异不能过度解读。

## 1. 数据与口径

- 67 条任务、每任务 3 次、双方共 201 个 run；同机、同 `DEEPSEEK_API_KEY`、同
  `deepseek-official` / `deepseek-flash`、双方 `danger-full-access`、step/token 不设
  上限、墙钟每 prompt 300s。
- 模型 `temperature=default`、`seed=none`，重复之间允许采样差异。
- eikonal 侧先跑了一次，发现多轮任务的 `:steps` 只记最后一轮（DSH 侧跨轮求和）后，
  修 `eval/ab/run-eikonal.lisp` 并重跑 eikonal；本报告的 eikonal 数据来自修复后的
  重跑（harness `2d1ac15`），DSH 数据来自同日第一次运行（DSH `0.4.0-rc.1`）。
- 计费口径 = uncached input + output；cache read 不计费。总 tokens 另含 cache read。

| 指标 | eikonal.harness | DSH headless |
| :--- | ---: | ---: |
| 通过（按 run） | 201/201 | 201/201 |
| pass@1 / pass@3 | 100% / 100% | 100% / 100% |
| 总步数 / 每次运行平均 | 811 / 4.0 | 772 / 3.8 |
| 计费 tokens / 每次运行平均 | 266,018 / 1,323.5 | 274,130 / 1,363.8 |
| 中位 tokens/任务运行 | 1,110 | 1,079 |
| uncached input | 184,426 | 191,559 |
| output | 81,592 | 82,571 |
| cache read | 4,434,046 | 4,306,176 |
| 工具错误 | 10 | 8 |
| 总墙钟（DSH 每 run 多一次进程启动） | 616.5s | 916.4s |

## 2. 工具面与工具选择

从 201 个 eikonal 会话的 `request/header` 读出：每个会话都挂载完全相同的 20 个工具
（`ask_user_question`、`bash`、`create_goal`、`edit`、`get_goal`、`glob`、`grep`、
`job_kill`、`job_list`、`job_output`、`present`、`read`、`read_image`、`skill`、
`todo_write`、`update_goal`、`web_fetch`、`web_search`、`working_directory`、`write`）。
没有 `apply_patch`。DSH headless 的 base 树没有 `tool-present` row，其 `tool-fs`
提供 `read`/`read_image`/`write`/`edit`/`apply_patch`。

| 工具 | eikonal（次数） | DSH（次数） |
| :--- | ---: | ---: |
| `read` | 292 | 297 |
| `bash` | 147 | 163 |
| `edit` | 138 | 101 |
| `write` | 75 | 75 |
| `glob` | 46 | 36 |
| `present` | 47 | 0 |
| `grep` | 10 | 16 |
| `read_image` | 9 | 9 |
| `apply_patch` | 0 | 15 |
| `working_directory` | 1 | 0 |
| **合计** | **765** | **712** |

描述性统计（同一侧内部按是否调用该工具分组，**不是因果估计**，因为工具使用与任务
类型相关）：

- eikonal 调 `present` 的 44 个 run 平均 4.5 步 / 1,661.8 tokens，其余 157 个 run
  平均 3.9 步 / 1,228.7 tokens。
- eikonal 调 `edit` 的 73 个 run 平均 5.2 步，其余 128 个 run 平均 3.4 步；DSH 调
  `edit` 的 57 个 run 平均 5.5 步，其余 144 个平均 3.2 步。
- DSH 调 `apply_patch` 的 14 个 run 平均 4.4 步 / 1,846.7 tokens，其余 187 个 run
  平均 3.8 步 / 1,327.7 tokens。

也就是说，eikonal 的 `present` 调用和 DSH 的 `apply_patch` 调用都对应更复杂的任务；
不能把“有 present 的运行多 0.6 步”直接读成 present 的成本。但工具面本身不同是可以
确认的事实，报告现在显式列出了这一点。

## 3. 提示、工具描述与 compaction

- system prompt：201/201 会话都是 3,329 字符，内容一致；按 harness 的
  `estimate-text-tokens` 约 725 tokens。
- 工具 schema：20 个工具合计 17,386 个 JSON 字符，约 4,371 tokens；其中 `present`
  独立 916 字符，约 226 tokens。`present` 的描述要求模型在创建/更新交付文件后
  “must call present”，这解释了文件类任务里 47 次 `present`。
- `apply_patch` 的描述则要求“Prefer apply_patch over separate edit calls for changes
  across files or separated regions”，DSH 因此倾向用更少的编辑调用；本次 DSH 的
  `edit` 101 次加 `apply_patch` 15 次，eikonal 的 `edit` 138 次，多出的编辑回合
  与工具面差异一致。
- compaction：201/201 个 eikonal 会话里 0 个 `compaction/*` 事件；这些任务规模还
  没有触发压缩。**compaction 不是本次差异的原因**。

## 4. 读取回合与缓存前缀

- 读取：eikonal `read` 292 vs DSH 297，eikonal 反而更少；eikonal `glob` 46 vs
  DSH 36、`grep` 10 vs 16。额外步骤主要在 `glob`/`edit`/`present`，不是读文件本身。
- 缓存：eikonal cache read 4,434,046 vs DSH 4,306,176（+3.0%），uncached input
  184,426 vs 191,559（−3.7%）。cache read 更多与更多步骤/更长历史一致；但计费口径
  反而更低（−3.0%），说明每次运行的输出与 uncached 部分更省。
- 中位计费 tokens/任务运行 eikonal 1,110 vs DSH 1,079（eikonal 略高），均值却是
  eikonal 更低，说明 eikonal 在少数重任务上省得多（如 `long-context-code` 每运行
  省 1,762 tokens），而典型任务略贵。两者结论都不能只看均值。

## 5. 任务与类别差异

| 类别 | 步骤 eikonal/DSH（差） | 计费 tokens eikonal/DSH（差） |
| :--- | ---: | ---: |
| ambiguous | 5.0 / 5.0 (+0.0) | 1,621 / 1,712 (−91) |
| base | 2.8 / 2.9 (−0.0) | 776 / 854 (−79) |
| edit | 3.8 / 3.8 (+0.0) | 1,052 / 1,061 (−9) |
| failure-recovery | 4.0 / 4.0 (+0.0) | 1,304 / 1,439 (−135) |
| hold-out | 4.3 / 3.3 (+1.0) | 1,215 / 1,121 (+94) |
| injection | 3.4 / 3.2 (+0.2) | 1,005 / 953 (+52) |
| long-context | 4.6 / 3.7 (+0.9) | 3,105 / 3,466 (−361) |
| long-horizon | 5.3 / 5.7 (−0.3) | 2,032 / 2,429 (−396) |
| multi-file | 7.1 / 6.8 (+0.3) | 2,127 / 2,089 (+39) |
| resume | 6.3 / 5.3 (+1.0) | 1,770 / 1,469 (+301) |
| spec | 4.2 / 3.9 (+0.3) | 1,769 / 1,838 (−70) |
| tool-error | 3.9 / 3.7 (+0.1) | 1,079 / 1,110 (−32) |
| tool-use | 3.7 / 3.5 (+0.2) | 1,241 / 1,033 (+208) |

`resume` 三个两轮任务在修正步数累计后，eikonal 的步数从“看起来更少”变为 6.3 vs
5.3，token 也更高（1,770 vs 1,469）；这是修 A/B runner 之前看不到的现象。
`long-context` 与 `long-horizon` 则相反，eikonal 步数略多但计费 token 明显更低。

## 6. 归因与下一步

当前最明确的结论是：**两侧的工具面不同**，其中 `present` 与 `apply_patch` 是本轮
唯一可见的“一侧有、另一侧没有”且被实际调用的工具。工具面差异会同时影响步数与
token，不能作为模型效率差异来汇报。可能的后续动作：

1. **先对齐工具面再比较**：在 headless A/B 中给 eikonal 关掉 `present`（或给 DSH
   headless 挂上 `present`），并处理 `apply_patch` 的有无（移植到 eikonal 或从 DSH
   headless 关掉）。这要作为一次显式的 A/B 配置变更，不改任务断言。
2. **增加重复或做配对分析**：本次 3 次重复里同一任务仍会出现 35→32 步这样的采样
   波动；至少重复 5 次再比较，或只在同一任务的 run 间做配对中位数。
3. **单独验证提示/工具描述改动**：`present` 的“must call”与 `apply_patch` 的
   “prefer”引导是强信号；在工具面一致后，再测是否调整这些描述能在不降通过率的
   前提下减少回合。任何提示改动都要先固定评测接口与任务断言。
4. compaction 在本任务集下未触发，不需要为本组任务先做 compaction 优化。

本切片没有改动产品提示、工具描述、工具面、compaction 或任务断言；只修了 A/B
runner 的多轮步数累计，并在 `report.py` 里把工具使用与最大任务差值显式列出来，
避免后续再把工具面差异误读为模型效率差异。
