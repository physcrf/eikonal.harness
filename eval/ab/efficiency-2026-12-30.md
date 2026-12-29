# HA1.2 模型侧效率分析（2026-12-30 A/B）

> 状态：第一段分析（2026-12-30）。数据来自 [`report-2026-12-30.md`](report-2026-12-30.md)
> 的 67 条 × 3 次真实运行，以及同次 eikonal 运行保留在
> `.ab/eikonal-root/.eikonal-home/sessions` 的 201 个会话。原始结果未提交；本文
> 只记可复核的聚合与结论。**未改提示、工具描述、compaction 或任务断言**；本切片只
> 修了 A/B runner 的多轮步数累计并扩展了报告。

## 0. 结论

- 基线配置下双方都是 **201/201**（pass@1 与 pass@3 均 100%，每轮通过率方差 0）。
  在通过率完全相同的条件下，eikonal 的总步数 811 / DSH 772（**+5.1%**），计费口径 tokens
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
- **工具面匹配实验**：eikonal 关 `present`、DSH 关 `apply_patch` 后重跑 67 × 3，双方
  201/201；eikonal 746 步 / 260,218 tokens，DSH 782 步 / 290,505 tokens。eikonal
  的步数不再高于 DSH（基线每任务 +0.2，匹配 −0.2），计费 tokens 显著更低（匹配
  每任务 −150.7，SE 37.1，t≈−4.06）。基线的步数增加可归因于工具面差异。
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

## 6. 工具面匹配实验

为检验步骤/token 差值有多少来自工具面，做了
[`report-2026-12-30-tool-matched.md`](report-2026-12-30-tool-matched.md) 的重跑：

- eikonal：`AB_TOOL_DENY=present`，runner 在每个 agent 的 scope 上调
  `tool-runtime-restrict`；201 个 request/header 都是 19 个工具，`present` 0 次。
- DSH：`--dsh-patch eval/ab/patches/dsh-no-apply-patch.yml`，把
  `tool-fs.applyPatch` 设为 false；201 个 run 中 `apply_patch` 0 次。
- 其余配置不变（67 条 × 3 次、同模型/预算/权限）。

| 指标 | eikonal（匹配） | DSH（匹配） |
| :--- | ---: | ---: |
| 通过（按 run） | 201/201 | 201/201 |
| pass@1 / pass@3 | 100% / 100% | 100% / 100% |
| 总步数 / 每次运行平均 | 746 / 3.7 | 782 / 3.9 |
| 计费 tokens / 每次运行平均 | 260,218 / 1,294.6 | 290,505 / 1,445.3 |
| 中位 tokens/任务运行 | 1,020 | 1,144 |
| uncached / output / cache read | 179,945 / 80,273 / 3,891,796 | 208,647 / 81,858 / 4,057,590 |
| 工具错误 | 10 | 9 |
| 实际调用工具总数 | 743 | 739 |

按任务配对（同一任务 3 次平均，n=67）的 eikonal − DSH 平均差：

| 指标 | 基线 | 匹配 |
| :--- | ---: | ---: |
| 步数 | +0.2（SE 0.1，t≈2.81） | −0.2（SE 0.1，t≈−1.20） |
| 计费 tokens | −40.4（SE 39.1，t≈−1.03） | −150.7（SE 37.1，t≈−4.06） |
| uncached input | −35.5（SE 33.6，t≈−1.05） | −142.8（SE 29.8，t≈−4.80） |
| output | −4.9（SE 15.9，t≈−0.31） | −7.9（SE 13.5，t≈−0.58） |
| cache read | +636.2（SE 435.5，t≈+1.46） | −824.8（SE 965.6，t≈−0.85） |

- 基线中 eikonal 每任务多 +0.2 步（t≈2.81）；匹配后差异消失并略偏负（−0.2，
  t≈−1.20）。计费 tokens 从“略低但不显著”变成“显著更低”（−150.7，t≈−4.06）。
  这与“基线步数差异主要来自 `present` / `apply_patch` 工具面”一致。
- 匹配 run 中 eikonal 在 13 个类别里的 11 个计费 tokens 更低；仍更高的是 resume
  （+182.4/运行）和 long-context（+27.6）。
- 这不是配对的因果实验：基线和匹配的采样独立。只匹配了观察到的两个不对称工具
  （`working_directory` 在基线只被 eikonal 调 1 次，匹配 run 两侧都没用），其余
  挂载但未使用的工具仍可能不同；3 次重复的采样波动仍在。
- 出处：匹配实验的 eikonal 半段从 a7cd387 之上的工作树启动（`AB_TOOL_DENY` 选项
  随后提交为 9583057），因此 meta 的 harness-commit 仍是 a7cd387；DSH 半段第一次
  匹配跑因 `DSH_HOME` 是相对路径、被子进程按任务工作区解析，没读到 home 补丁
  （apply_patch 13 次、2 个失败，已作废）；`run-dsh.py` 修复为绝对路径（3a73412）
  后重跑，得到上表。报告头部记录了 `A/B 配置`。

## 7. 归因与下一步

当前结论是：**基线中 eikonal 的步数增加主要来自工具面差异**（`present` 对 eikonal
是额外回合，`apply_patch` 对 DSH 是省回合的工具）；匹配工具面后，eikonal 在相同
通过率下不再多步，且计费 tokens 更低。可能的后续动作：

1. **完整挂载工具集对齐**：本次只关了两个实际用到的不对称工具；`ask_user_question`、
   `job_*`、`web_*`、`working_directory` 等挂载工具仍可能只在一侧存在，影响静态工具
   schema 的前缀。要做完整对齐，需要先导出两侧完整工具表。
2. **更多重复/配对**：本次匹配实验仍只有 3 次重复；至少 5 次重复或同一任务内做配对
   中位数，可以收窄步数与 tokens 的置信区间。
3. **提示/工具描述改动**：本次没有改任何产品提示或工具描述；`present` 的“must
   call”和 `apply_patch` 的“prefer”说明已被证明会影响工具选择，但若要改它们，需要
   先固定评测接口与任务断言，并单独验证。
4. compaction 在本任务集下未触发，不需要为本组任务先做 compaction 优化。

本切片没有改动产品提示、工具描述、产品工具面、compaction 或任务断言；只修了 A/B
runner 的多轮步数累计，并在 A/B 工具层加了本次实验的开关和报告字段，避免再把工具面
差异误读为模型效率差异。
