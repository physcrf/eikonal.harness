# 失败与结果：condition / tool-result / outcome 三层

> 状态：2026-11-06 建立；2026-12-04 复核 code 表；2026-12-21 修正关键字 code 归属与
> capabilities 说明；2026-12-30 标注 code 计数为历史快照。把「仓内给 condition + restarts，
> 跨界给 outcome」写成一张投影表，避免长出第三套错误语义。相关：
> [`condition-protocol.md`](condition-protocol.md)（写法规则）、
> [`platform-contract.md`](platform-contract.md)（跨仓词汇）、
> [`error-projection.md`](error-projection.md)（家族入口白名单）。

## 0. 一句话

三层各管一段：**image 内**抛 condition（带 code、带 restart），**一次工具调用**落
`tool-result`（带 status），**跨仓/跨界**吐 outcome plist。三层之间只有一条投影路径，
其余写法一律视为第三套语义。

## 1. 现状

- 基类 `harness.error`（`native/llm/src/error.lisp`）带 `code`（机器路由）、`message`
  （人读）、`cause`（原始条件）三个槽。规则：route on CODE, never by parsing MESSAGE。
  `%error-info`（`native/tools/src/index.lisp`）把任意 `harness.error` 变成
  `(:name <类名小写> :code <code>)`；`name` 是字符串，因为它要进 JSON。
- code 不是散落的字符串：`define-harness-error` 的注册表加 `:default-initargs` 里的
  字面量，2026-12-04 实测去重后 **110 个唯一字符串 code**（`FS_*`、`GOAL_*`、`WEB_*`、`SESSION_*`
  等族）。该数字是 2026-12-04 的盘点快照，原盘点口径未入库，2026-12-30 未按同一口径复现，
  待复核。生产代码有 **12 个 `restart-case` 形式、27 个 clause / 22 条唯一 restart**；
  `tool-call-failed`、`compaction-failed`、`entry-mount-failed` 等用 `signal` 而不是
  `error` 抛出，正是为了让 restart 可见。

## 2. 三层

**condition**（`harness.error` 子类，任何失败点产生，image 内 `handler-case`/调试器
消费）；**tool-result**（结构体，工具执行器产生，agent loop/present/durable log 消费）；
**outcome**（plist，边界 codec 产生，跨仓 eikonal 与外部客户端消费）。wire 形状是第四种
**表示**但不是第四层：它由 `tool-result-to-plist` 从第二层生成，且必须逐字节保持。

## 3. 规则

| # | 规则 | 违反的样子 |
|---|---|---|
| R1 | 失败类一律继承 `harness.error`，用 `:default-initargs :code` 声明 code；code 是 `SCREAMING_SNAKE` | 新写 `(error "something failed")` |
| R2 | wire 的 `:name` 就是类名小写——**改类名等于改协议** | 为日志好看重命名 `fs-not-found-error` |
| R3 | 跨界只认 `code`；`message` 是给人看的，改文案不算改协议 | 调用方 `search "not found"` |
| R4 | 需要人/agent **当场选**的用 restart；需要**跨回合存活**的用 policy（`llm-retry`） | 把 durable retry 写成 restart |
| R5 | `status` 只在 `tool-result` 上判定一次（`is-error` + 取消信号） | 三个模块各自用 `handler-case` 猜失败 |
| R6 | restart 名只在 image 内有效，**不跨界**；跨界用 recovery 名（§5 右列） | 把 `retry-tool-call` 写进 JSON |

## 4. condition → code 投影

2026-12-04 表盘点为 110 个 code（原盘点口径未入库，2026-12-30 未按同一口径复现，待复核），
不逐条列（真源是代码里的 `define-constant`/`defparameter` 与 `:default-initargs`）。
需要记住的是**族**：

