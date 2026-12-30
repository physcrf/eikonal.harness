# 取消协议（C2）

> 状态：current（2026-12-04；2026-12-21、2026-12-30 重跑可数审计）。实现已在 native 移植中落地。

## 0. 一句话

取消是**合作式的一向 token**：`eikonal.harness.util.timeout` 的 abort-signal。
第一个 abort 定住 reason，之后都是 no-op；各层在 I/O 与循环检查点读它，不靠
`destroy-thread`。强杀属于 eikonal 的 B1/B3（工具超时/Stop），不在这里。

## 1. token API

`util/timeout/src/signal.lisp`：`make-abort-signal` 新建未取消 token；
`abort-signal-abort signal &optional reason` 第一次定住 reason 并通知 listener，之后
无效；`abort-signal-aborted-p` 只读 latch；`abort-signal-reason` 返回第一次 abort 的
reason（可能为 NIL）；`abort-signal-listen` 已 abort 立即回调并返回 unsubscribe；
`fuse-abort-signals` 任一源先 abort、reason 归第一个。`fuse` 按列表顺序读源，已 abort
的源优先；调用方把上游取消排在自家 timer 前。

## 2. 各层检查点

- **LLM**：`native/agent` 的 retry/wait 循环在重试前检查；abort 结束等待、不再重试。
  `native/llm-deepseek` 把 `:signal` 透传给 chat/messages adapter；`native/llm/src/service.lisp`
  把 signal 的 reason 投成 `:cancelled`。
- **工具与调度**：`execution-signal`；shell / terminal / terminal-bash / fs-search /
  sandbox-local 等在 spawn 前、读取循环、超时处检查。子进程树由工具层 kill。
  timeout-policy / dispatch-policy 把调用方 signal 与 deadline fuse。
- **subagent**：`native/subagent` 与 `agent-loop` fuse caller/owner/lifecycle；创建前
  已 abort 直接拒绝，父取消向子传播。
- **agent loop**：`native/agent-loop/src/index.lisp` 检查 owner abort、turn abort、
  creation/resume 之前；一次回合的取消是 fuse 后的一向 token。
- **workflow**：`native/workflow/src/engine.lisp` 在节点间检查，abort → `CANCELLED`；
  已跑节点不回收，后续不再开始。
- **其它**：jobs / skills 等用 `abort-signal-listen` 注册清理回调；attachments 不注册
  listener，在检查点轮询 `abort-signal-aborted-p`。

## 3. 合作式边界（明确不承诺）

**不抢占**：不读 token 的纯 Lisp CPU 循环会跑完；硬停需放进可丢弃的进程/线程。
**子进程**：工具层在 abort 时杀进程组/子进程，不是 token 自动做的。**reason 可能
NIL**：分类优先看 `aborted-p`。**abort 后不可复用**：需要新 token 就
`make-abort-signal`。**streaming**：在 chunk 边界/写回调前检查，不保证每个 token
之间都检查。

## 4. 可数审计与相关

`tools/audit-cancellation.py` 只报告。2026-12-30 按该脚本逐层输出汇总：**157 处
`aborted-p`、202 处 `abort`、19 处 `listen`、16 处 `fuse`，分布在 25 个顶层层**
（测试不计）。数字不是覆盖率证明，只用来发现完全没接 token 的层。

强杀/Stop 见 [`eikonal/documentation/permissions.md`](../../eikonal/documentation/permissions.md)；
并发见 [`concurrency-contract.md`](concurrency-contract.md)；条件/结果投影见
[`condition-outcome.md`](condition-outcome.md)。
