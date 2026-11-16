# 错误投影表：条件家族 → code → 出口

> 状态：decided（2026-11-16）。回答 `docs/lispification-status.md` §10.3 的第二件
> 局部债：`core/tools` 的 `tools-error` 与 `plan-mode` / `guard` / `jobs` 的关键字
> code 家族是**协议决策**，不是漏迁移。
> 机器真源：[`../tools/error-projection.sexp`](../tools/error-projection.sexp)；
> 检查：[`../tools/check-error-projection.py`](../tools/check-error-projection.py)。
> 三层错误语义见 [`condition-outcome.md`](condition-outcome.md)。

## 0. 一句话

**不是所有带 code 的条件都该继承 `harness.error`。** `harness.error` 只承诺
`tool-result` 的 `:error` 投影；其余家族在自己的层里带 code，跨界时不冒充
`harness.error`，否则会多出一个上游从未写过的 `:info` 成员。

## 1. 家族表

| 家族根 | 直接父类 | `%ERROR-INFO` | 出口 | 为什么 |
| --- | --- | --- | --- | --- |
| `harness.error` | `error` | **有** | `tool-result` 的 `:error` / 跨仓 outcome | 统一 code + cause；`%error-info` 只认这一根 |
| `tools-error` | `error` | 无 | `tool-result`（无 `:info`） | 上游是裸 `Error`；继承 `harness.error` 会凭空长出 `:info`（见 `core/tools/src/errors.lisp` 文件头） |
| `settings-error` | `error` | 无 | image 内配置拒绝 | 配置错误在 image 内路由，不跨工具结果 |
| `defconfig-error` | `error` | 无 | 定义期（macroexpansion） | 宏展开的编程错误，不进入运行时 outcome |
| `plan-mode-error` | `error` | 无 | `tool-result`（无 `:info`） | 关键字 code 家族；`exit_plan_mode` 的拒绝由工具层渲染 |
| `repeat-tool-reminder-error` | `error` | 无 | `tool-result`（无 `:info`） | 守卫插件的配置/跟踪拒绝 |
| `jobs-local-error` | `error` | 无 | `tool-result`（无 `:info`） | 本地 job 注册表的拒绝 |
| `job-registry-error` | `error` | 无 | `tool-result`（无 `:info`） | job 注册表抽象面的拒绝 |

“无 `:info`”不是“没有 code”：每个具体条件仍有稳定的 `:code`（或
`:no-outcome`），调用方在 image 内用 `handler-case` / `typep` 路由。跨到
`tool-result` 时，消息由工具层的通用渲染负责；不要把 `:info` 的形状补上去。

## 2. 规则

1. **新增家族先改表**：`tools/error-projection.sexp` 加一行，写明根、是否有
   `:info`、出口；再写条件。
2. **具体条件必须有 code**：`:code`、`:no-outcome`，或构造器里的 `:code`。
   抽象基类可以没有，但它的子类必须有。
3. **不要为了统一而改根**：把 `tools-error` / `plan-mode-error` / `jobs-*-error`
   挂到 `harness.error` 下会改变 `%error-info` 的输出，进而改变 durable
   `tool-result`。要改就先改表的 `INFO` 列和 wire 快照，再改根。
4. **`no-outcome` 只给确实不该投影的条件**：定义错误、编程错误、内部不可能
   路径；不要用它绕过 code。
5. **`define-harness-error` 的新类**继续由 `check-error-codes.py` 管；本表管的是
   跨家族的投影边界，两者互补。

## 3. 怎么查

```sh
python3 tools/check-error-projection.py
python3 tools/check-error-codes.py --strict
```

`check-error-projection.py` 打印每个家族的根、`INFO`、条件数和缺 code 数；任一
家族根漂移、`INFO` 与根不一致、或具体条件缺 code，退出 1。

## 4. 与 `condition-outcome` 的分工

- [`condition-outcome.md`](condition-outcome.md) 管 **image 内 condition → 一次
  工具调用 → 跨仓 outcome** 的三层投影路径；
- 本文管 **哪些家族允许带 `:info`**，也就是三层路径的入口白名单。

两张表都不新增第四种错误形状；新增条件时先问“它属于哪一行”，再问“它要不要
`:info`”。
