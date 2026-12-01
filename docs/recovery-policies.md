# 恢复策略：哪些 restart 真的有生产用户

> 状态：measured（2026-11-16）。回答 `docs/lispification-status.md` §10.3 的第三件
> 局部债。结论：**不需要再加 restart**；`retry-tool-call` 已经是带生产 handler 和
> 自动策略的真实恢复路径，审批重试在 eikonal 侧也有生产 handler。本文把证据钉住，
> 其余 restart 保持“宿主可选”，不假装它们会自动发生。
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
| `skip-plugin` | 插件 `activate` 失败 | 无默认 policy | 否，宿主显式 `invoke-restart` 才禁用插件 | `cordis/tests/lifecycle.lisp` |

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
