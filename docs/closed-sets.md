# 封闭集：盘点与转换（P8.2）

> 2026-12-09；2026-12-21 修正路径；2026-12-30 重算 §3 计数。策略来自已归档的 RH3 优先级文档：先盘点 `ecase` / 关键字 `case` /
> `member` 的稳定词汇表，标成**封闭**或**开放**；真正封闭的转成 `define-closed-set` +
> `define-closed-dispatch`（新增成员不补 clause 即编译失败，越界值在边界报错），开放的
> 写一句 opt-out 理由。不追求“全部转换”。

工具：[`util/closed-set`](../util/closed-set/src/closed-set.lisp)。转换标准：成员由本
模块拥有、没有 fallback 语义、调用方在边界检查过值。

## 1. 已转换（有负向测试）

| 词汇表 | 位置 | 成员 |
|---|---|---|
| plan step kinds | `native/workflow/src/ptc-plan.lisp` | `:agent :parallel :pipeline :phase :log` |
| text / item / omission retainer kinds | `util/output-retention/src/output-retention.lisp` | `:head :tail :head-tail` / `:head` / `:none :exact :unknown` |
| workflow run status | `native/tool-bundle/src/tool-workflow-index.lisp` | `:completed :cancelled :error` |
| scheduled result forms | `native/tools/src/scheduler.lisp` | `:plist :typed` |
| YAML chomp hints | `native/skill/src/skill-filesystem-yaml.lisp` | `:strip :clip :keep` |
| skill resource base kinds | `native/skill/src/index.lisp`、`native/tool-bundle/src/tool-skill-index.lisp` | `:directory :url :opaque` |
| settings write modes | `native/settings/src/index.lisp` | `:merge :replace :mutate` |
| driver required keys | `boot/standard-driver/src/deployment.lisp`、`boot/minimal/src/config.lisp` | `:provider :model :api-key-env` |
| debug policy actions | `util/output-retention/src/debug-index.lisp` | `:invoke-debugger :delegate` |
| Zstandard scan/decoder reasons | `native/session-persistence-jsonl/src/errors.lisp` | 两组错误分类 |

每个已转换词汇表都有 `*-are-closed` 负向测试（各系统 `tests/`）；新增成员不补 clause
时宏展开失败。

## 2. 开放词汇表（opt-out）

| 位置 | 词汇表 | 判断 |
|---|---|---|
| `native/subagent/src/continuation.lisp` | continuation key | **开放**：后续 provider 可加新 key |
| `native/session-query/src/filters.lisp` | filter value | **开放**：查询语言由调用方扩展 |
| `test-support/scenario/src/scenario.lisp` | scenario 语法 | **开放**：仅测试 DSL |

## 3. 关键字 `case`、`member` 与维护

2026-12-30 按 `tools/stats.py` 的生产 `.lisp` 口径（排除 `tests/` 与 `tools/` 等）重扫：
关键字 `case` 形式 134 处（只计至少含一个关键字 clause 的 `case` 形式），`member`
调用形式 615 处。多数关键字 `case` 是开放分派（协议版本、provider 扩展点、测试夹具），
保留 `t` fallback 是有意的；`member` 是成员/包含查询，不是分派，只有“值来自 wire、
成员由本模块拥有”时才需要 `define-closed-set` 的 predicate 做边界校验。新增封闭词汇表
时先加 `define-closed-set`，再把 `ecase` 换成 `define-closed-dispatch`，并在同一套件
加“缺 clause 即 macroexpand 报错”的负例。

## 4. 与 RH3.3 的关系

`handler-case` 的 `ecase` 不在此列：失败路径分类由
[`condition-protocol.md`](condition-protocol.md) 与
[`handler-case-inventory.md`](handler-case-inventory.md) 管理，不引入 dispatcher。
