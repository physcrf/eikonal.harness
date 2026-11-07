# 并发契约：单写者、叶子锁、快照读

> 状态：contract（2026-11-07 建立）。回答 `eikonal/documentation/refoundation-roadmap.md`
> §4.6 P2 的第三条：把「每服务单写者 + 锁序」写下来，并给出可复跑的检查。
> 背景事实见 [`../log.md`](../log.md) §4.4（同步化与并发带来的差异）。

## 0. 一句话

harness 是**单写者**模型：注册表与插件状态只由拥有上下文的那个线程（boot/driver）
写；其它线程只做只读访问或提交消息。框架内部的锁只有 `util/threads` 那几把，
彼此不嵌套，**持锁期间不调用用户代码**。

## 1. 线程与所有权

| 角色 | 拥有什么 | 允许做什么 |
| --- | --- | --- |
| boot / driver 线程 | context 树、插件激活、工具注册表、会话日志写 | 所有写操作 |
| 工具工作线程（`lparallel`） | 一次工具调用的 body | 只读注册表、返回结果；不激活/卸载插件 |
| 观察者 / 回调线程 | 无 | 只读快照；要改状态就投递回 driver |
| eikonal 侧线程（chat） | 自己的 chat session | 通过 `chat-append` 等带锁入口写 |

依据：`cordis/src/reflect.lisp`、`service.lisp` 的注册发生在插件 `activate` 里；
`core/tools/src/index.lisp` 的并行 dispatch 只把**工具体**交给工作线程，扇入端
单线程（`log.md` §4.4）。

## 2. 规则

- **R1 单写者**：任何服务实例同一时间只有一个写线程。多写者不是「慢」，是未定义。
- **R2 注册表只增不删地读**：插件/工具注册表在激活期写；运行期对它的并发读安全，
  因为条目以不可变值替换，不原地改。
- **R3 唯一同步表**：`cordis` 的事件钩子表用 `:synchronized t`（`events.lisp`）；
  其它哈希表不同步，跨线程写必须由调用方串行化。
- **R4 叶子锁**：`util/threads` 的 mutex 只在数据结构内部持有；**不得**在持锁时
  调用回调、插件方法或任何用户代码（避免锁序反转与重入死锁）。
- **R5 快照读**：跨线程读共享结构时，取一份不可变快照（列表/结构的副本）再遍历，
  不要边读边等写者改。
- **R6 取消是轮询信号**：`util/timeout` 的可轮询信号不是 `AbortSignal`
  （`log.md` §4.4），工作线程必须自己在明确窗口里检查。

## 3. 已知的不支持

- 并发 `activate` / `deactivate` 同一棵 context 树；
- 多线程直接写 `cordis` 的容器哈希表或 fiber store（无锁，见 `log.md` §4.4）；
- 在持锁回调里再次进入同一把非递归锁。

## 4. 怎么验证

- **静态**：`tools/check-lispification-stage.py` 的守卫覆盖结构与边界；
- **并发压力（模型样例）**：eikonal 侧的 `check-chat-log` 用 8 线程 × 50 条追加，
  断言消息一条不丢、事件序号连续；同一形状可以搬到 harness 的服务注册表上
  （当前未做，列为后续项）。
- **运行**：`./run-tests.sh` 的全部 167 个 `/tests` system 必须绿。

## 5. 后续

1. 给 harness 的会话日志/工具注册表各加一个同形状的多线程压力测试；
2. 把「持锁不回调」做成静态检查（`with-mutex` 体内出现 `funcall` / 方法调用就红）；
3. 用 `lparallel` 的并行 dispatch 跑一次真实的多工具并发用例，记录锁序。
