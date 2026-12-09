# getf 边界：剩余 4,510 处在哪里（RH3.2 现状）

> 2026-12-09。白名单（[`tools/getf-allowlist.txt`](../tools/getf-allowlist.txt)）已收
> wire codec 与历史落盘格式；`audit-native.py` 的 I1 报 **4,510 处 / ~720 文件**
> 在 allowlist 之外。本文件按模块说明这些 getf 的性质，避免把“设计选择”误当成
> “待修 bug”。

## 1. 已归入 wire 的

以下模块的 getf 读写的是**冻结的 wire**（JSON 请求/响应、事件负载、历史格式、
配置对象），已在 allowlist 或按同一理由处理：

- `native/session`（事件负载）、`native/session-persistence-jsonl`（event line）、
  `session-format-v3-to-v4`（历史迁移）——见 allowlist。
- `native/llm` / `native/llm-deepseek`：message / chunk / usage / request body 是
  provider wire；`call-config` 是**公开的** plist API（CLI、eikonal 都按 plist 传）。
- `native/tools` / `native/tool-bundle`：tool 参数（JSON）与 schema 是 wire；
  `execution` 已有 typed 类，plist 只在边界。
- `native/token-meter`：usage sample 是 provider wire。

## 2. 公开 plist API（有意保留）

- `call-config`（`native/llm`）、`driver config`（`boot/*`）、`settings` 写入输入、
  `scenario` 定义——这些是宿主/CLI 的稳定形状，改成类会破坏公开契约。
- `session-query` 的 filter AST 在文件头明写 “Filters are keyword plists”；`compaction`
  的 region/offload 形状同样在文件头登记。它们是**内部 DSL**，但 DSL 本身要可打印、
  可 diff，plist 是有意选择。

## 3. 仍在内部的（后续可对象化）

按 getf 数量排序，下一批候选是：

| 模块 | 约数 | 说明 |
|---|---|---|
| `native/agent-preset-registry` | 337 | instruction change/file 描述符；文件头仍写“是 plist”，对象化需同步改契约 |
| `native/agent-loop` | 170 | 请求/结果 plist 在循环内传递；边界是 call-config |
| `native/commands` | 157 | 命令参数与 plan 行；多数来自 wire |
| `native/skill` | 87 | frontmatter 解析后的定义是 plist |
| `native/fs` | 67 | JSON 配置与观察事件 |
| 其余 | — | 单文件 < 60，按触及时处理 |

## 4. 结论

- RH3.2 的**可执行**部分（四出口 typed、白名单、bench 不退化、fixtures 不变）已完成；
  剩余是**设计级迁移**：把公开 plist API 与内部 DSL 逐模块换成 typed 记录，需要同时
  改契约文档和下游宿主，不能机械替换。
- 新增代码的规则保持不变：wire 出口之外不新增 plist 协议；内部值优先 typed 类。
- 维护方式：每次动到某个模块时，按本表降一行 getf，并更新 I1 的外部计数。
