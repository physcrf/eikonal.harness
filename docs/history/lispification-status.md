# harness Lisp 化：现状评估（2026-11-07；2026-11-08 实现收口；2026-11-16 决策收口）

> 这是 `eikonal/documentation/refoundation-roadmap.md` §4 的收尾快照：
> 六片迁移、错误/配置两条横切、以及 RETIRE 删除批次完成之后，仓库处于什么状态、
> 剩余 getf 都是什么性质、下一步还值得做什么。
> 数字口径：`**/*.lisp` 去掉 `tests/`、`docs/`；当时用四桶脚本与一段同口径的
> 正则统计复跑（脚本已随门禁删除，见 §11）。§9 是 2026-11-08 的收口增量
>（object-first 读者、restart、`core/tools` 拆分与「明确不做」）。
>
> **2026-11-16 决策收口**：停止全局 Lisp 化，`WRAP` 桶更名为 `PORTED`；
> 剩余工作只保留三件局部事。见 §10。
>
> **2026-12-01 门禁撤销**：全部静态守卫、四桶分类与预算表已删除，本文的
> 「判据 / 怎么复跑」自本节起只作历史。验证改为 tests + 编译零 warning +
> asd coverage，见 §11。
>
> **当前数字以 [`../tools/stats.py`](../tools/stats.py) 为准**：2026-12-01 为
> 170 个生产系统 / 168 个测试系统 / 815 个生产文件 / 168,028 行。下文 §0–§3
> 的 168 / 165,949 是 2026-11 的快照，不要再引用为现状。

## 0. 一句话

> 下面的总数是 2026-11-07 的快照；2026-11-08 收口后的值（同口径）：**818 个
> 生产文件 / 166,179 行 / `getf` 6,749**，四桶仍为 65 KEEP / 103 PORTED / 0 RETIRE
> （系统数 168 未变；`PORTED` 即原 `WRAP`，2026-11-16 改名；局部债后的当前
> 计数见 §10）。增量见 §9，收口见 §10。

六片迁移全部收口、RETIRE 清零；**168 个生产系统 / 165,949 行**，四桶
**65 KEEP / 103 PORTED / 0 RETIRE**。剩下的 6,749 处 `getf`（2026-11-08 口径）里，约九成是
**durable wire codec 或插件/waterfall 协议**，不是忘了对象化；要再降，得开新的
协议切片——2026-11-16 收口决定不再开（§10），而不是继续机械替换。

## 1. 与基线对比

基线是 2026-11-06 的 checkout（inventory §1）。删除批次与对象化同时发生，
所以降幅里有一部分来自删代码，不能全部记在「对象化」头上。

| 指标 | 2026-11-06 | 现在 | 变化 |
|---|---|---|---|
| 生产系统 | 210 | 168 | −42 |
| 生产行数 | 182,430 | 165,949 | −16,481 |
| 四桶 | 65 / 103 / 42 | 65 / 103 / 0 | RETIRE 清零 |
| `getf` | 8,168 | 6,845 | −16.2% |
| plist 字面量 | 3,066 | 2,642 | −13.8% |
| `handler-case` | 635 | 545 | −90 |
| `define-condition` | 814 | 741 | −73 |
| `restart-case` | 2 处（5 条 clause） | 2 处（5 条 clause） | 口径已钉住 |
| lifecycle plugin 类 | 54 | 48 | 删除系统带走 6 个 |

## 2. 六片与横切的出口

| 切片 | 出口 | 守卫/证据 |
|---|---|---|
| 1 tools | 工具结果对象 + wire codec | `check-plist-boundary` 的 core/tools 预算 |
| 2 events | 事件信封 + 回放 codec | core/session 套件、`encode/decode-event` |
| 3 messages | typed message + provider codec | 消息树无 `(getf message …)`（5 棵树） |
| 4 agent-loop | turn/step/tool-call 对象 | agent-loop 2451 checks |
| 5 plugins | 48 个 lifecycle 类 / 47 system | `check-plugin-systems` + 阶段守卫 |
| 6 config/errors | defconfig 7 视图 / 6 schema、错误 code/restart | 4 个切片守卫 |
| 删除 | RETIRE 42 → 0 | 四桶守卫、`retire-candidates.md` |

