# 深入路线图：从「移植终态」到「Lisp 系统」

> 状态：D1–D4 全部完成（2026-12-01）。本文接在
> [`lispification-status.md`](lispification-status.md) §11 之后，是门禁撤销、上游兼容
> 取消之后的第一份主动计划；不恢复全局 Lisp 化运动，也不设 deadline。
> 前置决定：[`upstream-strategy.md`](upstream-strategy.md) §6（不再兼容上游）、
> [`lispification-status.md`](lispification-status.md) §11（撤销门禁）。
> 约束：[`concurrency-contract.md`](concurrency-contract.md)（单写者）、
> [`plist-boundary.md`](plist-boundary.md)（四出口）。

## 0. 一句话

停手的前提变了：不再兼容上游之后，`exec` / `decision` / approval 这些「内部但被上游
形状绑住」的 plist 可以自由改成对象；但框架层（cordis / schemastery）仍被 61 个
service 与 48 个插件类绑住，只能先用一个垂直切片量出「框架税」，再决定要不要动它。

## 1. 起点（2026-12-01，`tools/stats.py`）

| 指标 | 值 |
| --- | --- |
| 生产系统 / 测试系统 | 169 / 167 |
| 生产文件 / 行数 | 813 / 167,157 |
| `getf` / plist 字面量 | 6,758 / 2,580 |
| `exec` 的 `getf` / `decision` 的 `getf` | 165 / 49 |
| `handler-case` / `handler-bind` / `restart-case` | 550 / 2 / 3 |
| `defservice` / `defplugin-class` | 61 / 48 |
| 框架代码 | cordis 系 5,681 + schemastery 1,609 + cosmokit 445 ≈ 7.7k 行 |
| 单文件 >800 行 | 19 个（最大 1,492） |

这些数字只用于定位，不作为判据；判据见 §2。

## 2. 目标与判据

成功的定义不是 `getf` 归零，而是四件事：

1. **扩展成本**：新工具/新插件的作者不需要理解 cordis 生命周期与 schemastery
   resolver，只读 `define-tool` 与一页 context 文档就能写完。
2. **协议形状**：模块之间只传对象；plist 只出现在四个 wire 出口。
3. **恢复能力**：真实恢复点用 `handler-bind` + restart，错误码只用于模型可见的投影。
4. **可调试性**：能在 REPL 里起树、`inspect` 一个 live session，并在 debugger 里用
   restart 恢复一次工具失败。

## 3. 非目标

- 全局重写框架（61 个 service / 48 个插件类 / 167 个套件，大爆炸风险大于收益）；
- 为 `getf` 而 `getf`（wire 里的 plist 是对的）；
- 在现有 DSL 上再叠 DSL；
- 恢复可移植性 shim（已决定 SBCL-only，见 [`README.md`](../README.md)）；
- 流式（non-goal，见 README；要做另开 slice）。

## 4. 阶段

状态：D1–D4 全部完成（2026-12-01）。D4 不依赖 D2。

### D1 内部协议对象化（已完成 2026-12-01）

把「每次工具调用都穿过、却不是 wire」的形状换成对象。

实施记录：`execution` 由 `%MAKE-EXECUTION` 在 pipeline 入口铸成，scheduler、
三段 policy waterfall、工具 body 都拿同一个对象；`EXECUTION-TO-PLIST` 只在
`tools/result` / `tools/outcome` 观察者边界调用。生产代码 `(getf exec …)` 为 0
（`tools/stats.py`：`exec getf 0`），47 个工具体改用访问器。pre-execute 的审批
`decision` 由 `TOOL-DECISION` 对象承载（kind/reason/info/source/ask），
runtime 报告的 sandbox 结果由 `SANDBOX-OUTCOME` 对象承载。D1.5（registry
definition 对象化）按 2026-12-01 的决定不做。

