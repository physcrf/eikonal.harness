# 失败与结果：condition / tool-result / outcome 三层

> 状态：2026-11-06 建立；2026-12-04 复核 code 表。对应 roadmap §4.4 切片 6（config/errors）与 §5.2（outcome / recovery），
> 把「仓内给 condition + restarts，跨界给 outcome」写成一张投影表，避免长出第三套错误语义。
> 相关：[`history/RESTARTS-AND-TYPED-BOUNDARIES.md`](history/2026-12-harness-history.tar.gz)（先例）、
> [`platform-contract.md`](platform-contract.md)（跨仓词汇）。
> 家族入口白名单（哪些家族允许带 `:info`）见
> [`error-projection.md`](error-projection.md)。

## 0. 一句话

三层各管一段：**image 内**抛 condition（带 code、带 restart），**一次工具调用**落
`tool-result`（带 status），**跨仓/跨界**吐 outcome plist。三层之间只有一条投影路径，
其余写法一律视为第三套语义。

## 1. 现状（已经对了的部分）

- 基类 `harness.error`（`native/llm/src/error.lisp:47`）带三个槽：`code`（机器路由）、
  `message`（人读）、`cause`（原始条件）。文档写明「route on CODE, never by parsing MESSAGE」。
- 投影函数 `%error-info`（`native/tools/src/index.lisp:255`）把任意 `harness.error` 变成
  `(:name <类名小写> :code <code>)`，`name` 之所以是字符串，是因为它要进 JSON。
- code 不是散落的字符串：`define-harness-error` 的注册表加 `:default-initargs`
  里的字面量，去重后实测 **110 个唯一字符串 code**（`FS_*`、`GOAL_*`、`WEB_*`、
  `SESSION_*` 等族）。
- `handler-case` 仍是边界投影的主力；2026-12-03 P4 起手之后生产代码有 **11 个
  `restart-case` 形式、26 个 clause / 21 条唯一 restart**（口径见本节末）：工具体重试三件套在
  `native/tools/src/execution-pipeline.lisp`，审批三件套（`request-approval` /
  `retry-approval` / `deny-approval`）在同文件的 `service-ask`，
  `retry-compaction`/`skip-compaction` 在 `native/compaction-basic`，
  `retry-checkpoint`/`skip-checkpoint` 在 `native/checkpoint-policy`，
  服务启动三件套 `retry-service`/`skip-service`/`abort-start` 在
  `native/service/src/context.lisp`，P4 新增的 `retry-retention`/`use-inline-content` 在
  `native/spill/src/spill-policy-index.lisp`，`retry-append`/`abort-append` 在
  `native/session-persistence-jsonl/src/storage.lisp`、
  `retry-model-request`/`use-fallback-chunks` 在
  `native/llm/src/service.lisp`、host loader 的
  `retry-service`/`skip-service`/`abort-start` 在 `native/host/src/loader.lisp`，
  新增的 `retry-transport-request`/`use-transport-fallback` 在
  `native/llm-deepseek/src/chat-adapter.lisp` 与 `messages-adapter.lisp`。
  `tool-call-failed`、`tool-approval-refused`、`compaction-failed`、
  `checkpoint-failed`、`entry-mount-failed`、`provider-request-failed` 都用
  `signal` 而不是 `error` 抛出，正是为了让 restart 可见——这个先例要保住。
  **计数口径：按 restart 条目（clause）计，不按 `restart-case` 形式计**，
  因为一次 `restart-case` 可以给出多个互相独立的恢复选择；形式数只是容器数。
  旧的 `skip-plugin` 已随迁移退出生产；当前 restart 全集见 §5。

## 2. 三层

| 层 | 形状 | 谁产生 | 谁消费 |
|---|---|---|---|
| **condition** | `harness.error` 子类 | 任何失败点 | image 内的 `handler-case` / 调试器 |
| **tool-result** | 结构体（`native/tools/src/result.lisp`） | 工具执行器 | agent loop、present、durable log |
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
| 模型/凭据 | `QUOTA`、`RATE_LIMIT`、`CONTEXT_WINDOW_EXCEEDED`、`EMPTY_RESPONSE`、`INVALID_CREDENTIAL`、`IMAGE_OFFLOAD_REQUIRED` | `UNKNOWN` |
| Web | `WEB_INVALID_URL`、`WEB_BLOCKED_URL`、`WEB_PROVIDER_UNAVAILABLE`、`WEB_FETCH_TOO_LARGE` | `WEB_PROVIDER_ERROR` |

