# 原生路线图：从移植终态到 Lisp 原生系统

> 状态：**P0–P7 已完成（2026-12-03）；P8「语义加固」是现行计划**。2026-12-30 复核 P7 的 I3 计数。本文只保留
> P0–P7 阶段结论与 P8 计划；带日期的过程快照已删除，历史记录见
> [`history/`](history/README.md)。当前形态以 [`../README.md`](../README.md)、
> [`native-architecture.md`](native-architecture.md) 为准。
>
> 目标见 [`native-architecture.md`](native-architecture.md) 的七个不变量；纵切做法见
> [`migration-playbook.md`](migration-playbook.md)。两条硬约束不变：每一步可回退，
> 每一步 master 全绿。

## 0. 顺序

按依赖顺序分七段：**契约 → 原生运行时 → 代表性纵切 → 框架替换 → 条件收口 →
类型与性能 → image 与热更新**。每段产出是下一段输入，有独立出口，不通过就停在那段。
条件**协议**在 P1 就定（`handler-bind` + restart + 各域根类），P4 只做批量迁移。

## 1. P0–P7 阶段结论

- **P0 契约与基线**：本文、[`native-architecture.md`](native-architecture.md)、
  [`migration-playbook.md`](migration-playbook.md)；基线
  [`bench-baseline.md`](bench-baseline.md)、
  [`handler-case-inventory.md`](handler-case-inventory.md)、`fixtures/wire/` 回放器。
- **P1 原生运行时地基**：`native.service`（服务对象、构造注入、四生命周期泛函、
  依赖排序、失败回滚、reload 身份）落地；条件协议与 recovery restart 同批定义。
- **P2 三条代表性纵切**：`todo`、`fs`、`session-title`/`compaction`；四出口成为具名
  对象，`:event` 与 `:tool-result` 逐字节重放 `fixtures/wire/`。
- **P3 框架替换**：YAML/JS 树换 Lisp 数据，`schemastery` 被原生 schema 取代，删除
  Cordis 家族与 `boot/app-boot`。标准树 **76 行**、minimal **17 行**，`inactive=0`；
  代码里零 `cordis:` 符号；确认 row 级 `:inject`、preset 内实例注入、规则拿到 row 的
  `:config` 负载等原语。
- **P4 条件系统收口**：故障注入覆盖 PTY 断连、JSONL 损坏、provider 500、磁盘满、预算
  耗尽；当前 restart 表 **22 条唯一 restart / 27 个 clause / 12 个 `restart-case`
  形式**。2026-12-03 那次复核把 `review` 桶清零（历史结论）；2026-12-21 按当前
  生成物复核 `review` 为 **17**（待人工复核的新站点，见
  [`handler-case-inventory.md`](handler-case-inventory.md)）。
- **P5 类型与性能**：[`type-conventions.md`](type-conventions.md) 成为规范；
  `bench-native` 9 条热路径/转换预算（后加 `event-decode`，现 10 条）+ `bench.lisp`
  3 条行为基线，三 run median、超预算非零退出，接入 `ci-test.sh`；host
  dispatch-100 −23.3%、session append+seq −32.9%。
- **P6 image 与热更新**：prod image 用 `save-lisp-and-die`，启动不读 ASDF、不编译；
  源码 warm-fasl 6.73 s → image 232 ms（≈29×），image 80.6 MiB；dev image 有 Slynk 时
  装入并默认 debug+hold；`CONTEXT-RELOAD` reload `:sessions` 保留 store/session/agent
  身份与事件。
- **P7 收尾**：`Port of` 头改写、文档刷新、死代码清理、七不变量逐条打勾；
  `context-get` 的 `native/*/src` 计数收窄到 2 处边界例外（command-goal /
  session-title；`audit-native.py` I3 的全生产计数 P7 阶段记录为 9，2026-12-30 复跑为
  11：native 边界 2 + boot/turn 4 + boot/standard-driver 3 + api 转发 1 + eval 1，见
  [`native-architecture.md`](native-architecture.md) §1.1）；`bench-native` 探针接入
  `ci-test.sh`。
- **P7.5 语义收口**：`host-service` 的 optional 契约（absence 与 lookup failure 分开）；
  `disposable-service-mixin` 统一 reset/newest-first drain；
  `unimplemented-operation-condition` 统一 `object-class`/`operation` 与 report。

## 2. P8 语义加固（现行计划，2026-12-03 起）

> 定位：P0–P7 解决“这套系统是不是 Lisp 原生”；P8 只收“Lisp 的语义设施是否真的
> 变成了可观察保证”。**不以行数、`getf` 计数或宏数量为目标**；没有可观察行为或
> 测试证据的项不进入 P8。前置条件：P7.5 三项已在 master；`audit-native.py` 的 I1–I7
> 全绿；`ci-test.sh` 可随时复跑。

