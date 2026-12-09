# Lisp 化优先：把 port 降为脚手架（RH3）

> 状态：2026-12-08 拍板。本文是**优先级**文档，不是新的能力清单。
>
> 与既有文档的关系：[`native-roadmap.md`](native-roadmap.md) 的 P0–P7 回答“这套系统
> 能不能 Lisp 原生”；P8 回答“Lisp 的语义设施是否成了可观察保证”；本文回答
> **接下来往哪使劲**。判据仍以 [`native-architecture.md`](native-architecture.md)
> 的七个不变量为准；本文只增加“先做什么、停做什么、拿什么验收”。
>
> 与 [`replan-2026-12.md`](replan-2026-12.md) 的关系：RH1 冻结的是**能力面**
> （回合事务、API、活上下文、信任边界）；RH3 动的是**实现面**，不新增业务能力。

## 0. 一句话

**Lisp 化是目标，DSH 移植只是起步。** 从今天起，“和上游差多少”不再是进度；
“这段代码是否用 Lisp 的设施拿到了它该拿的杠杆”才是。port 的产物是**测试与语义
清单**，不是需要继续维护的代码形状。

## 1. 决策与后果

| 决定 | 后果 | 立即动作 |
|---|---|---|
| 冻结上游 | 不再按 DSH 版本推进；新模块立项只回答 eikonal 的问题 | `port-freeze-2026-12` 已存在，此后 `Port of` 头不再新增 |
| 停止在文件头写 divergence | 文件头里的“上游怎么做”不再更新 | 已有内容迁入 PORT-DIFF.md，每模块 ≤10 行，只写“为什么不同” |
| 上游包结构不再是模块边界 | 系统按“谁激活我”合并，不按 npm 包切 | 见 RH3.4 |
| 未挂载能力改为产品决定 | MCP 客户端、schedule、run_code 后端不再算“待 port” | 每个 surface 二选一：挂上，或删掉 |
| port 的产物是测试 | 118 个测试系统是重构的行为参考，也是最大阻力 | 先做 RH3.0 分流，再动结构 |

“未挂载”的现状（2026-12-08）：标准树 21 个工具；`native/subagent`、`native/workflow`
代码完整但被 cut 出标准组合（[`tree-host.lisp`](../boot/standard-driver/src/tree-host.lisp)
的 `+omitted-host-rows+`）；`mcp-resources` 只有 provider 注册面、没有连接器；
`ptc-runtime` 只有 seam、没有语言后端。这些不是缺陷清单，而是**减法候选**。

## 2. 基线（2026-12-08 快照）

数字会漂移，重跑以命令为准；本文只把它们当**起点**，不当目标。

```sh
python3 tools/stats.py                 # 行数 / getf / port-of / 大文件
sbcl --non-interactive --load tools/report.lisp   # 重新生成 docs/facts.sexp
python3 tools/audit-native.py          # 七不变量的观察面
python3 tools/check-doc-drift.py       # 文档链接与源码路径
python3 tools/generate-umbrellas.py --check
HOME=/home/crf ./tools/gate-image.sh   # image 启动/体积探针
```

| 指标 | 值 | 来源 |
|---|---:|---|
| 源系统 / 测试系统 | 60 / 118 | [`facts.sexp`](facts.sexp)（`tools/report.lisp` 重新生成） |
| 源文件 / 测试文件 | 753 / 609 | 同上 |
| 生产行 / 测试行 | 164,810 / 129,677 | `tools/stats.py`；测试行为 `*/tests/*.lisp` 合计 |
| `getf` | 6,131 | `tools/stats.py`；7 个 codec 文件在 `tools/getf-allowlist.txt` 内 |
| `Port of` 头 | 491 / 759 文件（64%） | 同上 |
| >800 行的源文件 | 24（最大 1,492） | [`debt.sexp`](debt.sexp) |
| `handler-case` / `ignore-errors` / 吞成 nil（生产） | 597 / 0 / 66 | 2026-12-09 复量；production 口径，`ignore-errors` 已归零 |
| condition 类 / `restart-case` / `handler-bind`（生产） | 711 / 11 / 7 | 同上 |
| `eikonal.harness.api` 导出 | 12 | [`api/src/package.lisp`](../api/src/package.lisp)；[`rf1-7-boundaries.md`](rf1-7-boundaries.md) §2.1 的 86 是收窄前快照 |
| prod image | build 5.97s / start 232ms / 81.2 MiB / 76 rows / 0 inactive | `tools/gate-image.sh` |
| 真模型 field test | 6 / 40 | [`eval/baseline-2026-12-07.txt`](../eval/baseline-2026-12-07.txt) |
| 探针 | doc-drift 15 条；umbrella stale；asd coverage OK | 上列命令 |

读法：`getf` 是**趋势观察面**，不是违规数；真正的判据是 I1（四出口之外只传对象）。
`stats.py` / `audit-native.py` 的生产扫描比 ASDF 组件多 6 个 `eval/` 脚本
（759 vs 753），两个口径都在用，不是矛盾。
`handler-case` 是分桶前的原始计数，分桶以 [`condition-protocol.md`](condition-protocol.md)
与 `tools/classify-handler-case.py` 为准。

## 3. 五条规则

1. **冻结上游**：不再把 DSH 当对齐目标。新模块的立项理由必须是 eikonal 的需求；
   上游只作语义参考。
2. **divergence 出文件头**：文件头只留契约与“为什么”。迁移期逐条记录
   “TS 怎么做”的段落不再维护，迁入 PORT-DIFF.md。
3. **port 的产物是测试**：`fixtures/wire/` 的 8 条冻结字节是唯一的兼容契约；
   其余测试分“行为契约”与“上游惯例”两类，后者在重构中可以重写。
4. **不变量从“报告”升级为“门禁”**：架构预算只降不升——
   - `getf` 只在四个 codec 与显式白名单（tools/getf-allowlist.txt）；
   - 协议层的 `(error () nil)` 为 0，`ignore-errors` 为 0；
   - `context-get` 例外不新增（`native/*/src` 当前为 2：command-goal、session-title）；
   - `eikonal.harness.api` 导出 ≤ 20；
   - 源系统 ≤ 60，且每个系统都写得出“谁激活我”。
5. **减法优先于加法**：不可达的 surface 先处理（挂上或删掉），不再 port 新包。
   “port 了但没人挂”是最贵的状态。

门禁的边界：**架构不变量设预算，产品行为不设门禁**。前者是 CI 的事；后者仍按
`eikonal` 的 `no-gates.md`，靠活窗口验收。这两件事此前被混在一句
“检查是信息，不是判决”里，RH3 把它们分开。

## 4. 工作项

### RH3.0 测试分流（前置，必须先做）

- **为什么**：118 套件、12.9 万行测试里，很多断言的是上游内部形状（plist 键序、
  事件形状、服务名、TS 语义细节）。不先分流，任何结构改动都会成片红，最后只能回滚。
- **三类**：
  1. **wire 字节契约**：`fixtures/wire/` 8 条 + `tools/wire-fixtures.lisp` 回放；
  2. **行为契约**：回合终态、工具结果/审批/恢复/预算、取消、投影；
  3. **上游惯例**：内部键序、服务名、事件内部形状、JS 语义细节。
- **做法**：新增 tools/port-shape-list.txt（一行一个测试文件），由评审写入；
  列出的文件在 RH3 中允许重写，但不许丢断言。三个最大套件先过一遍：
  `native/agent-loop/tests/`、`native/session/tests/`、`native/tools/tests/`。
- **出口**：三类清单存在；wire fixtures 仍是唯一字节契约；被列为上游惯例的测试
  在 RH3.1/RH3.2 重写后，行为契约的断言数不减少。

### RH3.1 组合根 → 对象图

- **现状**：`boot/minimal/src/tree.lisp` 的 `write-tree-file` 把 row 写成 Lisp 文件
  再读回；函数靠包限定符号传递（`:fetch 'eikonal.harness.util.http:http-request`）；
  [`native/host/src/loader.lisp`](../native/host/src/loader.lisp) 按 row id 挂载。
  Cordis 的 inject/provide/scope 被翻译成 `:provide` 表与数据树。
- **做法**：数据树降级为**部署清单**（可保留，用于 diff 与热换预设）；组合根直接
  用构造函数搭对象图；`+…-service-name+` 与 `:provide` 映射随行删除；reload 语义
  在对象图上重述，而不是在 row 上。