`UNKNOWN` 是唯一允许的兜底；**不要**为兜底新造 `GENERIC_ERROR` 之类的同义词。

## 5. restart → recovery 投影（完整覆盖表）

recovery 名是跨仓词汇（`platform-contract.md` 的 `:recoveries`），一张表钉死。
“谁 signal”列是建立 restart 并抛出可恢复条件的调用点；“生产 handler”列是仓库里
真的会 `invoke-restart` 的策略；没有 handler 时按 fallback 列收尾，**不自动重试**。
覆盖口径：21 条唯一 restart / 26 个 clause / 11 个 `restart-case` 形式（P4，2026-12-03 第三轮）。

| restart（image 内） | recovery | 谁 signal（建立 restart） | 生产 handler | 无 handler 时 fallback |
|---|---|---|---|---|
| `retry-tool-call` | `:retry` | `native/tools/src/execution-pipeline.lisp` 的 `attempt`（`tool-call-failed`） | 同文件 `handler-bind` → `tool-runtime-recovery-policy`；默认只重试 `:retryable` 工具，预算 `*max-tool-retry-attempts*` | 产生 canonical `isError` tool-result；预算耗尽时 `TOOL_RETRY_EXHAUSTED` |
| `continue-tool-call` | `:use-value` | 同上 | 无默认 policy；宿主用缓存/降级值 | 同 `retry-tool-call` 的失败结果，但保留 handler 给的值 |
| `abort-tool-call` | `:cancel` | 同上 | 无默认 policy；宿主给结构化失败 | `TOOL_RECOVERY_ABORTED` tool-result |
| `request-approval` | `:allow-once` | `native/tools/src/execution-pipeline.lisp` 的 `ask`（`tool-approval-refused`） | 同文件 `handler-bind` 记录拒绝并暴露 restart | 按 `:rejected`/`:cancelled`/`:unavailable` 收尾 |
| `retry-approval` | `:retry-approval` | 同上 | eikonal `code/chat/harness/harness-interaction.lisp`，仅 `:unavailable` 时重问一次 | 最后一次 outcome，不再问 |
| `deny-approval` | `:deny` | 同上 | 无默认 policy | 按拒绝收尾 |
| `retry-compaction` | `:retry` | `native/compaction-basic/src/index.lisp` 的 `attempt`（`compaction-failed`） | 同文件 `handler-bind`，自动重试一次 | 重抛原 `compaction-failed` cause |
| `skip-compaction` | `:cancel` | 同上 | 无默认 policy；宿主显式跳过 | 本次不压缩，继续原历史 |
| `retry-checkpoint` | `:retry` | `native/commands/src/checkpoint-policy-index.lisp` 的 `%flush-checkpoint`（`checkpoint-failed`） | 同文件 `handler-bind`，自动重试一次 | 重抛原 cause |
| `skip-checkpoint` | `:cancel` | 同上 | 无默认 policy；宿主显式跳过 | 本次 checkpoint 未完成，继续 |
| `retry-service` | `:retry` | `native/service/src/context.lisp` 的 `%activate-service`；`native/host/src/loader.lisp` 的 `%mount-service-entry`（`entry-mount-failed`，signal-only） | 宿主/composition；loader 的 `handler-bind` 可重挂 | service 启动失败重抛；loader entry 记 `:failed`（含 typed `entry-error`），兄弟继续 |
| `skip-service` | `:skip` | 同上 | 宿主显式跳过 | service 保持 inactive；loader entry `:disabled` |
| `abort-start` | `:cancel` | 同上 | 宿主显式中止 | service：回滚已启动项后重抛；loader：重抛 entry failure |
| `retry-append` | `:retry` | `native/session-persistence-jsonl/src/storage.lisp` 的 `%persist-contiguous`（`jsonl-append-failed-error` / `jsonl-disk-full-error`） | 无默认 policy；`fault-injection` 演示宿主重试 | 先回滚部分写入，再重抛 typed append 失败 |
| `abort-append` | `:cancel` | 同上 | 无默认 policy；宿主给终止结果 | `jsonl-append-aborted-error`（携带 classified cause），不提交字节 |
| `retry-model-request` | `:retry` | `native/llm/src/service.lisp` 的 `%stream-with-registration`（`provider-request-failed`，signal-only） | 无默认 policy；durable 重试由 `native/llm-retry` 的 `agent/request-error` 负责 | terminal `:finish` error chunk（投影不变） |
| `use-fallback-chunks` | `:use-value` | 同上 | 无默认 policy；宿主给降级 chunk | 同上 |
| `retry-transport-request` | `:retry` | `native/llm-deepseek/src/chat-adapter.lisp`、`messages-adapter.lisp` 的 `%chat-dispatch` / `%messages-dispatch`（`transport-failure` 一族） | 无默认 policy；adapter 级重发（不经 waterfall） | 继续上抛 typed transport failure，由 `native.llm` 投影成 terminal `:finish` |
| `use-transport-fallback` | `:use-value` | 同上 | 无默认 policy；宿主给 chunk 向量 | 同上 |
| `retry-retention` | `:retry` | `native/spill/src/spill-policy-index.lisp` 的 `%bound`（`spill-retention-failed`，signal-only） | 无默认 policy；宿主可重试保留 | 记 warning 并保留 inline content（结果不失败） |
| `use-inline-content` | `:use-value` | 同上 | 无默认 policy | 同上 |

