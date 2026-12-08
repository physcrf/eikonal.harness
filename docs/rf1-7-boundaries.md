# RF1.7 · 移交给 RH2.1 / RH2.4 的输入

> 2026-12-08，来自 eikonal 侧 [RF1](../../eikonal/documentation/archive/2026-12-archive-batch4.tar.gz)（包内 `2026-12-RF1-regression-fixes.md`） §RF1.7。
> 这是**输入清单**，不是设计：三条边界归 RH2.1，API 收窄归 RH2.4。
> 这里不放「先红」的套件：三条都还没修，接进 `run-tests.sh` 只会让整条命令常年
> 红着、且没有 owner；RH2.1 开窗时把它们变成正式失败测试并一起修掉。

## 1. 三条回合边界

### 1.1 排队回合的预算随动态绑定丢失（2026-12-08 已修）

- **现象**：`run-turn` 把 `*turn-max-steps*` / `*turn-max-wall-ms*` /
  `*turn-max-tokens*` / `*turn-max-cost*` / `*turn-prices*` 绑在 `let` 里
  （`boot/turn/src/turn.lisp:244`），然后 `agent-followup`
  （`:253`）把消息塞进 inbox。当前回合还在跑时，`agent-send` 只是排队
  （`native/agent-loop/src/agent.lisp:365-367`，`:next-turn t`）；排队的那一回合
  在**当前回合结束后**由驱动接手，已经离开那个 `let`，于是预算全是 NIL（不设限）。
- **为什么现在看不出来**：单线程同步驱动「wake-up 在 followup 里跑完」时，
  只有「回合进行中再 run-turn」才会走到排队路径；编辑器/子 agent 并发下会。
- **失败测试草案**（RH2.1）：
  1. 用一个会在工具里阻塞的脚本化 provider 起第 1 回合；
  2. 另一线程调用 `run-turn`（`max-steps 1`）投第 2 条消息；
  3. 放行第 1 回合，读第 2 回合的 `turn/end`：
     期望 `(:kind :budget :budget :max-steps :limit 1)`，
     当前会得到 `(:kind :completed)`（或不受限跑完）。
- **归属**：RH2.1（预算与消息归属）；修复方向是让预算跟着**消息**走
  （消息上带 policy），而不是跟着调用者的动态绑定。
- **状态**：已修（RH2.1 第三片）。`RUN-TURN` 把预算注册到它排队的消息上
  （`AGENT-REGISTER-TURN-OPTIONS`，按消息对象 EQ 存），驱动的回合入口
  （`%KICK`）在 `%TURN` 前按该消息的选项动态绑定预算 specials；消息被消费后
  清除。排队回合因此拿到自己的预算，而不是 NIL。
- **仍未做**：恢复策略（`:recovery-policy`）还是调用者动态范围；排队回合的策略
  没有跟消息走。要修需要 agent-loop 认识 tools 的 policy，会引入依赖环；
  目前排队回合用部署默认策略（`DEFAULT-RECOVERY-POLICY`）在下一回合也不生效，
  记录为已知限制。

### 1.2 `max-steps 0` 后 prompt 留在 inbox（2026-12-08 收敛为契约）

- **现象**：`max-steps 0` 时预算检查在开第一步之前就命中
  （`agent.lisp:722-733`），`turn-exit` 从 `%turn` 返回，cleanup 写
  `turn/end :kind :budget`；但那条 user message 没有被任何 step 消费，仍在
  inbox 里（`inbox-next-step`，`:795`/`:801` 只在 turn-ends 后检查取空）。
- **后果**：再调一次 `run-turn "next"` 时，第一条 prompt 仍pending，会和第二条
  一起进模型 —— 同一条用户消息被算两遍（转录/计费/工具副作用都可能重复）。
- **失败测试草案**：
  1. `run-turn` `:max-steps 0`，断言 `turn/end` 是 `:budget` 且 inbox 为空
     （或消息被标成 `:dropped`/`:deferred` 并可查）；
  2. 再 `run-turn "next"`，断言模型只看到 "next"；
     当前会看到两条。需要脚本化 provider 记录 request messages。
- **归属**：RH2.1，与 1.1 同窗（消息归属是同一个数据结构问题）。
- **状态**：已收敛为契约（RH2.1 第二片）。`run-turn` 要求预算为正数：`max-steps 0`
  在碰 agent 之前报参数错误，不会再有「0 步回合」把消息留在 inbox。真正执行预算的
  仍是 agent-loop 的 special；「预算跟着消息走」留给 1.1。

### 1.3 `run-turn` 返回旧回合的 reason（2026-12-08 已修）