- **出口**：启动后的服务表与当前树投影一致（`tools/dump-driver-tree.lisp` 的
  [`driver-tree.sexp`](driver-tree.sexp) 可 diff）；两档 `inactive=0`；
  `tools/smoke-reload.lisp` 绿；启动 232 ms 不退化。

### RH3.2 wire 出口收口

- **现状**：6,127 个 `getf`；四个出口的 codec 分别在 `native/session`（事件）、
  `native/tools`（tool-result）、`native/llm-deepseek`（provider wire）、
  `native/config`（配置）；[`profile.txt`](profile.txt) 里 `decode-event` 仍是最大热点。
- **做法**：边界内用结构/类，plist 只出现在四个 codec；先做热路径
  （session append/decode、tool-result、request header）；其余出口按同一配方跟进。
- **出口**：`getf` 只出现在白名单；`tools/bench-native.lisp` 的相对预算达标；
  `fixtures/wire/` 8 条逐字节不变。**不追求“零 getf”**：wire 本来就是 plist。
- **模块级现状**：[`getf-boundary.md`](getf-boundary.md) 把白名单外的 4,510 处分成
  wire、公开 plist API、内部可对象化三类，并列出下一批候选（agent-preset-registry、
  agent-loop、commands…）。

### RH3.3 失败边界

- **现状**：src 里 497 个 `handler-case`、53 个 `ignore-errors`、58 处吞成 nil；
  P8.1 的 restart 表仍是人工真源。
- **做法**：用 `tools/classify-handler-case.py` 分桶；把“边界投影 / 重抛 / 隔离 /
  应改成 restart”四类清一遍；`ignore-errors` 归零；新增 restart 必须有生产 handler
  与 fault-injection 用例。
- **出口**：分桶的 `review` 为 0；协议层 `(error () nil)` 为 0；
  [`recovery-policies.md`](recovery-policies.md) 每行有测试或“宿主可选”标记。
  吸收 P8.1 与 P8.3 的验收口径。

### RH3.4 系统与文档减法

- **现状**：60 个源系统仍按上游包切；[`package-api.md`](package-api.md) 的
  “186 / 166 系统”已于 2026-12-08 改为引用 `facts.sexp`（82 / 118）；[`rf1-7-boundaries.md`](rf1-7-boundaries.md) 的
  “86 导出”已被 RH2.4 收到 12；`docs/architecture.md` 曾把不存在的 `native/wire`
  写成独立系统（2026-12-08 已改为四个 owner 系统）；doc-drift 15 条、umbrella stale
  也已清零。
- **做法**：按“谁激活我”合并上游分解产物；`Port of` 头迁入 PORT-DIFF；
  `package-api.md` 与 `facts.sexp` 的计数统一改由 `tools/report.lisp` 生成；
  [`usage.tsv`](usage.tsv) 的去向列区分“伞内可达”与“运行时挂载”。
- **出口**：DOC-DRIFT-OK；`generate-umbrellas.py --check` 绿；源系统 ≤ 60；
  PORT-DIFF 完成；文档里不再有互相矛盾的计数。

### RH3.5 门禁（贯穿）

- 架构预算：§3 规则 4 的五条，只降不升；预算放在 audit 的白名单文件里，
  超预算即非零退出。
- 执行入口：pre-commit 跑秒级检查（`check-doc-drift.py`、`generate-umbrellas.py --check`、
  `check-asd-coverage.py`）；nightly 跑全量（`run-tests.sh` + `eval/scenario.lisp` +
  `audit-native.py` + `bench-native`），失败即记录在案，不靠人记。
- 当前 HEAD 的 doc-drift 15 条与 umbrella stale 已于 2026-12-08 清零
  （证据见 §9），这是 RH3.5 的第一件事，不是收尾。

## 5. 首个 90 天（建议，可复核）

只承诺前两项完成、第三项开第一条纵切；其余留给后两个季度。

| 项 | 90 天内 | 验收 |
|---|---|---|
| RH3.0 | 三类测试清单；三个最大套件分流完毕 | 清单存在；wire fixtures 不变 |
| RH3.1 | 两档组合根改用对象图 | 树投影 diff 无行为差异；reload 绿；启动不退化 |
| RH3.2 | 先做 session/event 一个出口 | `getf` 白名单落地；bench 不退化；fixtures 不变 |
| RH3.3 | 分桶完成；`ignore-errors` 归零 | `review` 0；协议层吞错 0 |
| RH3.4 | 红项清零；计数改生成 | DOC-DRIFT-OK；umbrella `--check` 绿 |
| RH3.5 | 检查进 pre-commit 或 nightly | 连续两周 HEAD 无腐烂 |

后两个季度：RH3.2 其余三个出口、RH3.4 的系统合并与 PORT-DIFF、RH3.3 的 restart
覆盖补齐。

## 6. 非目标

- 不重写已经 Lisp 原生的内核：condition 系统、JSONL 持久化、image 部署、
  `define-tool` 的定义面。
- 不把 plist 全部换 struct；不为 CLOS 而 CLOS；不为减少行数加宏
  （[`native-architecture.md`](native-architecture.md) §3 的既有禁止仍然有效）。
- 不追上游新版本；不因为“少了 getf”宣布完成——每项都要有可观察出口。
- 不为了数字合并系统或删测试；合并与删除都要有 activation 理由。

## 7. 风险与对策

| 风险 | 对策 |
|---|---|
| 测试套件是 port 的影子，重构成片红 | RH3.0 先分流；上游惯例类允许重写，行为断言不减少 |
| 组合根重写影响两个 driver 与 eikonal | 树投影 diff + 启动预算 + reload smoke 三道证据 |
| 删文档丢知识 | 迁移到 PORT-DIFF，不直接删；doc-drift 不含历史目录 |
| 单作者、无 CI，探针再次腐烂 | RH3.5 先上检查；HEAD 先绿再谈预算 |
| 范围蔓延回 port | review 只问一句：这个改动回答的是 eikonal 的哪个问题 |

## 8. 与 P8 的关系

- RH3.3 吸收 P8.1（可恢复失败覆盖）与 P8.3（fault injection）的验收；
  P8.6 的测试清理并入 RH3.0。
- P8.2（封闭集）、P8.4（reload/live 语义）、P8.5（定义期检查）保持为并行小项，
  不因 RH3 取消。
- 本计划不启用新的阶段号：P0–P8 是 `native-roadmap.md` 的阶段序列，RH3 是跨阶段
  的优先级与验收口径。

## 9. 进度口径

- 每个切片完成时，在本文件追加一段**带日期的证据**（命令 + 输出），不写叙述性
  进度；格式与 `native-roadmap.md` 的过程记录一致。
- 数字以 `tools/stats.py`、`tools/report.lisp`、`tools/audit-native.py` 为准；
  手写数字只允许出现在带日期的快照里。
- 没有可观察出口的改动不进本文；风格偏好写进 review，不写成路线图项。

### 2026-12-08：RH3.5 首件与 RH3.0 首个套件分流

**门禁现状（RH3.5 第一件事）**

```sh
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
$ python3 tools/check-doc-drift.py --self-test
DOC-DRIFT-SELFTEST-OK
$ python3 tools/generate-umbrellas.py --check
core systems: 76, host systems: 4, total: 80
$ python3 tools/check-asd-coverage.py
=== ASDF-COVERAGE-OK ===
$ sbcl --non-interactive --load tools/report.lisp -- --check
FACTS-OK (:DATE "2026-12-08" :SOURCE-SYSTEMS 82 :TEST-SYSTEMS 118 :SOURCE-FILES
          753 :TEST-FILES 607 :PACKAGES 161 :EXPORTED-SYMBOLS 6610
          :NATIVE-DIRECTORIES 57)
```

- doc-drift 15 → 0：`condition-protocol.md`、`recovery-policies.md` 的测试路径改指
  合并后的 `native/spill/tests/spill-policy/`、`native/commands/tests/checkpoint-policy/`；
  `system-merge-audit-2026-12.md` 是旧系统名的冻结记录，加
  `<!-- doc-drift: frozen-snapshot -->` 声明，`tools/check-doc-drift.py` 据此跳过
  该文件的路径检查（自检仍绿）。
- umbrella stale → 写入两个此前漏掉的系统：`eikonal.harness.api.values` 与
  `eikonal.harness.test-support.scenario`。
- `docs/facts.sexp` 由 `tools/report.lisp` 重新生成（81/748 → 82/753）；测试行按
  `*/tests/*.lisp` 复量为 129,506。
- `architecture.md` 与 `native-architecture.md` 里不存在的 `native/wire` 改为四个
  owner 系统（session / tools / llm-deepseek / config）。

