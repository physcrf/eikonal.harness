# 会话格式（HN1.6）

> 状态：设计决定（2026-12-29，HN1.6.1）、v5 落地（HN1.6.2）与显式 dsh 交换
> （HN1.6.3）；实现分片见 §5。上游一致性已冻结
> （[`native-contract.md`](native-contract.md) §6），这里只决定原生会话的格式与
> dsh JSONL 的进出口。

## 0. 一句话

原生会话格式是**带版本号的 JSONL**：首行是原生头，其后每行一个 typed event 的 JSON
行；dsh JSONL（v4）和 v0–v4 迁移链只服务导入/导出，不再是运行时真相。

## 1. 为什么保留 JSONL

- 会话内容不可信；JSON 解析器没有 Lisp reader 的宏与对象构造面。s-expr 方案需要
  另写受限 readtable 并自己证明没有 reader 宏/对象构造，成本高、收益低。
- 现有无损 JSON codec 与 typed event codec 已覆盖事件行，内部仍只有对象表示；
  格式边界不需要第二套表示。
- 外部工具、迁移脚本与故障现场可以直接读 JSON 行，不必加载 Lisp。

## 2. 原生格式 v5

首个原生版本是 **v5**（dsh 停在 v4，不再跟随）。

- **头记录**：`:type :session`、`:version 5`、`:id`、`:created-at`、`:is-seeded`、
  `:delegation-depth`，以及现有的可选字段（`cwd`、`parent-session`、`origin`、
  `agent-preset`）。字段语义沿用 v4；v5 的身份由版本号定义。
- **事件行**：沿用当前 typed event 的 wire 行：`:type`、`:seq`、`:time`、`:data`，
  以及可选的 `:surface-op`、`:source-event-seqs`、`:ignorable`。恢复与审批决策
  （`:turn/recovery`、`approval/*` 等）就是普通 typed event，不另设侧表。
- **事件词表**：读取时按 `+known-session-event-types+` 校验；未知类型必须带
  `:ignorable true`，否则拒绝。任何会被写入的事件类型都必须同时在词表里——这条
  由 HN1.6.1 的回归测试守住（`:turn/recovery` 曾经漏掉，带恢复决策的会话因此读不回）。
- **校验边界**：读取不经过 `read`/`eval`，`*read-eval*` 与此无关；JSON 解析器拒绝
  非对象、越界与非安全整数；头与事件的校验留在 codec 边界。

实现位置：v5 的 codec、v4→v5 migration 与校验与 catalog 同处
`session/session-format-v3-to-v4` 系统（上游没有 v5 包，catalog 又依赖全部边，
放在同一系统避免拆层）。v5 codec 把版本改写成 4 后委托 v4 codec，再把 5 放回
答案；v5 的头/事件形状校验复用 v4 规则，delivery 归属按 v5 代校验。dsh v4
标记（`:session-format-version 4`）在 v5 artifact 里保留但不再活跃；v4 输入中
声称 v5 的标记由 v4→v5 edge 拒绝。

## 3. 导入与导出

- **导入**：dsh JSONL v0–v4 沿现有 `session-format-*` 迁移链升到当前版本 v5；
  v4→v5 是唯一的原生 edge，事件行原样透传、继承 cut 保持源位置。v3→v4 codec
  只服务这条导入路径，原生写入方不再产出 v4。
- **导出**：dsh v4 导出是显式操作，只在有外部消费者时使用。原生独有的事件（例如
  `:turn/recovery`）导出时要么保留为 ignorable 行、要么明确拒绝并报告，不能静默
  丢失。
- **显式入口**：`import-dsh-session` 接受 JSONL 文本或 UTF-8 octets，经 catalog 的
  strict/current restore 返回 v5 artifact 与源版本；本 build 未声明的 dsh 必需事件
  仍拒绝，不静默降级。dsh v4 认识而本 build 尚未移植的 4 类事件
  （`action-cards/decision`、`environment/change`、`team/mode`、
  `workspace-root/change`）因此仍按未知必需事件拒绝，属于功能未移植而非格式缺陷。
  `export-dsh-session` 把当前 artifact 写成 dsh v4 JSONL；本 build 声明而 dsh v4
  没有的事件（当前是 `:action-space/selected`、`:request/versions`、
  `:tool/timing`、`:turn/checkpoint`、`:turn/recovery`）默认标 `ignorable` 并在报告里列出，`native-events :refuse`
  改为拒绝并报告；默认沿用持久化写端的凭据脱敏。dsh v4 词表取自
  `@deepseek-ai/dsh-session` 0.4.0-rc.1 的 `known-event-types.ts`（66 项），只用于
  导出分类，不校验原生日志。
  交换函数处理明文 JSONL（文本或 UTF-8 octets）；压缩容器与目录布局由持久化层负责。
- **迁移探针**：`tools/check-dsh-exchange.lisp` 驱动 dsh v4 导入 → 导出 → 再导入、
  报告与拒绝路径。
- **版本策略**：比当前新的版本拒绝（`unsupported`），旧版本只经迁移链读取；结构
  变化（头形状、事件封套、核心事件语义、surface 机制）才升版本号，新增普通事件
  类型只扩词表。

## 4. 消费者与部署

- harness 的 `session-persistence` 写原生 v5；resume 读原生 v5；旧 dsh 日志导入后
  转成 v5 再续写。
- eikonal 只经公开 API 与持久化服务使用会话，不直接读文件。
- 现有 v4 fixture 与迁移测试继续作为导入用例；原生 v5 的 roundtrip/resume 测试必须
  覆盖 typed event 与 restart/approval 决策。

## 5. 实施分片

| 切片 | 内容 | 状态 |
| --- | --- | --- |
| HN1.6.1 | 已知事件词表修复（`:turn/recovery` 可读回）；persistence 与 catalog 的恢复回归测试；本设计 | 完成（2026-12-29） |
| HN1.6.2 | 原生 v5 codec / v4→v5 migration / catalog；`+session-format-version+` 升到 5；persistence 写 v5；更新测试与 fixture | 完成（2026-12-29） |
| HN1.6.3 | dsh v4 显式 importer/exporter（含原生独有事件的报告）与迁移探针 | 完成（2026-12-29） |