- **现象**：`run-turn` 的第二返回值从**整条会话**末尾往前找最后一个
  `turn/end`（`turn.lisp:256-262`），没有按本次调用开启的回合号过滤。
  如果本次调用根本没开回合（排队 / 在 `:turn/start` 之前被拒），它会把**上一个
  回合**的 reason 当成本次结果返回。
- **失败测试草案**：
  1. 第 1 回合正常 `:completed`；
  2. 第 2 回合在 `turn/start` 之前被拒（例如 agent 正在处理另一回合、或
     `agent-cancel` 抢在 turn start 前），断言 `run-turn` 第二值是 NIL
     （或新的 `:queued`/`:rejected`），不是第 1 回合的 `:completed`；
  3. 可直接断言「第二值的 `:turn` 等于本次调用产生的 turn 号」。
- **归属**：RH2.1；修复方向是 `run-turn` 扫描时从 `turn-number` 边界开始，
  或由驱动把本次 reason 直接回传。
- **状态**：已修（RH2.1 第一片）。`run-turn` 起回合前算 `expected-turn`，第二值只
  匹配该 turn 的 `turn/end`；`turn-metrics` 加 `:turn` 过滤。测试
  `turn-reason-is-about-the-call-s-turn`（boot.turn/tests）。

## 2. RH2.4 的 API 清单

### 2.1 导出面：86 个，不是「七入口」

`api/src/package.lisp` 的 `:export` 当前 **86** 个名字（脚本数过），其中只有
开头七个是入口：

```
open-session run-turn register-tool on-event approve checkpoint define-context-provider
```

其余 79 个分四类（清单见 `api/src/package.lisp`）：

- **host/tree 内部对象**：`agent-ctx`、`agent-session`、`context-get`、
  `context-root`、`context-fiber`、`host-tree-p`、`tree-entries`、`tree-host`、
  `generation-mount`、`preset-mount-tree`、`entry-options`、`entry-service`；
- **native 服务常量（13 个）**：`+agents-service-name+`、
  `+agent-presets-service-name+`、`+goal-service-name+`、`+default-models+`、
  `+permission-presets-service-name+`、`+plan-mode-service-name+`、
  `+sandbox-policy-service-name+`、`+session-projections-service-name+`、
  `+subagents-service-name+`、`+persona-prefix-section+`、
  `+system-prompt-service-name+`、`+tool-runtime-service-name+`、
  `+workflow-engine-service-name+`；
- **native 类型/条件**：`user-question-error`、`tool-approval-refused`、
  `tool-approval-refused-outcome`、`plan-mode-error`、`goal-error`；
- **执行/projection 细节**：`execution-agent`、`execution-name`、
  `execution-arguments`、`execution-call-id`、`execution-signal`、
  `session-derive-messages`、`session-header*`、`session-projection-registry-state-of`、
  `content-block-id`、`last-assistant-stream-chunk`、`catalog-model-*`、
  `tool-runtime-resolve`、`tool-runtime-restrict`、`tool-set-definitions` 等。

包本身还有 **17 个 `:import-from`** native 系统的 form（服务名、条件、`define-tool`），
所以「API 包不依赖 native」这条不成立。

### 2.2 `approve` / `checkpoint` 名不副实

- `approve (session policy)` = `set-approval-policy`
  （`api/src/index.lisp:24`）：它设置**策略**，不是对某个待批请求做决定；
  真正的审批事件是 `APPROVAL/REQUEST`（见 2.3）。
- `checkpoint (store session)` = `session-store-flush`
  （`api/src/index.lisp:28`）：它是**落盘 flush**，不产生 checkpoint 标记；
  `turn/checkpoint` / `last-turn-checkpoint` / `rollback-to-checkpoint` 是另一套
  （`boot/turn/src/turn.lisp`），API 名字指向了错的东西。

### 2.3 GUI 绕过 API 的 `find-symbol`

`eikonal/code/chat/harness/harness-interaction.lisp` 里两处按符号名找事件：

- `:76` `(find-symbol "USER-QUESTIONS/REQUEST" +user-questions-package+)`
- `:225` `(find-symbol "APPROVAL/REQUEST" +approval-package+)`

两者都不在 API 的 86 个导出里，所以「GUI 全走 API」的探针看不到它们。RH2.4
收窄导出面时，先把这两个事件做成 API 值，再删 `find-symbol`。

## 3. 验收口径（本线只做到这里）

- 三条边界：**现象 + 证据 + 失败测试草案** 已记录；正式失败测试与修复归 RH2.1。
- API 清单：导出数（86）、native 泄漏（13 常量 + 5 条件）、`approve`/`checkpoint`
  语义错位、两处 `find-symbol` 绕过，已作为 RH2.4 §1 的输入。
