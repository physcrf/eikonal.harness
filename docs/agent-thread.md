# Agent 线程与命令邮箱（HN1.5）

> 状态：contract + 实现（2026-12-29，HN1.5.4；2026-12-30，HN1.5.5 完成：one-shot 与
> continuable 子 agent 独立 runner、跨线程 steer/interrupt、subagent 与 agent
> registry 的并发锁；`agent-send` 调用方评估已记录）。目标模型由
> [`native-contract.md`](native-contract.md) §3 决定：**agent 线程 + 命令邮箱**。
> 本页写清线程所有权、命令、取消、流式、subagent 与 UI 的跨线程协议；实现进度
> 见 §7。

## 0. 一句话

每个 agent 有一个 runner 线程和一条命令邮箱。只有 runner 线程写 agent 的会话日志
与 inbox；其它线程提交命令（`RUNNER.LISP` 的 `ensure-agent-runner`、
`agent-runner-call`、`agent-runner-steer`、`agent-runner-inject`、
`agent-runner-cancel`），并用 ticket 等待结果。命令按提交顺序执行；等待可带超时，
失败在等待线程上重新抛出。`start-turn` 与 `run-turn` 都提交到 agent 线程；
`run-turn` 对真实 agent 没有 runner 时自动建一个。只有非 agent 参数（参数校验探针
传入的 `nil`）仍在调用线程执行并按原样失败。`agent-send`（`agent-followup`/
`agent-steer`/`agent-inject` 的公共路径）也从别的线程进入同一条邮箱：目标忙时排
`:send` 命令立即返回，目标空闲且唤醒时等这一回合跑完再返回。
维护任务结束时，维护期间排队的输入命令按一次一条应用；唤醒输入先跑它的回合，
保持同步驱动的“返回即稳定”。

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
  `:inject`、`:cancel`）在 driver 的 step 边界被 `AGENT-PUMP-COMMANDS` 提前取出，
  因此能进入正在跑的 turn，不必等它结束。
- **R3 锁是叶子的**：runner 的邮箱锁只保护邮箱列表，ticket 的锁只保护自己的结算；
  两者不嵌套，持锁期间不调用 driver 方法或用户代码。
- **R4 取消是信号 + 邮箱**：取消的即时部分仍走 `cancellation.md` 的一向
  abort-signal；从别的线程调用 `agent-cancel` 会立刻 abort，并把丢弃排队命令、
  清理 inbox 的持久工作排进邮箱，由 agent 线程执行。
- **R5 注册表叶锁**：live agent registry 的 store/order 由 `store-lock` 保护；
  continuable activation registry 的 resident/所有权/结算队列由 `state-lock`
  保护；subagent inbox close、activation pool 与 child-lock 深度表各有一把短临界区锁。
  锁内不调用 agent、监听器或等待；同一 agent 的 inbox/会话写仍只由 runner 线程执行。

## 2. 命令与 ticket

命令种类（`native/agent-loop/src/runner.lisp`）：

| 命令 | 载荷 | 语义 | 返回 |
| --- | --- | --- | --- |
| `:call` | 函数 | 在 agent 线程上运行；turn 驱动的工作放在这里 | 函数的所有返回值 |
| `:send` | `(message target wakeup)` | 在 agent 线程上把消息路由到 inbox，并（按需）唤醒 | NIL |
| `:steer` | 消息 | 提交 steering 输入到最近的 step | NIL |
| `:inject` | 消息 | 排进下一个 pre-step 的模型可见上下文 | NIL |
| `:cancel` | `(cause options)` | 在 agent 线程上清理 inbox 并中止活动 | NIL |

`agent-ticket-wait (ticket &key timeout)` 回答 `(values settled-p values)`：
`settled-p` 为 NIL 表示超时，ticket 原样保留，可再次等待；`:rejected` 在等待
线程上重新抛出原条件。`:call` 的异常不会杀死 runner 线程，线程继续服务后续命令。

## 3. driver 的 step 边界

`%turn` 在每一步开始前与步结束后调用 `agent-pump-commands`。`react-loop-agent` 的方法只在
**当前线程就是 runner 线程**时，把邮箱里的输入命令取出并在本线程应用；在别的线程
调用它是空操作，邮箱留给它自己的线程。这保证：

- steering 在下一步 `%pre-step` claim 前入 inbox，正在运行的 turn 能收到；
- 从非 runner 线程调用 pump 不会抢走命令，也不会制造第二个写者。

## 4. 取消

- 运行中的 turn 由 `agent-cancel` 中止活动信号；turn 在下一次 `%throw-if-aborted`
  退出并写下 `turn/end (:kind :aborted)`。这与同步 `run-turn` 的行为一致。
- 从非 runner 线程调用 `agent-cancel`（UI、supervisor、`turn-job-cancel`）时：先
  立即 abort 当前活动的 signal，再丢弃邮箱里已排队的命令（`:call` 的等待者得到
  拒绝；输入命令的等待者按“取消已完成”结算），最后排一个 `:cancel` 给 agent 线程
  做 inbox 清理。取消后不会有排队中的下一回合再开始。
- runner 停止不是抢占：已经开始的 `:call` 要自己观察 abort 信号退出；停止后线程
  不再取新命令。