**词表以 eikonal 已实现的那套为准**（`code/gui/clim-esa/command-outcome.lisp` 与
`code/base/document-session.lisp` 里的 `:allow-once`）：`:retry` / `:cancel` / `:allow-once` / `:overwrite` /
`:save-as`。所以「放弃」在 harness 侧也叫 `:cancel`，不叫 `:abort`。审批的三态同理：
`:allow-once`（本次允许）是从 eikonal 侧过来的名字，`retry-approval` / `deny-approval`
只是它在 harness 内的两个 restart 实现。

新增 restart 必须同时加本表一行；跨仓词表靠人工核对（`check-restarts.py` /
`check-capability-parity.py` 已随静态门禁撤销）。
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
  两者都没有 = 红。静态检查（`check-error-codes.py`）已随门禁撤销，改为评审项；
  运行时面由 `define-harness-error` 的注册表覆盖：宏定义的类必须带 `:code`
  或 `:abstract`/`:no-outcome`/`:dynamic-code`（code 在构造期给定），`goal`
  套件遍历 `goal-error` 子类断言每个类都注册且 code 是 SCREAMING_SNAKE。
- 生产代码里没有裸字符串 code 出现在 `defparameter` / `:default-initargs` 之外
  （`grep -rn ':code "'` 的命中必须落在声明处）。
- restart 条目 ≥ 5，且代码里的名字集合与 §5 表逐项一致（人工核对）；原
  `check-restarts.py` 已随门禁撤销。当前 21 条唯一 restart / 11 个 `restart-case` 形式（P4，2026-12-03）。
  新增 restart 必须同时加 §5 一行。
- 每个新增 code 同时加：声明、§4 的族归属、一条测试；三者缺一即视为未完成。

## 8. 两套关键字 code 的归属（D3.4，2026-12-01）

`native/plan-mode` 与 `native/tool-jobs` 的条件类把 `:code` 声明成关键字（例如
`:plan-mode-config-string`、`:unknown-job`），而不是 `harness.error` 的
SCREAMING_SNAKE 字符串。D3.4 的二选一结论是**保留现状，并写明语义**：

- 这些 code 是**内部投影**，只给同一进程内的调用方路由（plan-mode 的调用方是命令/
  工具层，jobs 的调用方是 `jobs-local` 与工具层），不进入 `tool-result` 的 wire
  `error.code`，也不被模型或 eikonal 读取；
- 它们已经是**条件类型上的槽**，不是散落的字符串；真正跨界的失败仍在工具边界被
  `%error-info` 投影成稳定字符串 code（`TOOL_JOBS_INVALID_JOB_ID` 等），所以不需要再把它们并回
  `harness.error` 家族；
- 新增同类 code 的规则：如果它可能到达模型或跨仓，必须用 `harness.error` 的字符串
  code；如果只服务本进程的 `case`/`handler-case`，关键字 code 允许，并在声明处写
  “internal projection”。

因此 §4 的家族表不增加“plan-mode/jobs”两行：它们不是第四套 wire 语义，只是内部
控制流词汇。

## 9. 不做什么

- 不给 code 分级（error/warning）：现在没有消费者，分级会变成第二套语义。
- 不把 `message` 纳入协议：它会被翻译、会被改文案。
- 不在已稳定的能力模块里改 condition：`fs` / `web` / `llm` 的 code 已经对，只加投影，不改抛出点。
- 不做 `handler-case` 大清理：611 处 `handler-case`（另有 4 处 `handler-bind`）里绝大多数是合法的边界捕获，切片 6 只动
  「用字符串代替 condition」的那部分。
