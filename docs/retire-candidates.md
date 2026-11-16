# RETIRE 删除候选（2026-11-07）

> 四桶真源是 [`../tools/lisp-ification-buckets.sexp`](../tools/lisp-ification-buckets.sexp)；
> 候选清单由 [`../tools/retire-report.py`](../tools/retire-report.py) 生成，可复跑：
> `python3 tools/retire-report.py --markdown`。

## 0. 一句话

**RETIRE 已清零（2026-11-07）**：最后一个批次删除了 `lsp.lsp` / `lsp.lsp-stdio` /
`lsp.tool-lsp` 与 `subagent.subagent-acp` / `subagent.subagent-codex`，共 5 个系统 /
2,825 行。**当时**四桶是 **65 KEEP / 103 PORTED / 0 RETIRE**，共 168 个生产系统、
165,949 行；2026-11-16 局部债新增 `settings.config` 后为 66 / 103 / 169，见
[`lispification-status.md`](lispification-status.md) §10。

## 1. 删除历史

| 批次 | 系统 | 行数 |
|---|---|---|
| 0 | `web-search-exa` / `web-search-perplexity` | 678 |
| 1 | 3 个未接线系统（session-log-export 等） | 421 |
| 2 | 插件市场 / 配置编辑器 7 系统 | 3,276 |
| 3 | 外部客户端 6 系统（api/*、apps.cli、acp、minimal-driver） | 1,371 |
| 4 | `skill-badge` / `llm-deepseek-account` | 1,129 |
| 5 | experimental 整组 17 系统 | 9,279 |
| 6 | `lsp/*` 3 系统 + `subagent-acp`/`subagent-codex` | 2,825 |
| 合计 | 42 → 0 | 18,979 → 0（冻结预算 18,958） |


## 2. 复查

- `python3 tools/check-lisp-ification-buckets.py --loc` 应打印 `RETIRE 0 个系统 / 0 行`；
- `RETIRE-LOC` 预算为 0，后续任何 RETIRE 分类都会让该检查变红；
- 被删能力的替代/保留判断记录在各批次提交信息与 inventory §4。
