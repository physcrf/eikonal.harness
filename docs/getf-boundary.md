# getf 边界：剩余 4,362 处在哪里（RH3.2 现状）

> 2026-12-09；2026-12-20 复核；2026-12-30 按 `python3 tools/audit-native.py` 复核。
> 白名单（[`tools/getf-allowlist.txt`](../tools/getf-allowlist.txt)）已收 wire codec 与
> 历史落盘格式；`audit-native.py` 的 I1 当前报 **4,362 处 / 703 文件** 在 allowlist
> 之外（以该命令输出为准）。本文按模块说明这些 getf 的性质，避免把“设计选择”误当成
> “待修 bug”。

## 1. 已归入 wire 的

以下 getf 读写的是**冻结的 wire**（JSON 请求/响应、事件负载、历史格式、配置对象）：

- `native/session`（事件负载）、`native/session-persistence-jsonl`（event line）、
  `session-format-v3-to-v4`（历史迁移）。
- `native/llm` / `native/llm-deepseek`：message / chunk / usage / request body 是
  provider wire；`call-config` 是**公开的** plist API。
- `native/tools` / `native/tool-bundle`：tool 参数与 schema 是 wire；`execution` 已有
  typed 类，plist 只在边界。`native/token-meter`：usage sample 是 provider wire。

## 2. 公开 plist API（有意保留）

`call-config`（`native/llm`）、`driver config`（`boot/*`）、`settings` 写入输入、
`scenario` 定义——宿主/CLI 的稳定形状，改成类会破坏公开契约。`session-query` 的
filter AST 与 `compaction` 的 region/offload 形状是内部 DSL，文件头已登记；DSL 要可
打印、可 diff，plist 是有意选择。

## 3. 仍在内部的（后续可对象化）

| 模块 | 约数 | 说明 |
|---|---|---|
| `native/agent-preset-registry` | 337 | instruction change/file 描述符；对象化需同步改契约 |
| `native/agent-loop` | 175 | 请求/结果 plist 在循环内传递；边界是 call-config |
| `native/commands` | 157 | 命令参数与 plan 行；多数来自 wire |
| `native/skill` | 87 | frontmatter 解析后的定义是 plist |
| `native/fs` | 67 | JSON 配置与观察事件 |
| 其余 | — | 单文件 < 60，按触及时处理 |

## 4. 结论

RH3.2 的**可执行**部分（四出口 typed、白名单、bench 不退化、fixtures 不变）已完成；
剩余是**设计级迁移**：把公开 plist API 与内部 DSL 逐模块换成 typed 记录，需同时改契约
文档和下游宿主，不能机械替换。新增代码规则不变：wire 出口之外不新增 plist 协议；
内部值优先 typed 类。维护方式：动到某模块时按本表降一行 getf，并更新 I1 的外部计数。