## 3. 剩余 getf 的归属

总量 6,845（2026-11-07 快照；11-08 收口为 6,749）。按目录的前几名（生产代码）：

| 目录 | 行数 | getf | 性质 |
|---|---|---|---|
| session | 22,125 | 1,790 | 大头是 `session-format-*` 的版本迁移 codec（约 1,057）与 JSONL 持久化（约 200），都是 durable wire |
| llm | 15,493 | 845 | provider 请求/响应 plist（wire），token-meter 投影状态 |
| core | 20,014 | 574 | tools 执行/决策协议、agent-loop waterfall |
| schedule | 4,067 | 407 | durable schedule 状态 |
| subagent | 9,167 | 369 | 子代理请求/控制协议 |
| fs | 9,684 | 336 | 边界 codec 与工具参数 |
| compaction | 4,911 | 278 | region/selection 的文档化内部 shape |
| context | 2,339 | 276 | agent-instructions 的版本状态/变更记录 |

几个可再对象化的候选（估算，不是承诺；2026-11-16 收口后不排期）：

- `session-title` 的 provider/request/result（约 25 处）——内存协议，snapshot 仍须是 wire；
- `context/agent-instructions` 的 version/change 记录（约 100 处）——目前是文件头写明的 plist shape；
- `compaction-basic` 的 selection/prepared/options（约 120 处）——同一情况。

其余如 `core/tools` 的 execution、`agent-loop` 的 decision、`schedule`/`token-meter`
的投影状态，改它们等于改 durable 格式或插件协议，必须单开切片，不能顺手做。

## 4. 仍然开放的架构问题

1. **`defconfig` 住在 `settings`**：它生成的是配置视图 + schema，但位置在上层服务包；
   `jobs-local` 想用就得把 settings 拉进一个叶子服务。彻底解法是把宏移到
   `schemastery`（或新 util），但那会动依赖方向，需要单独评估。
2. **typed event data**：5 个核心事件（`turn/start`、`turn/end`、`step/start`、
   `step/end`、`session/end-seed`）与 message/tool-call 已对象化；生产
   `(getf (event-data event) …)` 从 50 降到 **4**，剩下 4 处全是 snapshot /
   image-offload 边界。10 个次级事件类型也立了类与 accessor。typed accessor
   带 `cons` 回退，未 decode 的 wire plist 仍可读，所以调用点可以逐个迁移。
3. **error 家族的两类例外**：`core/tools` 的 `tools-error`（故意裸 `error`，为了
   upstream `:info` 语义）与 `plan-mode`/`guard`/`jobs` 的关键字 code 家族。
   它们不是「漏迁移」，要不要统一是协议决策。

> 2026-11-07 收尾评估：P0（读者安全 / 警告门禁 / 死代码 / 聚合测试）与 P1（事件数据
> 对象化 / 生产 restart / 语义化边界）已收口，见
> [`eikonal/documentation/refoundation-roadmap.md` §4.6](../../eikonal/documentation/archive/2026-11-refoundation-roadmap.md)。
> 本节第 2 条由 P1 完成（生产 `getf` 50 → 4，余下 4 处是 snapshot/image-offload
> 边界）；第 1 条（`defconfig` 位置）与第 3 条（error 家族例外）仍未排期。
>
> 2026-11-16 收口后：第 1、3 条降级为 §10.3 的局部项；第 2 条已完成。

## 5. 怎么复跑

门禁撤销后，能复跑的只剩三件事（2026-12-01）：

```sh
./run-tests.sh                              # 全部 /tests system；先跑 asd-coverage 预检
./check-warnings.sh                         # 两把伞，生产 WARNING 为 0（style 只报告）
python3 tools/generate-umbrellas.py --check # 伞表是否过期
```

§1–§3 的 getf / 四桶 / 行数是当时用一次性脚本量出来的快照；脚本已随门禁删除，
需要新数字时按同样口径临时统计，不要再把它们当基线。

## 6. 判据（2026-12-01 起）

