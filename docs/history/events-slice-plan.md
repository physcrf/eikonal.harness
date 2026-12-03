# 切片 2（events）：typed event / envelope codec / handle-event

> 状态：2026-11-06 建立；E0–E3 已落地，切片 2 的信封层收口。消息/工具 payload 的类型化
> 留给切片 3/4。对应
> [`refoundation-roadmap.md`](../../eikonal/documentation/archive/2026-11-refoundation-roadmap.md) §4.4 切片 2 与
> §4.1「事件」一段；数值出口见 [`plist-boundary.md`](plist-boundary.md) §5。
> 前置：切片 1 的 authoring 层已完成（M0–M3），registry 内部对象化 B1 已落地；
> B2–B4 与切片 2 文件所有权不重叠，可并行。

## 0. 一句话

session 事件现在是一个 keyword plist；先给信封和 5 个最简单的事件类型立类与 codec，
让 `session-append` 内部拿对象、持久化仍写 JSONL、回放逐字节一致，再迁 agent loop 的 listener。

## 1. 现状

- 事件是 plist：
  `(:type :user/message :seq 3 :time … :data … [:surface-op …] [:source-event-seqs …] [:ignorable t])`；
  读取入口在 `core/session/src/types.lisp`（`event-type/seq/time/data/...`，全部 `getf`）。
- 构建入口是 `core/session/src/index.lisp` 的 `session-append`：它把 `type` + `data` + 可选
  surface 元数据拼成 plist，校验 JSON 可序列化后写日志、通知观察者。
- 类型词表在 `known-event-types.lisp`（63 个已知类型）；未知类型只有在带 `:ignorable t`
  时才允许回放。
- 事件数据的形状写在 `types.lisp` 头部注释里（`:turn/start` 的 data 是 `(:turn 1)` 等）。
- 棘轮基线：`core/session/` **169 getf / 36 plist**，`session/` **1811 / 239**。

## 2. 目标协议

```lisp
(defclass session-event ()
  ((type :initarg :type :reader event-type)
   (seq :initarg :seq :reader event-seq)
   (time :initarg :time :reader event-time)
   (data :initarg :data :reader event-data)
   (surface-op :initarg :surface-op :reader event-surface-op)
   (source-event-seqs :initarg :source-event-seqs :reader event-source-event-seqs)
   (ignorable :initarg :ignorable :reader event-ignorable)
   (raw :initarg :raw :reader event-raw)))     ; the wire plist this was read from

(defgeneric encode-event (event))              ; object → wire plist, byte-stable
(defgeneric decode-event (plist))              ; wire plist → object, type-dispatched
(defgeneric handle-event (handler event))      ; one listener's entry point
```

- `define-event` 宏：

  ```lisp
  (define-event turn-start :type :turn/start
    ((turn integer :required t)))
  ```

  生成 `turn-start-event` 子类（data 从槽编码）、`decode-event` 方法（按 `:type` 分派）、
  `handle-event` 的默认方法（调 `handler` 的 `handle-<type>`？由 E0 定，见 §3）。
- **未知类型**：`decode-event` 答 `raw-session-event`，`raw` 保存原 plist；`encode-event`
  直接答 `raw`，一个字节不动。前向兼容靠这一条。
- **字节稳定**：`encode-event` 默认答 `raw`；只有改过槽的对象才按声明顺序重建 plist。
  这是「回放逐字节一致」的实现方式。
- 5 个核心类型（E0 只做这些，data 全是标量/嵌套简单对象）：
  `:turn/start`、`:turn/end`、`:step/start`、`:step/end`、`:session/end-seed`。
  消息、工具调用、审批等留给切片 3/4 与各自的 listener 迁移。

## 3. 分步

1. **E0 协议**——已完成（2026-11-06）：`core/session/src/event.lisp` 落
   `session-event` / `raw-session-event` / `define-event` / `encode-event` /
   `decode-event` / `handle-event` 与 5 个核心类；`types.lisp` 的七个信封 accessor
   改成泛型 + plist 默认方法。测试 5 类往返、未知类型、presence、handler；生产路径零迁移。
   `encode-event` 是会话日志出口，`core/session/` plist 预算 36 → 40（getf 不变），
   按 plist-boundary §5 的出口例外登记。