| 任务 | 内容 | 出口 |
| --- | --- | --- |
| D1.1 | `execution` 成为 scheduler → pipeline → body 的唯一形状；`execution-to-plist` 只留在结果/观察者边界 | `(getf exec …)` 只出现在边界 codec |
| D1.2 | 47 个工具定义中用到 `(getf exec …)` 的 body 改为访问器（已完成） | 生产工具 0 处直接 `getf exec` ✅ |
| D1.3 | approval 的 `decision` 换成类（kind / reason / source / ask）（已完成） | 审批路径不再 `getf` decision ✅（stats 的 44 是另外两套 decision） |
| D1.4 | sandbox outcome 换成类（`SANDBOX-OUTCOME`，已完成） | 生产 0 处 `getf` sandbox outcome ✅ |
| D1.5 | （可选）registry 的 definition 换成对象 | 仅当 D2 探针证明必要 |

**判据**：`exec` 的生产 `getf` 为 0（已达成）；审批 `decision` 为对象（已达成）。
`tools/stats.py` 的 `decision getf` 仍计 44，来自 `agent/pre-step` 与
`tools/post-execute` 两套**另外的** decision 形状，不是 D1.3 的审批决定；D3 只做
恢复点，没有改这两套，所以计数保留；P2 已把“保留”写成决定，见
[`decision-protocols.md`](decision-protocols.md)。工具作者看不到 execution plist；
168 个套件全绿。

### D2 探针：一个 500 行的垂直切片（已完成 2026-12-01）

不重写，只测量。

| 任务 | 内容 |
| --- | --- |
| D2.1 | 选 `todo/tool-todo`（510 行）或 `interaction/tool-ask-user`（492 行） |
| D2.2 | 写 native 版：CLOS 类 + context 结构 + 宏展开期编译的 schema 谓词；**不用** `defservice` / `defplugin-class` / `schemastery`；模型边界仍用 JSON Schema |
| D2.3 | 量四件事：行数、新人要理解的概念数、加一个参数的耗时/出错次数、测试通过数 |
| D2.4 | 按 §5 的决策门给出结论 |

**为什么是探针**：框架本身只有约 7.7k 行，但被 61 个 service、48 个插件类使用；
成本在用法面，不在代码量。探针只碰一个新文件，不替换现有系统，风险为零。

### D3 条件与恢复（已完成 2026-12-01，可与 D1 并行）

| 任务 | 内容 | 出口 |
| --- | --- | --- |
| D3.1 | 工具重试：边界 `handler-case` 保留做投影，内部改 `handler-bind` + restart | 生产 `handler-bind` ≥ 5 |
| D3.2 | approval：新增 `request-approval` restart，宿主可直接给出决定 | 拒绝路径有 restart，不再只有返回值一条路 |
| D3.3 | 选一个 durable 失败点（压缩失败或会话日志损坏）加恢复策略 | 该点有 handler + 测试 |
| D3.4 | `plan-mode` / `jobs` 的关键字 code 家族二选一：并回条件类型，或写明「内部 code 即投影」 | 错误家族只剩一套分类 |

**判据**：新工具作者写 `restart-case` 而不是记 error code；`handler-case` 总数不要求下降。

**实施记录**：生产 `handler-bind` 6 处、`restart-case` 5 个形式 / 11 条 restart。
新增 `request-approval`（审批拒绝时宿主直接给决定）、`retry-compaction` /
`skip-compaction`（压缩摘要失败自动重试一次）、`retry-checkpoint` /
`skip-checkpoint`（durable flush 失败自动重试一次），以及
`plugin-activation-failed` 条件把 `skip-plugin` 的恢复点显式化。D3.4 选择
「内部 code 即投影」：plan-mode / jobs 的关键字 code 保留在条件类型上，并写明它们
只服务本进程路由，不是 wire code（见 [`condition-outcome.md`](condition-outcome.md) §8）。
证据表在 [`recovery-policies.md`](recovery-policies.md) §1。

### D4 REPL / 镜像（已完成 2026-12-01，贯穿）

| 任务 | 内容 | 出口 |
| --- | --- | --- |
| D4.1 | `print-object`：session / agent / tool / execution / decision | REPL 里对象可读 |
| D4.2 | REPL 入口：`start` 一棵标准树（`boot.standard-driver` 已有 `start`） | 不写脚本能起树 |
| D4.3 | `inspect` 支持：live session 的事件流与当前 turn | 能在 REPL 里看进去 |
| D4.4 | 验收场景：故意让一个工具失败，在 debugger 里用 restart 恢复并继续回合 | 不写测试文件完成一次恢复；写入 `docs/repl-workflow.md` |

