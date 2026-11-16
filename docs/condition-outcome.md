# 失败与结果：condition / tool-result / outcome 三层

> 状态：2026-11-06 建立。对应 roadmap §4.4 切片 6（config/errors）与 §5.2（outcome / recovery），
> 把「仓内给 condition + restarts，跨界给 outcome」写成一张投影表，避免长出第三套错误语义。
> 相关：[`../RESTARTS-AND-TYPED-BOUNDARIES.md`](../RESTARTS-AND-TYPED-BOUNDARIES.md)（先例）、
> [`../docs/platform-contract.md`](platform-contract.md)（跨仓词汇）。
> 家族入口白名单（哪些家族允许带 `:info`）见
> [`error-projection.md`](error-projection.md)。

## 0. 一句话

三层各管一段：**image 内**抛 condition（带 code、带 restart），**一次工具调用**落
`tool-result`（带 status），**跨仓/跨界**吐 outcome plist。三层之间只有一条投影路径，
其余写法一律视为第三套语义。

## 1. 现状（已经对了的部分）

- 基类 `harness.error`（`llm/llm/src/error.lisp:42`）带三个槽：`code`（机器路由）、
  `message`（人读）、`cause`（原始条件）。文档写明「route on CODE, never by parsing MESSAGE」。
- 投影函数 `%error-info`（`core/tools/src/index.lisp:235`）把任意 `harness.error` 变成
  `(:name <类名小写> :code <code>)`，`name` 之所以是字符串，是因为它要进 JSON。
- code 不是散落的字符串：**33 个 `defparameter` + 78 个 `:code` 字面量**（多数在
  `:default-initargs`），实测 **110 个唯一值**（`FS_*` 13 个、`GOAL_*` 16 个、`WEB_*` 13 个、
  `SESSION_*` 10 个…）。
- `handler-case` 635 处生产代码，`restart-case` **3 处（共 6 条 restart）**：5 条在
  `core/tools/src/index.lisp`——审批重试（`retry-approval` / `deny-approval`）与调用重试
  （`retry-tool-call` / `continue-tool-call` / `abort-tool-call`）；1 条在
  `cordis/src/registry.lisp`——`skip-plugin`（插件激活失败时禁用该插件、启动继续）。`tool-call-failed` 与
  `tool-approval-refused` 用 `signal` 而不是 `error` 抛出，正是为了让 restart 可见——
  这个先例要保住。**计数口径：按 restart 条目（clause）计，不按 `restart-case` 形式计**，
  因为一次 `restart-case` 可以给出多个互相独立的恢复选择；形式数只是容器数。

## 2. 三层

| 层 | 形状 | 谁产生 | 谁消费 |
|---|---|---|---|
| **condition** | `harness.error` 子类 | 任何失败点 | image 内的 `handler-case` / 调试器 |
| **tool-result** | 结构体（`core/tools/src/result.lisp`） | 工具执行器 | agent loop、present、durable log |
| **outcome** | plist（roadmap §5.2） | 边界 codec | 跨仓（eikonal）、外部客户端 |

wire 形状是第四种**表示**但不是第四层：它由 `tool-result-to-plist` 从第二层生成，
且必须逐字节保持，因为上游快照对着它。

## 3. 规则

| # | 规则 | 违反的样子 |
|---|---|---|
| R1 | 失败类一律继承 `harness.error`，用 `:default-initargs :code` 声明 code；code 是 `SCREAMING_SNAKE` | 新写 `(error "something failed")`、或拼一个裸字符串 |
| R2 | wire 的 `:name` 就是类名小写——**改类名等于改协议** | 为了让日志好看重命名 `fs-not-found-error` |
| R3 | 跨界只认 `code`；`message` 是给人看的，改文案不算改协议 | 调用方 `search "not found"` |
| R4 | 需要人/agent **当场选**的用 restart；需要**跨回合存活**的用 policy（`llm-retry`） | 把 durable retry 写成 restart，或反之 |
| R5 | `status` 只在 `tool-result` 上判定一次（`is-error` + 取消信号），别处读缓存 | 三个模块各自用 `handler-case` 猜「这算不算失败」 |
| R6 | restart 名只在 image 内有效，**不跨界**；跨界用 recovery 名（下表右列） | 把 `retry-tool-call` 写进 JSON |

## 4. condition → code 投影

已有 110 个 code，不逐条列（真源是代码里的 `defparameter` 与 `:default-initargs`）。
需要记住的是**族**：