2. **E1 `session-append` 收对象**——已完成（2026-11-06）：`session-append` 接受
   `SESSION-EVENT`，`define-event` 生成 `MAKE-<NAME>-EVENT` 构造器（可选槽带 supplied-p），
   对象与旧 `(type data …)` 路径写同一形状的日志事件。日志仍写 plist，观察者仍收 plist。
3. **E2 回放**——已完成（2026-11-07）：`session-events` 新增 `:decode` 关键字；
   `session-request-header` 与 `session-tool-history` 的 fold 改为逐事件 `decode-event`
   后用 accessor 读；未知类型仍落 `raw-session-event`。日志本身仍是 plist。
   新增「整段日志 decode→encode 与原日志逐元素相同」的测试。
   2026-11-08 复查：默认值已翻成对象（wire 显式 `:decode nil`），见
   [`session-event-boundary.md`](session-event-boundary.md) S5/S7。
4. **E3 agent loop 入口**——已完成（2026-11-07）：`runtime-context.lisp` 的
   `%events-newest-first`、`%system-nodes` 与 `session/event` listener 在入口
   `decode-event`；`inbox.lisp` 的 `%inbox-apply` 同样。分派仍是 `event-type`（5 类之外
   是 `raw-session-event`）；`handle-event` 作为扩展点保留，等 payload 类型化时再用。

E0 与 E1 可以同一窗口；E2/E3 各自一个窗口，因为都会碰 `core/session`。

## 4. 文件所有权

| 文件 | 动作 |
|---|---|
| `core/session/src/event.lisp`（新） | 类、`define-event`、codec、`handle-event` |
| `core/session/src/types.lisp` | 信封 accessor 改成泛型/兼容 plist；数据形状注释 |
| `core/session/src/index.lisp` | `session-append` 收对象；回放路径接 `decode-event` |
| `core/session/src/known-event-types.lisp` | 只加 `define-event` 的类型登记，不改词表 |
| `core/agent-loop/src/*` | E3 的 listener |
| `core/session/tests/` | 往返、未知类型、回放快照 |

同一窗口只动 `index.lisp` 或 `event.lisp` 之一；`types.lisp` 的 accessor 改动与 E0 同窗。

## 5. 出口

- `core/session` 套件全绿；新增「同一日志 encode→decode→encode 逐字节相同」的 property test。
- `:turn/start` 等 5 类有 `decode-event` 与 `handle-event` 方法；未知类型仍可回放。
- 棘轮：`core/session/` 与 `session/` 的 `getf` 只降不升；E0 不动生产计数，E1 起才允许下降。
- `session/` 的 1811 里，事件信封读取只占一小块；本片不承诺大幅下降，只承诺对象化入口。

## 6. 不做什么

- 不一次覆盖 63 个类型；只做 5 个核心信封。
- 不把 message/usage/tool-args 的 payload 类型化（切片 3/4）。
- 不改 JSONL 的 wire 形状；`encode-event` 必须能答回原 plist。
- 不把 `surface-op`、`source-event-seqs` 的算法并进事件类；它们仍是 session 的职责。

## 7. P1 追加（2026-11-07）

P1 的 typed event data 已越过本片「只做 5 个核心信封」的边界：message/tool-call
与 10 个次级类型（`session/title`、`working-directory/change`、`sandbox/mode`、
`todo/write`、`request/header`、`approval/policy`、`agent/inbox/spliced`、
`agent-preset/selected`、`delivery-accepted`、`subagent/model-selection-policy`）
也立了类；所有 typed accessor 带 `cons` 回退，生产 `(getf (event-data …))`
只剩 4 处 snapshot / image-offload 边界。见
[`refoundation-roadmap.md`](../../eikonal/documentation/archive/2026-11-refoundation-roadmap.md) §4.6 P1。