- `./check-warnings.sh` 从空缓存构建两把伞：生产 `WARNING` 为 0
  （`style-warning` 只报告，不再设预算）；
- `./run-tests.sh` 全绿；脚本先跑 `tools/check-asd-coverage.py`，没有 `.asd`
  收编的 `src/*.lisp` 直接失败；
- `python3 tools/generate-umbrellas.py --check` 通过；
- eikonal 的 `dev/check-workspace.lisp` 10 项全过（属于 eikonal 侧，不是本仓门禁）。

十二个静态守卫、四桶脚本、plist 预算与 package-internals 棘轮已于 2026-12-01 撤销，
理由见 §11。

## 7. P0 收尾（2026-11-07）

`refoundation-roadmap.md` §4.6 的四项读者安全 / 门禁已落地并复跑：

| 项 | 结果 |
|---|---|
| P0-1 docstring 截断 | 实际 5 处（cron、tool-session-query、jobs-local 也在内）；`tools/check-docstrings.py` 接入阶段守卫 |
| P0-2 编译警告 | 三个已知项目警告修好；`check-warnings.sh` 清缓存构建报 project=0、third-party=20，style 棘轮 27 |
| P0-3 死文件 | 实际 4 个（多出 `tool-schedule/src/schema.lisp`、`tools.lisp`）；`tools/check-asd-coverage.py` 接入阶段守卫 |
| P0-4 全量测试 | `run-tests.sh` + `tools/run-tests.lisp`；实测 167/167（本沙箱用可写 `HOME`） |

## 8. P1 进展（2026-11-07）

| 项 | 结果 |
|---|---|
| typed event data | 5 个核心事件的生产 `getf` 归零；`user/system/assistant/tool-result` 与 `tool/call` 迁到 typed accessor；生产计数 50 → 4，`check-event-data.py` 守住这 4 处边界；`core/session` 1365 checks |
| 生产 restart | registry 的 recovery policy 改成真正的 `handler-bind`（`tool-call-failed`）；eikonal 的 `call-with-approval-retry` 在 `tool-approval-refused` 为 `:unavailable` 时 `retry-approval`；`check-restarts.py` 检查两仓，当前 harness 1 + eikonal 1 |
| 语义边界 | `check-plist-boundary.py` 先剥注释/字符串再计数，并把 `json-object-field` 作为第三条棘轮；`plist-boundary.budget` 按新口径重设。**导出签名检查已落地**：`check-exported-signatures.py` 用小型读取器扫 2742 个导出 defun/defmacro，裸 `plist` 参数 0 处未登记（3 处 wire 解码器进 allowlist，只降不升） |

## 9. 2026-11-08 收口：边界对象化之后的四件事

这一轮不再动 wire 出口，只动出口内部与读者 API：

| 项 | 结果 |
|---|---|
| object-first 读者 | `session-events` / `session-at` 默认返回 typed event，wire 显式 `:decode nil`；翻转前 production 26 + tests 270 个调用点全部表态（`tools/session-readers.budget` 0/0，翻转后退役）；`core/session` 1386 checks |
| 消息协议 | `event-message` 泛型（user / envelope / 无消息 / raw plist），15 处调用迁移；`core/session` + 4 个消费方套件全绿 |
| restart | 生产 6 条（5 条工具恢复 + `skip-plugin`）；`activate-plugin-class` 失败/跳过走原子清理（撤回 service + dispose scope）；生产 `handler-bind` 1 处（tools recovery policy）+ eikonal 1 处 |
| core/tools 拆分 | `index.lisp` 2,882 → **732**；拆出 `registry`(812)、`scheduler`(257)、`execution-pipeline`(486)、`result-plumbing`(108)、`run-code`(556)；加载顺序由依赖方向决定，两处 `declaim ftype` |

**S7（新约束）**：`fold-surface` 与 `session-projection` 的 `:apply` 是 wire 层——
前者按 key 存在性校验 `surface-op`，后者把 plist 交给投影定义。喂 typed event 会报
`surface-marker-missing`；这些消费者显式 `:decode nil`。详见
[`session-event-boundary.md`](session-event-boundary.md)。

### 9.1 明确不做

