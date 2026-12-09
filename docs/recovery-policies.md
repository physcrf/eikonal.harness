# 恢复策略：哪些 restart 真的有生产用户

> 状态：D3 收口（2026-12-01）；起点是 2026-11-16 的 measured 快照。D3 新增
> `request-approval`、`retry-compaction`/`skip-compaction`、
> `retry-checkpoint`/`skip-checkpoint` 三组恢复点，并给插件激活失败加了
> `plugin-activation-failed` 条件。P4（2026-12-03）新增 JSONL 追加、LLM 请求、
> host loader 三组恢复点；第三轮复核新增 spill 保留的
> `retry-retention`/`use-inline-content`。当前共 21 条唯一 restart 名、
> 26 个 clause、11 个 `restart-case` 形式（`tools/stats.py` 的计数是形式数）。
> 本文继续记录**谁真的用了**它们；没有生产 handler 的 restart 仍然明确标成宿主可选。
> 条件与投影见 [`condition-outcome.md`](condition-outcome.md)、
> [`error-projection.md`](error-projection.md)、
> [`condition-protocol.md`](condition-protocol.md)。

## 0. 一句话

**默认不自动重试有副作用的工具；重试是组合的决定。** `retry-tool-call` 的生产
handler 在 `native/tools/src/execution-pipeline.lisp`，默认策略只重试
`DEFINE-TOOL :retryable` 声明过的工具；`web_fetch` 是第一个用户。

## 1. 策略表

| restart | 故障 | 生产 handler | 自动？ | 证据 |
| --- | --- | --- | --- | --- |
| `retry-tool-call` | 工具体失败 | `native/tools/src/execution-pipeline.lisp` 的 `handler-bind` 调 `tool-runtime-recovery-policy` | **是**，仅 `:retryable` 声明的工具；预算 `*max-tool-retry-attempts*` | `native/tools/tests/tools.lisp` 的 `retries-a-failed-body…`、`retries-a-declared-retryable-body…`；`web_fetch` 声明 `WEB_PROVIDER_ERROR` |
| `continue-tool-call` | 工具体失败 | 无默认 policy | 否，宿主用缓存/降级值 | `continues-a-failed-body…` |
| `abort-tool-call` | 工具体失败 | 无默认 policy | 否，宿主给结构化失败 | `aborts-a-failed-body…` |
| `retry-approval` | 审批通道 `:unavailable` | eikonal `code/chat/harness/harness-interaction.lisp` 的 `handler-bind` | **是**，仅 `:unavailable`；`:rejected`/`:cancelled` 不重问 | eikonal `harness-interaction.lisp`；harness `retries-a-refused-approval…` |
| `deny-approval` | 审批拒绝 | 无默认 policy | 否，按拒绝收尾 | `native/tools/tests/recovery-policy.lisp` 的 `approval-policy-can-deny-without-asking-again` |
| `request-approval` | 审批通道拒绝/取消/不可用 | `native/tools/src/execution-pipeline.lisp` 的 `handler-bind` 记录拒绝并暴露 restart | 否；宿主用重启给出决定 | `native/tools/tests/tools.lisp` 的 `a-handler-can-answer-the-approval-request-directly` |
| `retry-compaction` | 压缩 summarizer 失败 | `native/compaction-basic/src/index.lisp` 的 `handler-bind` 自动重试一次 | **是**，一次；第二次失败按原错误抛出 | `native/compaction-basic/tests/engine.lisp` 的两条 retry/re-signal 用例 |
| `skip-compaction` | 压缩 summarizer 失败 | 无默认 policy | 否，宿主显式跳过本次压缩 | 同文件的 restart 可用性由 `retry-compaction` 用例覆盖 |
| `retry-checkpoint` | durable flush 失败 | `native/commands/src/checkpoint-policy-index.lisp` 的 `handler-bind` 自动重试一次 | **是**，一次；第二次失败按原错误抛出 | `native/commands/tests/checkpoint-policy/suite.lisp` 的 `retries-a-transient-checkpoint-failure-once` |
| `skip-checkpoint` | durable flush 失败 | 无默认 policy | 否，宿主显式跳过本次检查点 | `native/commands/tests/checkpoint-policy/suite.lisp` 的 `a-handler-can-skip-the-failed-checkpoint` |
| `retry-service` | 原生服务 `activate` 失败 | host loader 的 `entry-mount-failed` 让宿主决定（`native/host/src/loader.lisp`）；`native/service` 的 `context-start` 同义 | 否，组合决定 | `retry-service-re-enters-activation`；`fault-injection` 的 `a-pty-disconnect-…` |
| `skip-service` | 原生服务 `activate` 失败 | 同上，宿主显式跳过 | 否，可选服务/行用降级 | `skip-service-lets-the-start-continue`；`fault-injection` 的同一用例 |
| `abort-start` | 原生服务 `activate` 失败 | 同上，显式中止 | 否 | `abort-start-rolls-back-what-started` |
| `retry-append` | durable append 失败（含 ENOSPC） | 无默认 policy；`fault-injection` 用例演示宿主重试 | 否，宿主决定 | `native/session-persistence-jsonl/tests/backend.lisp` 的 `an-append-failure-offers-retry-and-abort`（retry 段） |
| `abort-append` | durable append 失败 | 无默认 policy | 否，宿主给终止结果 | `native/session-persistence-jsonl/tests/backend.lisp` 的 `an-append-failure-offers-retry-and-abort`（abort 段） |
| `retry-model-request` | provider 请求失败 | 无默认 policy；durable 重试由 `llm-retry` 的 `agent/request-error` 负责 | 否，宿主显式重发 | `native/llm/tests/service.lisp` 的 `a-provider-failure-can-be-retried-by-the-handler` |
| `use-fallback-chunks` | provider 请求失败 | 无默认 policy | 否，宿主给降级 chunk | `native/llm/tests/service.lisp` 的 `a-provider-failure-can-use-fallback-chunks` |
| `retry-transport-request` | provider 传输断连/超时/截断（`transport-failure` 一族） | 无默认 policy；adapter 级重发，不经过 `llm/stream` waterfall | 否，宿主显式重发；durable 重试仍归 `llm-retry` | `native/llm-deepseek/tests/adapter.lisp` 的 `a-chat-transport-failure-can-be-retried-in-place` |
| `use-transport-fallback` | provider 传输失败 | 无默认 policy | 否，宿主给 chunk 向量 | 同文件的 `a-messages-transport-failure-can-use-fallback-chunks` |
| `retry-retention` | spill 存储/定价失败 | 无默认 policy；`%bound` 建立 restart，`spill-retention-failed` signal-only | 否，宿主显式重试 | `native/spill/tests/spill-policy/index.lisp` 的 `a-failed-retention-signals-and-offers-both-restarts` |
| `use-inline-content` | spill 存储/定价失败 | 无默认 policy | 否，宿主保留 inline content | `native/spill/tests/spill-policy/index.lisp` 的 `a-failed-retention-signals-and-offers-both-restarts`（fallback 段） |

