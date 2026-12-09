# 定义宏的展开期检查（P8.5）

> 2026-12-09。规则：每个 `define-*` 定义宏要么在**宏展开期**拒绝非法定义，并配一条
> `macroexpand-1` 负例；要么在本表登记为“无拒绝面”的例外（生成器/测试 DSL）。
> 非法定义应在加载/编译期失败，而不是运行期才发现。

## 1. 清单

| 宏 | 定义处 | 展开期检查 | 负例 |
|---|---|---|---|
| `define-harness-error` | `native/llm/src/error.lisp` | 必须有 `:code` 或 `:abstract/:no-outcome/:dynamic-code`，且互斥；`:message` 不能单独出现 | `native/llm/tests/error.lisp` |
| `define-subagent-failure` | `native/subagent/src/errors.lisp` | 经 `define-harness-error`；缺 code 即失败 | `native/subagent/tests/suite.lisp` |
| `define-event` | `native/session/src/event.lisp` | 事件名/`:type`/参数形状 | `native/session/tests/event.lisp` |
| `define-service` | `native/service/src/service.lisp` | 依赖/`:mixins`/槽位形状 | `native/service/tests/suite.lisp` |
| `define-hosted-service` | `native/host/src/loader.lisp` | 规则名、宿主类、`(:host :config)` 形状 | `native/host/tests/loader.lisp` |
| `define-tool` | `native/tools/src/tool.lisp` | 参数/描述符/展开谓词形状 | `native/tools/tests/tools.lisp` |
| `define-closed-set` | `util/closed-set/src/closed-set.lisp` | 成员必须是非空字面量列表 | `util/closed-set/tests/suite.lisp` |
| `define-closed-dispatch` | 同上 | 成员与 clause 双向穷尽；越界报 `closed-set-error` | `util/closed-set/tests/suite.lisp` 及各系统负例 |
| `define-execution-access` | `native/tools/src/execution.lisp` | NAME/SLOT/KEY 必须是符号 | `native/tools/tests/suite.lisp` |
| `define-test-runner` | `util/test-support/src/support.lisp` | NAME/SUITE 是符号，LABEL 是字符串 | `util/test-support/tests/suite.lisp` |
| `define-context-provider` | `api/src/context-index.lisp` | NAME 是关键字或符号 | `api/tests/context-suite.lisp` |
| `define-context-provider`（api 转发） | `api/src/index.lisp` | 转发给上一条，展开期同样失败 | 同上 |
| `define-scenario` | `test-support/scenario/src/scenario.lisp` | ID 是符号；其余字段由 `register-scenario` 校验 | 测试 DSL：无独立负例套件（文档化例外） |

## 2. 例外与边界

- **`define-scenario`** 是纯测试 DSL，注册在 `test-support/scenario` 的进程内表里；
  它的错误由 `register-scenario` 在运行期报出，宏只检查 ID 是符号。没有为测试 DSL
  造独立负例套件。
- **`define-execution-access`** 是内部 accessor 生成器，不做槽位存在性检查（槽位是
  `defclass` 的事）；它只拒绝非符号的 NAME/SLOT/KEY，避免生成读不懂的函数名。
- **api 的转发宏**不重复实现检查：`macroexpand-1` 只展开一层，所以负例直接测
  `native.context-provider` 的宏；转发层的行为由同一条测试间接覆盖。

## 3. 维护规则

- 新增定义宏：先在宏体里写展开期 `error`（或委托给已有检查的宏），再在本表加一行
  和一条 `macroexpand-1` 负例；没有检查面的登记为例外并写原因。
- 负例断言 `error`，不绑具体消息文本；消息可以改，拒绝行为不能丢。
