# 封闭集：盘点与转换（P8.2）

> 2026-12-09。策略来自 [`lispification-priority.md`](lispification-priority.md) §7 P8.2：
> 先盘点 `ecase` / 关键字 `case` / `member` 的稳定词汇表，标成**封闭**或**开放**；
> 真正封闭的转成 `define-closed-set` + `define-closed-dispatch`（新增成员不补 clause
> 即编译失败，越界值在边界报错），开放的写一句 opt-out 理由。不追求“全部转换”。

工具：[`util/closed-set`](../util/closed-set/src/closed-set.lisp)。每次转换的标准是三件事：
成员由本模块拥有、没有 fallback 语义、调用方在边界检查过值。

## 1. 已转换（有负向测试）

| 词汇表 | 位置 | 成员 | 负向测试 |
|---|---|---|---|
| plan step kinds | `native/workflow/src/ptc-plan.lisp` | `:agent :parallel :pipeline :phase :log` | `workflow/tests`：`the-plan-step-kinds-are-closed` |
| text retainer kinds | `util/output-retention/src/output-retention.lisp` | `:head :tail :head-tail` | `output-retention/tests`：`the-text-retainer-kinds-are-closed` |
| item retainer kinds | 同上 | `:head`（v1 唯一策略） | 随上述 dispatcher 的编译期检查 |
| omission kinds | 同上 | `:none :exact :unknown` | 随上述 dispatcher 的编译期检查 |
| workflow run status | `native/tool-bundle/src/tool-workflow-index.lisp` | `:completed :cancelled :error` | `tool-workflow/tests`：`the-workflow-run-statuses-are-closed` |
| scheduled result forms | `native/tools/src/scheduler.lisp` | `:plist :typed` | `tools/tests`：`the-scheduled-result-forms-are-closed` |
| YAML chomp hints | `native/skill/src/skill-filesystem-yaml.lisp` | `:strip :clip :keep` | `skill/tests`：`the-yaml-chomp-hints-are-closed` |
| skill resource base kinds | `native/skill/src/index.lisp`、`tool-skill-index.lisp` | `:directory :url :opaque` | `skill/tests`：`the-skill-resource-base-kinds-are-closed` |
| settings write modes | `native/settings/src/index.lisp` | `:merge :replace :mutate` | `settings/tests`：`the-setting-write-modes-are-closed` |
| driver required keys | `boot/standard-driver/src/deployment.lisp` | `:provider :model :api-key-env` | `standard-driver/tests`：`the-driver-required-keys-are-closed` |
| minimal driver required keys | `boot/minimal/src/config.lisp` | `:provider :model :api-key-env` | `minimal/tests`：`the-minimal-required-keys-are-closed` |
| debug policy actions | `util/output-retention/src/debug-index.lisp` | `:invoke-debugger :delegate` | `output-retention/tests`：`the-debug-policy-actions-are-closed` |
| Zstandard scan/decoder reasons | `native/session-persistence-jsonl/src/errors.lisp` | 两组错误分类 | `session-persistence-jsonl/tests`：`the-zstd-reason-sets-are-closed` |

## 2. 开放词汇表（opt-out）

| 位置 | 词汇表 | 判断 | 说明 |
|---|---|---|---|
| `native/subagent/src/continuation.lisp` | continuation key | **开放**（opt-out） | 后续 provider 可加新 key；fallback 是有意的 |
| `native/session-query/src/filters.lisp` | filter value | **开放**（opt-out） | 查询语言由调用方扩展 |
| `test-support/scenario/src/scenario.lisp` | scenario 语法 | **开放**（opt-out） | 仅测试 DSL，成员随用例增长 |

## 3. 关键字 `case` 与 `member`

- 关键字 `case`（134 处）多数是**开放**的分派（协议版本、provider 扩展点、测试夹具），
  保留 `t` fallback 是有意的；本期不为它们造 dispatcher。
- `member`（约 578 处）是成员/包含查询，不是分派；只有“值来自 wire、成员由本模块拥有”
  时才需要 `define-closed-set` 的 predicate 做边界校验。
- 维护规则：新增一个封闭词汇表时，先加 `define-closed-set`，再把 `ecase` 换成
  `define-closed-dispatch`，并在同一测试套件加一条“缺 clause 即 macroexpand 报错”的
  负向测试；开放词汇表不登记在这里，除非它出现在 §2 的盘点里。

## 4. 与 RH3.3 的关系

`handler-case` 的 `ecase` 不在此列：失败路径的分类由 [`condition-protocol.md`](condition-protocol.md)
与 `docs/handler-case-inventory.md` 管理，不引入 dispatcher。
