# 错误投影表：条件家族 → code → 出口

> 状态：decided（2026-11-16）。机器真源 `tools/error-projection.sexp` 与检查脚本均已删除（静态门禁已撤销）；§1 表是唯一人工真源。三层错误语义见
> [`condition-outcome.md`](condition-outcome.md)。

## 0. 一句话

**不是所有带 code 的条件都该继承 `harness.error`。** `harness.error` 只承诺
`tool-result` 的 `:error` 投影；其余家族在自己的层里带 code，跨界时不冒充
`harness.error`，否则会多出一个上游从未写过的 `:info` 成员。

## 1. 家族表

| 家族根 | 直接父类 | `%ERROR-INFO` | 出口 | 为什么 |
| --- | --- | --- | --- | --- |
| `harness.error` | `error` | **有** | `tool-result` 的 `:error` / 跨仓 outcome | 统一 code + cause；`%error-info` 只认这一根 |
| `tools-error` | `error` | 无 | `tool-result`（无 `:info`） | 上游是裸 `Error`；继承会凭空长出 `:info` |
| `settings-error` | `error` | 无 | image 内配置拒绝 | 配置错误在 image 内路由 |
| `defconfig-error` | `error` | 无 | 定义期（macroexpansion） | 宏展开的编程错误，不进入运行时 outcome |
| `plan-mode-error` | `error` | 无 | `tool-result`（无 `:info`） | 关键字 code 家族；拒绝由工具层渲染 |
| `repeat-tool-reminder-error` | `error` | 无 | `tool-result`（无 `:info`） | 守卫插件的配置/跟踪拒绝 |
| `jobs-local-error` / `job-registry-error` | `error` | 无 | `tool-result`（无 `:info`） | job 注册表的拒绝 |

“无 `:info`”不等于没有 code：每个具体条件仍有稳定的 `:code`（或 `:no-outcome`），
调用方在 image 内用 `handler-case` / `typep` 路由。跨到 `tool-result` 时消息由工具层
通用渲染负责，不要把 `:info` 的形状补上去。

## 2. 规则

1. **新增家族先改表**：在 §1 加一行，写明根、是否有 `:info`、出口，再写条件。
2. **具体条件必须有 code**：`:code`、`:no-outcome`，或构造器里的 `:code`；抽象基类
   可以没有，但子类必须有。
3. **不要为了统一而改根**：把其它家族挂到 `harness.error` 下会改变 `%error-info`
   输出，进而改变 durable `tool-result`；要改先改表的 INFO 列和 wire 快照，再改根。
4. **`no-outcome` 只给确实不该投影的条件**（定义错误、编程错误、内部不可能路径）。
5. `define-harness-error` 的新类按 `:code` / `:no-outcome` 核对；本表管跨家族投影边界。

## 3. 怎么查与分工

没有脚本。新增或改动错误家族时按 §1 表逐列核对：根没漂移、`INFO` 与根一致、具体条件
有 `:code` 或 `:no-outcome`。[`condition-outcome.md`](condition-outcome.md) 管 image 内
condition → 一次工具调用 → 跨仓 outcome 的三层路径；本文管哪些家族允许带 `:info`。
两张表都不新增第四种错误形状；新增条件时先问“它属于哪一行”，再问“它要不要 `:info`”。
