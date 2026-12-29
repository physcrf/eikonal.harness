# Agent 线程与命令邮箱（HN1.5）

> 状态：contract + 部分实现（2026-12-29，HN1.5.1）。目标模型由
> [`native-contract.md`](native-contract.md) §3 决定：**agent 线程 + 命令邮箱**。
> 本页写清线程所有权、命令、取消、流式、subagent 与 UI 的跨线程协议；实现进度
> 见 §7。

## 0. 一句话

每个 agent 有一个 runner 线程和一条命令邮箱。只有 runner 线程写 agent 的会话日志
与 inbox；其它线程提交命令（`RUNNER.LISP` 的 `ensure-agent-runner`、
`agent-runner-call`、`agent-runner-steer`、`agent-runner-inject`），并用 ticket
等待结果。命令按提交顺序执行；等待可带超时，失败在等待线程上重新抛出。

## 1. 线程与所有权

| 角色 | 拥有什么 | 允许做什么 |
| --- | --- | --- |
| agent 线程（runner） | 一个 agent 的 inbox、会话日志写、turn 驱动 | 所有写操作；处理 `:call` 与输入命令 |
| 提交线程（UI、HTTP、工具池） | 无 | 提交命令、等待 ticket、读快照 |
| 工具工作线程（`lparallel`） | 一次工具调用的 body | 只读注册表、返回结果 |
| 观察者（`session/event` 回调） | 无 | 只读快照；改状态要投给 agent 线程 |

规则：

- **R1 单写者**：同一 agent 的 inbox 变更与 turn 执行都在 runner 线程上。其它线程
  不得直接调用 `agent-followup`/`agent-steer`/`agent-inject`；它们提交命令。
- **R2 命令有序**：邮箱是 FIFO，`:call` 按提交顺序执行。输入命令（`:steer`、
  `:inject`）在 driver 的 step 边界被 `AGENT-PUMP-COMMANDS` 提前取出，因此能进入
  正在跑的 turn，不必等它结束。
- **R3 锁是叶子的**：runner 的邮箱锁只保护邮箱列表，ticket 的锁只保护自己的结算；
  两者不嵌套，持锁期间不调用 driver 方法或用户代码。
- **R4 取消是信号，不是命令**：取消仍走 `cancellation.md` 的一向 abort-signal。
  `agent-cancel` 立即中止当前活动（可在任意线程调用）；把 inbox 清理挪到 agent
  线程上执行是 §6 的下一段工作。

## 2. 命令与 ticket

命令种类（`native/agent-loop/src/runner.lisp`）：

| 命令 | 载荷 | 语义 | 返回 |
| --- | --- | --- | --- |
| `:call` | 函数 | 在 agent 线程上运行；turn 驱动的工作放在这里 | 函数的所有返回值 |
| `:steer` | 消息 | 提交 steering 输入到最近的 step | NIL |
| `:inject` | 消息 | 排进下一个 pre-step 的模型可见上下文 | NIL |

`agent-ticket-wait (ticket &key timeout)` 回答 `(values settled-p values)`：
`settled-p` 为 NIL 表示超时，ticket 原样保留，可再次等待；`:rejected` 在等待
线程上重新抛出原条件。`:call` 的异常不会杀死 runner 线程，线程继续服务后续命令。

## 3. driver 的 step 边界

`%turn` 在每一步开始前调用 `agent-pump-commands`。`react-loop-agent` 的方法只在
**当前线程就是 runner 线程**时，把邮箱里的输入命令取出并在本线程应用；在别的线程
调用它是空操作，邮箱留给它自己的线程。这保证：

- steering 在下一步 `%pre-step` claim 前入 inbox，正在运行的 turn 能收到；
- 从非 runner 线程调用 pump 不会抢走命令，也不会制造第二个写者。

## 4. 取消

- 运行中的 turn 由 `agent-cancel` 中止活动信号；turn 在下一次 `%throw-if-aborted`
  退出并写下 `turn/end (:kind :aborted)`。这与同步 `run-turn` 的行为一致。
- runner 停止不是抢占：已经开始的 `:call` 要自己观察 abort 信号退出；停止后线程
  不再取新命令。
- 队列里尚未开始的命令在停止时被丢弃，它们的 ticket 以“runner was stopped”拒绝，
  等候线程因此不会永远阻塞。
- 取消一个已排队但尚未开始的 turn，属于“清理邮箱里排队工作”的下一段切片；当前
  `start-turn` 的 job 取消仍先中止 agent 的活动信号。

## 5. 流式与观察

`session/event` 回调在**追加事件的那个线程**上同步运行。迁移到 agent 线程后，turn
的实时事件来自 runner 线程，而不是 UI 的回合线程。UI 侧必须：

- 把事件当作“有更新”的通知，在 UI 自己的线程上重画（或投递到 UI 事件队列）；
- 不把观察者当作写入入口；要改状态就提交命令；
- 不要在观察者里阻塞 runner 线程（它同时是 turn 的推进线程）。

## 6. subagent、条件与关闭

- **subagent**：每个子 agent 有自己的 runner 线程；父子取消通过现有的 fused
  abort-signal 传播（`cancellation.md` §2），不依赖共享邮箱。
- **条件与恢复**：HN1.2 的 turn wrapper 与 recovery policy 跟着 turn 走，因此运行在
  runner 线程上；`compute-restarts` 的选择从 UI 线程提交回 agent 线程，决定以
  `:turn/recovery` 事件落盘。
- **关闭**：`lifecycle-dispose` 先 `agent-cancel`，再 `stop-agent-runner`（不等待），
  然后在 agent 回到 idle 时完成 parked teardown。runner 线程在收尾后自行退出并从
  注册表移除。

## 7. 实现进度

| 切片 | 内容 | 状态 |
| --- | --- | --- |
| HN1.5.1 | `runner.lisp`：命令邮箱、ticket、runner 线程、`agent-pump-commands`；`start-turn` 提交到 agent 线程；disposal 停止 runner；runner 测试 | 完成（2026-12-29） |
| HN1.5.2 | `run-turn` 同步入口改走 runner；eikonal 回合线程迁移为命令提交与事件泵；取消的 inbox 清理入邮箱 | 待续 |
| HN1.5.3 | eikonal 流式/多会话接入 runner 所有权；跨线程条件与恢复选择 | 待续 |

过渡期约定：同步 `run-turn` 仍直接在当前线程执行；它与同一 agent 的 `start-turn`
不得并发（沿用“一个 agent 由调用方串行化”的既有合约）。eikonal 目前只用同步
`run-turn`，因此 HN1.5.1 不改动它的运行线程。
