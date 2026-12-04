# 取消协议（C2）

> 状态：current；2026-12-04。实现已在 native 移植中落地，本轮补**检查点清单**与
> 可数审计；没有新增取消机制。

## 0. 一句话

取消是**合作式的一向 token**：`eikonal.harness.util.timeout` 的 abort-signal。
第一个 abort 定住 reason，之后都是 no-op；各层在 I/O 与循环检查点读它，不靠
`destroy-thread`。强杀属于 eikonal 的 B1/B3（工具超时/Stop），不在这里。

## 1. token API

`util/timeout/src/signal.lisp`：

| 函数 | 语义 |
| --- | --- |
| `make-abort-signal` | 新建未取消的 token |
| `abort-signal-abort signal &optional reason` | 第一次定住 reason 并通知 listener；之后无效 |
| `abort-signal-aborted-p signal` | 只读 latch |
| `abort-signal-reason signal` | 第一次 abort 的 reason（NIL 也可能） |
| `abort-signal-listen signal hook` | 已 abort 会立即回调；返回 unsubscribe |
| `fuse-abort-signals signals` | `AbortSignal.any`：任一源先 abort，reason 归第一个 |

**顺序**：`fuse` 按列表顺序读源；已 abort 的源优先，所以调用方把**上游取消**
排在自家 timer 前面。deadline 的 fuse 同理。

## 2. 各层检查点

| 层 | 在哪里读 token | 说明 |
| --- | --- | --- |
| LLM | `native/llm-retry` 的 retry/wait 循环；`native/llm-deepseek` 的 messages/chat adapter 把 `:signal` 透传给 fetch/extension | retry 前、等待前、每次重试前检查；abort 结束等待，不再重试 |
| LLM 服务 | `native/llm/src/service.lisp` 的 adapter 失败/取消投影 | 把 signal 的 reason 折成 `:cancelled` 类结果 |
| 工具 | `execution-signal`：shell / terminal / terminal-bash / fs-search / sandbox-local 等在 spawn 前、读取循环、超时时检查 | 子进程树由工具层 kill；纯 Lisp 工具只在它自己的检查点响应 |
| 工具调度 | timeout-policy / dispatch-policy 把调用方 signal 与 deadline fuse | 超时和调用方取消取先到者；结果带 reason |
| subagent | `native/subagent` 的 activation/control/list；`agent-loop` 把 caller/owner/lifecycle fuse | 创建前若已 abort 直接拒绝；父取消向子传播 |
| agent loop | `native/agent-loop/src/index.lisp`：owner abort、turn abort、creation/resume 前检查 | 一次回合的取消是 fuse 后的一向 token |
| workflow | `native/workflow-ptc/src/engine.lisp` 在节点间检查；abort → `CANCELLED` | 已跑的节点不回收，后续不再开始 |
| jobs/skills/attachments 等 | `abort-signal-listen` 注册清理回调 | 取消时撤注册，避免悬挂资源 |
| 部署/协议 | `native/sdk-protocol` 的 transport listen | 客户端断开 → abort → 正在跑的回合收到取消 |

## 3. 合作式边界（明确不承诺）

- **不抢占**：纯 Lisp 的 CPU 循环如果从不读 token，会跑完；要硬停必须放进可丢弃的
  进程/线程（eikonal B1/B3/B4 的范围）。
- **子进程**：工具层在 abort 时杀进程组/子进程；这是工具的实现责任，不是 token
  自动做的。
- **reason 可能 NIL**：调用方不能假设 reason 一定有值；分类应优先看 `aborted-p`。
- **abort 后不可复用**：需要新 token 就 `make-abort-signal`。
- **streaming**：在 chunk 边界/写回调前检查；不保证每个 token 之间都检查。

## 4. 可数审计

`tools/audit-cancellation.py`（只报告）：

```
layers with cancellation checks: 49
native/agent-loop     aborted-p=11 abort=19 listen=3 fuse=2
native/llm-retry      ... 
native/workflow-ptc   ...
```

2026-12-04 快照：**166 处 `aborted-p`、212 处 `abort`、21 处 `listen`、18 处
`fuse`，分布在 49 个顶层层**（测试不计）。数字不是覆盖率证明；它用来看某层是否
完全没接 token。

## 5. 相关

- 强杀/Stop：[`eikonal/documentation/permissions.md`](../../eikonal/documentation/permissions.md)、
  tasks/B（B1/B3/B4）。
- 并发：[`concurrency-contract.md`](concurrency-contract.md)。
- 条件/结果投影：[`condition-outcome.md`](condition-outcome.md)。