- 队列里尚未开始的命令在停止时被丢弃，它们的 ticket 以“runner was stopped”拒绝，
  等候线程因此不会永远阻塞。
- `agent-cancel` 在这些情况下仍然只在调用线程 inline 执行：没有 runner，或调用者
  就是 runner 线程。

## 5. 流式与观察

`session/event` 回调在**追加事件的那个线程**上同步运行。turn 在 agent 线程上跑，
实时事件因此来自 runner 线程，而不是 UI 的回合线程。行投影可以留在 agent 线程
（读写会话派生缓存与推进回合同线程），也可以由 UI 线程做，但 UI 必须：

- 把事件当作“有更新”的通知，在 UI 自己的线程上重画（或投递到 UI 事件队列）；
- 不把观察者当作写入入口；要改状态就提交命令；
- 不要在观察者里阻塞 runner 线程（它同时是 turn 的推进线程）。

## 6. subagent、条件与关闭

- **subagent**：one-shot 与 continuable 子 agent 在发布后都建立自己的 runner，其
  回合在 runner 线程上执行；调用方仍同步等待投递的回合完成（`agent-send` 的空闲
  唤醒契约），但不再写子会话日志（HN1.5.5）。父子取消继续通过 fused abort-signal
  传播（`cancellation.md` §2），同时子 agent 的 cancellation/steering 可以经邮箱
  从别的线程到达——运行中的 continuable 子回合可从另一线程 steer/interrupt。
  父回合的动态 turn 预算（`*turn-max-*`）随子消息的 turn options 显式传播；
  recovery handler / turn wrapper 不跨线程继承，子回合按自己的 agent loop 恢复
  路径处理。维护期间排队的输入命令在维护结束时逐条应用，唤醒输入先跑完它的回合。
  subagent activation registry 与 agent registry 的共享元数据由各自叶锁保护
  （HN1.5.5）；`child-lock-run` 是递归深度标记而非阻塞互斥，因为阻塞锁会与子
  runner 上的同步投递/结算互相等待。
- **条件与恢复**：HN1.2 的 turn wrapper 与 recovery policy 跟着 turn 走，因此运行在
  runner 线程上；`run-turn`/`start-turn` 的 `:turn-wrapper` 让宿主把自己的
  `handler-bind` 装到 agent 线程上（eikonal 的审批重试用它）；`compute-restarts`
  的选择从 UI 线程提交回 agent 线程，决定以 `:turn/recovery` 事件落盘。
- **关闭**：`lifecycle-dispose` 先 `agent-cancel`，再 `stop-agent-runner`（不等待），
  然后在 agent 回到 idle 时完成 parked teardown。runner 线程在收尾后自行退出并从
  注册表移除。

## 7. 实现进度

| 切片 | 内容 | 状态 |
| --- | --- | --- |
| HN1.5.1 | `runner.lisp`：命令邮箱、ticket、runner 线程、`agent-pump-commands`；`start-turn` 提交到 agent 线程；disposal 停止 runner；runner 测试 | 完成（2026-12-29） |
| HN1.5.2 | `run-turn` 在有 runner 时提交到 agent 线程；`agent-cancel` 从别的线程走邮箱（立即 abort + 丢弃排队命令 + inbox 清理）；`:turn-wrapper` 跨线程；eikonal 流式改 `start-turn` 并在 agent 线程投影 | 完成（2026-12-29） |
| HN1.5.3 | `run-turn` 对真实 agent 自动建 runner（过渡路径退场）；host handler 用例迁到 `:turn-wrapper`；eikonal 非流式路径随之进入 agent 线程 | 完成（2026-12-29） |
| HN1.5.4 | 有 runner 的 agent：`agent-send`/`followup`/`steer`/`inject` 与 `agent-run-maintenance` 从别的线程走邮箱；`agent-when-idle` 计入邮箱待处理命令；取消对输入命令的 ticket 语义 | 完成（2026-12-29） |
| HN1.5.5 | subagent 投递/结算异步化（子 agent 各自 runner 与 parent/子跨线程 steering）；`agent-send` 空闲唤醒同步契约的其余调用方评估 | 完成（2026-12-30）：one-shot 与 continuable 子 agent 独立 runner、跨线程 steer/interrupt、维护期输入排空与线程共享测试夹具；subagent inbox close/activation pool/child-lock 深度表与 activation registry、agent registry 的叶锁；`agent-send` 调用方评估已记录 |

`run-turn` 现在对真实 agent 总是走 agent 线程（没有 runner 时自动创建，与
`start-turn` 共用同一个 runner/邮箱）。eikonal 的流式路径用 `start-turn`，非流式
路径用 `run-turn`；两者都经 agent 线程，宿主 handler 通过 `:turn-wrapper` 随回合走。
`agent-send` 在调用线程不是 agent 的 runner 线程时走邮箱：目标忙时排 `:send` 命令
立即返回，目标空闲且要唤醒时等这一回合结束。one-shot 与 continuable subagent
子 agent 都有自己的 runner，回合在它上面跑；调用方仍同步等待投递的回合完成。
维护任务结束时应用排队输入（一次一条），恢复“返回即稳定”。共享注册表的并发由
叶锁保护（HN1.5.5）。
