# Stage B：registry 内部对象化（把 core/tools 的 getf 收到 ≤129）

> 状态：2026-11-06 建立；B1 已落地（含 scheduler）。对应
> [`tools-slice-plan.md`](tools-slice-plan.md) 的 Stage B 与
> [`plist-boundary.md`](plist-boundary.md) §5 的切片 1 数值出口。
> 这是切片 1 的第二半：第一半（typed tool/args，M0–M3）已经完成。

## 0. 一句话

registry 的**公共入口仍答 definition plist / wire 结果**，但内部 state 逐块换成
struct；每换一块，`core/tools` 的 `getf` 只降不升，直到从 258 收到 ≤129。

## 1. 现状

- 切片开工基线：`core/tools/` **258 getf / 136 plist**。
- B1（2026-11-06）：`tool-view`、`fused-signal`、`cancellation-state`、`tool-scheduler`
  四个内部 plist 换成 struct，**233 / 131**；`core/tools` 283 个用例 0 失败。
- 还没动的是跨模块协议 plist：`exec`（53 处）、`result`（23）、`input`（16）、
  `parent`（12）、`decision`（12）等。它们不是“内部 state”，换之前要先钉住边界。

## 2. 分块与顺序

| 块 | 内容 | 现在 | 出口 |
|---|---|---|---|
| **B1 内部 state** | `view` / fused signal / cancellation state / scheduler | ✅ 233 / 131 | 四项都有 struct，测试全绿 |
| **B2 result 管线**——部分完成（2026-11-07） | `materialize-final-result`、`normalize-dispatch-result` 入口统一 `tool-result-from-plist`，内部只读 accessor；出口仍是 wire plist。剩 `apply-projected-content` / `post-execute` / `tools/result` 观察者路径 | 23 → 已降 14 | result plist 只在工具边界出现一次 |
| **B3 execution context**——已起步（2026-11-07） | `execution` struct + `execution-from-plist`/`execution-to-plist` 已落；`mark-canonical`/`notify-result`/`service-ask`/`normalize-dispatch-result` 已走 accessor，waterfall 仍收 wire plist | 53 → 剩 36 | registry 内部 0 处 `getf exec` |
| **B4 入口/决策** | `input`、`parent`、`decision` 视收益再定；跨 seam 的不强求 | 16 + 12 + 12 | 能换的换，换不动的写进“允许的边界” |

B2 和 B3 不同时做：B2 改结果形状，B3 改执行形状，混在一起一个测试失败就分不清是谁。

B2/B3 都必须在 waterfall 处把对象转回 plist：`tools/execute`、`tools/post-execute`、
`tools/result` 的监听器是插件，收的是 result/exec plist。对象只在两个 waterfall 之间活着，
不能把插件协议一起改掉——那是切片 5 的范围。

## 3. 允许保留的 plist（出口清单）

以下**不算违约**，检查脚本的预算也不为它们归零：

- **工具边界**：`tool-runtime-execute` 的入参和返回值；`execution-plist` 交给 body 的
  `:signal` / `:agent` / `:call-id`；presenter 拿到的 wire args。
- **wire 对象**：JSON Schema、tool definition、content blocks、session 事件。
- **跨服务协议**：approval `decision`、sandbox 输出。这些由别的系统产出，
  换 struct 是跨仓/跨切片的改动，不在本计划内。

## 4. 判据

- 每一步：`core/tools` 套件 283 个用例 0 失败；`web/tool-web` 79、`fs/tool-fs` 174、
  `shell/tool-bash` 76 作为回归。
- `python3 tools/check-plist-boundary.py` 的 `core/tools` 行只降不升；
  B2/B3 各自至少降 20，最后一行 ≤129。
- 不新增“把 getf 藏进宏/函数”的写法；struct 的 accessor 必须是真的槽。
- 公共 API 不变：`tool-runtime-get` 仍答 definition，`tool-runtime-execute` 默认仍答 plist。

## 4.1 B2 进度（2026-11-07）

- 已完成：`materialize-final-result`、`normalize-dispatch-result`、`post-execute`
  的入口对象化；`core/tools` getf 238 → 222，预算同步收紧到 222/133。
- `post-execute` 的 waterfall 仍收 wire plist，返回后由 `finish-scheduled-execution`
  继续 materialize；`apply-projected-content` / `apply-final-content` 是 tool author
  边界，按计划保留 plist。
- `%aborted-result` 的 prior 读取也对象化；`core/tools` getf 238 → 221，
  预算 221/133。B2 的入口/出口段已收口，剩余 getf 在 tool author 的
  projector/finalizer 边界与 exec 读取（B3）。

## 5. 不做什么

- 不改工具 authoring 层（M0–M3 已完成）。
- 不动 KEEP 桶的 provider。
- 不为了数字把跨服务协议强行对象化；那会变成第二个跨仓工程。
- 不在同一步里改 registry 的调度、审批或重试语义。