| 族 | 代表 | 兜底 |
|---|---|---|
| 工具面 | `UNKNOWN_TOOL`、`INVALID_ARGS`、`INVALID_TOOL_OUTPUT`、`CODE_RUN_FAILED`、`TOOL_RETRY_EXHAUSTED`、`TOOL_RECOVERY_ABORTED` | `UNKNOWN` |
| 取消 | `ABORTED`、`ABORTED_BEFORE_DISPATCH`、`FS_ABORTED`、`WEB_ABORTED`、`ASK_ABORTED` | — |
| 文件系统 | `FS_NOT_FOUND`、`FS_NOT_OBSERVED`、`FS_STALE_VERSION`、`FS_SANDBOX_DENIED`、`FS_AMBIGUOUS_EDIT` | `FS_IO_ERROR` |
| 会话 | `SESSION_NOT_FOUND`、`SESSION_NOT_LIVE`、`OPEN_TURN`、`SESSION_ALREADY_EXISTS` | `UNKNOWN` |
| 模型/凭据 | `QUOTA`、`RATE_LIMIT`、`CONTEXT_WINDOW_EXCEEDED`、`EMPTY_RESPONSE`、`INVALID_CREDENTIAL`、`IMAGE_OFFLOAD_REQUIRED` | `UNKNOWN` |
| Web | `WEB_INVALID_URL`、`WEB_BLOCKED_URL`、`WEB_PROVIDER_UNAVAILABLE`、`WEB_FETCH_TOO_LARGE` | `WEB_PROVIDER_ERROR` |

`UNKNOWN` 是唯一允许的兜底；**不要**为兜底新造 `GENERIC_ERROR` 之类的同义词。

## 5. restart → recovery 投影（完整覆盖表）

recovery 名是跨仓词汇（`platform-contract.md` 的 `:recoveries`），一张表钉死。
“生产 handler”与测试证据见 [`recovery-policies.md`](recovery-policies.md)；没有
handler 时按 fallback 收尾，**不自动重试**。覆盖口径：22 条唯一 restart / 27 个
clause / 12 个 `restart-case` 形式。

| restart（image 内） | recovery | 无 handler 时 fallback |
|---|---|---|
| `retry-tool-call` | `:retry` | canonical `isError` tool-result；预算耗尽时 `TOOL_RETRY_EXHAUSTED` |
| `continue-tool-call` | `:use-value` | 失败结果，但保留 handler 给的值 |
| `abort-tool-call` | `:cancel` | `TOOL_RECOVERY_ABORTED` tool-result |
| `request-approval` | `:allow-once` | 按 `:rejected`/`:cancelled`/`:unavailable` 收尾 |
| `retry-approval` | `:retry-approval` | 最后一次 outcome，不再问 |
| `deny-approval` | `:deny` | 按拒绝收尾 |
| `retry-compaction` | `:retry` | 重抛原 cause |
| `skip-compaction` | `:cancel` | 本次不压缩，继续原历史 |
| `retry-checkpoint` | `:retry` | 重抛原 cause |
| `skip-checkpoint` | `:cancel` | 本次 checkpoint 未完成，继续 |
| `retry-service` | `:retry` | service 启动失败重抛；loader entry 记 `:failed`（含 typed `entry-error`），兄弟继续 |
| `skip-service` | `:skip` | service 保持 inactive；loader entry `:disabled` |
| `abort-start` | `:cancel` | service 回滚已启动项后重抛；loader 重抛 entry failure |
| `retry-append` | `:retry` | 先回滚部分写入，再重抛 typed append 失败 |
| `abort-append` | `:cancel` | `jsonl-append-aborted-error`（携带 classified cause），不提交字节 |
| `retry-model-request` | `:retry` | terminal `:finish` error chunk |
| `use-fallback-chunks` | `:use-value` | 同上 |
| `continue-turn` | `:continue` | 回合按 exhausted budget 收尾（`:kind :budget`） |
| `retry-transport-request` | `:retry` | 继续上抛 typed transport failure，由 `native.llm` 投影成 terminal `:finish` |
| `use-transport-fallback` | `:use-value` | 同上 |
| `retry-retention` | `:retry` | 记 warning 并保留 inline content（结果不失败） |
| `use-inline-content` | `:use-value` | 同上 |