| 候选 | 不做的理由 |
|---|---|
| 值类型（`session-id` / `time` / `call-id`） | 字符串就是 wire 契约；包装类型要穿过 JSON、文件名、错误信息与所有 `equal` 比较，收益是类型安全，代价是全仓 API 迁移，行为不变 |
| schemastery 的 CLOS 重写 | `*resolvers*` / `*formatters*` + `schema-extend` 是**开放类型集**；`defmethod` 化会与扩展点和 TS 行为对齐冲突 |
| `payload-validation.lisp`（1,492）/ `fsio.lisp`（1,450）继续拆 | 前者是格式校验表，后者是 syscall 面；按行数硬切只会把表拆散，不给概念增加边界 |
| 更多 restart | 没有生产 handler 会用它们；再加就是 shelf-ware，等有真实恢复策略再长 |

### 9.2 验证

- 全量 `run-tests.sh`：**166/167**（唯一红是 `fs-sandbox` 在只读 `HOME` 下的环境项；
  给可写 `HOME` 时该套件 46/46）。
- `check-lispification-stage`、`check-plist-boundary`、`check-event-data`、
  `check-exported-signatures`、`check-package-internals`、`check-docstrings`、
  `check-asd-coverage`、`check-restarts`、`check-error-projection`、
  `check-warnings.sh` 全绿。

## 10. 2026-11-16 决策收口：停止全局 Lisp 化

> 状态：decided。执行 LP1 §6 的「不降就承认移植终态」：不是宣布代码完美，而是
> 承认剩余长尾的边际收益低于继续重构的风险与冲突成本。

### 10.1 改名与含义

- 四桶的 `WRAP` 更名为 `PORTED`。四桶分类文件与检查脚本已于 2026-12-01 随门禁
  删除（见 §11）；旧文档里的 `WRAP` 均指当时的 `PORTED`。
- `PORTED` 的含义从「保留公共 API，内部逐步换 Lisp 协议」改为「保留公共 API 与
  wire 契约；内部对象化只到六个切片到达的位置，**不再做跨系统迁移**」。
- 当前为 **66 KEEP / 103 PORTED / 0 RETIRE**，169 个生产系统；
  `check-lisp-ification-buckets.py --loc` 实测 165,742 行（不含测试）。
  新增的 KEEP 系统是 `settings.config`（`defconfig` 从 settings 下沉后的叶系统，见 §10.3）。

### 10.2 不再追的指标

下表是 2026-11-16 的快照；当前值用 [`tools/stats.py`](../tools/stats.py) 打印
（2026-12-01：169 系统 / 167,126 行 / `getf` 6,758 / 单文件 >800 行 19 个）。
以下数字保留为历史基线，不再作为工作目标：

| 指标 | 当前值 | 口径 |
| --- | --- | --- |
| `getf` | 6,747 | 2026-11-16 实测；约九成是 wire codec / 插件协议 |
| plist 字面量 | 2,587 | 2026-11-16 实测；2026-11-07 表为 2,642 |
| `Port of` 文件头 | 580 / 821（约 71%） | 生产 `.lisp`，去 tests/docs |
| 单文件 >800 行 | 19 个（2026-12-01 实测；此处原记的 3 个已失准） | 生产源码，`tools/stats.py` |
| 生产 restart | 6 条（5 工具 + `skip-plugin`） | 按 clause 计；`handler-bind` 2 处（tools + eikonal） |
| 测试 | 167 套件 / 26,097 checks | 历史基线；2026-11-16 全量 166/167（`terminal-bash` PTY 启动超时，单项重跑 984/984） |

LP1 §3 的 `restart ≥10`、`Port of <50%`、单文件 `≤800` 三个出口不再追；它们建立在
「继续全局迁移」的前提上，前提已撤销。理由：6.7k `getf` 里约九成是 durable wire
codec 或插件/waterfall 协议；继续机械替换要么破坏逐字节兼容，要么把 `getf` 藏进宏。
`Port of` 是来源标记，不是正确性指标；行数和 restart 数也不是越多/越少越好——没有
真实 handler 的 restart 是 shelf-ware。

### 10.3 三件局部事（2026-11-16 已完成）

