# RETIRE 删除候选（2026-11-07）

> 由 [`../tools/retire-report.py`](../tools/retire-report.py) 生成，可复跑：
> `python3 tools/retire-report.py --markdown`。四桶真源是
> [`../tools/lisp-ification-buckets.sexp`](../tools/lisp-ification-buckets.sexp)；
> 本文只把当前 RETIRE 系统按删除候选分组，列出行数、伞归属、生产依赖者与
> 最后改动日期。冻结与分类理由见
> [`lisp-ification-inventory.md`](lisp-ification-inventory.md) §3.3。
>
> **2026-11-07 已执行第一批**：未接线 3 系统（421 行）与插件市场 7 系统
> （3,276 行）已删除；下面的清单是删除后的剩余候选。

## 0. 一句话

剩余 **30 个系统 / 14,604 行**。除组内依赖外，**没有任何 KEEP/WRAP 生产系统
依赖它们**（`check-lisp-ification-buckets.py` 持续强制），所以删除一组不影响
已迁移的主链路；差别只在产品取舍和组内先后顺序。

## 1. 怎么读

- **伞**：`main` = `eikonal.harness`，`host` = `eikonal.harness.host`。
- **生产依赖者**：谁 `:depends-on` 它。只有组内系统会出现；跨组依赖是删除
  顺序的信号。
- **最后改动**：该目录最后一次提交的日期。`2026-11-07` 的是 V4 生命周期迁移
  机械改到的。
- 删除一组时，必须同时重生成两个伞、`plugins-inventory`、四桶清单，并下调
  `:SYSTEMS` / `:RETIRE-LOC`；步骤见 inventory §5。

## 2. 剩余分组


## experimental（17 个 / 9279 行）

> 上游旁路功能，eikonal 不装挂

| 系统 | 行数 | 伞 | 生产依赖者 | 最后改动 |
|---|---|---|---|---|
| `experimental.claude-code-mods` | 3705 | main | — | 2026-10-25 |
| `experimental.worktree` | 890 | main | — | 2026-10-30 |
| `experimental.hooks-claude-code` | 685 | main | — | 2026-10-25 |
| `experimental.hook-protocol` | 625 | main | experimental.hooks-claude-code, experimental.hooks-codex | 2026-10-25 |
| `experimental.agent-team` | 613 | main | — | 2026-10-25 |
| `experimental.hooks-codex` | 595 | main | — | 2026-10-25 |
| `experimental.tool-ralph` | 374 | main | — | 2026-10-25 |
| `experimental.webhook-github` | 323 | main | — | 2026-10-25 |
| `experimental.webhook` | 301 | main | — | 2026-10-25 |
| `experimental.speech-to-text` | 255 | host | experimental.api-speech-to-text, experimental.speech-to-text-sensevoice | 2026-10-25 |
| `experimental.tool-worktree` | 187 | main | — | 2026-11-07 |
| `experimental.translator` | 179 | main | — | 2026-10-25 |
| `experimental.speech-to-text-sensevoice` | 131 | host | — | 2026-10-25 |
| `experimental.api-speech-to-text` | 112 | host | — | 2026-10-25 |
| `experimental.ptc-runtime-python` | 111 | main | — | 2026-10-19 |
| `experimental.browser-use-runtime` | 105 | main | — | 2026-10-25 |
| `experimental.client-ui-cot-translation` | 88 | host | — | 2026-10-25 |

## external-clients（6 个 / 1371 行）

> 进程外宿主；eikonal 同进程直连

| 系统 | 行数 | 伞 | 生产依赖者 | 最后改动 |
|---|---|---|---|---|
| `boot.minimal-driver` | 605 | host | — | 2026-11-07 |
| `apps.cli` | 215 | host | — | 2026-10-25 |
| `api.remote-access` | 181 | host | — | 2026-10-25 |
| `api.job-controller` | 146 | host | — | 2026-10-25 |
| `acp.acp` | 132 | main | — | 2026-10-19 |
| `api.account-controller` | 92 | host | — | 2026-10-25 |

## other（7 个 / 3954 行）

> 其余 RETIRE

| 系统 | 行数 | 伞 | 生产依赖者 | 最后改动 |
|---|---|---|---|---|
| `subagent.subagent-codex` | 1258 | main | — | 2026-11-07 |
| `llm.llm-deepseek-account` | 964 | main | — | 2026-10-31 |
| `subagent.subagent-acp` | 896 | main | — | 2026-11-07 |
| `lsp.lsp-stdio` | 342 | main | — | 2026-10-19 |
| `lsp.lsp` | 165 | main | — | 2026-10-19 |
| `skill.skill-badge` | 165 | main | — | 2026-11-07 |
| `lsp.tool-lsp` | 164 | main | — | 2026-10-19 |

合计 30 个 / 14604 行

## 3. 建议的批次顺序

1. **external-clients（6 个 / 1,371 行）**：`api/*`、`apps.cli`、`acp.acp`、
   `boot.minimal-driver` 都是进程外宿主；eikonal 在同进程里直连。整组无跨组
   依赖，删完 host 伞只剩 10 个系统左右。`boot.minimal-driver` 最近被 V4 改过，
   删除时一并回退它的机械迁移。
2. **experimental（17 个 / 9,279 行）**：收益最大，但属于产品取舍——上游旁路
   功能的移植是否还要留作参考。若删，整组删（`hook-protocol` /
   `speech-to-text` 的组内依赖都在组内）。
3. **other（7 个 / 3,954 行）**：不建议整组删。`subagent-codex` / `subagent-acp`
   是可选后端，`lsp/*` 是未来功能面；可先删已确认无用的 `skill-badge`
   （树里 `disabled: true`）与 `llm-deepseek-account`（无消费者）。

## 4. 不做什么

- 不因为「行数多」就删：`experimental.claude-code-mods` 3,705 行仍是可读的
  上游对照，删除只应由「不再需要这个功能面」触发。
- 不在删除批次里顺手改行为：一个提交只做删除 + 重生成 + 计数下调。
