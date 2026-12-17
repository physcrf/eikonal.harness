# 定义宏的展开期检查（P8.5）

> 2026-12-09。规则：每个 `define-*` 定义宏要么在**宏展开期**拒绝非法定义，并配一条
> `macroexpand-1` 负例；要么在本表登记为“无拒绝面”的例外（生成器/测试 DSL）。
> 非法定义应在加载/编译期失败，而不是运行期才发现。

## 1. 清单

| 宏 | 定义处 | 展开期检查 |
|---|---|---|
| `define-harness-error` | `native/llm/src/error.lisp` | 必须有 `:code` 或 `:abstract/:no-outcome/:dynamic-code` 且互斥；`:message` 不能单独出现 |
| `define-subagent-failure` | `native/subagent/src/errors.lisp` | 经 `define-harness-error`；缺 code 即失败 |
| `define-event` | `native/session/src/event.lisp` | 事件名/`:type`/参数形状 |
| `define-service` | `native/service/src/service.lisp` | 依赖/`:mixins`/槽位形状 |
| `define-hosted-service` | `native/host/src/loader.lisp` | 规则名、宿主类、`(:host :config)` 形状 |
| `define-tool` | `native/tools/src/tool.lisp` | 参数/描述符/展开谓词形状 |
| `define-closed-set` / `define-closed-dispatch` | `util/closed-set/src/closed-set.lisp` | 成员非空字面量列表；成员与 clause 双向穷尽；越界报 `closed-set-error` |
| `define-execution-access` | `native/tools/src/execution.lisp` | NAME/SLOT/KEY 必须是符号 |
| `define-test-runner` | `util/test-support/src/support.lisp` | NAME/SUITE 是符号，LABEL 是字符串 |
| `define-context-provider`（含 api 转发） | `api/src/context-index.lisp`、`api/src/index.lisp` | NAME 是关键字或符号；转发宏不重复实现检查 |
| `define-scenario` | `test-support/scenario/src/scenario.lisp` | ID 是符号；其余字段由 `register-scenario` 校验（测试 DSL，文档化例外） |

负例在各自系统的 `tests/`（如 `native/llm/tests/error.lisp`、`native/service/tests/suite.lisp`、
`native/host/tests/loader.lisp`、`native/tools/tests/tools.lisp`、
`util/closed-set/tests/suite.lisp`）。

## 2. 例外与边界

- **`define-scenario`** 是纯测试 DSL；错误由 `register-scenario` 运行期报出，宏只检查
  ID 是符号。
- **`define-execution-access`** 不做槽位存在性检查（槽位是 `defclass` 的事），只拒绝
  非符号的 NAME/SLOT/KEY。
- **api 转发宏**不重复实现检查；`macroexpand-1` 只展开一层，负例直接测
  `native.context-provider` 的宏。

## 3. 维护规则

新增定义宏：先在宏体里写展开期 `error`（或委托给已有检查的宏），再在本表加一行和一条
`macroexpand-1` 负例；没有检查面的登记为例外并写原因。负例断言 `error`，不绑具体消息
文本；消息可以改，拒绝行为不能丢。