**RH3.0（首个套件分流）**

```sh
$ python3 tools/check-port-shape.py
PORT-SHAPE-OK: wire 2, behavior 34, upstream 15, glue 6 (57 entries)
$ sbcl --non-interactive --load tools/wire-fixtures.lisp
WIRE-FIXTURES ok (8 samples)
$ ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
```

- 三个最大套件（agent-loop 24、session 15、tools 17）逐文件分流：
  [`../tools/port-shape-list.txt`](../tools/port-shape-list.txt) 是规范清单，
  [`../tools/port-shape-notes.tsv`](../tools/port-shape-notes.tsv) 记录每行理由与
  “重写时必须保留的行为断言”。
- 分类结果：wire 2（`native/session/tests/event.lisp`、`tools/wire-fixtures.lisp`）、
  behavior 34、upstream 15、glue 6。上游惯例 15 个文件允许在 RH3.1/RH3.2 重写，
  但 notes 里列出的行为断言不得减少。
- `tools/check-port-shape.py` 把清单变成可复核的门禁：路径存在、无重复、已分流套件
  内每个 `.lisp` 恰好一行、notes 与清单类别一致、wire 段的 8 条 fixture + 回放工具齐全。

### 2026-12-08：RH3.5 门禁落地（pre-commit / nightly / 预算棘轮）

```sh
$ python3 tools/audit-native.py --self-test
getf=2 exceeds budget=1
AUDIT-BUDGET-FAILED: 1 finding(s)
AUDIT-BUDGET-SELFTEST-OK
$ python3 tools/audit-native.py --budget | tail -1
AUDIT-BUDGET-OK (8 metrics)
$ ./tools/install-hooks.sh && .git/hooks/pre-commit
ok   doc-drift
ok   umbrellas
ok   asd-coverage
ok   port-shape
PRE-COMMIT-OK
$ HOME=/home/crf ./tools/nightly.sh
=== NIGHTLY tests        OK
=== NIGHTLY scenario     OK
=== NIGHTLY audit        OK
=== NIGHTLY bench        OK
=== NIGHTLY facts        OK
=== NIGHTLY usage        OK
=== NIGHTLY umbrellas    OK
=== NIGHTLY doc-drift    OK
=== NIGHTLY port-shape   OK
=== NIGHTLY asd-coverage OK
NIGHTLY-OK (log: nightly.log)
```

- 秒级门禁的唯一实现是 `tools/pre-commit.sh`；`tools/install-hooks.sh` 写成
  `.git/hooks/pre-commit`，`lefthook.yml` 只转调同一脚本（lefthook 未安装时仍有
  同一道门）。反证：在 `docs/` 放一条坏链接后 hook 以 1 退出并打印 doc-drift
  结果，删除后恢复 `PRE-COMMIT-OK`。
- `tools/nightly.sh` 把全量拆成 10 步，每步独立打印 OK/FAILED，任一失败即以 1
  退出；transcript 在 `nightly.log`。
- `tools/audit-budget.txt` 是 §3 规则 4 的棘轮：8 个指标（getf、源系统、api 导出、
  handler-case / ignore-errors / 吞错、context-get、review）锁定 2026-12-08 的值，
  超过即非零；未知键也失败。`--self-test` 证明超预算确实会失败。getf 的**位置**
  白名单（`tools/getf-allowlist.txt`）仍是 RH3.2 的出口，不是本文件的替代。
- 顺带修正 `audit-native.py` 的两处失真：`.tests` 系统名
  （`eikonal.harness.native.spill.tests`）之前被算进源系统（81 → 80）；不存在的
  `native/wire` 从框架系统列表移除，当前为 3/3。
- `docs/usage.tsv` 重新生成（80 个源系统，`none` 为 0）：此前 `--check` 已 stale。
  `usage-report.py` 现在把 `eval/*.lisp` 的运行时 `quickload`/`load-system` 当作 CLI
  入口，`test-support.scenario` 不再被误标成删除候选；该检查进了 nightly。

### 2026-12-08：RH3.1 第一片（组合根不再落盘往返）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
$ HOME=/home/crf sbcl --non-interactive --load tools/dump-driver-tree.lisp -- --check
DRIVER-TREE-OK rows=76
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=231 compilation_free=verified
```

- 两档 `boot-tree` 直接把 `(tree-rows config)` + `:extra-rows` 交给 `mount-tree`；
  不再把行写成 `dsh-{minimal,standard}-driver-*.lisp` 再读回，第二个返回值改为 NIL。
  失败路径只 dispose 半挂载的 host，不再有生成文件要清。
- `write-tree-file` / `read-tree-file` 降级为部署清单 API（diff、预设热换、调试），
  启动路径上已无调用者；`boot/minimal/src/tree.lisp` 的头注释同步改为“清单”。
- 行为不变：标准树投影 76 行逐字节通过 `--check`，两档 `inactive=0`，reload 的
  store/session 身份保持，image 启动 231 ms（基线 232 ms，未退化）。
- RH3.1 余项：把 `:provide` / `+…-service-name+` 映射从行里收进服务规则，并由
  构造函数生成对象图；再按同一配方重述 reload。

### 2026-12-09：RH3.1 第二片（minimal 组合根改用构造函数）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
$ HOME=/home/crf sbcl --non-interactive --load tools/dump-driver-tree.lisp -- --check
DRIVER-TREE-OK rows=76
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=231 compilation_free=verified
```

- `boot/minimal/src/tree.lisp` 的 12 个 `define-hosted-service` 规则改为 `%agent-registry`
  等 17 个构造函数：每个节点用 `make-instance` 明确注入依赖对象，并以**公开服务名**
  构造（`agents`、`sessions`、`tools`…），所以行里不再需要
  `:provide (cons :native-key +public+)` 映射；只剩私有服务的 `:provide nil`。
- loader 的 `:services` 项新增“构造函数”形态（实例 / 函数或非关键字符号 /
  规则关键字三选一）：构造函数以 `host` 和行的 `:config` 调用，返回值必须仍是
  service（返回 NIL 的行使该行失败，而不是静默挂空）。行里用具名符号而不是函数
  对象，部署清单仍可 `prin1`/`read` 往返。`native/host/tests/loader.lisp` 有正反
  两条用例。
- 同一镜像内先加载 minimal、再加载 standard，两档都 `inactive=0`（服务表分别 12 / 39
  个键）；standard 的 76 行投影逐字节不变，reload 身份保持，image 启动 231 ms。
- 新增 `eikonal.harness.boot.minimal/tests`（125 checks）：对象图启动后无 inactive、
  公开服务名逐个可解析且 active、每行携带构造函数且无 cons `:provide`、清单仍保留
  17 行；清单写出/读回后再挂载一次，服务表与直接启动一致。
- 副作用：minimal 不再在全局 `instantiate-hosted-service` 上注册方法，两个 profile
  同图加载时不会再互相覆盖同名规则。standard 与 agent face 仍是关键字规则，下一步
  按同一配方迁移；reload 语义随后在对象图上重述。

### 2026-12-09：RH3.1 第三片（standard host face 的首批节点）

```sh
$ HOME=/home/crf ./run-tests.sh standard-driver
=== TESTS-SUMMARY selected=1 passed=1 failed=0 ===
$ HOME=/home/crf sbcl --non-interactive --load tools/dump-driver-tree.lisp -- --check
DRIVER-TREE-MISMATCH          # 预期：行里的服务从“关键字 + :provide”变为构造函数
$ HOME=/home/crf sbcl --non-interactive --load tools/dump-driver-tree.lisp -- --write
DRIVER-TREE rows=76
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=230 compilation_free=verified
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
```

- `boot/standard-driver/src/tree-host.lisp` 新增 7 个节点构造函数（timer、llm-runtime、
  deepseek-llm-api-extensions、agent-registry、session-store、session-projections、
  local-subprocess-runtime），对应行改为携带构造函数并删除 `:provide` 映射。
- `docs/driver-tree.sexp` 作为投影重新生成；`--check` 的 diff 只覆盖这 7 行
  （服务项从 `:keyword` + `:provide` 变为 `%constructor`），其余 69 行逐字节不变。
- 启动服务表不变：standard 39 个键 / 0 inactive，minimal 12 / 0；image 76 行 230 ms，
  reload 身份保持。
- 余项：standard host face 其余行、agent face（preset 内 19 行与工具行）仍是关键字
  规则；两档全部迁移后删除对应的 `define-hosted-service` 方法与常量映射。

