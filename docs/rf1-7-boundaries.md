# RF1.7 · 移交给 RH2.1 / RH2.4 的输入

<!-- doc-drift: frozen-snapshot -->

> 2026-12-08，来自 eikonal 侧 RF1（`2026-12-RF1-regression-fixes.md` 已归档到
> eikonal git 历史）§RF1.7。这是**输入清单**，不是设计：三条边界归 RH2.1，API
> 收窄归 RH2.4。三条边界当时都未修，没有先红套件；进 `run-tests.sh` 只会常年红着。
> 当前 API 面以 `api/src/package.lisp` 为准（2026-12-21 复核：现为 10 个入口，
> `approve`/`checkpoint` 别名已删除）；本文件的导出数、符号名是 2026-12-08 的记录。

## 1. 三条回合边界

### 1.1 排队回合的预算随动态绑定丢失（RH2.1 第三片，已修）

- 现象：`run-turn` 把预算 specials 绑在 `let` 里（`boot/turn/src/turn.lisp`），
  然后 `agent-followup` 把消息塞进 inbox。当前回合还在跑时 `agent-send` 只是排队
  （`:next-turn t`）；排队的那一回合在**当前回合结束后**由驱动接手，已离开那个
  `let`，预算全是 NIL（不设限）。单线程同步驱动只在“回合进行中再 run-turn”时
  走到排队路径；编辑器/子 agent 并发下会出现。
- 修复：`RUN-TURN` 把预算注册到它排队的消息上（`AGENT-REGISTER-TURN-OPTIONS`，
  按消息 id 存；inbox 往返后对象不再 EQ），驱动入口 `%KICK` 在 `%TURN` 前按该消息
  的选项动态绑定预算 specials；消息被消费后清除。
- 后续补齐（2026-12-15，`4bdca53`）：恢复策略（`:recovery-policy`）也随消息注册为
  不透明 `:turn-wrapper`，由驱动在排队回合前调用；turn options 改按消息 id 索引
  （inbox 往返会丢对象 EQ），排队回合因此不再只能用部署默认策略。测试在
  `native/agent-loop/tests/budget.lisp`。

### 1.2 `max-steps 0` 后 prompt 留在 inbox（RH2.1 第二片，收敛为契约）

- 现象：`max-steps 0` 时预算检查在开第一步之前命中，`turn-exit` 写
  `turn/end :kind :budget`；但那条 user message 没被任何 step 消费，仍在 inbox。
  再调 `run-turn "next"` 时第一条 prompt 仍 pending，会和第二条一起进模型。
- 修复：`run-turn` 要求预算为正数，`max-steps 0` 在碰 agent 之前报参数错误，不再有
  “0 步回合”把消息留在 inbox。真正执行预算的仍是 agent-loop 的 special；“预算跟着
  消息走”留给 1.1。

### 1.3 `run-turn` 返回旧回合的 reason（RH2.1 第一片，已修）

- 现象：第二返回值从整条会话末尾往前找最后一个 `turn/end`，没按本次调用开启的
  回合号过滤；本次调用没开回合时会把上一个回合的 reason 当成本次结果。
- 修复：起回合前算 `expected-turn`，第二值只匹配该 turn 的 `turn/end`；
  `turn-metrics` 加 `:turn` 过滤。测试 `turn-reason-is-about-the-call-s-turn`
  （`boot.turn/tests`）。

## 2. RH2.4 的 API 清单

### 2.1 导出面：86 个，不是「七入口」

`api/src/package.lisp` 的 `:export` 当前 **86** 个名字，其中只有开头七个是入口
（`open-session run-turn register-tool on-event approve checkpoint
define-context-provider`）；其余 79 个是 host/tree 内部对象、13 个服务常量、native
类型/条件与执行/projection 细节，清单见 `api/src/package.lisp`。包还有 **17 个
`:import-from`** native 系统的 form，所以“API 包不依赖 native”不成立。

### 2.2 `approve` / `checkpoint` 名不副实

- `approve (session policy)` = `set-approval-policy`（`api/src/index.lisp`）：设置
  **策略**，不是对某个待批请求做决定；真正的审批事件是 `APPROVAL/REQUEST`。
- `checkpoint (store session)` = `session-store-flush`：是落盘 flush，不产生
  checkpoint 标记；`turn/checkpoint` / `last-turn-checkpoint` /
  `rollback-to-checkpoint` 是另一套。

### 2.3 GUI 绕过 API 的 `find-symbol`

`eikonal/code/chat/harness/harness-interaction.lisp` 里两处按符号名找事件：
`USER-QUESTIONS/REQUEST` 与 `APPROVAL/REQUEST`。两者都不在 API 的 86 个导出里，
所以“GUI 全走 API”的探针看不到。RH2.4 收窄导出面时，先把这两个事件做成 API 值，
再删 `find-symbol`。

## 3. 验收口径

- 三条边界：现象、证据与状态已记录；正式失败测试与修复归 RH2.1。
- API 清单：导出数（86）、native 泄漏（13 常量 + 5 条件）、`approve`/`checkpoint`
  语义错位、两处 `find-symbol` 绕过，已作为 RH2.4 §1 的输入。
