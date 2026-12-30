# 并发契约：单写者、叶子锁、快照读

> 状态：contract（2026-11-07 建立；2026-12-04 复核锁持有者清单；2026-12-30 复核 session 日志写归属与并发验证入口）。

## 0. 一句话

harness 是**单写者**模型：注册表与插件状态只由拥有上下文的那个线程（boot/driver）
写，每个 agent 的会话日志与 inbox 由该 agent 的 runner 线程写；其它线程只做只读访问
或提交消息。锁走 `util/threads` 的 `make-mutex`
（`native/host` 的 event bus / logger 直接用 `sb-thread:make-mutex`），锁彼此不嵌套，
**持锁期间不调用用户代码**。

## 1. 线程与所有权

| 角色 | 拥有什么 | 允许做什么 |
| --- | --- | --- |
| boot / driver 线程 | context 树、服务激活、工具注册表 | 除 agent 会话日志/inbox 外的所有写操作 |
| agent 线程（`native/agent-loop` runner） | 一个 agent 的 inbox 与会话日志写、turn 推进 | 处理 call/steer/inject 命令；替其它线程写 inbox；经 `store-lock` 登记/注销 live agent |
| 工具工作线程（`lparallel`） | 一次工具调用的 body | 只读注册表、返回结果；不激活/卸载服务 |
| 观察者 / 回调线程 | 无 | 只读快照；要改状态就投递回 driver |
| eikonal 侧线程（chat） | 自己的 chat session | 通过带锁入口写 |

`native/tools/src/dispatch-pool.lisp` 只把工具体交给工作线程；`native/host/src/events.lisp`
的监听器表由 bus 自己的 mutex 保护。

## 2. 规则

- **R1 单写者**：任何服务实例同一时间只有一个写线程；多写者未定义。例外是显式叶锁
  保护的共享注册表：live agent registry 的 store/order（`store-lock`）与
  continuable activation registry 的元数据（`state-lock`）、subagent inbox close、
  activation pool、child-lock 深度表；锁内不得调用 agent、监听器或等待。
- **R2 注册表只增不删地读**：激活期写；运行期条目以不可变值替换，不原地改。
- **R3 事件总线有锁**：hook 表创建/删除由 mutex 串行化，发布复制的 hook 列表；
  `events-emit` 在快照上遍历。context 服务表不同步，跨线程写由调用方串行化。
- **R4 叶子锁**：mutex 只在数据结构内部持有；持锁时不得调用回调、服务方法或用户代码。
- **R5 快照读**：跨线程读共享结构时先取不可变快照再遍历。
- **R6 取消是轮询信号**：工作线程必须在明确窗口里自查 token。
- **R7 深度标记不是互斥锁**：subagent 的 `child-lock-run` 记录每个子 agent 操作的
  递归深度并保护其表；阻塞互斥会与子 runner 上的同步投递/结算互相等待而死锁，
  因此它不排斥并发的临界区操作，元数据互斥由 R1 的叶锁完成。

## 3. 已知的不支持

- 并发 `activate` / `deactivate` 同一棵 context 树；
- 多线程直接写 host context 的服务表（无锁）；事件总线 hook 表有锁，但监听器
  回调不得阻塞；
- 在持锁回调里再次进入同一把非递归锁。

## 4. 怎么验证

- **静态**：无；静态守卫已撤销，结构与边界靠评审与运行用例。
- **并发追加**：eikonal 侧原 `check-chat-log` 审计（8 线程 × 50 条追加）已删除
  （eikonal 提交 `e771c7a7`，2026-11-23），当前 checkout 没有等价的多线程追加压测；
  现行 eikonal 并发探针是 `dev/probes/check-chat-concurrent.lisp`，覆盖多会话并发
  （会话注册表与共享 source-checkpoint 计数），不做日志追加压力。harness 侧由
  `native/session/tests/store.lisp` 的 `serializes-appends-from-a-second-thread`
  覆盖两线程追加的串行化（用信号量固定交错）；8×50 形状搬到 harness 尚未做。
- **运行**：`./run-tests.sh` 的 `/tests` 全量必须绿；本地重试入口见 `tools/ci-test.sh`。

## 5. 压力测试

会话日志由 `handle-parallel-drains-persist-each-routed-event-exactly-once`
（`native/session-persistence-jsonl/tests/storage.lisp`）覆盖存储层的受支持并发（2
drainer × 12 轮 × 20,000 条、每个 seq 落一次）；`session-append` 仍是单写者（写入
者是 §1 的 agent runner 线程）。工具注册表没有并发写测试（R1 是单写者）；并行
dispatch 由
`native/agent-loop/tests/tool-calls.lisp` 的 32 调用 / cap 8 用例断言模型序与无遗留
worker。持锁不回调仍未做成静态检查。§3 的三项仍是真正的未支持项。