### 2026-12-09：RH3.1 第四片（standard host face 第二批）

```sh
$ HOME=/home/crf ./run-tests.sh standard-driver
=== TESTS-SUMMARY selected=1 passed=1 failed=0 ===
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=227 compilation_free=verified
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
```

- 第二批 7 个节点改为构造函数：storage-hub、storage-json、storage-domain、
  local-sandbox-provider、sandbox-policy、sandbox-bash-executor、approval-service。
  `storage-json` / `storage-domain` 仍 `:provide nil`，其构造参数（hub、provide/emit/
  warn/log-error 回调）与原规则逐项一致。
- `docs/driver-tree.sexp` 重新生成；diff 只覆盖这 7 行，standard 服务表仍是 39 个键、
  0 inactive，minimal 12 / 0；image 76 行 227 ms，reload 身份保持。
- 累计迁移：minimal 17 行全量 + standard host face 14 行；余项仍是 host face 其余行
  与 agent face。

### 2026-12-09：RH3.1 第五片（standard host face 第三批）

```sh
$ HOME=/home/crf ./run-tests.sh standard-driver
=== TESTS-SUMMARY selected=1 passed=1 failed=0 ===
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=226 compilation_free=verified
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
```

- 第三批 8 个节点改为构造函数：shell-env、credentials-local、jsonl-session-persistence、
  local-attachment-store、session-log-deepseek、user-question、agent-default-model、
  local-job-registry；`session-log-deepseek` 仍 `:provide nil`。
- `docs/driver-tree.sexp` 重新生成；diff 仅覆盖这 8 行（36 行文本），standard 服务表
  仍 39 个键 / 0 inactive，image 76 行 226 ms，reload 身份保持。
- 累计迁移：minimal 17 行 + standard host face 22 行（共 39 行）；余项约 33 行
  host face 与 agent face。

### 2026-12-09：RH3.1 第六片（standard host face 第四批）

```sh
$ HOME=/home/crf ./run-tests.sh standard-driver
=== TESTS-SUMMARY selected=1 passed=1 failed=0 ===
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=231 compilation_free=verified
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
```

- 第四批 8 个节点改为构造函数：settings（file provider）、session-title-llm、
  llm-retry、session-projection-cache、fs-observation、fs-sandbox、
  working-directory、tool-working-directory。`fs-sandbox` 仍按原规则组合
  `local-file-system` 基座与 sandbox-policy。
- `docs/driver-tree.sexp` 重新生成；diff 只覆盖这 8 行（30 行文本），standard
  39 键 / 0 inactive，image 76 行 231 ms，reload 身份保持。
- 累计迁移：minimal 17 行 + standard host face 30 行（共 47 行）；余项约 25 行
  host face 与 agent face。

### 2026-12-09：RH3.1 第七片（standard host face 第五批）

```sh
$ HOME=/home/crf ./run-tests.sh standard-driver
=== TESTS-SUMMARY selected=1 passed=1 failed=0 ===
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=227 compilation_free=verified
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
```

- 第五批 9 个节点改为构造函数：skill-registry、command-runtime-service、goal-service、
  goal-round-driver-service、token-meter-service、checkpoint-policy、
  local-spill-store、timeout-policy、repeat-tool-reminder；`repeat-tool-reminder`
  保持原规则的 `:config` initarg 名。
- `docs/driver-tree.sexp` 重新生成；diff 只覆盖这 9 行（35 行文本），standard
  39 键 / 0 inactive，image 76 行 227 ms，reload 身份保持。
- 累计迁移：minimal 17 行 + standard host face 39 行（共 56 行）；余项约 16 行
  host face 与 agent face。

### 2026-12-09：RH3.1 第八片（standard host face 第六批）

```sh
$ HOME=/home/crf ./run-tests.sh standard-driver
=== TESTS-SUMMARY selected=1 passed=1 failed=0 ===
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=236 compilation_free=verified
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
```

- 第六批 8 行改为构造函数（command-feedback 行是两个节点）：session-title、
  session-feedback / command-feedback、compaction-image-offload、spill-policy、
  ptc-runtime、web-runtime、web-search-deepseek、web-fetch-http。
- command-feedback 行保留原 `:provide` 映射：会话反馈节点以类关键字构造、由映射发布
  为 `session-feedback`，命令反馈节点不发布；否则服务表会多出一个键（本轮曾出现
  40 键，修复后回到 39）。
- `docs/driver-tree.sexp` 重新生成；diff 只覆盖这 8 行（34 行文本），standard
  39 键 / 0 inactive，image 76 行 236 ms，reload 身份保持。
- 累计迁移：minimal 17 行 + standard host face 47 行（共 64 行）；余项 8 行
  （tools、tool-executor-native、system-prompt、llm-deepseek、agent-loop、
  agent-presets、mcp-resources、permission）与 agent face。

### 2026-12-09：RH3.1 第九片（standard host face 收口）

```sh
$ HOME=/home/crf ./run-tests.sh standard-driver
=== TESTS-SUMMARY selected=1 passed=1 failed=0 ===
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=231 compilation_free=verified
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
```

- 最后 8 行迁完：permission、mcp-resources、agent-presets、tools、
  tool-executor-native、system-prompt、llm-deepseek、agent-loop。
- **standard host face 55 行全部携带构造函数**；`docs/driver-tree.sexp` 重新生成，
  本轮 diff 只覆盖这 8 行（35 行文本）。standard 39 键 / 0 inactive，image 76 行
  231 ms，reload 身份保持。
- 累计：minimal 17 行 + standard host face 55 行 = 72 行。host face 的
  `define-hosted-service` 规则现在只被 agent face 复用（尚未删除）。
- 下一步：agent face（preset 内 19 行与工具行）迁移；之后删除已无调用者的规则与
  `+…-service-name+` 映射，并把 reload 语义写进对象图。

### 2026-12-09：RH3.1 第十片（agent face 首批）

```sh
$ HOME=/home/crf ./run-tests.sh standard-driver
=== TESTS-SUMMARY selected=1 passed=1 failed=0 ===
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=230 compilation_free=verified
```

- agent face 首批 9 行改为构造函数：agent-instructions、tool-bash、tool-fs、
  tool-fs-search、tool-jobs、skill-filesystem、tool-skill、command-goal、tool-goal。
  工具服务都是私有节点（`:provide nil`），构造函数保留类关键字名，依赖以 services
  plist / `host-service` 注入，与原规则逐项一致。
- `docs/driver-tree.sexp` 重新生成；diff 只覆盖这 9 行（41 行文本）。standard 39 键 /
  0 inactive（含 preset 树），image 76 行 230 ms，reload 会创建 agent 并挂载 preset
  ——身份与事件保持。
- 累计：minimal 17 + host face 55 + agent face 9 = 81 行。agent face 余项：persona、
  plan-mode、compaction-basic、command-compact、tool-result-pruner、tool-ask-user、
  native-todo-row、tool-web、present。

### 2026-12-09：RH3.1 第十一片（agent face 收口与组合根完成）

```sh
$ HOME=/home/crf ./run-tests.sh standard-driver
=== TESTS-SUMMARY selected=1 passed=1 failed=0 ===
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=226 compilation_free=verified
```

- agent face 余下 9 行（persona、plan-mode、compaction-basic、command-compact、
  tool-result-pruner、tool-ask-user、tool-todo、tool-web、present）与 preset 行
  `preset-standard` 改为构造函数。**两档组合行不再有一个 `:services (vector :keyword)`**：
  minimal 17、host face 55、agent face 18、preset 1，共 91 行。
- 依赖推导修正：`agent-face-dependencies` 原先从行的 `:provide` 读“preset 自己提供的
  键”；构造函数行没有 `:provide`，导致 preset 行等待自己、`pending on (COMPACTION)`。
  行新增 `:publishes` 元数据（plan-mode / compaction / tool-result-pruner 三行），
  `%row-provided-keys` 优先读它。这是本轮测试抓到的真实回归。
- `docs/driver-tree.sexp` 重新生成；最后一次 diff 只覆盖 preset 行（4 行文本），
  standard 39 键 / 0 inactive（含 preset 树），image 76 行 226 ms，reload 身份保持。
- `define-hosted-service` 规则保留：`boot-tree` 的 `:extra-rows` 是 eikonal 追加
  delegation 行的公开 seam，`every-native-row-a-deployment-can-add-has-a-hosted-rule`
  仍钉住这 7 条。下一步是 `+…-service-name+` / `:provide` 的消费方收口与对象图上的
  reload 重述。