**判据**：D4.4 能复现。如果做不到，说明单写者 + 线程 + 锁的契约把系统做成了
「只能通过测试观察」的黑盒——这比 plist 更远离 Lisp，应优先解决。

**实施记录**：`PRINT-OBJECT` / `DESCRIBE-OBJECT` 覆盖 session、agent、tool、
execution、decision（结果、stage、registry、event 也已有）；`BOOT.STANDARD-DRIVER:START`
不写脚本即可起树；`INSPECT-SESSION` / `INSPECT-TURN` 打印事件流与最近 turn。
D4.4 的可复现会话写在 [`repl-workflow.md`](repl-workflow.md)：故意让一个工具第一次
失败，在 debugger/`handler-bind` 里选 `RETRY-TOOL-CALL`，第二次成功继续。

## 5. 决策门（D2 之后）

| 探针结果 | 行动 |
| --- | --- |
| 行数/概念降 **≥40%** 且行为等价 | 推广：按 D1 的顺序做 strangler——先工具、再服务、最后 context/lifecycle |
| **20–40%** | 只换单点（schema 层或 lifecycle 层），不动 service 容器 |
| **<20%** | 停手：cordis 明确写成 foreign runtime，Lisp 化止于 L2；D1/D3/D4 照做 |

决策记录写回本文 §6 与 `log.md`，不要只留在对话里。

**D2 决策（2026-12-01）**：探针完成，结论为 **20–40% 档：只换 schema/authoring
层，保留 service 容器**。工具作者面行数 −58%、概念 −57%，但探针没有覆盖注册、
投影与生命周期，因此不满足「行为等价」的全量条件。完整测量与复跑见
[`native-probe.md`](native-probe.md)。

## 6. 顺序与依赖

```
D1（协议）──┬─→ D2（探针）──→ 决策门 ──→ 推广 / 停手
D3（恢复）──┘
D4（REPL）───────────────→ 验收（可与 D2 并行）
```

- D1 是 D2 的前提：探针要在「内部协议已经是对象」的基线上量，才不会被 plist 噪声干扰；
- D4 不依赖 D2/D3，可以先做，因为它测的是可调试性，与框架选择无关；
- 决策门之后才允许改 `defservice` / `defplugin-class` 的用法面。

## 7. 风险与回退

| 风险 | 缓解 |
| --- | --- |
| D1 破坏工具作者 API | 上游兼容已取消；47 个工具同批迁移；每个工具一个 commit |
| D2 探针被误当成重写 | 探针是新文件，不替换现有系统；结论只用于决策 |
| D3 的 restart 变成 shelf-ware | 每个 restart 必须有生产 handler + 测试，否则不做（沿用 recovery-policies 的规矩） |
| D4 被并发契约挡住 | 先做只读 inspect + print-object；恢复场景允许主线程单写者 |
| 时间被摊薄 | 每阶段单独收口，不做跨阶段半成品；D2 的决策门允许「停手」 |

回退：每阶段独立 commit 系列；不碰四个 wire 出口；D2 零风险。

## 8. 怎么量

`tools/stats.py` 已扩展为同时打印协议面：`exec` / `decision` 的 `getf`、
`handler-bind`、`restart-case`、`defservice`、`defplugin-class`。它只打印，不判定；
写文档时引用它的日期与输出，不要手抄。

## 9. 不做什么

- 不做全局重写；
- 不为 `getf` 而 `getf`；
- 不引入第二套内部表示；
- 不把 cordis / schemastery 的存在说成「Lisp 化」——它们是 foreign runtime，
  只有 D2 证明值得替换时才动。

## 10. 如果只做一件事

**D1：`exec` / `decision` 对象化。** 上游兼容取消后它们不再有正当理由保持 plist；
它们是每次工具调用的必经之路；而且不需要动框架。
