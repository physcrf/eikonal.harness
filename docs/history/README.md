# 迁移历史归档

> 2026-12-04 首次压缩；2026-12-17 精简正文并重打包：**34 份**历史 `.md` 都在
> [`2026-12-harness-history.tar.gz`](2026-12-harness-history.tar.gz) 中（原 30 份 +
> 4 份 RH1/RH3 计划/审计）。本页只保留索引与文件名，条目链接指向包。
> P0–P7 已完成、P8 仍是现行计划，所以 `../native-roadmap.md` 不归档。
> 引用具体 § 时先解包（包内文件名与索引一致）。
> 代码/文档里出现的 `log.md`、`docs/<slice-plan>.md`、`hotspots.md` 等旧路径，
> 指的都是包内同名文件。

本目录保存 2026-11 → 2026-12 从 Cordis / Cordis-loader / Schemastery /
`native.compat` 迁移到 `native/host` 期间的记录：路线图与状态报告、切片计划、
清单、死代码报告、热点快照、迁移期的契约草案与上游对照笔记。

**这些文件描述的是迁移过程，不是当前架构。** 其中的文件路径、系统名、检查计数、
行号、命令与相对链接多数已经变化（例如 `core/tools`、`llm/llm`、`cordis/src/...`
都已不存在），保留原文只为可追溯。写新代码或新文档时，从
[`../README.md`](../README.md) 进入，不要按这里的结论执行。

包内原文的相对链接仍按**原 `docs/` 位置**书写：指向当前文档的链接通常要加
`../` 前缀（例如原文的 `architecture.md` 现在是
[`../architecture.md`](../architecture.md)）。

## 路线图与状态

- [`deepening-roadmap.md`](2026-12-harness-history.tar.gz)：D1–D4 深入路线图（已完成）。
- [`lispification-status.md`](2026-12-harness-history.tar.gz)：2026-11 的 Lisp 化收尾快照与决定。
- [`lisp-ification-inventory.md`](2026-12-harness-history.tar.gz)：四桶清单与 2026-11 基线。
- [`native-probe.md`](2026-12-harness-history.tar.gz)：D2 探针（不用框架的 tool authoring 替代实现）。
- [`hotspots.md`](2026-12-harness-history.tar.gz)：2026-12-01 的 >800 行文件快照；当前列表跑
  `python3 tools/stats.py`。
- [`log.md`](2026-12-harness-history.tar.gz)：迁移工作日志（原根目录 `log.md`），按日期记录决定、批次与当时数字。

## 切片计划

- [`agent-loop-slice-plan.md`](2026-12-harness-history.tar.gz)
- [`config-errors-slice-plan.md`](2026-12-harness-history.tar.gz)
- [`events-slice-plan.md`](2026-12-harness-history.tar.gz)
- [`messages-slice-plan.md`](2026-12-harness-history.tar.gz)
- [`plugins-slice-plan.md`](2026-12-harness-history.tar.gz)
- [`registry-objectification-plan.md`](2026-12-harness-history.tar.gz)
- [`tools-slice-plan.md`](2026-12-harness-history.tar.gz)

## 审计、清单与退役

- [`dead-code-report.md`](2026-12-harness-history.tar.gz)
- [`plugins-inventory.md`](2026-12-harness-history.tar.gz)
- [`retire-candidates.md`](2026-12-harness-history.tar.gz)
- [`image-observation-start-gate.md`](2026-12-harness-history.tar.gz)
- [`platform-introspection-plan.md`](2026-12-harness-history.tar.gz)
- [`action-space-modes-plan.md`](2026-12-harness-history.tar.gz)

## 迁移期契约与决定

这些文件当时是规范，现在已被
[`../native-architecture.md`](../native-architecture.md) 的七不变量与
[`../migration-playbook.md`](../migration-playbook.md) 取代：

- [`plist-boundary.md`](2026-12-harness-history.tar.gz)：四个 plist 出口的早期规则与已撤销的棘轮。
- [`session-event-boundary.md`](2026-12-harness-history.tar.gz)：wire 存储 + typed reader 的早期决定。
- [`plugin-lifecycle-concurrency.md`](2026-12-harness-history.tar.gz)：Cordis → ASDF + scope 的迁移期设计。
- [`wire-fixtures.md`](2026-12-harness-history.tar.gz)：P0 冻结 wire 字节的记录（当前回放仍由
  `tools/wire-fixtures.lisp` 执行）。
- [`repl-workflow.md`](2026-12-harness-history.tar.gz)：D4 的 REPL 演示，代码示例用的是迁移期 API。
- [`RESTARTS-AND-TYPED-BOUNDARIES.md`](2026-12-harness-history.tar.gz)：移植期的
  condition/restart 与 typed boundary 交接记录；路径是 port 期树（`core/tools/...`），
  现已由 `native/tools/` 承担，当前契约见
  [`../condition-outcome.md`](../condition-outcome.md) 与
  [`../condition-protocol.md`](../condition-protocol.md)。

## 上游与参考

- [`upstream-strategy.md`](2026-12-harness-history.tar.gz)
- [`upstream-drift-checklist.md`](2026-12-harness-history.tar.gz)
- [`upstream-upgrade-guides.md`](2026-12-harness-history.tar.gz)
- [`reference-code-notes.md`](2026-12-harness-history.tar.gz)
- [`schedule-migration-plan.md`](2026-12-harness-history.tar.gz)

## 生成物不在本目录

`docs/handler-case-inventory.md`、`docs/handler-case-inventory.tsv`、
`docs/capabilities.sexp` 与 `docs/command-scan-0.2.0.tsv` 是可重新生成的数据快照，
留在 `docs/` 顶层；它们的生成方式见 [`../README.md`](../README.md)。

## RH1 / RH3 计划与审计

- [`lispification-priority.md`](2026-12-harness-history.tar.gz)：RH3 优先级决定（Lisp 化优先、port 降为脚手架；五条规则、四个战场与验收）。
- [`replan-2026-12.md`](2026-12-harness-history.tar.gz)：RH1 重规划（冻结基线、回合事务、收窄 API、活上下文、信任边界）。
- [`verification-2026-12-07.md`](2026-12-harness-history.tar.gz)：RH1 各切片的实际命令与数字（当时快照）。
- [`system-merge-audit-2026-12.md`](2026-12-harness-history.tar.gz)：旧系统合并/删除审计（冻结记录，0 个活依赖）。
