# 三套 decision：哪一套是对象，哪两套保留为协议

> 状态：决定（2026-12-01，P2 收口；2026-12-04 复核 producer 路径；2026-12-21 重跑
> `tools/stats.py`）。
> 边界规则见 [`history/plist-boundary.md`](history/2026-12-harness-history.tar.gz)，
> 错误投影见 [`condition-outcome.md`](condition-outcome.md)。

## 0. 一句话

**只有 `tools/pre-execute` 的审批 decision 是对象（`TOOL-DECISION`）。**
`agent/pre-step` 与 `tools/post-execute` 是**插件 waterfall 的组合协议**，保留 plist；
它们的 `getf` 是协议读取，不是漏迁移。

## 1. 三套形状

| 协议 | 产生者 | 消费者 | 形状 |
|---|---|---|---|
| `tools/pre-execute` | 审批/策略 listener | `prepare-execution` | `TOOL-DECISION`（kind/reason/info/source/ask） |
| `agent/pre-step` | 预步骤 listener | `native/agent-loop`、skill/goal/plan/context 等 | plist：`:kind`（`:enter`/`:reject`）、`:messages`、`:assembly`、`:starts-request-series` |
| `tools/post-execute` | post 策略 listener | `post-execute` | plist：`:kind`（`:accept`/`:block`）、`:content`、`:value`、`:feedback`、`:additional-contexts` |

## 2. 为什么后两套不对象化

1. 它们是 composition protocol：listener 调 `next` 拿到内层 decision，可能读改再返回；
   对象化会把每个 listener 边界变成转换，或要求第三方 listener 同时迁移。
2. 形状开放：`:assembly` 是 prompt 视图，`:additional-contexts` 是消息向量，不是闭集。
3. 没有外部 wire 消费者；两者只在 image 内跨插件，跨界失败仍走四个出口的 codec。
4. `tools/stats.py` 的 `decision getf` 是已知、可解释的协议读取；正确归零方式不是把
   `getf` 藏进宏，而是等协议本身需要对象时再开切片。

## 3. 什么时候重新考虑与当前规则

重新考虑：`agent/pre-step` 需要被跨进程/跨语言消费者读取；`tools/post-execute` 需要
新的可类型检查闭集且所有生产 listener 能同批迁移；出现真实第三方插件生态，愿意接受
breaking listener 签名。

在那之前：新的 `tools/pre-execute` 决定用 `TOOL-DECISION`；新的 `agent/pre-step` /
`tools/post-execute` 决定沿用上表 plist 并在文件头写明字段，不新增第二个对象表示；
不要把 `decision getf` 当成失败门禁。

## 4. 与 D1 判据的关系

D1 的出口是“`exec getf` 为 0；审批 decision 为对象”，两项已达成。`decision getf 41`
统计另外两套协议；本文件把“保留”升级为决定：不是暂缓，而是有意保留，直到 §3 的
条件出现。
