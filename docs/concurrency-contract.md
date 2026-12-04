# 并发契约：单写者、叶子锁、快照读

> 状态：contract（2026-11-07 建立；2026-12-04 复核锁持有者清单）。回答 `eikonal/documentation/archive/2026-11-refoundation-roadmap.md`
> §4.6 P2 的第三条：把「每服务单写者 + 锁序」写下来，并给出可复跑的检查。
> 背景事实见 [`history/log.md`](history/2026-12-harness-history.tar.gz) §4.4（同步化与并发带来的差异）。

## 0. 一句话

harness 是**单写者**模型：注册表与插件状态只由拥有上下文的那个线程（boot/driver）
写；其它线程只做只读访问或提交消息。锁统一走 `util/threads` 的 `make-mutex`
（`native/host` 的 event bus / logger 直接用 `sb-thread:make-mutex`），持有者分布在
host、subprocess、terminal-bash、session 存储等模块；锁彼此不嵌套，
**持锁期间不调用用户代码**。

## 1. 线程与所有权

| 角色 | 拥有什么 | 允许做什么 |
| --- | --- | --- |
| boot / driver 线程 | context 树、服务激活、工具注册表、会话日志写 | 所有写操作 |
| 工具工作线程（`lparallel`） | 一次工具调用的 body | 只读注册表、返回结果；不激活/卸载服务 |
| 观察者 / 回调线程 | 无 | 只读快照；要改状态就投递回 driver |
| eikonal 侧线程（chat） | 自己的 chat session | 通过 `chat-append` 等带锁入口写 |

依据：`native/service/src/context.lisp` 的注册发生在 `activate` 里；
`native/tools/src/dispatch-pool.lisp` 的并行 dispatch 只把**工具体**交给工作线程，
扇入端单线程；`native/host/src/events.lisp` 的监听器表由 bus 自己的 mutex 保护。

## 2. 规则

- **R1 单写者**：任何服务实例同一时间只有一个写线程。多写者不是「慢」，是未定义。
- **R2 注册表只增不删地读**：服务/工具注册表在激活期写；运行期对它的并发读安全，
  因为条目以不可变值替换，不原地改。
- **R3 事件总线有锁**：`native/host` 的 event bus 用一把 mutex 串行化 hook 表的
  创建/删除，并发布复制过的 hook 列表；`events-emit` 在快照上原地遍历，所以监听器
  在 dispatch 期间注册/注销不会改变当前这轮（`native/host/src/events.lisp`）。
  其它哈希表（context 的服务表）不同步，跨线程写必须由调用方串行化。
- **R4 叶子锁**：`util/threads` 的 mutex 只在数据结构内部持有；**不得**在持锁时
  调用回调、服务方法或任何用户代码（避免锁序反转与重入死锁）。
- **R5 快照读**：跨线程读共享结构时，取一份不可变快照（列表/结构的副本）再遍历，
  不要边读边等写者改。
- **R6 取消是轮询信号**：`util/timeout` 的可轮询信号不是 `AbortSignal`
  （`history/2026-12-harness-history.tar.gz`（log.md §4.4）），工作线程必须自己在明确窗口里检查。

## 3. 已知的不支持

- 并发 `activate` / `deactivate` 同一棵 context 树；
- 多线程直接写 host context 的服务表（无锁，见 `history/2026-12-harness-history.tar.gz`（log.md §4.4））；事件总线
  的 hook 表有锁，但监听器回调本身不得阻塞；
- 在持锁回调里再次进入同一把非递归锁。

## 4. 怎么验证

- **静态**：无。静态守卫已于 2026-12-01 撤销；结构与边界靠评审与下列运行用例。
- **并发压力（模型样例）**：eikonal 侧的 `check-chat-log` 用 8 线程 × 50 条追加，
  断言消息一条不丢、事件序号连续；同一形状可以搬到 harness 的服务注册表上
  （当前未做，列为后续项）。
- **运行**：`./run-tests.sh` 的全部 166 个 `/tests` system 必须绿；本地重试入口见 `tools/ci-test.sh`。

## 5. 压力测试与后续

2026-12-01 P2 收口后：

1. **会话日志**已有 `handle-parallel-drains-persist-each-routed-event-exactly-once`
   （`native/session-persistence-jsonl/tests/storage.lisp`）：2 个 drainer × 12 轮
   × 20,000 条事件，断言每个 seq 恰好落一次、游标不漂移。这覆盖的是**存储层的
   受支持并发**；`session-append` 本身仍是单写者，直接多线程写不在契约内。
2. **工具注册表**没有新增并发写测试：R1 明确注册是单写者。运行时只读快照由
   现有注册/解析套件覆盖；不要为“看起来有并发”给哈希表加锁。
3. **并行 dispatch**新增
   `a-large-parallel-group-keeps-model-order-without-leaving-workers`
   （`native/agent-loop/tests/tool-calls.lisp`）：32 个 parallel-safe 调用、cap 8，
   断言 call/result 模型序、每个 body 恰好一次、无遗留 worker。既有的
   rendezvous 用例（3 个 body 必须同时到齐、后完成先提交仍按模型序）继续保留。
4. **持锁不回调**仍未做成静态检查。`check-*` 系列已撤销；若要做，应作为新的
   可选 lint，而不是恢复全局门禁。

真正的未支持项仍是 §3 列出的三项；§5 的测试只证明受支持路径，不把未定义行为
变成承诺。
