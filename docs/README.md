# 文档索引

> 状态：2026-12-04，按迁移完成后的 native host 形态整理；迁移历史已压缩为单包。
> 读法：**架构 → 契约 → 操作**。迁移期的路线图、切片计划、清单与状态报告已移到
> [`history/`](history/README.md)，那里的路径和数字是当时快照，不是当前事实。

## 规划

| 文档 | 一句话 |
|---|---|
| [`lispification-priority.md`](lispification-priority.md) | RH3：Lisp 化优先、port 降为脚手架；五条规则、四个战场与首个 90 天的验收 |
| [`replan-2026-12.md`](replan-2026-12.md) | RH1 重规划：冻结基线、回合事务、收窄 API、活上下文、信任边界 |
| [`threat-model.md`](threat-model.md) | RH1.4 威胁模型：资产、边界、exfil 场景、红队用例 |
| [`approval-policy.md`](approval-policy.md) | RH1.4 审批策略：预设、策略词汇、API、已知缺口 |
| [`verification-2026-12-07.md`](verification-2026-12-07.md) | RH1 各切片的实际命令/数字（套件数已随 RH3.4 合并变为 118，见 `docs/facts.sexp`） |

## 架构

| 文档 | 一句话 |
|---|---|
| [`architecture.md`](architecture.md) | 一页纸：当前分层、一次回合、工具调用、wire 出口、并发与部署 |
| [`native-architecture.md`](native-architecture.md) | Lisp 化的终态：七个不变量与逐条实现对照 |
| [`native-roadmap.md`](native-roadmap.md) | P0–P7 的阶段与完成证据，P8 语义加固的计划；带日期的段落是过程记录 |
| [`migration-playbook.md`](migration-playbook.md) | 当前形态下新增一条能力/接一条 row 的纵切配方 |

## 契约

| 文档 | 一句话 |
|---|---|
| [`condition-outcome.md`](condition-outcome.md) | condition / tool-result / outcome 三层与投影表 |
| [`condition-protocol.md`](condition-protocol.md) | 生产代码里 `handler-case` 的合法边界与 restart 约定 |
| [`recovery-policies.md`](recovery-policies.md) | 每条 restart 的生产用户、自动策略与证据 |
| [`error-projection.md`](error-projection.md) | 条件家族 → code → 出口，以及哪些家族允许带 `:info` |
| [`decision-protocols.md`](decision-protocols.md) | 三套 decision：哪套是对象、哪两套保留为协议 |
| [`concurrency-contract.md`](concurrency-contract.md) | 单写者、叶子锁、快照读与已知不支持项 |
| [`cancellation.md`](cancellation.md) | C2：abort-signal、fuse、各层检查点与合作式边界 |
| [`type-conventions.md`](type-conventions.md) | `deftype` / 边界 `check-type` / 公共 `ftype` / 热循环声明 |
| [`PORT-DIFF.md`](PORT-DIFF.md) | 与上游不同的地方，每模块 ≤10 行；文件头只留指针 |
| [`closed-sets.md`](closed-sets.md) | P8.2 封闭集盘点、已转换清单与负向测试 |
| [`reload-matrix.md`](reload-matrix.md) | P8.4：有状态服务的 reload 语义与证据 |
| [`definition-checks.md`](definition-checks.md) | P8.5：定义宏的展开期负例清单 |
| [`getf-boundary.md`](getf-boundary.md) | RH3.2：剩余 getf 的模块级边界与后续候选 |
| [`package-api.md`](package-api.md) | 包边界规则：生产只用导出符号，测试可白盒 |
| [`platform-contract.md`](platform-contract.md) | 跨仓平台契约：命令/工具、四档动作空间、审批与错误码 |

## 操作

| 文档 | 一句话 |
|---|---|
| [`image-deployment.md`](image-deployment.md) | prod/dev image 的构建、CLI、配置、启动预算与热更新 |
| [`debug-policy.md`](debug-policy.md) | dev image 的 `DSH_DEBUG` 策略：未处理条件进 debugger，可选 Slynk |
| [`bench-baseline.md`](bench-baseline.md) | 行为基线与 `bench-native` 热路径预算；重跑方法与当前数字 |

## 生成物与冻结数据

这些是可重新生成的数据快照，不是叙述文档；引用前先确认日期。

| 文件 | 说明 |
|---|---|
| [`handler-case-inventory.md`](handler-case-inventory.md) / [`handler-case-inventory.tsv`](handler-case-inventory.tsv) | `python3 tools/classify-handler-case.py` 生成，`condition-protocol.md` 的分类真源 |
| [`capabilities.sexp`](capabilities.sexp) | `tools/export-capabilities.lisp` 导出的工具能力表 |
| [`command-scan-0.2.0.tsv`](command-scan-0.2.0.tsv) | v0.2.0 的 91 条 eikonal 命令扫描；`platform-contract.md` 的冻结附录 |
| [`profile.txt`](profile.txt) | `sbcl --non-interactive --load tools/profile.lisp` 生成：200 个 text 回合的 sb-sprof CPU 采样与热点（当前 `json-object-field` 16% self / `decode-event` 54% cumul） |
| [`coverage.txt`](coverage.txt) | `sbcl --non-interactive --load tools/coverage.lisp` + `python3 tools/coverage-report.py` 生成：native.tools 套件的 sb-cover 覆盖与从未执行的行（含未走到的 recovery handler） |
| [`reference/`](reference/) | `sbcl --non-interactive --load tools/reference.lisp` 生成：`eikonal.harness.native.tools` 与 `eikonal.harness.boot.turn` 的外部符号 API 表（签名/槽/文档首行）；`tools/check-reference.lisp` 重新生成并比较 |
| [`usage.tsv`](usage.tsv) | `python3 tools/usage-report.py` 生成：58 个**模块**源的 GUI/CLI/测试/无 用途（`none` 是删除候选；当前为空）；`tools/report.lisp` 从 ASDF 生成 [`facts.sexp`](facts.sexp)（全部源系统 60，含 umbrella/host；测试系统 118；包/导出 161/6,612） |

## 历史

[`history/README.md`](history/README.md) 是 2026-11 → 2026-12 迁移记录的入口：
路线图与状态、切片计划、审计/清单、迁移期契约、上游对照与工作日志。30 份原文在
[`history/2026-12-harness-history.tar.gz`](history/2026-12-harness-history.tar.gz)，
解包后文件名与索引一致。
