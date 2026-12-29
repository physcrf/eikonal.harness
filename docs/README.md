# 文档索引

> 状态：2026-12-21，按迁移完成后的 native host 形态整理。读法：**架构 → 契约 → 操作**；
> 迁移期路线图、切片计划与状态报告在 [`history/`](history/README.md)，那里是当时
> 快照，不是当前事实。

## 规划与安全

| 文档 | 一句话 |
|---|---|
| [`threat-model.md`](threat-model.md) | 资产、边界、exfil 场景、红队用例 |
| [`approval-policy.md`](approval-policy.md) | 预设、策略词汇、API、已知缺口 |

## 架构

| 文档 | 一句话 |
|---|---|
| [`architecture.md`](architecture.md) | 一页纸：分层、回合、工具调用、wire 出口、并发与部署 |
| [`native-architecture.md`](native-architecture.md) | 终态：七个不变量与实现对照 |
| [`native-roadmap.md`](native-roadmap.md) | P0–P7 结论与 P8 语义加固计划 |
| [`migration-playbook.md`](migration-playbook.md) | 新增能力/接一条 row 的纵切配方 |

## 契约

| 文档 | 一句话 |
|---|---|
| [`native-contract.md`](native-contract.md) | HN1 原生契约：域对象、失败归属、执行模型、信任边界、公开 API 与保留的互操作格式 |
| [`provider-policy.md`](provider-policy.md) | HA1.3 provider 策略：DeepSeek-only、shipped route、seam 与变更条件 |
| [`session-format.md`](session-format.md) | HN1.6 会话格式：原生版本化 JSONL、事件词表、dsh JSONL 导入/导出与迁移分片 |
| [`agent-thread.md`](agent-thread.md) | HN1.5 执行模型：agent 线程、命令邮箱、ticket、取消与跨线程协议 |
| [`condition-outcome.md`](condition-outcome.md) | condition / tool-result / outcome 三层与投影表 |
| [`condition-protocol.md`](condition-protocol.md) | `handler-case` 的合法边界与 restart 约定 |
| [`recovery-policies.md`](recovery-policies.md) | 每条 restart 的生产用户、策略与证据 |
| [`error-projection.md`](error-projection.md) | 条件家族 → code → 出口；谁允许带 `:info` |
| [`decision-protocols.md`](decision-protocols.md) | 三套 decision：哪套是对象、哪两套保留为协议 |
| [`concurrency-contract.md`](concurrency-contract.md) | 单写者、叶子锁、快照读与已知不支持项 |
| [`cancellation.md`](cancellation.md) | abort-signal、fuse、检查点与合作式边界 |
| [`type-conventions.md`](type-conventions.md) | `deftype` / 边界 `check-type` / `ftype` / 热循环声明 |
| [`PORT-DIFF.md`](PORT-DIFF.md) | 与上游不同的地方，每模块 ≤10 行 |
| [`closed-sets.md`](closed-sets.md) | 封闭集盘点、已转换清单与负向测试 |
| [`reload-matrix.md`](reload-matrix.md) | 有状态服务的 reload 语义与证据 |
| [`definition-checks.md`](definition-checks.md) | 定义宏的展开期负例清单 |
| [`getf-boundary.md`](getf-boundary.md) | 剩余 getf 的模块级边界与后续候选 |
| [`package-api.md`](package-api.md) | 包边界规则：生产只用导出符号，测试可白盒 |
| [`platform-contract.md`](platform-contract.md) | 跨仓平台契约：命令/工具、动作空间、审批与错误码 |

## 操作与数据

| 文档 | 一句话 |
|---|---|
| [`image-deployment.md`](image-deployment.md) | prod/dev image 的构建、CLI、配置、启动预算与热更新 |
| [`debug-policy.md`](debug-policy.md) | dev image 的 `DSH_DEBUG` 策略与可选 Slynk |
| [`observability.md`](observability.md) | HA1.6：host logger sink 配置、文本脱敏、现有会话遥测面与余项 |
| [`bench-baseline.md`](bench-baseline.md) | 行为基线与 `bench-native` 热路径预算 |

生成物（可重新生成的数据快照，不是叙述文档）：`handler-case-inventory.md` / `.tsv`、
`capabilities.sexp`、`command-scan-0.2.0.tsv`、`profile.txt`、`coverage.txt`、
`reference/`、`usage.tsv`、`facts.sexp`、`driver-tree.sexp`、`debt.sexp`。引用前先确认日期。

## 历史

[`history/README.md`](history/README.md) 是 2026-11 → 2026-12 迁移记录的入口；34 份原文
都在 [`history/2026-12-harness-history.tar.gz`](history/2026-12-harness-history.tar.gz)，
解包后文件名与索引一致；本目录不另存散文件。