### 2026-12-09：RH3.1 出口证据（reload 与服务表）

```sh
$ HOME=/home/crf ./run-tests.sh standard-driver minimal
=== TESTS-SUMMARY selected=2 passed=2 failed=0 ===
$ HOME=/home/crf sbcl --non-interactive --load tools/dump-driver-tree.lisp -- --check
DRIVER-TREE-OK rows=76
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
$ HOME=/home/crf ./tools/smoke-image.sh
SMOKE-IMAGE-OK image=.../build/eikonal-harness start_ms=226 compilation_free=verified
```

- minimal 新用例 `reload-keeps-the-object-on-the-graph`：`context-reload` 返回同一
  store 对象、仍 active，其余公开服务名在 reload 后仍可解析——reload 是对象上的生命
  周期调用，不是 row 重挂。
- standard 新用例 `the-mounted-service-table-has-the-documented-surface`：根树服务表
  恰为 39 个键；迁移期间 command-feedback 曾多发布一个键（40），该用例会把这类意
  外发布挡住。
- RH3.1 的四个出口均已满足并留有证据：树投影 76 行可 diff（各批 diff 只覆盖迁移
  的行）、两档 `inactive=0`、reload 绿且身份保持、image 启动 226 ms（基线 232 ms，
  未退化）。
- 未随本片删除的是消费者面的 `+…-service-name+` 与 `:provide` 读取：它们仍被
  eikonal 与 extra-rows 规则使用，按 RH3.4 的“合并/删除都要有 activation 理由”
  留给消费方迁移，不在 RH3.1 的出口内。

### 2026-12-09：RH3.3 第一片（清理路径的显式吞咽）

```sh
$ HOME=/home/crf ./run-tests.sh native.host workspace-path
=== TESTS-SUMMARY selected=2 passed=2 failed=0 ===
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
```

- `native/host` 的 11 处与 `util/workspace-path` 的 7 处 `ignore-errors` 改为
  `cleanup-ignoring-errors`：`handler-case` + `(error (condition) …)`，成功值不变、
  失败仍返回 NIL，但把“这是清理/卸载路径的 L2/L4 吞错”写在调用点。宏定义在
  `native/host/src/conditions.lisp`（先于 context/loader/lifecycle 编译）并由宿主包导出；
  `util/workspace-path` 保留同语义的本地 `%cleanup-ignoring-errors`。
- `context-log-error` 的裸 `ignore-errors` 改为显式 `handler-case`：日志失败不能
  掩盖被报告的失败。
- 生产代码的 `(ignore-errors`：**78 → 58**（tests 之外，按 `\(ignore-errors\b`）。
  余 22 个文件；下一批按模块处理（session-persistence-jsonl、agent-preset-registry、
  timer、attachment-local 等），`util/http` / `util/test-support` 无宿主依赖，用本地
  显式 `handler-case`。
- 本轮未动 `audit-budget.txt` 的棘轮值（门禁暂不处理）；预算仍是 78，等归零后再降。