生产 handler 要点：`retry-tool-call` 默认只重试 `:retryable` 工具（预算
`*max-tool-retry-attempts*`）；`retry-compaction` / `retry-checkpoint` 自动重试一次；
`retry-approval` 只在 eikonal 侧通道 `:unavailable` 时重问；其余 restart 由宿主/composition
显式使用。**词表以 eikonal 已实现的那套为准**：`:retry` / `:continue` / `:cancel` /
`:allow-once` / `:overwrite` / `:save-as`。所以“放弃”在 harness 侧也叫 `:cancel`，
不叫 `:abort`。
新增 restart 必须同时加本表一行；跨仓词表靠人工核对。

## 6. outcome 形状

```lisp
(:status :ok | :failed | :cancelled
 :value ...            ; 仅 :ok
 :code "…"             ; 仅 :failed / :cancelled
 :message "…"
 :recoveries ((:name :retry :label "…") …)
 :undo-group t | nil)  ; eikonal 侧填，harness 侧恒 nil
```

它**不替换** wire：`tool-result-to-plist` 继续吐上游形状（`:content` / `:is-error` /
`:error`），outcome 由另一个 codec `tool-outcome` 生成，两者同源、各自有测试。
`TOOL-OUTCOME` 的结果在 `tools/result` 观察者之后以 `tools/outcome` 再派发一次。
工具面的生成物快照是 [`capabilities.sexp`](capabilities.sexp)（名字 / safety /
approval / 参数 schema），它不承载 outcome 形状。`status` 的判定顺序（R5）：取消
信号 > `is-error` > `:ok`；取消优先，因为“已取消但工具其实成功了”在上游是个显式的
坑（`tool-aborted-result`）。

## 7. 判据

- 每个 `harness.error` 子类要么有 code，要么在类定义处显式写 `:no-outcome`；两者都
  没有 = 红（评审项）。运行时面由 `define-harness-error` 的注册表覆盖：宏定义的类
  必须带 `:code` 或 `:abstract`/`:no-outcome`/`:dynamic-code`；`goal` 套件遍历
  `goal-error` 子类断言每个类都注册且 code 是 SCREAMING_SNAKE。
- 生产代码里没有裸字符串 code 出现在 `defparameter` / `:default-initargs` 之外。
- restart 条目 ≥ 5，且代码里的名字集合与 §5 表逐项一致（人工核对）；当前 22 条唯一
  restart / 12 个 `restart-case` 形式。新增 restart 必须同时加 §5 一行。
- 每个新增 code 同时加：声明、§4 的族归属、一条测试。

## 8. 两套关键字 code 的归属（D3.4）

`native/commands`（plan-mode）与 `native/jobs`（jobs-local）的条件类把 `:code`
声明成关键字（`:plan-mode-config-string`、`:unknown-job`）。结论是**保留现状，并写明
语义**：它们是**内部投影**，只给同一进程内的调用方路由，不进入 `tool-result` 的 wire
`error.code`，也不被模型或 eikonal 读取；它们已经是条件类型上的槽；真正跨界的失败仍
在工具边界被 `%error-info` 投影成稳定字符串 code（`TOOL_JOBS_INVALID_JOB_ID` 等）。
新增同类 code：可能到达模型或跨仓的必须用 `harness.error` 的字符串 code；只服务本进程
`case`/`handler-case` 的关键字 code 允许，并在声明处写 “internal projection”。§4 的
家族表不增加“plan-mode/jobs”两行。

## 9. 不做什么

不给 code 分级（error/warning）；不把 `message` 纳入协议；不在已稳定的能力模块里改
condition（`fs` / `web` / `llm` 的 code 已经对，只加投影）；不做 `handler-case` 大
清理（绝大多数是合法的边界捕获，只动“用字符串代替 condition”的那部分）。
