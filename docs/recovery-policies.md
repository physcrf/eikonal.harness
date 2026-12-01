# 恢复策略：哪些 restart 真的有生产用户

> 状态：D3 收口（2026-12-01）；起点是 2026-11-16 的 measured 快照。D3 新增
> `request-approval`、`retry-compaction`/`skip-compaction`、
> `retry-checkpoint`/`skip-checkpoint` 三组恢复点，并给插件激活失败加了
> `plugin-activation-failed` 条件。本文继续记录**谁真的用了**它们；没有生产
> handler 的 restart 仍然明确标成宿主可选。
> 条件与投影见 [`condition-outcome.md`](condition-outcome.md)、
> [`error-projection.md`](error-projection.md)。

## 0. 一句话

**默认不自动重试有副作用的工具；重试是组合的决定。** `retry-tool-call` 的生产
handler 在 `core/tools/src/execution-pipeline.lisp`，默认策略只重试
`DEFINE-TOOL :retryable` 声明过的工具；`web_fetch` 是第一个用户。

## 1. 策略表

| restart | 故障 | 生产 handler | 自动？ | 证据 |
| --- | --- | --- | --- | --- |
| `retry-tool-call` | 工具体失败 | `core/tools/src/execution-pipeline.lisp` 的 `handler-bind` 调 `tool-runtime-recovery-policy` | **是**，仅 `:retryable` 声明的工具；预算 `*max-tool-retry-attempts*` | `core/tools/tests/tools.lisp` 的 `retries-a-failed-body…`、`retries-a-declared-retryable-body…`；`web_fetch` 声明 `WEB_PROVIDER_ERROR` |
| `continue-tool-call` | 工具体失败 | 无默认 policy | 否，宿主用缓存/降级值 | `continues-a-failed-body…` |
| `abort-tool-call` | 工具体失败 | 无默认 policy | 否，宿主给结构化失败 | `aborts-a-failed-body…` |
| `retry-approval` | 审批通道 `:unavailable` | eikonal `code/chat/harness/harness-interaction.lisp` 的 `handler-bind` | **是**，仅 `:unavailable`；`:rejected`/`:cancelled` 不重问 | eikonal `harness-interaction.lisp`；harness `retries-a-refused-approval…` |
| `deny-approval` | 审批拒绝 | 无默认 policy | 否，按拒绝收尾 | `core/tools/tests/tools.lisp` |
| `request-approval` | 审批通道拒绝/取消/不可用 | `core/tools/src/execution-pipeline.lisp` 的 `handler-bind` 记录拒绝并暴露 restart | 否；宿主用重启给出决定 | `core/tools/tests/tools.lisp` 的 `a-handler-can-answer-the-approval-request-directly` |
| `retry-compaction` | 压缩 summarizer 失败 | `compaction/compaction-basic/src/index.lisp` 的 `handler-bind` 自动重试一次 | **是**，一次；第二次失败按原错误抛出 | `compaction/.../tests/engine.lisp` 的两条 retry/re-signal 用例 |
| `skip-compaction` | 压缩 summarizer 失败 | 无默认 policy | 否，宿主显式跳过本次压缩 | 同文件的 restart 可用性由 `retry-compaction` 用例覆盖 |
| `retry-checkpoint` | durable flush 失败 | `session/session-checkpoint-policy/src/index.lisp` 的 `handler-bind` 自动重试一次 | **是**，一次；第二次失败按原错误抛出 | `session-checkpoint-policy/tests/suite.lisp` 的 `retries-a-transient-checkpoint-failure-once` |
| `skip-checkpoint` | durable flush 失败 | 无默认 policy | 否，宿主显式跳过本次检查点 | 同文件的 retry 用例覆盖重新抛出路径 |
| `retry-service` | 原生服务 `activate` 失败 | 无默认 policy；**测试里有 handler**（`native/service/tests`） | 否，组合决定 | `retry-service-re-enters-activation` |
| `skip-service` | 原生服务 `activate` 失败 | 无默认 policy；测试里有 handler | 否，可选服务用降级 | `skip-service-lets-the-start-continue` |
| `abort-start` | 原生服务 `activate` 失败 | 无默认 policy；测试里有 handler | 否，显式中止 | `abort-start-rolls-back-what-started` |
| `skip-plugin` | 插件 `activate` 失败 | `cordis/src/registry.lisp` 的 `handler-bind` 先 signal `plugin-activation-failed`；没有默认 skip | 否，宿主显式 `invoke-restart` 才禁用插件 | `cordis/tests/lifecycle.lisp` 的 `the-activation-failure-is-signalled-before-the-error`、`a-failing-activation-can-be-skipped-with-a-restart` |

## 2. 为什么只有 `retry-tool-call` 自动

- 工具可能有副作用。默认重试会把“写了一半”变成“写了两遍”，所以
  `tool-runtime-recovery-policy` 的默认实现只认工具自己的 `:retryable` 声明，
  参数错误（`tool-args-error`）永不重试。
- 审批重试是安全的：只重问，不重跑已执行的动作；eikonal 只在通道 `:unavailable`
  时重问，用户明确拒绝时不纠缠。
- `continue` / `abort` / `skip-plugin` 需要宿主知道“用什么值”“跳过哪个插件”，
  没有可自动决定的语义。它们保留为 restart，不是自动策略。

## 3. 怎么验证

```sh
./run-tests.sh core.tools      # restart 协议 + 自动 retryable 策略
./run-tests.sh cordis          # skip-plugin 的可用性
# eikonal 侧
cd ../eikonal && ./dev/check-all.sh --changed
```

`check-restarts.py` 已随静态门禁撤销；restart 名与
[`condition-outcome.md`](condition-outcome.md) §5 表的一致性靠评审。本文只记录
**谁真的用了**它们。新增 restart 时，先想清楚生产 handler 是谁；没有 handler 的就不要加。