| 优先级 | 工作项 | 一句话出口 |
|---|---|---|
| P8.1 | 可恢复失败覆盖 | `recovery-policies.md` 每一行都有生产 handler 或宿主可选标记，并配测试 |
| P8.2 | 封闭集穷尽性 | 稳定封闭集改用 `define-closed-set` / `define-closed-dispatch`，新增成员在编译期失败；开放集显式保留 fallback |
| P8.3 | fault injection 扩展 | 每个恢复家族至少一条注入故障，断言 restart 可见、handler 被调用、outcome 正确 |
| P8.4 | reload / live 语义 | 有状态服务逐个给出 `migrate-state` 或“重置”声明；reload 后无陈旧注册、对象身份保持 |
| P8.5 | 定义期检查 | 每个定义宏都有宏展开期负例；非法定义在加载/编译期失败 |
| P8.6 | 测试与定义的边角清理 | 可选、非语义：测试夹具收口、单行访问器改 `:reader`；不设行数目标 |

### P8.1 可恢复失败覆盖

基线是 22 个唯一 restart / 27 个 clause / 12 个 `restart-case`；
[`recovery-policies.md`](recovery-policies.md) 是人工真源。每个 restart 必须回答
“谁在生产里调用它”；没有生产用户的标成宿主可选，不新增 shelf-ware。新增 restart
同时更新恢复策略表、`condition-outcome.md` 的投影表并加 fault-injection 用例。
**出口**：表内每行都有代码/测试证据；`review` 保持 0（这是出口目标，不是当前快照：
2026-12-21 生成物为 17）；协议层不再出现新的 `(error () nil)`。

### P8.2 封闭集穷尽性

先盘点 `ecase`、关键字 `case`、`member` 的稳定词汇表，标成“封闭”或“开放”。只对
真正封闭的集合使用 [`closed-set.lisp`](../util/closed-set/src/closed-set.lisp) 的
`define-closed-set` / `define-closed-dispatch`；可扩展集合保留显式 fallback。
**出口**：每个封闭集有“新增成员不补 clause 即编译失败”的负例；每个开放集有书面
opt-out 理由。清单见 [`closed-sets.md`](closed-sets.md)。

### P8.3 fault injection 扩展

覆盖现有恢复家族：provider 500/超时/截断、JSONL 损坏/ENOSPC、PTY 断连、审批
`:unavailable`/`:rejected`、checkpoint flush、service activation 失败、spill retention
失败。每条断言 condition 类型/`:code`、restart 是否可见、handler 是否被调用、最终
outcome 是否落在文档化出口。**出口**：fault-injection 测试系统已删除；恢复家族以
`recovery-policies.md` 为准。

### P8.4 reload / live 语义

对每个有状态服务给出 reload 矩阵：状态槽、`migrate-state` 或“重置”声明、reload 后
是否重复注册、是否保留对象身份。复用 `tools/smoke-reload.lisp` 与
`boot/delivery/tests`；dev image 的 Slynk attach 只作人工诊断，不作 CI 依赖。
**出口**：reload smoke 绿；有状态服务都有测试或文档化例外；没有“重载后监听器翻倍/
旧 handle 仍被调用”的路径。矩阵见 [`reload-matrix.md`](reload-matrix.md)。

### P8.5 定义期检查

覆盖 `define-service`（含 `:mixins`）、`define-tool`、`define-event`、
`define-harness-error`、`defconfig`、`define-hosted-service`、`define-closed-set`/
`define-closed-dispatch`。每个宏至少一个负例（非法 slot、缺 `:code`、未知参数类型、
缺 set 成员等），必须在宏展开期报错并配 `macroexpand` 测试。**出口**：负例进测试；
新增宏必须先有展开期校验。清单见 [`definition-checks.md`](definition-checks.md)。
**进展（2026-12-09）**：`define-service`、`define-event`、`define-hosted-service`、
`defconfig` 新增形状校验，非法定义在 `macroexpand-1` 即报错；`define-tool`、
`define-harness-error`、`define-closed-set`/`-dispatch` 原有校验不变；`defconfig` 的
schema 类型校验仍在加载期，P8.5 的“加载/编译期失败”口径不变。

### P8.6 测试与定义的边角清理（可选、非语义）

重复测试夹具（`signalled-with`、`signals-p`、scratch 目录）收进
[`util/test-support`](../util/test-support/src/support.lisp)；单行 `defmethod` 访问器
改 `:reader`；`coded-condition` / `messaged-condition` mixin 仅在第三个同类家族出现时
再抽。

**P8 非目标**：不为减少行数加宏；不把 `getf` 藏进宏/函数；不为没有 handler 的失败
新增 restart；不把可扩展集合强行封闭；不追跨 Lisp 实现/跨 OS；wire 仍是 plist；不把
单实现泛函改 `defun`、不生成 `defpackage`/伞表来“看起来更短”。

**P8 验收口径**：行为测试、condition/restart 证据、`audit-native` 的 I1–I7、
`ci-test.sh` 全绿、`WARNINGS-OK project=0`、`DOC-DRIFT-OK`；不设行数预算。语义声明
必须能指向一条测试或一个可观察出口。

## 3. 进度口径

`tools/audit-native.py` 每次打印七项：四出口外 `getf`、协议层 `handler-case`、
`context-get`、`schemastery:`、`cordis:` 插件类、image 入口、benchmark 用例数。
不设预算，只报告；判定按 [`native-architecture.md`](native-architecture.md) §1。
`getf` 是全生产代码计数，不是 I1 的违规数：I1 的判据是四出口之外模块间不传 plist。