## 2. 为什么只有 `retry-tool-call` 自动

- 工具可能有副作用。默认重试会把“写了一半”变成“写了两遍”，所以
  `tool-runtime-recovery-policy` 的默认实现只认工具自己的 `:retryable` 声明，
  参数错误（`tool-args-error`）永不重试。
- 审批重试是安全的：只重问，不重跑已执行的动作；eikonal 只在通道 `:unavailable`
  时重问，用户明确拒绝时不纠缠。
- `continue` / `abort` / `skip-service` 需要宿主知道“用什么值”“跳过哪个服务”，
  没有可自动决定的语义。它们保留为 restart，不是自动策略。

## 2.1 预算耗尽不是 restart：它是显式降级

工具重试预算把它做成 typed refusal（`TOOL_RETRY_EXHAUSTED` tool-result）；模型
输出预算（provider 的 `:max-tokens` finish）把它做成显式 turn 结论：
`%STEP` 返回 `(:kind :max-tokens)`，`TURN/END` 的 `:reason` 记下同一个值，已产生的
部分 assistant message 照常落盘。两条都不是 restart —— 预算耗尽时没有“再试一次”
的语义，只有“带着这个结论收尾”。P4 的 fault-injection 用例
`token-budget-exhaustion-degrades-to-a-max-tokens-turn` 钉住后者：一次模型调用、
`turn/end :kind :max-tokens`、部分消息在日志里、没有 `agent/error`。

## 3. 怎么验证

```sh
./run-tests.sh native.tools      # restart 协议 + 自动 retryable 策略
./run-tests.sh fault-injection   # P4 的故障注入行为用例（provider/JSONL/磁盘/PTY/预算）
./run-tests.sh native.host/tests # loader 的 retry/skip/abort
# eikonal 侧
cd ../eikonal && make test
```

`check-restarts.py` 已随静态门禁撤销；restart 名与
[`condition-outcome.md`](condition-outcome.md) §5 表的一致性靠评审。本文只记录
**谁真的用了**它们。新增 restart 时，先想清楚生产 handler 是谁；没有 handler 的就不要加。
