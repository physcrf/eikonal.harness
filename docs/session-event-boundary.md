# 会话事件边界：wire 存储 + typed reader

> 状态：decided（2026-11-08）。回答 LP1 slice 1a（见
> [`eikonal/documentation/tasks/LP1-deep-lispification.md`](../../eikonal/documentation/tasks/LP1-deep-lispification.md) §1.1）。
> 相关：[`plist-boundary.md`](plist-boundary.md)、[`lispification-status.md`](lispification-status.md)。

## 0. 一句话

**durable log 存 wire plist，读者走 typed accessor；`cons` 方法是唯一的解码缝，
不是遗留。** 目标不是「日志里没有 plist」，而是「codec 之外没有人直接读事件 plist」。

## 1. 问题

这份决定写下时（2026-11-08 迁移前），`session-events` 默认返回 wire plist，
`session-at` 同样；`session-append` 写入的也是 plist。同时 `event-type`/`event-seq`/`event-time`/`event-data` 这些 accessor 对 plist 和
decoded event 都成立。于是同一层有两个入口：

- 走 accessor：对两种表示都对，但读的是哪一种是隐式的；
- 直接 `getf`：只对 plist 对，遇到 decoded event 就静默拿 NIL。

## 2. 三个方案

| 方案 | 内容 | 代价 |
|---|---|---|
| A. wire-first（现状） | 日志存 plist，accessor 双分派 | 两个入口；无法从代码看出喂进来的是哪种表示 |
| B. object-first | 日志存 decoded event，store 时 encode | 对象仍要保留 `raw` 才能逐字节回放（内存 ×2）；每次落盘都 encode；18+19 个调用点与测试全动 |
| **C. wire 存储 + typed reader** | 日志仍是 plist；读者只用 accessor；`cons` 方法是唯一 seam | 每个读者要么 `:decode t`，要么接受延迟解码；seam 永久存在 |

## 3. 为什么不是 object-first

1. **逐字节回放需要 raw**。decoded event 的 `raw` 就是源 plist；把它丢掉，未知键和键序
   就没了。保留它，每个事件同时有 plist 和对象，内存比现在差。
2. **日志本来就是 durable wire**。JSONL 是外部契约（旧会话文件、上游兼容），把存储层
   做成运行时对象，等于把两个关注点合并。
3. **收益不在存储**。消费者要的是「读事件时不用猜表示」，不是「日志里没有 list」。
4. **成本在测试面**：改默认值会动 18 个 `session-events` + 19 个 `session-at` 调用点和
   大量 `(getf event …)` 断言，换来的只是同一份数据的另一种内存形状。

## 4. 为什么不是 A

现状允许 `(getf event :type)` 这类代码存在，而且它**只在 plist 上对**；一旦调用方拿到
decoded event，它静默返回 NIL。这不是「双表示」的错，是**双入口**的错。

## 5. 规则（C）

| # | 规则 |
|---|---|
| S1 | `session-append` 只存、只冻结 wire plist；durable 格式不变 |
| S2 | 读者只经 `event-type` / `event-seq` / `event-time` / `event-data` / `event-surface-op` / `event-source-event-seqs` / `event-ignorable` 取 envelope |
| S3 | `cons` 方法只允许出现在 `core/session/src/types.lisp` 与 `event.lisp`（唯一 seam）；其它模块不得新增 |
| S4 | 需要 payload 时用 `event-data` + `json-object-field`，或 typed accessor（`user-message-event-message` 等）；不写 `(getf event :data)` |
| S5 | `session-events` / `session-at` 默认返回对象；要 wire 就显式 `:decode nil`。翻转前预算（已退役）已把每个调用点逼到表态（production 0 / tests 0），所以翻转
不改变行为；默认由 `core/session/tests` 的 default test 钉住 |
| S6 | codec 模块（`session-format-*`、`session-persistence*`、`session-query`）可以直读 plist——它们就是 wire 层 |
| S7 | `fold-surface` 与 `session-projection` 的 `:apply` 是 wire 层：前者按 key 存在性校验 `surface-op`，后者把 plist 直接交给投影定义。喂 typed event 会在 `surface-op-of` 报 `surface-marker-missing`；这些消费者显式 `:decode nil`，要迁得单独做一次 |

## 6. 迁移记录

- **2026-11-08 已迁**：`context/time-context/src/fold.lisp`。它的 `apply-time-context`
  原来只吃 plist，projection 只好把 typed event 重新拼成 plist 再喂进去；改成 accessor
  后 projection 直接传事件，少一次分配，并新增一条 decoded-event 测试。
- **2026-11-08 复核**：object-first 迁移把 production **与 tests** 的 reader 全部
  写成显式 `:decode`（预算 0/0），并在 `session-projection` 上撞到 S7——`fold-surface` 收到 typed event
  后把 `surface-op` 读成缺失。结论：surface fold 与 projection 保持 wire，reader
  才取对象；`tools/session-readers.budget` 随后把 production 与 tests 都压到 0，
  默认值已翻转，脚本与预算已退役。
- **不迁 `schedule/schedule`**：它是叶子，加 `core.session` 依赖会把方向反过来；
  它的契约本来就是「EVENTS 是 `:type`/`:data` 的 plist 日志」，调用方传 wire。
- **`repair.lisp` 是 seam 内部**（改的是自己刚拼的 plist），
  **`session-log-deepseek` 是 codec**（往 JSON 写 `surfaceOp` 等）——两者都不迁。
- **判据**：`session-format-*` / `session-persistence*` / `session-query` /
  `session-log-deepseek` / `schedule/schedule` 以及 `core/session` 的 seam 之外，
  生产代码里的 `(getf <event> :type|:seq|:time|:data|…)` = 0。目前 192 处全部落在
  这些具名位置。

## 7. 不做什么

- 不删 `cons` 方法：它就是 seam；删了要么逼所有读者 `:decode t`，要么把日志改成对象。
- 不翻 `session-events` 的默认值。
- 不给事件对象加 `deep-freeze`：日志里的 plist 已经冻结，对象只读槽由约定保证。