不做全局运动；下面三件各按单系统切片做，现已收口，不设全局 deadline：

| 项 | 为什么留 | 判据 |
| --- | --- | --- |
| `defconfig` 下沉 | status §4.1 的依赖方向问题：leaf 服务想用配置视图就得拉整个 `settings` | 新系统只依赖 `schemastery` + `util.json`；leaf 的 `.asd` 不再依赖 `settings`；config 边界守卫绿 |
| error 投影表 | status §4.3 的两类例外是协议决策，不是漏迁移 | 每个家族根保持、具体条件有 `code` 或显式 `:no-outcome`；没有第三套错误形状 |
| 真实恢复策略 | 已有 `retry-tool-call` 的生产 handler + 自动 `:retryable` 策略，eikonal 侧有 `retry-approval` handler；补表钉住，不再加 restart | [`recovery-policies.md`](recovery-policies.md)；`core.tools` 套件；`check-restarts.py` |

落点：`settings/config/src/defconfig.lisp`（宏）与 `settings/config/src/errors.lisp`
（条件）；错误投影表落 `docs/error-projection.md`；恢复策略
证据落 `docs/recovery-policies.md`，候选仍是 `session-log-corruption-error`
（`session/session-persistence-jsonl/src/errors.lisp:119`），但当前没有产品决策要求它自动恢复。

`defconfig` 已搬到 `settings.config`：宏与 `defconfig-error` 都只依赖
`schemastery` + `util.json`。`defconfig-error` 旧类未导出，也没有外部 `typep`
`settings-error` 依赖；`settings` 重新导出 `defconfig`，旧调用点不变。

三件的落地证据：`settings.config` 系统、`jobs-local` 改用生成的配置视图（`.asd`
不再依赖 `settings`）与 settings 265 checks；`check-error-projection.py` 与
`docs/error-projection.md`；`docs/recovery-policies.md` 与 `core.tools` 套件。

### 10.4 以后怎么改

- 谁改哪个模块，谁顺手把该模块 Lisp 化到边界；不做跨模块运动。
- 新增代码沿用四个 wire 出口；不为省一个 `defclass` 把 plist 当内部记录。
- 守卫保留，语义从「推动迁移」改为「防止回退」；每季度只公布一次指标，不再驱动排期。
  （2026-12-01 起守卫整体撤销，见 §11。）
- 如果某个模块因产品需求需要深度改，再单开切片，按该切片的判据收口。

## 11. 2026-12-01 门禁撤销

**决定**：删除全部静态门禁——14 个检查脚本、2 个清单/报告生成器、8 个预算与数据
文件，以及四桶分类。保留测试、生产编译零 warning、asd coverage 与伞表检查。

**理由**：这些棘轮是六片迁移的推进工具。11-16 决定停止 Lisp 化之后，它们的判据
（只降不升、目录级预算）已经与正常功能增长对立；实际运行记录也说明了问题：

- 两个预算文件自 11-07 未再改动，红了三周没人发现；
- 超预算全部是 +1～+3 的噪声，没有一条指向缺陷；
- 11-16 的文档仍写着「守卫全绿」——**假绿比没有门禁更贵**，它把「已验证」写进了文档。

**保留**：
- `tools/check-asd-coverage.py`：源文件没被任何 system 收编就静默不编译，无预算、毫秒级；
- `tools/check-warnings.lisp` 的生产 `WARNING` = 0：抓 undefined function / unbound
  variable 这类真错；
- 全部 `/tests` 套件与 `tools/run-tests.lisp`；
- `tools/generate-umbrellas.py --check`；
- `tools/stats.py`：打印系统数 / 行数 / `getf` / 大文件，只报告不判定；
- `tools/export-capabilities.lisp` 与 `docs/capabilities.sexp`：手动导出，不再是门禁。

**文档**：迁移期的切片计划与决策记录原样保留，作为历史；其中「判据 / 守卫 / 怎么复跑」
的描述不再执行。

**下一步**：协议对象化、框架探针、条件恢复与 REPL 可调试性见
[`deepening-roadmap.md`](deepening-roadmap.md)（planned，2026-12-01）。
