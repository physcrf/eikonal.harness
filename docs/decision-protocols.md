# 三套 decision：哪一套是对象，哪两套保留为协议

> 状态：决定（2026-12-01，P2 收口；2026-12-04 复核 producer 路径）。回答 `tools/stats.py` 里 `decision getf = 44`
> 为什么不再作为迁移目标。相关的边界规则见
> [`history/plist-boundary.md`](history/2026-12-harness-history.tar.gz)、错误投影见
> [`condition-outcome.md`](condition-outcome.md)。

## 0. 一句话

**只有 `tools/pre-execute` 的审批 decision 是对象（`TOOL-DECISION`）。**
`agent/pre-step` 与 `tools/post-execute` 的两套 decision 是**插件 waterfall 的
组合协议**，保留 plist；它们的 `getf` 是协议读取，不是漏迁移。

## 1. 三套形状

| 协议 | 产生者 | 消费者 | 形状 | 现状 |
|---|---|---|---|---|
| `tools/pre-execute` | 审批/策略 listener | `prepare-execution` | `TOOL-DECISION`（kind/reason/info/source/ask） | **对象**，D1.3 |
| `agent/pre-step` | 预步骤 listener | `native/agent-loop`、skill/goal/plan/context 等 | plist：`:kind`（`:enter`/`:reject`）、`:messages`、`:assembly`、`:starts-request-series` | **plist** |
| `tools/post-execute` | post 策略 listener | `post-execute` | plist：`:kind`（`:accept`/`:block`）、`:content`、`:value`、`:feedback`、`:additional-contexts` | **plist** |

## 2. 为什么后两套不对象化

1. **它们是 composition protocol，不是一条封闭的工厂出口。** 一个 listener 调用
   `next` 拿到内层 decision，可能读它、改它、再返回给外层；对象化会把每一次
   listener 边界都变成一次对象↔plist 转换，或者要求所有第三方 listener 同时迁移。
2. **形状是开放的。** `agent/pre-step` 的 `:assembly` 是 prompt 视图，
   `tools/post-execute` 的 `:additional-contexts` 是消息向量；它们不是简单的
   kind/reason 闭集，强行对象化会把一个组合协议变成第二套框架。
3. **没有外部 wire 消费者。** 两者都只在 image 内跨插件；真正跨界的失败仍由
   `tool-result` / `event` / `llm` / config 四个出口的 codec 投影。
4. **计数不是债务。** `tools/stats.py` 的 44 处是已知、可解释的协议读取。把它
   归零的正确方式不是把 `getf` 藏进宏，而是等协议本身需要对象时再开切片。

## 3. 什么时候重新考虑

- `agent/pre-step` 需要被跨进程/跨语言消费者读取；
- `tools/post-execute` 需要表达新的、可类型检查的闭集（例如一个 approval-like
  三态），并且所有生产 listener 能同批迁移；
- 出现一个真实的第三方插件生态，愿意接受 breaking 的 listener 签名。

在那之前，新增代码的规则：

- 新的 `tools/pre-execute` 决定用 `TOOL-DECISION`；
- 新的 `agent/pre-step` / `tools/post-execute` 决定沿用上表 plist，并在文件头写明
  字段；不要为它们新增第二个对象表示；
- 不要把 `tools/stats.py` 的 `decision getf` 当成失败门禁；它只打印。

## 4. 与 D1 判据的关系

D1 的出口是“`exec getf` 为 0；审批 decision 为对象”。这两项都已达成。
`decision getf 44` 统计的是另外两套协议；D1 文档与
[`history/deepening-roadmap.md`](history/2026-12-harness-history.tar.gz) 已把它标成已知、非 D1.3 范围。
本文件把“保留”从一句注释升级为决定：不是暂缓，而是**有意保留**，直到 §3 的
条件出现。
