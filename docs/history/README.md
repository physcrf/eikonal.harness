# 迁移历史归档

> 2026-12-04 审计：本目录 31 份 `.md` 全部在下文索引内；P0–P7 已完成，P8 仍是
> 现行计划，所以 `../native-roadmap.md` 不归档。打包成大包会打断 29 处现行文档
> 对具体历史文件的引用（含章节锚点），本轮保持散文件可读；新增历史文件仍按
> 本页索引补行。

本目录保存 2026-11 → 2026-12 从 Cordis / Cordis-loader / Schemastery /
`native.compat` 迁移到 `native/host` 期间的记录：路线图与状态报告、切片计划、
清单、死代码报告、热点快照、迁移期的契约草案与上游对照笔记。

**这些文件描述的是迁移过程，不是当前架构。** 其中的文件路径、系统名、检查计数、
行号、命令与相对链接多数已经变化（例如 `core/tools`、`llm/llm`、`cordis/src/...`
都已不存在），保留原文只为可追溯。写新代码或新文档时，从
[`../README.md`](../README.md) 进入，不要按这里的结论执行。

相对链接仍按**原 `docs/` 位置**书写：指向当前文档的链接通常要加 `../` 前缀
（例如原文的 `architecture.md` 现在是 [`../architecture.md`](../architecture.md)）。

## 路线图与状态

- [`deepening-roadmap.md`](deepening-roadmap.md)：D1–D4 深入路线图（已完成）。
- [`lispification-status.md`](lispification-status.md)：2026-11 的 Lisp 化收尾快照与决定。
- [`lisp-ification-inventory.md`](lisp-ification-inventory.md)：四桶清单与 2026-11 基线。
- [`native-probe.md`](native-probe.md)：D2 探针（不用框架的 tool authoring 替代实现）。
- [`hotspots.md`](hotspots.md)：2026-12-01 的 >800 行文件快照；当前列表跑
  `python3 tools/stats.py`。
- [`log.md`](log.md)：迁移工作日志（原根目录 `log.md`），按日期记录决定、批次与当时数字。

## 切片计划

- [`agent-loop-slice-plan.md`](agent-loop-slice-plan.md)
- [`config-errors-slice-plan.md`](config-errors-slice-plan.md)
- [`events-slice-plan.md`](events-slice-plan.md)
- [`messages-slice-plan.md`](messages-slice-plan.md)
- [`plugins-slice-plan.md`](plugins-slice-plan.md)
- [`registry-objectification-plan.md`](registry-objectification-plan.md)
- [`tools-slice-plan.md`](tools-slice-plan.md)

## 审计、清单与退役

- [`dead-code-report.md`](dead-code-report.md)
- [`plugins-inventory.md`](plugins-inventory.md)
- [`retire-candidates.md`](retire-candidates.md)
- [`image-observation-start-gate.md`](image-observation-start-gate.md)
- [`platform-introspection-plan.md`](platform-introspection-plan.md)
- [`action-space-modes-plan.md`](action-space-modes-plan.md)

## 迁移期契约与决定

这些文件当时是规范，现在已被
[`../native-architecture.md`](../native-architecture.md) 的七不变量与
[`../migration-playbook.md`](../migration-playbook.md) 取代：

- [`plist-boundary.md`](plist-boundary.md)：四个 plist 出口的早期规则与已撤销的棘轮。
- [`session-event-boundary.md`](session-event-boundary.md)：wire 存储 + typed reader 的早期决定。
- [`plugin-lifecycle-concurrency.md`](plugin-lifecycle-concurrency.md)：Cordis → ASDF + scope 的迁移期设计。
- [`wire-fixtures.md`](wire-fixtures.md)：P0 冻结 wire 字节的记录（当前回放仍由
  `tools/wire-fixtures.lisp` 执行）。
- [`repl-workflow.md`](repl-workflow.md)：D4 的 REPL 演示，代码示例用的是迁移期 API。
- [`RESTARTS-AND-TYPED-BOUNDARIES.md`](RESTARTS-AND-TYPED-BOUNDARIES.md)：移植期的
  condition/restart 与 typed boundary 交接记录；路径是 port 期树（`core/tools/...`），
  现已由 `native/tools/` 承担，当前契约见
  [`../condition-outcome.md`](../condition-outcome.md) 与
  [`../condition-protocol.md`](../condition-protocol.md)。

## 上游与参考

- [`upstream-strategy.md`](upstream-strategy.md)
- [`upstream-drift-checklist.md`](upstream-drift-checklist.md)
- [`upstream-upgrade-guides.md`](upstream-upgrade-guides.md)
- [`reference-code-notes.md`](reference-code-notes.md)
- [`schedule-migration-plan.md`](schedule-migration-plan.md)

## 生成物不在本目录

`docs/handler-case-inventory.md`、`docs/handler-case-inventory.tsv`、
`docs/capabilities.sexp` 与 `docs/command-scan-0.2.0.tsv` 是可重新生成的数据快照，
留在 `docs/` 顶层；它们的生成方式见 [`../README.md`](../README.md)。