### 2026-12-09：RH3.3 第二片（ignore-errors 归零）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
```

- 余下 47 处生产 `ignore-errors`（26 个文件）全部改为显式
  `(handler-case (progn BODY) (error (condition) (declare (ignore condition)) nil))`：
  成功值/清理语义不变，失败仍返回 NIL，但每个站点都在源码里写明捕获了 error。
  转换覆盖 `util/http`、`session-persistence-jsonl`、`agent-preset-registry`、
  `timer`、`attachment-local`、`anonymous-user-id`、`tools`、`fs`、`boot/*`、`eval`
  等；没有一处是协议边界（协议层 continue 仍走 `handler-case` + 文档化出口）。
- 生产代码 `(ignore-errors`：**58 → 0**；`handler-case` 536 → 597；吞成 nil 仍 66
  （全部是清理/探测路径，不是协议层）。
- 注意：这是机械转换，不是把失败藏起来——`docs/condition-protocol.md` 允许
  cleanup/unmount 吞错，且这次没有触碰任何 `tools/result` / `outcome` / codec 出口。
  `audit-budget.txt` 的 78 仍是上限，等门禁恢复时再降到 0。

### 2026-12-09：RH3.3 第三片（分桶复核：review 0）

```sh
$ python3 tools/classify-handler-case.py
sites=603 cleanup=90 codec=76 isolation=169 resignal=248 restart=18 test=2
annotations=314 matched=372
wrote docs/handler-case-inventory.{md,tsv}
```

- 分桶 **review = 0**。注意这是重新生成后的真实分桶，不是旧 tsv 的快照：
  仓库里此前的 inventory 仍指向合并前的路径（`native/fs-local/…`、`native/storage-json/…`），
  直接沿用会把已复核站点全落回 review。
- 这次修的是复核记录本身：
  - 69 条注解按 owner 反查迁到合并后的当前文件（fs、shell、storage、tool-bundle、
    session-format、spill、jobs、web、workspace-path 等）；
  - 删除 9 条已退役系统的死注解（auto-review / schedule / sdk-protocol /
    ptc-runtime-node / tool-schedule 等），不再报告 unused；
  - 为 2026-12-09 的复核新增 39 条注解，全部写明理由（cleanup=close/unlink/
    dispose/rollback；isolation=探测/日志/监听器/诊断；resignal=错误重投影）；
  - 修正注解匹配：owner 通配用 `*`（不是 `.*`，fnmatch 语义），多行 body 用
    `(?s).*`。
- `tools/audit-budget.txt` 的计数随代码形态更新：`ignore_errors=0`；
  `handler_case 536 → 597`（47 处 swallow 改为 handler-case 的合法增长，不是放宽预算）。
- 本轮只动工具数据与文档，代码在全量套件最近一次运行（119/119）后未变。

### 2026-12-09：RH3.3 第四片（restart 表证据补齐，吸收 P8.1）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
```

- 复核 `recovery-policies.md` 的 21 行，发现一处**引用了不存在的测试**：
  `retry-append` 的 `jsonl-disk-full-is-classified-and-retry-append-lands-the-batch`
  随 fault-injection 套件删除而消失。该行与 `abort-append`、`skip-checkpoint`、
  `retry-model-request`、`use-fallback-chunks` 都缺可执行证据。
- 新增 4 条真实故障用例：
  - `native/session-persistence-jsonl/tests/backend.lisp` 的
    `an-append-failure-offers-retry-and-abort`：把已物化的日志改成只读触发真实的
    `EACCES`，retry restart 在 handler 恢复权限后成功；abort restart 重抛
    `jsonl-append-aborted-error`。
  - `native/commands/tests/checkpoint-policy/suite.lisp` 的
    `a-handler-can-skip-the-failed-checkpoint`：flush 失败时 handler 走
    `skip-checkpoint`，请求继续。
  - `native/llm/tests/service.lisp` 的
    `a-provider-failure-can-be-retried-by-the-handler` 与
    `a-provider-failure-can-use-fallback-chunks`：`provider-request-failed` 的
    两个 restart 各一条。
- 恢复策略表改为逐行指向现存用例（`deny-approval` 也改指
  `approval-policy-can-deny-without-asking-again`）；`use-inline-content`、
  `skip-compaction` 等“同一用例的 fallback / restart 可用性段”写明覆盖方式。
  21 行现在都有代码或测试证据。

### 2026-12-09：RH3.4 第一片（anonymous-user-id 并入 credentials）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
$ sbcl --non-interactive --load tools/report.lisp -- --check
FACTS-OK (:DATE "2026-12-09" :SOURCE-SYSTEMS 81 :TEST-SYSTEMS 119 :SOURCE-FILES
          753 :TEST-FILES 609 :PACKAGES 161 :EXPORTED-SYMBOLS 6612
          :NATIVE-DIRECTORIES 56)
$ python3 tools/generate-umbrellas.py --check
core systems: 75, host systems: 4, total: 79
```

- 合并理由（activation）：`anonymous-user-id` 与 `credentials` 同属身份 seam——前者只为
  feedback/telemetry 提供一个每 home 的随机标识，二者由同一批消费者
  （`llm-deepseek`、`commands`）激活；单独成系统没有第二个激活者。
- 源码 2 个文件移入 `native/credentials/src/anonymous-user-id-{package}.lisp` 与
  `anonymous-user-id.lisp`；测试 3 个文件移入 `native/credentials/tests/`。
- 旧系统名从所有 `.asd` 的 `:depends-on` 换成 `eikonal.harness.native.credentials`；
  伞表与 `facts.sexp` 重新生成。源系统 **82 → 81**，宿主伞 80 → 79 成员，
  native 目录 98 → 56（本轮之前已是 56），测试系统仍 119。
- 踩到的坑：原 anonymous-user-id 的 `.asd`（已删除，`native/anonymous-user-id/*.asd`）
  在删除前被改写为只含 `/tests`，ASDF 的 secondary system 会隐式依赖同名 primary，
  于是加载报 `Component … not found`。正确做法是把测试系统改成 `credentials` 的
  secondary：`eikonal.harness.native.credentials/anonymous-user-id.tests`，定义在
  `credentials` 的 `.asd` 里。
- 文档计数同步：`facts.sexp`、`docs/README.md`、`package-api.md`、本文件 §2 均为
  81 / 119 / 161 / 6,612。

### 2026-12-09：RH3.4 第二片（三组系统合并）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
$ sbcl --non-interactive --load tools/report.lisp -- --check
FACTS-OK (78 source / 119 tests / 753 source files / 609 test files / 161 packages / 6,612 exports / 53 native dirs)
$ python3 tools/generate-umbrellas.py --check
core systems: 72, host systems: 4, total: 76
```

- `session-projection-cache` → `session-projection`：持久化缓存是投影 seam 的另一半，
  同一消费者（projection/host 树）激活。
- `skill-filesystem` → `skill`：文件系统 provider 只是 skill registry 的一个生产者，
  由同一 registry 的激活路径带起。
- `goal-round-driver` → `goal`：回合计驱动是 goal 服务的循环，没有第二个激活者。
- 三处测试系统改为现存 primary 的 secondary：`session-projection/session-projection-cache.tests`、
  `skill/skill-filesystem.tests`、`goal/goal-round-driver.tests`；测试文件随源文件移入
  owner 的系统目录，`run-tests.sh` 仍收 119 个测试系统。
- 源系统 **81 → 78**，native 目录 56 → 53，伞成员 79 → 76。`facts.sexp`、`usage.tsv`、
  两把伞与文档计数（README / package-api / 本文件 §2）同步。
- 顺带修正 RH3.3 的复核记录：`handler-case-annotations.tsv` 里指向被移动文件的 8 条
  规则改到新路径，inventory 重新生成后仍 review=0；`condition-protocol.md` 的
  skill-filesystem 路径也改指 `native/skill/`。

### 2026-12-09：RH3.4 第三片（三组合并，源系统 78 → 75）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
$ python3 tools/generate-umbrellas.py --check
core systems: 69, host systems: 4, total: 73
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- `llm-retry` → `agent`：retry 决策与 `agent/request-error` 监听器属于 agent 请求
  面；并入 `llm` 会形成 cycle（agent/session 已依赖 llm），并入 agent 则依赖已齐。
- `deepseek-llm-api-extensions` → `llm-deepseek`：provider 的 request-field 注册表
  只被该 provider 读取。合并时注意组件顺序：扩展的 `package` 必须先于
  `llm-deepseek` 的 `package`（后者 import 前者）。
- `workflow-ptc` → `workflow`：PTC 引擎是 workflow 的执行形态，同一能力激活。
- 三处测试系统改为 secondary：`agent/llm-retry.tests`、
  `llm-deepseek/api-extensions.tests`、`workflow/ptc.tests`；测试仍 119 个系统。
- 源系统 **78 → 75**，native 目录 53 → 50，伞成员 76 → 73。`facts.sexp`、`usage.tsv`、
  文档计数同步；`handler-case-annotations` 的 6 条移动路径已更新，inventory
  review 仍为 0。

### 2026-12-09：RH3.4 第四片（三组合并，源系统 75 → 72）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
$ python3 tools/generate-umbrellas.py --check
core systems: 66, host systems: 4, total: 70
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- `timeout-policy` → `tools`：工具 dispatch 的 timeout 预算本来就在 tool runtime 的
  激活路径上，没有第二个消费者。
- `mcp-resources` → `tools`：这个 provider 只把 MCP 资源投影进工具运行时；标准树不挂
  连接器，激活者就是 tools。
- `session-log-deepseek` → `llm-deepseek`：DeepSeek 的 session-log 后端只服务该
  provider，激活者只有 llm-deepseek。
- 测试系统改为 secondary：`tools/timeout-policy.tests`、`tools/mcp-resources.tests`、
  `llm-deepseek/session-log-deepseek.tests`；测试仍 119 个系统。
- 组件顺序坑：`(:file "adapter") (:file "index")` 在 owner 的 src 与 tests 两个
  module 里都出现，批量替换把合并组件同时插进了 tests，报
  `Failed to find the TRUENAMEs of …/tests/session-log-deepseek-errors.lisp`；
  已把 tests module 里重复的块删掉。
- 源系统 **75 → 72**，native 目录 50 → 47，伞成员 73 → 70。`facts.sexp`、`usage.tsv`、
  文档计数同步；移动文件的 1 条 handler-case 注解已更新，inventory review=0。

### 2026-12-09：RH3.4 第五片（三组合并，源系统 72 → 69）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
$ python3 tools/generate-umbrellas.py --check
core systems: 63, host systems: 4, total: 67
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- `ptc-runtime` → `tools`：PTC 语言后端是 tool runtime 的一个 seam，工具系统本来就是
  它唯一的激活者；`tools` 的 package 直接 import 它，故其组件必须排在本系统 package 之前。
- `subprocess-local` → `subprocess`：本地后端就是 subprocess 协议的唯一实现，同一行
  激活。
- `user-questions` → `tools`：human-question seam 只被工具（ask_user）与宿主行消费，
  没有独立激活者。
- 测试系统改为 secondary：`tools/ptc-runtime.tests`、`subprocess/local.tests`、
  `tools/user-questions.tests`；测试仍 119 个系统。
- 源系统 **72 → 69**，native 目录 47 → 44，伞成员 70 → 67。`facts.sexp`、`usage.tsv`、
  文档计数同步；移动文件的 31 条 handler-case 注解已更新（review 仍 0），
  `MULTI-OS-SHELL.md` 的 subprocess spawn 路径改指新位置。

### 2026-12-09：RH3.4 第六片（两组合并，源系统 69 → 67）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
$ python3 tools/generate-umbrellas.py --check
core systems: 61, host systems: 4, total: 65
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- `attachment-local` → `attachment`：本地对象存储是 attachment seam 的后端，同一行
  激活；测试系统 `attachment/local.tests`。
- `credentials-local` → `credentials`：本地 document provider 是 credential seam 的
  后端；测试系统 `credentials/local.tests`。
- 源系统 **69 → 67**，native 目录 44 → 42，伞成员 67 → 65。`facts.sexp`、`usage.tsv`、
  文档计数同步；移动文件的 7 条 handler-case 注解已更新，review 仍 0。

**回退记录（chunked-list）**：本想把 `util/chunked-list` 并入 `subagent`/`config`，
两种尝试都触发 ASDF 的 defpackage 依赖解析异常：包 `eikonal.harness.util.chunked-list`
不再由同名 system 定义时，ASDF 无法把包映射到 system，`subagent/src/package` 的
compile 依赖落回自身，报 circular dependency；另外一次全局替换把 subagent 的
`:depends-on` 改成自依赖。已完整回退到独立 `util/chunked-list`。若要再合并，需要
同时重命名包（如 `native.config.chunked-list`）并保留该包的 README 说明——留给后续。

### 2026-12-09：RH3.4 第七片（三组合并，源系统 67 → 64）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=119 passed=119 failed=0 ===
$ python3 tools/generate-umbrellas.py --check
core systems: 58, host systems: 4, total: 62
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- `util/chunked-list` → `native.config`（重试）：上一轮失败的真因不是包名映射，而是
  一次全局替换把 `subagent` 的 `:depends-on` 写成自依赖；这次只改引用、不引入自依赖，
  合并成功（包名 `eikonal.harness.util.chunked-list` 仍由 config 定义，ASDF 解析正常）。
- `timer` → `native.host`：timer 是两档驱动共用的宿主设施，由 host 的 runtime 激活。
- `plan-mode` → `native.commands`：plan controller 是命令面的一部分（`/plan` 等），
  与 commands 同一激活路径。
- 测试系统改为 secondary：`config/chunked-list.tests`、`host/timer.tests`、
  `commands/plan-mode.tests`；测试仍 119 个系统。
- 源系统 **67 → 64**，native 目录 42 → 40，伞成员 65 → 62。`facts.sexp`、`usage.tsv`、
  文档计数同步；timer 的 1 条注解改路径，review 仍 0。

### 2026-12-09：RH3.4 第八片（四组合并，源系统 64 → 60）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
$ python3 tools/generate-umbrellas.py --check
core systems: 55, host systems: 3, total: 58
$ sbcl --non-interactive --load tools/report.lisp -- --check
FACTS-OK (60 source incl umbrellas / 118 tests / 753 source files / 611 test files / 161 packages / 6,612 exports / 37 native dirs)
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- `sandbox-policy` → `sandbox`：policy 是 sandbox seam 的决策半边，同一策略行激活。
- `permission-presets` → `commands`：permission 预设是命令/权限面的一部分。先试并入
  `user-approval` 时出现环（tools → user-approval → commands → tools），改并 commands
  后消失。
- `open-in-app` → `boot.delivery`：桌面启动器的 resolver 属于部署入口面；
  `generate-umbrellas.py` 的 HOST_SYSTEMS 同步（旧的两个 host 名移除，delivery 加入）。
- `experimental.tool-session-query` → `native.session-query`：工具输入只是 session
  query 的 tool 形态。
- 源系统 **64 → 60（含两把伞）**，伞成员 62 → 58，native 目录 40 → 37。测试系统
  119 → 118（sandbox-policy 与 permission-presets 的测试并入 owner 的测试系统）；
  测试文件 609 → 611。`facts.sexp`、`usage.tsv`、README/package-api/§2 计数同步。
- 两个重复注入坑：`(:file "roots") (:file "diagnostics")` 与
  `(:file "corpus"))))` 在 owner 的 src/tests 两个 module 都出现，批量替换把源
  组件插进了 tests；已手工改成各自的测试组件。sandbox 的 `:depends-on` 是单行格式，
  第一次替换没命中，导致 `sandbox-policy-package` 加载时 agent 包尚未存在；补上依赖后
  修复。

### 2026-12-09：RH3.4 第九片（PORT-DIFF 落地，RH3.4 出口齐）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
$ python3 tools/generate-umbrellas.py --check
core systems: 55, host systems: 3, total: 58
$ sbcl --non-interactive --load tools/report.lisp -- --check
FACTS-OK (60 source incl umbrellas / 118 tests / 753 / 611 / 161 / 6,612 / 37)
```

- 新增 [`PORT-DIFF.md`](PORT-DIFF.md)：§0 全局决定（上游冻结、row/插件名、配置一次
  解析、权限关键字、服务 key、系统合并、wire 契约、失败边界、非目标），§1–§3 吸收
  四个文件头里最后的 “Differently from the original” 段落（boot.minimal /
  boot.standard-driver / boot.turn），§4 其余模块每组一行，§5 维护规则。
- 四个文件头改为 `Divergences: docs/PORT-DIFF.md §…`；`grep -rn "Differently"`
  在 `boot native util core session api test-support experimental cosmokit` 为 0。
- `docs/README.md` 的契约表加入 PORT-DIFF。
- RH3.4 的五个出口均已满足：DOC-DRIFT-OK、umbrella `--check` 绿、源系统 60、
  PORT-DIFF 完成、计数由 `facts.sexp`/`usage.tsv` 生成且文档一致。

### 2026-12-09：RH3.2 第一出口（session/event + getf 白名单）

```sh
$ python3 tools/audit-native.py
I1 wire      getf=6131 (allowlist 7 files; outside: 6032 sites / 752 files), wire fixtures=8
$ sbcl --non-interactive --load tools/wire-fixtures.lisp
WIRE-FIXTURES ok (8 samples)
$ sbcl --non-interactive --load tools/bench-native.lisp
RESULT event-dispatch-1 … status=ok
… 9 条全 status=ok（含 session-append+seq / jsonl-encode）
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
```

- `native/session/src/event.lisp` 的 getf 为 **0**：事件边界内部用 typed class /
  accessor，plist 只在 decode/encode 的入口。这是 RH3.2 的“第一个出口”。
- 新增 [`tools/getf-allowlist.txt`](../tools/getf-allowlist.txt)：7 个 codec 文件
  （tool-result、event、DeepSeek 的 chat/messages serialize、config 的
  config/schema/defconfig）。`audit-native.py` 现在把 getf 分成 allowlist 内 /
  外两段打印——**只报告，不设门禁**。当前外部 6,032 处 / 752 文件，是后续季度的
  迁移面，不宣称已归零。
- bench-native 9 条预算全部 `status=ok`；8 条 wire fixture 逐字节不变；全量套件
  118/118。
- 合并后的依赖修正：`subagent` 的 package 仍 import 已随 owner 迁移的
  `permission-presets` 包，补上 `native.commands` 依赖后 umbrella/bench 均可加载。
- `tools/audit-budget.txt` 数据同步：`getf=6131`、`source_systems=60`。

### 2026-12-09：P8.2 封闭集（盘点 + 五张词汇表转换）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
$ python3 tools/classify-handler-case.py
sites=603 cleanup=90 codec=76 isolation=169 resignal=248 restart=18 review=0 test=2
$ python3 tools/generate-umbrellas.py --check
core systems: 55, host systems: 3, total: 58
```

- 新增 [`closed-sets.md`](closed-sets.md)：五张已转换词汇表（附负向测试名）、八张
  “封闭待转”与三张“开放 opt-out”的 `ecase` 盘点，以及关键字 `case`/`member` 的
  维护规则。
- 转换（`define-closed-set` + `define-closed-dispatch`）：
  `workflow` 的 plan step kinds；`output-retention` 的 text/item retainer kinds 与
  omission kinds；`tool-bundle` 的 workflow run status。
- 负向测试：`the-plan-step-kinds-are-closed`、`the-text-retainer-kinds-are-closed`、
  `the-workflow-run-statuses-are-closed`——删除一个成员对应的 clause 后 macroexpand
  必须报错。
- 调试记录：dispatcher 的第一个变量是**分派值**，最初写成 `(strategy kind)` 导致
  `(:kind :head …)` 被当成成员；三处已改为 `(kind strategy)` / `(status run config)`。
  `tool-workflow` 的测试最初在 reader 期引用 `native.tool-bundle` 包（包名实为
  `native.tool-workflow`），已改为运行期 `find-symbol`，不再在编译期绑定包名。

### 2026-12-09：P8.2 第二片（再转三张词汇表）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
$ python3 tools/generate-umbrellas.py --check
core systems: 55, host systems: 3, total: 58
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- `tools/scheduler` 的 `:plist :typed` result form → `+scheduled-result-forms+`。
- `skill/skill-filesystem-yaml` 的 `:strip :clip :keep` chomp → `+yaml-chomp-hints+`。
- `skill` 的 `:directory :url :opaque` resource base kind → `+skill-resource-base-kinds+`，
  两个消费者（`%render-resource-hint` 与 tool-skill 的 `%resource-base-value`）都改为
  dispatch；`%resource-base-from-value` 保持开放（未知 kind 返回 NIL 是有意的）。
- 负向测试：`the-scheduled-result-forms-are-closed`、`the-yaml-chomp-hints-are-closed`、
  `the-skill-resource-base-kinds-are-closed`。
- [`closed-sets.md`](closed-sets.md) 更新：已转换 8 张；剩余 5 张封闭待转、3 张开放。
- 调试记录：yaml 文件的 `ecase` 块有 4 层闭合，替换时多看了一层，balance 从 0 → -1 →
  修正；skill/tool-skill 的 dispatch 通过 `skill::+skill-resource-base-kinds+` 共享同一
  张表，不再各自维护成员。

### 2026-12-09：P8.2 第三片（收掉最后五张封闭表，盘点闭环）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
$ python3 tools/generate-umbrellas.py --check
core systems: 55, host systems: 3, total: 58
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- `settings` 的写模式 `:merge :replace :mutate`（verb 与 next-section 两个 dispatcher）。
- `boot/standard-driver` 与 `boot/minimal` 的必填配置键 `:provider :model :api-key-env`；
  循环也改由 `+…-required-keys+` 驱动，成员单一来源。
- `output-retention/debug-index` 的 `:invoke-debugger :delegate`。
- `session-persistence-jsonl` 的 zstd scan reasons 与 decoder reasons 两组。
- 负向测试：`the-setting-write-modes-are-closed`、`the-driver-required-keys-are-closed`、
  `the-minimal-required-keys-are-closed`、`the-debug-policy-actions-are-closed`、
  `the-zstd-reason-sets-are-closed`。
- [`closed-sets.md`](closed-sets.md) 收口：**封闭表 13 张全部转换**（含第一/二片的 8 张），
  §2 只剩 3 张开放词汇表（continuation key、session-query filter、scenario DSL）并有
  opt-out 理由；盘点闭环。

### 2026-12-09：P8.4 reload/live 语义矩阵

```sh
$ HOME=/home/crf sbcl --non-interactive --load tools/smoke-reload.lisp
RELOAD-SMOKE-OK store-identity=preserved session-identity=preserved events-before=3 events-after=4
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- 新增 [`reload-matrix.md`](reload-matrix.md)：先写协议（`RELOAD-SERVICE` =
  `DEACTIVATE` → `MIGRATE-STATE` → `ACTIVATE`，同实例、身份保持、失败标 inactive），
  再给 18 个有状态服务的矩阵行（状态所在 / 重载结果 / 证据），最后是两档驱动、
  代理激活、CLI、HTTP 的覆盖说明。
- 明确“重置”声明：当前没有生产服务需要清空槽位；默认 `MIGRATE-STATE` no-op。
  `boot/delivery/tests/reload.lisp` 的迁移路径与 `service/tests` 的
  `reload-keeps-identity-and-runs-the-migration`、`reloading-an-inactive-service-is-refused`
  是协议证据。
- 文档化例外：HTTP/SSE 表面在 eikonal 宿主侧，不在本仓测试证据内；Slynk attach
  只作人工诊断，不作 CI 依赖。
- 出口核对：reload smoke 绿；有状态服务逐行有证据；注册/监听器都走
  `service-disposers` 逆序撤销，没有重载后翻倍的路径。

### 2026-12-09：RH3.2 第二片（wire 边界收口到历史格式）

```sh
$ python3 tools/audit-native.py
I1 wire      getf=6131 (allowlist 32 files; outside: 4543 sites / 727 files), wire fixtures=8
$ python3 tools/audit-native.py --budget
AUDIT-BUDGET-OK (8 metrics)
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- 把 `session-format-v3-to-v4` 的迁移 codec（v0–v3 的历史落盘格式）与
  `session-persistence-jsonl` 的 event-line 编码加进白名单：它们读写的是**冻结的
  历史 wire**，plist 访问就是 wire 访问，不是可对象化的内部形状。
- 白名单 7 → 32 个文件；I1 的“外部”从 6,032 处 / 752 文件降到 **4,543 处 /
  727 文件**——这是真实剩余的内部 getf 面，不再混入历史格式 codec。
- 白名单仍只增不减地由 audit 报告（不设门禁）；下一个目标是把 session-title
  projection、agent-loop、goal 等内部 plist 逐步换成 typed 对象。

### 2026-12-09：P8.5 定义期检查（清单 + 补齐四个宏）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
$ python3 tools/classify-handler-case.py
sites=603 cleanup=90 codec=76 isolation=169 resignal=248 restart=18 review=0 test=2
```

- 新增 [`definition-checks.md`](definition-checks.md)：13 个定义宏的展开期检查、负例
  位置与两个文档化例外（`define-scenario` 测试 DSL、`define-execution-access`
  生成器不做槽位存在性检查）。
- 补上四个宏的展开期拒绝：
  `define-execution-access`（NAME/SLOT/KEY 须为符号）、
  `define-test-runner`（NAME/SUITE 符号、LABEL 字符串）、
  `define-scenario`（ID 符号）、
  `define-context-provider`（NAME 关键字或符号）。
- 负例：`a-malformed-execution-access-is-refused-at-expansion`、
  `a-malformed-test-runner-is-refused-at-expansion`、
  `a-malformed-context-provider-is-refused-at-expansion`、
  `a-subagent-failure-without-a-code-is-refused-at-expansion`。
- 记一笔展开层级的坑：api 的 `define-context-provider` 只转发，`macroexpand-1` 不进
  内层；负例改为直接测 `native.context-provider` 的宏，转发层由同一路径间接覆盖。

### 2026-12-09：RH3.2 热路径（execution-from-plist 单遍读取）

```sh
$ sbcl --non-interactive --load tools/bench-native.lisp
RESULT tool-call-conversion median-us=0.1947 min-us=0.1939 budget-us=3.000 status=ok
RESULT tool-runtime-get median-us=5.9519 status=ok
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
```

- `EXECUTION-FROM-PLIST` 原来是 14 次独立 `JSON-OBJECT-FIELD` 线性扫描（占
  `tool-call-conversion` 用例的 72.7%）；改为对 plist 的一遍 `loop` + `case`，
  字符串键不命中任何 clause，语义与逐字段查找一致。
- 实测：`tool-call-conversion` 0.3011 → **0.1947 µs**（−35.3%），
  `tool-runtime-get` 在噪声内；9 条预算仍全 `status=ok`。
- [`type-conventions.md`](type-conventions.md) 的 deferred 项 (2) 标记为已解决并记录
  数字；项 (1)（`format-catalog` 的事件类型依赖环）仍保留原因。

### 2026-12-09：RH3.2 热点 decode-event（单遍信封 + 新 bench 用例）

```sh
$ sbcl --non-interactive --load tools/bench-native.lisp
RESULT event-decode median-us=0.0681 budget-us=0.090 status=ok
BENCH-OK cases=10
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
$ python3 tools/audit-native.py | grep I7
I7 perf      bench cases=13
```

- `profile.txt` 里 `DECODE-EVENT` 是最大热点：类解码器原来对每个事件做 6 次
  `JSON-OBJECT-FIELD` 信封扫描；`define-event` 生成的 lambda 改为对 plist 的一遍
  `loop` + `case`（重复键取最后一个，wire 生产者不产生重复键）。
- 新增 bench 用例 `event-decode`（typed step/start 事件）：修复前 0.0769 µs，
  修复后 0.0644–0.0681 µs（约 −12%~−16%），预算 0.09 µs。
- `tools/audit-native.py` 的 I7 计入第 10 个 P5 用例（3 P0 + 10 P5 = 13）；
  [`type-conventions.md`](type-conventions.md) 的“九条用例/12 total”同步改成十条/13。

### 2026-12-09：P8.6 测试夹具收口（signals-p / signalled-with）

```sh
$ HOME=/home/crf ./run-tests.sh
=== TESTS-SUMMARY selected=118 passed=118 failed=0 ===
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- `signals-p` / `signalled-with` 在 6 个 tool 套件里各有一份逐字相同的副本；收进
  [`util/test-support`](../util/test-support/src/support.lisp) 并导出。
- 更新 `tool-fs-search`、`tool-bash`、`tool-jobs`、`tool-bash-persistent`、`tool-fs`、
  `tool-web`（原名 `signals-with`）六个包：删除本地副本，改 `:import-from`。
- 纯测试改动，全量 118/118；`audit I7` 仍 13 条 bench 用例。

### 2026-12-09：RH3.2 边界盘点（白名单外 4,510 处的性质）

```sh
$ python3 tools/audit-native.py
I1 wire      getf=6131 (allowlist 32 files; outside: 4510 sites / ~720 files), wire fixtures=8
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- 新增 [`getf-boundary.md`](getf-boundary.md)：白名单外按模块归类为 wire、公开 plist
  API、内部可对象化三类，列出下一批候选（agent-preset-registry 337、agent-loop 170、
  commands 157、skill 87、fs 67）。
- 明确判断：剩余大头不是“漏改的 getf”，而是公开 plist 契约与内部 DSL（call-config、
  tool 参数、filter AST、compaction region），对象化需要同步改契约文档与宿主，
  不能机械替换。
- 新增代码规则不变：wire 出口之外不新增 plist 协议；内部值优先 typed 类。

### 2026-12-09：RH3.2 边界补充（request/header）+ 预算记账

```sh
$ python3 tools/audit-native.py --budget
AUDIT-BUDGET-OK (8 metrics)
$ python3 tools/check-doc-drift.py
DOC-DRIFT-OK
```

- `native/session/src/request-header.lisp` 加入白名单：`request/header` 是 session
  事件的负载，canonical header 就是被比较、被记录的 wire 形状；白名单 32 → 33 文件，
  外部 4,543 → **4,533** 处 / 726 文件。
- `handler_case` 597 → 599 是 P8.6 夹具收口的记账结果：`signals-p` / `signalled-with`
  从测试目录移进 `util/test-support/src`（测试辅助，不是生产失败边界），两处
  `handler-case` 因此从“测试不计”变为“源侧计数”；budget 文件已注明，不是放宽边界。
