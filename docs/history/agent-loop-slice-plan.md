# 切片 4（agent-loop）：turn / step / tool-call 与事件 payload

> 状态：2026-11-06 建立；P0（phase）、P1（turn/step）、P2（tool-call）、P3a/P3b/P3c
> （message payload）已落地。对应
> [`refoundation-roadmap.md`](../../eikonal/documentation/archive/2026-11-refoundation-roadmap.md) §4.4 切片 4；
> 数值出口见 [`plist-boundary.md`](plist-boundary.md) §5。
> 前置：切片 2 的事件信封（E0–E3）与切片 3 的 message 协议（M0/M1/M2a/M2c）已落地。

## 0. 一句话

回合状态现在是 `agent` 的 phase plist 加散落的 turn/step 数字；先让 phase 成为对象，
再给 turn / step / tool-call 立类，最后把 `:user/message`、`:assistant/message`、
`:tool/result` 的 payload 也类化——那一步同时解锁切片 3 暂停的 M2b。

## 1. 现状

- `react-loop-agent` 的 `phase` 是 plist `(:kind :idle|:maintenance|:running
  :signal … :turn n :step m :last-turn n :wake-requested b)`；约 30 处 `getf`/`setf getf`。
- turn / step 只是数字，工具调用散在 `tool/call` 事件与 `tool-result` payload 里。
- 事件 data 仍是 plist：`:user/message` 直接是 message plist，`:assistant/message` 是
  `(:turn :step :message :stream …)`。
- 棘轮基线：`core/agent-loop/` **198 getf / 113 plist**。

## 2. 分步

1. **P0 phase 对象化**——已完成（2026-11-06）：`agent-phase` 类 + accessor，
   `make-agent-phase` 构造器，`print-object` / `describe-object` 显示 kind/turn/step。
   `core/agent-loop/` 198 → 157 getf、113 → 108 plist；套件 2444 checks 0/0。
2. **P1 turn / step 类**——已完成（2026-11-06）：`turn` 与 `agent-step`（名字避开
   `CL:STEP` 的包锁）成为对象；phase 的 turn/step 槽持有对象，`phase-turn-number` /
   `phase-step-number` 给数值读取；turn/end 与 step/end 的原因记进对象，`print-object`
   输出 `#<TURN 3>` / `#<STEP 3.1>`。日志事件仍写 number，边界不变。
   getf 保持 157/108（P1 换的是状态形状，不是 plist 数量）。
3. **P2 tool-call 类**——已完成（2026-11-06）：新增 `tool-call-block`（id/name/
   arguments/raw），`content-block-type/id/name/arguments` 改泛型（plist 默认方法
   保留）；agent 的 `%step` 在选定 assistant 的 tool-call 块后 `decode-tool-call-block`，
   调度器/批处理只经 accessor 读，因此对象一路走到执行。其余 block tag 仍是 plist。
4. **P3 事件 payload**——**进行中**：
   - **P3a `:user/message`** 已完成（2026-11-06）：`user-message-event` 持有 typed
     message，`encode-event-data` 经 `encode-message`；envelope 的 `data` 槽仍存
     wire message，旧读者与日志零变化；`session-events :decode` 得到该对象。
     session 套件 1295 checks 0/0。
   - **P3b `:system/message` / `:assistant/message` / `:tool/result`** 已完成
     （2026-11-06）：`message-envelope-event` 三个子类，message 槽持 typed message，
     DATA 槽保留 wire plist；解码表注册三种类型。session 套件 1314 checks 0/0。
   - **P3c agent append 点** 已完成（2026-11-06）：`%step` 的 system / user /
     assistant 三类 append 改为 `make-message-envelope-event` / `make-user-message-event`；
     `session-append` 先 `encode-event-data` 再走原有校验与落盘，所以 envelope 校验
     看到的是 wire plist，双读暂无必要（seed 路径仍是 plist）。agent 套件 2444 checks 0/0。
   - **P3d tool/call + tool/result** 已完成（2026-11-06）：新增
     `tool-call-event`，batch 的 `%append-tool-call` 与 `%append-tool-result` 分别用
     它和 `make-message-envelope-event 'tool-result-event`；tool/result 的 message
     槽持 typed message，wire 不变。core 2158 / session 1314 checks 0/0。
   - 剩余：envelope 校验的 seed 双读可留到 M2b 一起做。
   这一步完成后，切片 3 的 M2b（构造器返回对象）可以继续。

P1 与 P2 可以同一窗口（文件重叠小）；P3 必须单独窗口，因为它动 session envelope 与
agent 的所有 append 点。

## 3. 文件所有权

| 文件 | 动作 |
|---|---|
| `core/agent-loop/src/agent.lisp` | P0 已完成；P1/P2 的 phase 持有对象 |
| `core/agent-loop/src/runtime-context.lisp` | P3 的事件 payload 读取 |
| `core/session/src/envelope.lisp` | P3 的 envelope 校验与 payload codec |
| `core/agent-loop/tests/` | describe 断言、turn/step 往返 |

## 4. 出口

- `(describe agent)` 能读出当前 turn/step/tool-call 状态（P1/P2）。
- `core/agent-loop/` 的 getf **198 → ≤115**（roadmap 的 stage 4 数值出口）。
- P3 后事件 payload 是对象，日志经 `encode-message` 落盘且 JSONL 逐字节不变。
- 每个 P 的提交都跑 agent-loop / session 两套；P3 另加全伞 load。

## 5. 不做什么

- 不重写驱动循环的调度语义；只换状态对象与 payload。
- 不把 request waterfall 的配置 plist 类化（切片 6）。
- 不把 provider 的 stream 记录再包一层；M2c 已经在 chunk 边界解码。
