# RETIRE 删除候选（2026-11-07）

> 由 [`../tools/retire-report.py`](../tools/retire-report.py) 生成，可复跑：
> `python3 tools/retire-report.py --markdown`。四桶真源是
> [`../tools/lisp-ification-buckets.sexp`](../tools/lisp-ification-buckets.sexp)；
> 冻结与分类理由见 [`lisp-ification-inventory.md`](lisp-ification-inventory.md) §3.3。
>
> **2026-11-07 已执行四批**：未接线 3 系统（421 行）、插件市场 7 系统
> （3,276 行）、外部客户端 6 系统（1,371 行）、`skill-badge` /
> `llm-deepseek-account`（1,129 行）与 experimental 整组 17 系统（9,279 行）
> 已删除；下面是最后 5 个候选。

## 0. 一句话

剩余 **5 个系统 / 2,825 行**，全部在 other 组：3 个 `lsp/*` 与 2 个
`subagent-{acp,codex}` 后端。它们都已无 KEEP/WRAP 生产依赖
（`check-lisp-ification-buckets.py` 持续强制）。

## 1. 剩余分组


## other（5 个 / 2825 行）

> 其余 RETIRE

| 系统 | 行数 | 伞 | 生产依赖者 | 最后改动 |
|---|---|---|---|---|
| `subagent.subagent-codex` | 1258 | main | — | 2026-11-07 |
| `subagent.subagent-acp` | 896 | main | — | 2026-11-07 |
| `lsp.lsp-stdio` | 342 | main | — | 2026-10-19 |
| `lsp.lsp` | 165 | main | — | 2026-10-19 |
| `lsp.tool-lsp` | 164 | main | — | 2026-10-19 |

合计 5 个 / 2825 行

## 2. 建议

- **lsp/*（3 个 / 671 行）**：若确定不做 LSP，可整组删除；
- **subagent-acp / subagent-codex（2 个 / 2,154 行）**：是可选后端。删掉意味着
  ACP 与 Codex 两条子代理路径彻底退出；建议保留到有明确替代或确定不做。

## 3. 不做什么

- 不在删除批次里顺手改行为：一个提交只做删除 + 重生成 + 计数下调。