| 族 | 代表 | 兜底 |
|---|---|---|
| 工具面 | `UNKNOWN_TOOL`、`INVALID_ARGS`、`INVALID_TOOL_OUTPUT`、`CODE_RUN_FAILED`、`TOOL_RETRY_EXHAUSTED`、`TOOL_RECOVERY_ABORTED` | `UNKNOWN` |
| 取消 | `ABORTED`、`ABORTED_BEFORE_DISPATCH`、`FS_ABORTED`、`WEB_ABORTED`、`ASK_ABORTED` | — |
| 文件系统 | `FS_NOT_FOUND`、`FS_NOT_OBSERVED`、`FS_STALE_VERSION`、`FS_SANDBOX_DENIED`、`FS_AMBIGUOUS_EDIT` | `FS_IO_ERROR` |
| 会话 | `SESSION_NOT_FOUND`、`SESSION_NOT_LIVE`、`OPEN_TURN`、`SESSION_ALREADY_EXISTS` | `UNKNOWN` |
| 模型/凭据 | `QUOTA`、`RATE_LIMIT`、`CONTEXT_WINDOW_EXCEEDED`、`EMPTY_RESPONSE`、`INVALID_CREDENTIAL`、`MODEL_UNSUPPORTED` | `UNKNOWN` |
| Web | `WEB_INVALID_URL`、`WEB_BLOCKED_URL`、`WEB_PROVIDER_UNAVAILABLE`、`WEB_FETCH_TOO_LARGE` | `WEB_PROVIDER_ERROR` |

`UNKNOWN` 是唯一允许的兜底；**不要**为兜底新造 `GENERIC_ERROR` 之类的同义词。

## 5. restart → recovery 投影

recovery 名是跨仓词汇（`platform-contract.md` 的 `:recoveries`），一张表钉死：

| restart（image 内） | recovery（跨界） | 语义 |
|---|---|---|
| `retry-tool-call` | `:retry` | 重跑本次调用（预算内） |
| `continue-tool-call` | `:use-value` | 用给定值当作本次结果 |
| `abort-tool-call` | `:cancel` | 以 `TOOL_RECOVERY_ABORTED` 收尾 |
| `retry-approval` | `:retry-approval` | 重新问一次审批通道 |
| `deny-approval` | `:deny` | 不再问，按拒绝收尾 |
| `skip-plugin` | `:skip` | 禁用激活失败的插件，启动继续（与 eikonal 包加载失败同义） |

**词表以 eikonal 已实现的那套为准**（`code/gui/clim-esa/command-outcome.lisp` 与
`dev/audits/check-restarts.lisp`）：`:retry` / `:cancel` / `:allow-once` / `:overwrite` /
`:save-as`。所以「放弃」在 harness 侧也叫 `:cancel`，不叫 `:abort`——两边不同名，
`check-capability-parity` 从第一天就红。审批的三态同理：`:allow-once`（本次允许）是从
eikonal 侧过来的名字，`retry-approval` / `deny-approval` 只是它在 harness 内的两个 restart
实现。

新增 restart 必须同时加本表一行，否则 `check-capability-parity`（跨仓）无法对齐。
即使是启动期的 image 内 restart 也要有 recovery 名：调用方是 boot/host，它同样要把
「跳过」这件事报给上层的启动报告，只是不经过工具结果那条通道。

## 6. outcome 形状

```lisp
(:status :ok | :failed | :cancelled
 :value ...            ; 仅 :ok
 :code "…"             ; 仅 :failed / :cancelled
 :message "…"
 :recoveries ((:name :retry :label "…") …)
 :undo-group t | nil)  ; eikonal 侧填，harness 侧恒 nil
```

它**不替换** wire：`tool-result-to-plist` 继续吐上游形状（`:content` / `:is-error` / `:error`），
outcome 由另一个 codec `tool-outcome` 生成，两者同源、各自有测试。`TOOL-OUTCOME`
的结果在 `tools/result` 观察者之后以 `tools/outcome` 再派发一次，surface 可直接
按 `:status` / `:code` 路由。roadmap §5.1 的
`capabilities.sexp` 是这两条 codec 的共同词汇表。

`status` 的判定顺序（R5）：取消信号 > `is-error` > `:ok`。取消优先，因为
「已取消但工具其实成功了」在上游是个显式的坑（`tool-aborted-result`）。

## 7. 判据

- 每个 `harness.error` 子类要么有 code，要么在类定义处显式写 `:no-outcome`；
  两者都没有 = 红。静态面由 `check-error-codes.py`（已进阶段守卫）覆盖；
  运行时面由 `define-harness-error` 的注册表覆盖：宏定义的类必须带 `:code`
  或 `:abstract`/`:no-outcome`/`:dynamic-code`（code 在构造期给定），`goal`
  套件遍历 `goal-error` 子类断言每个类都注册且 code 是 SCREAMING_SNAKE。
- 生产代码里没有裸字符串 code 出现在 `defparameter` / `:default-initargs` 之外
  （`grep -rn ':code "'` 的命中必须落在声明处）。
- restart 条目 ≥ 5，且代码里的名字集合与 §5 表逐项一致；`tools/check-restarts.py`
  同时读本文件与源码，多一个（没有 recovery 映射）或少一个都红。当前 6 条 / 3 个
  `restart-case`。新增 restart 必须同时加 §5 一行。
- 每个新增 code 同时加：声明、§4 的族归属、一条测试；三者缺一即视为未完成。

## 8. 不做什么

- 不给 code 分级（error/warning）：现在没有消费者，分级会变成第二套语义。
- 不把 `message` 纳入协议：它会被翻译、会被改文案。
- 不在 KEEP 桶里改 condition：`fs` / `web` / `llm` 的 code 已经对，只加投影，不改抛出点。
- 不做 `handler-case` 大清理：635 处里绝大多数是合法的边界捕获，切片 6 只动
  「用字符串代替 condition」的那部分。
