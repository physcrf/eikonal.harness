# 恢复策略：哪些 restart 真的有生产用户

> 状态：D3 收口（2026-12-01），P4 与第三轮复核继续补充；2026-12-29 HN1.2 加入
> model/budget 控制平面。当前共 22 条唯一 restart、27 个 clause、12 个
> `restart-case` 形式。本文记录**谁真的用了**这些
> restart；没有生产 handler 的明确标成宿主可选。条件与投影见
> [`condition-outcome.md`](condition-outcome.md)、
> [`error-projection.md`](error-projection.md)、
> [`condition-protocol.md`](condition-protocol.md)。

## 0. 一句话

**默认不自动重试有副作用的工具；重试是组合的决定。** `retry-tool-call` 的生产
handler 默认只重试 `DEFINE-TOOL :retryable` 声明过的工具；`web_fetch` 是第一个用户。

## 1. 策略表

| restart | 故障 | 生产 handler | 自动？ |
| --- | --- | --- | --- |
| `retry-tool-call` | 工具体失败 | `native/tools/src/execution-pipeline.lisp` 的 `handler-bind` 调 `tool-runtime-recovery-policy` | **是**，仅 `:retryable` 工具；预算 `*max-tool-retry-attempts*` |
| `continue-tool-call` | 工具体失败 | 无默认 policy；宿主给缓存/降级值 | 否 |
| `abort-tool-call` | 工具体失败 | 无默认 policy；宿主给结构化失败 | 否 |
| `request-approval` | 审批通道拒绝/取消/不可用 | `native/tools/src/execution-pipeline.lisp` 的 `handler-bind` 记录拒绝并暴露 restart | 否；宿主给出决定 |
| `retry-approval` | 审批通道 `:unavailable` | eikonal `code/chat/harness/harness-interaction.lisp` 的 `handler-bind` | **是**，仅 `:unavailable`；拒绝/取消不重问 |
| `deny-approval` | 审批拒绝 | 无默认 policy | 否，按拒绝收尾 |
| `retry-compaction` | summarizer 失败 | `native/compaction-basic/src/index.lisp` 自动重试一次 | **是**，一次 |
| `skip-compaction` | summarizer 失败 | 无默认 policy | 否，宿主显式跳过 |
| `retry-checkpoint` | durable flush 失败 | `native/commands/src/checkpoint-policy-index.lisp` 自动重试一次 | **是**，一次 |
| `skip-checkpoint` | durable flush 失败 | 无默认 policy | 否，宿主显式跳过 |
| `retry-service` | 原生服务 `activate` 失败 | host loader 的 `entry-mount-failed` 让宿主决定（`native/host/src/loader.lisp`）；`native/service` 的 `context-start` 同义 | 否，组合决定 |
| `skip-service` | 原生服务 `activate` 失败 | 同上，宿主显式跳过 | 否 |
| `abort-start` | 原生服务 `activate` 失败 | 同上，显式中止 | 否 |
| `retry-append` | durable append 失败（含 ENOSPC） | 无默认 policy；宿主决定 | 否 |
| `abort-append` | durable append 失败 | 无默认 policy | 否，宿主给终止结果 |
| `retry-model-request` | provider 请求失败 | `boot/turn` 的 turn wrapper `handler-bind` 调 `decide-model-request-recovery`；eikonal 聊天策略用 `compute-restarts` 问用户；durable 重试仍由 `llm-retry` 的 `agent/request-error` 负责 | 否默认；`retry-transient-policy` 可自动重试 transient，`interactive-policy` 进 debugger |
| `use-fallback-chunks` | provider 请求失败 | 同上，策略以第二值给出降级 chunk | 否，宿主给降级 chunk |
| `continue-turn` | turn 预算耗尽（HN1.2） | `boot/turn` 的 turn wrapper `handler-bind` 调 `decide-turn-budget-recovery`；eikonal 聊天策略用 `compute-restarts` 问用户；默认 fail-fast | 否默认；`interactive-policy` 进 debugger；eikonal 在自动续跑额度内先 decline，额度用完才问 |
| `retry-transport-request` | provider 传输断连/超时/截断 | 无默认 policy；adapter 级重发，不经 `llm/stream` waterfall | 否；durable 重试仍归 `llm-retry` |
| `use-transport-fallback` | provider 传输失败 | 无默认 policy | 否，宿主给 chunk 向量 |
| `retry-retention` | spill 存储/定价失败 | 无默认 policy；`%bound` 建立 restart，`spill-retention-failed` signal-only | 否 |
| `use-inline-content` | spill 存储/定价失败 | 无默认 policy | 否，宿主保留 inline content |

对应测试在各系统的 `tests/`（tools、compaction-basic、commands、host、
session-persistence-jsonl、llm、llm-deepseek、spill）。

## 2. 为什么只有这些自动

- 工具可能有副作用。默认重试会把“写了一半”变成“写了两遍”，所以默认实现只认工具
  自己的 `:retryable` 声明；参数错误（`tool-args-error`）永不重试。
- 审批重试安全：只重问，不重跑已执行的动作；eikonal 只在通道 `:unavailable` 时重问。
- `continue` / `abort` / `skip-service` 需要宿主知道“用什么值”“跳过哪个服务”，
  没有可自动决定的语义，因此保留为 restart。

## 2.1 预算耗尽：默认显式降级，宿主可以 continue

工具重试预算变成 typed refusal（`TOOL_RETRY_EXHAUSTED` tool-result）；模型输出预算
（provider 的 `:max-tokens` finish）变成显式 turn 结论：`%STEP` 返回
`(:kind :max-tokens)`，`TURN/END` 的 `:reason` 记同一个值，已产生的部分 message
照常落盘。两条都没有“再试一次”的语义。

回合的 step / wall / token / cost 预算（HN1.2）在 `%TURN` 结束前 signal
`turn-budget-exhausted`，并在同一动态范围内建立 `continue-turn`：
`continue-turn` 可以带 `:max-steps` / `:max-tokens` / `:max-cost` / `:max-wall-ms`
抬高对应上限，本回合继续；没有 handler 时 signal 返回，回合仍以
`(:kind :budget ...)` 收尾，**默认行为不变**。模型请求失败已有
`provider-request-failed` 与 `retry-model-request` / `use-fallback-chunks`；HN1.2 给
该条件加了 `:attempt` 计数，把 `decide-model-request-recovery` 接进 turn wrapper。

`boot/turn` 的 `call-with-turn-condition-recovery` 在调用重启前把每次决定写成
typed `:turn/recovery` session 事件（`kind`、`decision`、`attempt`、`detail`）；
decline 记 `FAIL-FAST`，所以审计能区分“没有 host handler”和“host 选择不恢复”。
eikonal 的聊天策略从 `compute-restarts` 枚举真实 restart，经既有提问面板让用户选，
再把选中的 restart 交回 harness 执行；自动续跑额度（`EIKONAL_BUDGET_CONTINUE`）仍
优先于交互提问，额度用尽后才问。

## 3. 怎么验证

```sh
./run-tests.sh native.tools      # restart 协议 + 自动 retryable 策略
./run-tests.sh native.host       # loader 的 retry/skip/abort
# eikonal 侧
cd ../eikonal && make test
```

`check-restarts.py` 已随静态门禁撤销；restart 名与
[`condition-outcome.md`](condition-outcome.md) §5 表的一致性靠评审。新增 restart 时
先想清楚生产 handler 是谁；没有 handler 的就不要加。
