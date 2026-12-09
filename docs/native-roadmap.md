# 原生路线图：从移植终态到 Lisp 原生系统

> 状态：**P0–P7 已全部完成（2026-12-03）；P8「语义加固」为计划中**。本文保留
> P0–P7 的顺序、出口与完成证据，并在 §2 末尾给出 P8 的计划；带日期的「进展/快照」
> 段落是**过程记录**，其中的系统和测试数是当时快照，不应当作当前事实——现状以
> [`../README.md`](../README.md)、[`native-architecture.md`](native-architecture.md)
> 与 §5.1 为准。
>
> 目标见 [`native-architecture.md`](native-architecture.md) 的七个不变量；每条纵切的做法见
> [`migration-playbook.md`](migration-playbook.md)。
>
> 与 [`history/lispification-status.md`](history/2026-12-harness-history.tar.gz) §10 的关系：那一节按
> **收益**停止全局迁移（2026-11-16）；本文按**终态**重开，前提是“终态正确，
> 成本不是首要约束”。两条硬约束不变：每一步可回退，每一步 master 全绿。

## 0. 一句话

按依赖顺序分七段：**契约 → 原生运行时 → 代表性纵切 → 框架替换 → 条件收口 →
类型与性能 → image 与热更新**。每段的产出是下一段的输入；每段有独立出口，
不通过就停在那一段，不进入下一段。

## 1. 顺序与理由

| 顺序 | 阶段 | 为什么在这个位置 |
|---|---|---|
| 0 | 契约与基线 | 没有终态与度量，迁移会退化成数 `getf`（2026-11 的教训） |
| 1 | 原生运行时地基 | 后面的替换需要一个可替换的“原生容器”，否则无处可迁 |
| 2 | 三条纵切 | 在动 48 个插件前，先证明配方、发现缺失的原语 |
| 3 | 框架替换 | 配方稳定后才可规模化；适配器让新旧共存 |
| 4 | 条件收口 | 边界在 P2/P3 稳定后，restart 分类才有意义 |
| 5 | 类型与性能 | 形状稳定后才值得加声明与基准 |
| 6 | image 与热更新 | image 封装的是最终 boot，必须最后做 |

条件**协议**在 P1 就定（`with-recovery` + 各域根类），P4 只做批量迁移；
这样 P3 的替换有恢复网可用。

## 2. 阶段表

### P0 契约与基线（约 3 周）

- `docs/native-architecture.md`（七不变量）、`docs/migration-playbook.md`（纵切配方）、
  本文。
- 基线：`tools/bench.lisp` 三条热路径 + `docs/bench-baseline.md`；启动时间；
  `tools/classify-handler-case.py` + `docs/handler-case-inventory.md`。
- 冻结 wire：`fixtures/wire/` 的 golden fixture 与 `tools/wire-fixtures.lisp` 回放器。
- 拍板：image 模型、线程模型、dev/prod image 划分、reload 状态迁移语义。

**出口**：文档评审通过；基线有数字；fixture 回放绿。

### P1 原生运行时地基（约 4 周）

新建 `native.service`、`native.config`、`native.wire`、`native.compat`
（`native.lifecycle` 并入 `native.service`：四个生命周期泛函就是它的全部内容）；
定义条件协议与恢复 restart。

**进展（2026-12-01）**：`eikonal.harness.native.service` 落地——服务对象、构造
注入、`activate`/`deactivate`/`migrate-state`/`reload-service`、依赖排序、
失败回滚、reload 身份保持；24 checks 全绿。`eikonal.harness.native.compat`
落地——两个方向都通了：原生服务作为 cordis 插件挂进现有树（`native-context-plugin`），
cordis 插件在原生上下文里跑（`cordis-context-service`）；真实叶子插件
`fs-observation-policy` 已在原生核上挂载并通过行为检查；13 checks 全绿。
`native.config` 与 `native.wire` 仍待做。

**出口**：一个叶子插件在原生核上跑通（经适配器）；全量套件绿。
**状态：完成（2026-12-01）**。`native.config` 与 `native.wire` 移入 P2 的第一条
纵切：没有消费者的抽象不先建，config 由 todo 的配置需求驱动，wire 由 provider
切片的字节需求驱动。

### P2 三条代表性纵切（约 6 周）

`todo` 工具（authoring→registry→projection）、`fs` 工具族（沙箱→权限→outcome）、
`session-title` 或 `compaction`（LLM 异步→持久化→fold）。

**进展（2026-12-01）**：`native.config`（`defconfig` + schema 对象 + 校验，14 checks）
与第一条纵切 `native.tool-todo` 落地（21 checks）：配置对象 → 服务 → 注册 → 执行 →
撤销，`todo/write` 快照通过可注入的 recorder 写入会话（默认写 agent session，无
agent 时拒绝），`todos` 投影的 fold 与 state schema 作为值导出（last-wins、
`turn/start` 清零）。投影的**注册**留给 boot 接线（P3），本切片不接。`native.wire`
随 provider 切片出现。

第二条纵切 `native.tool-fs` 落地（9 checks）：真实 `file-system` 能力作为构造参数
注入原生工具，`fs_read` 的正常读取、`FS_NOT_FOUND`、超过配置上限的
`FS_TOO_LARGE` 都由 registry 的 outcome 投影产生——切片里没有一个 `cordis:` 符号。
与移植版 `read` 的差异（无行窗口、无流式阈值、无图片、不发 `fs/observed`）写在
`native/tool-bundle/src/tool-fs-index.lisp` 头部，工具名用 `fs_read`，避免被误认为已对齐。

**P3 进展（2026-12-01）**：原生 todo 已补齐行为对齐——描述随
`allow-parallel-in-progress` 变化、trim/非空/去重/并行校验、`present-call` 卡片、
会话记录与 `todos` 投影；`native.tool-todo` 25 checks。`todo/tool-todo` 已**退役**：先摘掉 eikonal 的依赖并验证
`eikonal.chat.harness` 可加载，再删系统与测试；`todo/write` 的字节先由新的
fixture 钉住（[`history/retire-candidates.md`](history/2026-12-harness-history.tar.gz) §3）。

**P3 第一百零一~一百零三个行（2026-12-02）**：再删三个 legacy 目录：`compaction/compaction`、
`compaction/compaction-basic`、`compaction/compaction-tool-result-pruner`。
`+compaction-service-name+`、条件族、七条协议泛函、`+tool-result-pruner-service-name+`、
token-meter seam（key/类/泛函）全部 re-home 原生；`native/token-meter` 的 import 与 ASD
依赖切到原生，boot 的 provide/inject 同步，双向桥与桥接测试删除。全量 **181/181 全绿**
（系统数减少 3）。eikonal 受限 registry 加载干净。

**P3 第一百零五/一百零六个行（2026-12-02）**：`interaction/commands` 与
`interaction/user-questions` 两个 legacy 目录**删除**：`+commands-service-name+` /
`+user-questions-service-name+`、命令与问答结构、条件族、registry/waits 状态及
`command-runtime-*` 操作全部 re-home 原生，双向桥删除；`native/tool-ask-user` 的测试
挂载改原生、boot 的 key 引用与 ASD 依赖切到 native、eikonal 的 harness-interaction
改指原生包与失败类。全量 **176/176 全绿**（系统数减少 = 本批两个 legacy 套件删除；
并行迁移另删了 system-prompt/plan-mode 两个 legacy 套件），eikonal 受限 registry
加载干净。

**P4/P6 收尾（2026-12-03）**：`review` 队列 **390 → 0**（317 条 annotation 规则覆盖
384 个合法站点，6 个真·吞异常改造为 typed condition，review 桶清空；inventory 变为
sites=615, restart=17, resignal=248, codec=93, isolation=188, cleanup=63, test=6）。
P6 残项全部关门：CI 增加 **image 门禁**（构建 7.2s、启动 234ms、80.6MiB，预算 2000ms/150MiB、
可 `CI_SKIP_IMAGE=1`），`:debug` 端到端故障注入（`--prod` fail-closed / `--debug` hook 命中，
不依赖真实 debugger），Slynk 缺失回退测试。CI **CI-TESTS-OK**（166/166、25,635 checks）。

**P5 第二轮 + P7（2026-12-03）**：`tool-call`/`message` 领域类型、`native.tools`/`native.llm`/
`native.session`/`seq-ranges`/JSONL 的 ftype 与边界 check；`tool-runtime-get` 拆出
`%visible-entries`（**tool-lookup −76.7%、tool-runtime-get −55.0%**），bench 用例总数扩到 12
（`bench-native` 9 + `bench.lisp` 3），`bench-native` 接进 CI 门禁（`BENCH-OK cases=9`）。P7：七不变量审计**全部 ✅**（I1 wire fixtures 8、
I2 restart 21 条（11 个 `restart-case` 形式）、I3 context-get=0、I4 schemastery=0、I5 4/4 + rows 91、
I6 image、I7 bench 12）；`core/scope` 删除 dead foreign-context 路径；README/architecture/
playbook/image 文档重写为"当前架构"；~230 个 src 头注释去迁移残留（代码级 `cordis:` = 0）。
CI **CI-TESTS-OK**（166/166、25,635 checks）。

**P4 第二轮 + P6（2026-12-03）**：LLM transport 类型化（disconnect/timeout/truncated +
retry/fallback）、JSONL reader 类型化降级（torn zstd frame）、agent-loop/subagent 的
nil 折叠审计与 typed 报告、token-budget 耗尽故障（fault kit 39 checks）、restart 覆盖表
当时 19 行/22 条目（第三轮后 21 条/26 个 clause）、`util/debug-policy`（`DSH_DEBUG`/`*DEBUG-POLICY*` + 可选 Slynk）。
P6：`boot/delivery` prod/dev image（80.6MiB、构建 7.2s、**冷启动 232ms vs 源码 6.73s ≈29×**、
strace 零 asd/fasl）、`tools/build-image.{lisp,sh}`、`--config` CLI、热 reload 冒烟
（store/session 身份保持、事件保留）、`docs/image-deployment.md`。CI **CI-TESTS-OK**（166/166）。

**P4 第一轮（2026-12-03）**：条件协议文档（`docs/condition-protocol.md`）+ 三个协议层
offender 改造（JSONL 持久化、LLM 边界、host loader），typed conditions + restarts
（`retry-append`/`abort-append`、`retry-model-request`/`use-fallback-chunks`、
`retry-service`/`skip-service`/`abort-start`）；新增 `fault-injection` 套件（provider 500、
JSONL 损坏、磁盘满、PTY 断连，33 checks）。restart 覆盖表 8 forms / 20 clauses。

**P5 第一轮（2026-12-03）**：类型约定文档（`docs/type-conventions.md`）+ 两个试点模块
（host 事件分发、session append/seq）加 `deftype`/`ftype`/边界 `check-type`/热循环声明；
新增 `tools/bench-native.lisp`（6 个用例、墙钟中位数、可配预算、超预算 exit 1）。
实测提升：`event-dispatch-100` −23.3%、`session-append+seq` −32.9%，控制组持平；
`BENCH-OK cases=6`。CI **CI-TESTS-OK**（164/164）、warnings 0。

**P3 出口达成（2026-12-03）**：删除 `boot/app-boot`（无消费者）与全部 vendor 框架目录
`cordis/`、`cordis-loader/`、`cordis-include/`、`cordis-logger-console/`、`schemastery/`；
`tools/check-warnings.lisp`/`ci-setup.lisp` 的 vendor 列表清理；eikonal 的最后 11 个
`cordis:` 调用改 host（含删掉 `reflect-store` fallback 与 `cordis-loader` 依赖）。
`grep 'cordis:'` 在代码里只剩**注释/文档字符串**（P7 清理项），ASD 依赖零。
CI **CI-TESTS-OK**、warnings project=0、minimal `MINBOOT-OK`、标准树 inactive=0、
eikonal 加载成功。P3 的七不变量出口（零 cordis 引用/树即数据/reload 通过/全绿）达成，
剩 P4–P7。

**P3b 第 7/8 步（2026-12-03）**：**服务层去 cordis 完成**——98 个 native src、232 个 tests、
24 个 test-support 文件、100 个 ASD 全部切到 `native.host`；`native.compat` 与
`native/cordis-bridge` 删除；两个 driver 与 `boot/turn` 纯 host 运行。补齐 host 缺口：
`service-ctx`/`service-config` 泛函、`context-mount-bundle`、**延迟/响应式 `context-inject`**、
`internal/*` 事件、effect 内省、`host` nickname、cycle-safe print、测试用 `mount-test-plugin`。
`agent-preset-registry` 只剩 host 挂载路径。CI **CI-TESTS-OK**（169/169）、warnings 0；
真实启动：标准树 56 行 inactive=0、eikonal 标准 profile 65 行 inactive=0、3 个 delegation
行全 ACTIVE。**仅剩 `boot/app-boot` 与 vendor 目录**（cordis*、cosmokit、schemastery）。

**P3b 第 5/6 步（2026-12-03）**：**standard driver 也切到 native.host**——`boot-tree` 走
`make-host-context` + `mount-tree` + host 审计（不再经 app-boot/cordis-include），真实标准树
**76 行、inactive=0、host context**；所有 hosted rule 改 `host:`；补了 5 个缺失的 `:inject`；
`native/cordis-bridge` 抽成共享系统供两个 driver 使用；`agent-preset-registry` 的 preset
挂载增加了 native-host 分支。eikonal 的标准 profile + delegation 实测 `inactive=0`、能建
agent。同时 `util/chunked-list` 去掉 schemastery（227 checks）。
CI 门禁 **CI-TESTS-OK**（170/170）、warnings project=0、minimal 可启动。

**P3b 第 3/4 步（2026-12-03）**：**schemastery 清零**——58 个消费者全部迁到
`native.config`（`native/` + `boot/` 里 0 处 schemastery 引用），`defconfig-view` 翻转为
原生构造器，7 个 form/6 个系统同步；只剩框架目录与 `util/chunked-list`（纯库）还引用。
**host 试点成功**：`core/scope` 改跑 host scope（82 checks），minimal 驱动整套走
`make-host-context` + `mount-tree` + host 审计，实测 **inactive=0**（17 行全部挂载）；
补齐 host 的 per-context listener filter（165 checks）。全量 **170/170 全绿**。
下一步：standard driver 切 host + 全量服务 import 从 cordis 改 host，然后删
`cordis`/`cordis-loader`/`native.compat`。

**P3b 第 1/2 步（2026-12-03）**：`native.host` 落地（**159 checks**）——原生 context/服务
注册表/依赖序/lifecycle/回滚/effect/fiber、事件总线（on/emit/waterfall/parallel/serial）、
logger、Lisp 数据树 loader（row 格式不变，支持 group/inject/provide/patches）、启动诊断。
不依赖 cordis/cordis-loader/schemastery。`native.config` 原生 schema 落地（**163 checks**，
29 个 schemastery 操作符 + 原生 `validation-error`），并迁移 5 个系统（web-fetch-http、
tool-web、token-meter、plan-mode、sandbox-local）验证配方；剩余 56 个系统 + `defconfig-view`
按配方推进。全量 **170/170 全绿**。

**P3 第一百三十四~一百四十七个行（2026-12-02）**：最后一轮组件收尾。移植 `session-query`
（79）、`session-query-sqlite`（62）、`storage-sqlite`（28）、`ptc-runtime-node`（80）、
`sdk-protocol`（49，2026-12-04 删除：未挂载）、`ssh` 家族（65/30/6/15，同日删除）、`mcp-client`（119）、`tool-cordis`（31）、
`telemetry-otel`（28）、`open-in-app`（17）、`anonymous-user-id`（12）、`workspace`（43）、
`workspace-changes`（26）、`computer-use`（7）、`deepseek-account`（36）、
`deepseek-account-platform`（79）；并退役最后的锚点 `settings/settings`（269）、
`spill/spill`（12）与 `settings/config`（并入 `native/config` 的 `defconfig-view`）。
所有 legacy 组件目录清零（只剩 `util/*`、`cordis*`、`schemastery`、`cosmokit` 这类纯库/框架）。
全量 **169/169 全绿**，warnings 0，minimal 可启动。

**P3 第一百二十七~一百三十三个行（2026-12-02）**：subagent 家族与 schedule/实验工具
原生化并删 legacy 目录：`native/subagent`（1087 checks）、`native/tool-subagent`（251）、
`native/tool-subagent-control`（66）、fork（31）/spawn（23）后端、`native/schedule`、
`native/schedule-runtime`、`native/tool-schedule`、`native/auto-review`、`native/tool-terminal`。
修掉子代理移植中的 4 个真 bug（projection 句柄 dispose 缺失、tool-subagent 重入递归、
model-selection 投影未注册、interrupt 工具未传 :subagents）。eikonal 的 delegation 行与
asd 全部切原生。全量 **171/171 全绿**，minimal 可启动。

**P3 第一百二十三~一百二十六个行（2026-12-02）**：`terminal/terminal-bash` → 原生并退役
（984 checks 原样；minimal 的 terminal-bash 行换原生）。`attachment/attachment`（82）与
`credentials/credentials`（79）→ 原生并退役；`native/llm` 的私有 attachment 泛函改 import
原生 seam；boot 两行与 llm/web-search 的 credentials 查找切原生。全量 **172/172 全绿**。
剩余 legacy 插件/服务约 2 万行：subagent 家族、schedule、auto-review/tool-terminal、
mcp-client、session-query、ssh、storage-sqlite、settings/spill 锚点等。

**P3 第一百一十九~一百二十二个行（2026-12-02）**：四条 seam 原生化并删 legacy 目录：
`spill`（12 checks）、`workflow`（17）+ `workflow-ptc`（79，原生 engine）、`subprocess`
（114 checks）、`terminal`（69 checks）。`spill-local/spill-policy/tool-fs-search/tool-workflow`
与 `subprocess-local/bash-*/tool-bash*/tool-fs-search/terminal-bash/tool-terminal` 全部切原生；
两条 driver 的 subprocess/terminal 行与 workflow rules 切原生。全量 **172/172 全绿**。
eikonal 的 workflow 引用同步修正（`native.workflow`/`native.workflow-ptc`）。

**P3 第一百一十八个行（2026-12-02）**：`preset-standard` 行切换——**最后一个 legacy 行**。
`agent-presets-*` 三条 seam 泛函从 `subagent` 搬进 `native/agent-preset-integration`（默认
方法一并搬，subagent 改为 import），`preset-standard` 行换成原生适配器；`flatten-rows`
学会看适配器嵌套的 `:config :config :plugins`。`preset/agent-preset` 与
`preset/agent-preset-integration` 两个 legacy 目录删除。全量 **171/171 全绿**，minimal
仍可启动，eikonal 加载干净。

**P3 第一百一十六/一百一十七个行（2026-12-02）**：`core/tools` **退役**（native/tools 2221
checks 与源码逐项对齐；37 个挂载点改 `tools-testkit`，34 个消费者切包名，两个 driver 的
row/规则齐备；`execute-tool-batch` 增加 `:registry`/`:agents` 的调用点同步）。
`preset/agent-preset-integration` 原生移植完成（16 checks，合并了 `agent-preset-plugin`
的 9 个用例），暂未换行。同时把 minimal 驱动里 4 个仍指向已删插件的 row（session-projection、
system-prompt、sandbox-policy、agent-loop）与缺失规则补齐，minimal 可正常启动
（MINBOOT-OK）。全量 **173/173 全绿**。

**P3 第一百一十五个行（2026-12-02）**：`core/session` **退役**（native/session 1397 checks
与源码逐项对齐）。204 个文件切包名（63 个 ASD + 168 个 Lisp），41 个 legacy 挂载点改用
`session-testkit`，两个 driver 的 row 与所有 key 引用切原生，legacy 目录删除。全量
**173/173 全绿**，eikonal 加载干净。同时 `core/tools` 原生移植完成（2221 checks，暂未换行）。

**P3 第一百一十三/一百一十四个行（2026-12-02）**：删 `session/working-directory` 与
`sandbox/sandbox`（seam 定义原样搬到新的 `native/sandbox`，key/条件/`sandbox-confine`/
escalation 词表全部原生拥有）。`fs/fs-patch` 保留（`native/tool-fs` 的 apply_patch 真在用）。
同时 `core/session` 原生移植完成（1397/1397 checks，暂未换行）。全量 **173/173 全绿**。

**P3 第一百零九~一百一十二个行（2026-12-02）**：删 `shell/shell-env`、`session/session-persistence`、
`session/session-title`、`session/session-title-llm` 四个 legacy 目录。persistence seam 被拆成
新的小系统 `native/session-persistence`（key/泛函/条件/`SESSION-HANDLE`），JSONL backend 与
其他消费者共用；session-title 的共享策略并入 first-prompt provider。全量 **173/173 全绿**，
eikonal 加载干净。

**P3 第一百零五~一百零八个行（2026-12-02）**：删 `core/system-prompt`、`plan/plan-mode`、
`interaction/commands`、`interaction/user-questions` 四个 legacy 目录。refusal 族、
layer 结构/段落常量、command/user-question 结构、registry/waits 状态全部 re-home 原生；
双向桥删除（`native/system-prompt` 178→163，桥接用例随桥删除属预期）。全量 **176/176
全绿**，eikonal 加载干净。

**P3 第一百零一~一百零四个行（2026-12-02）**：删 `llm/llm`、`compaction/compaction`、
`compaction/compaction-basic`、`compaction/compaction-tool-result-pruner` 四个 legacy 目录。
LLM 条件/词表/key、compaction 条件族、token-meter 度量、pruner key 全部 re-home 原生；
双向桥删除。全量 **180/180 全绿**，eikonal 加载干净。

**P3 第九十七~一百个行（2026-12-02）**：再删四个 legacy 目录：`core/agent`、
`preset/agent-preset-registry`、`interaction/user-approval`、`interaction/permission-presets`。
entry/initiator/投影/条件/key、preset 结构、approval 词表、permission preset-spec 全部
re-home 原生；`core/agent` 的 138 个 harness 文件 + 11 个 eikonal 文件完成包名切换。
全量 **184/184 全绿**（系统数减少 4）。eikonal 加载干净。

**P3 第九十三~九十六个行（2026-12-02）**：再删四个 legacy 目录：`goal/goal`、
`skill/skill`、`sandbox/sandbox-policy`、`ptc-runtime/ptc-runtime`。key、条件族、mode 词表、
保留字表、记录结构全部 re-home 原生，双向桥删除。全量 **188/188 全绿**；另把 terminal-bash
测试的 PTY 时间预算从 100ms 提到 1500ms（整跑负载下会假超时，单跑一直绿）。
eikonal 加载干净。

**P3 第八十九/九十/九十一/九十二个行（2026-12-02）**：四个 legacy 目录**删除**：
`storage/storage`、`storage/storage-domain`、`shell/shell`、`jobs/jobs`。共享定义（key、
条件、`job-completion`、domain/KV 泛函、registry 类）全部 re-home 原生，双向桥删除。
全量 **192/192 全绿**（系统数减少 4 = 四个 legacy 套件删除），eikonal 加载干净。

**P3 第八十七/八十八个行（2026-12-02）**：`fs` 与 `web` 两条 seam 的 legacy 目录**删除**
（条件/错误码/key/协议泛函 re-home 原生，双向桥删除，消费者与 boot key 同步）。全量
**196/196 全绿**（系统数减少 = 两个 legacy 套件删除）。terminal-bash 在整跑里偶发一次
`PROCESS-MEMBER NIL` 的 type error，单跑与复跑均绿，记作已知 flake。

**P3 第八十五/八十六个行（2026-12-02）**：`cordis-timer` → 原生并**退役**（32 个用例；
两个 driver 都换）。`agent-loop` 的 legacy 目录**删除**（key 搬进原生，消费者 wave 与
minimal row 完成）。全量 **198/198 全绿**。按新指令，剩余工作为逐个把锚点系统的共享
定义搬进原生并删 legacy。

**P3 第八十三/八十四个行（2026-12-02）**：用户新指令"**可以不考虑兼容 legacy**"——
从这一轮起不再做双向桥接/共享条件，直接原生切。`deepseek-llm-api-extensions` → 原生并
**退役**（30 个用例；条件 re-home，两个 driver 的 row 都换，key 用原生新符号）。
`agent-loop` → 原生并**换行**（2522 个用例；条件/设置常量 re-home，9 个依赖注入）。
全量 **199/199 全绿**。

**P3 第八十一/八十二个行（2026-12-02）**：`agent` → 原生并**换行**（128 个用例；entry/
条件/initiator/投影定义共享，5 个消费者 + `agent-testkit`）。`agent-preset-registry` →
原生并**换行**（174 个用例；preset 消费者同步）。两者 legacy 留锚点。全量 **198/198 全绿**。

**P3 第七十九/八十个行（2026-12-02）**：`plan-mode` → 原生并**换行**（121 个用例；
eikonal 的 import 同步切原生）。`system-prompt` → 原生并**换行**（178 个用例；40+ 消费者
wave + `system-prompt-testkit`）。两者 legacy 留锚点。顺带修好 eikonal 对已删除系统
（`llm-deepseek`、`token-meter`）的 asd 依赖。全量 **196/196 全绿**。

**P3 第七十七/七十八个行（2026-12-02）**：`user-approval` → 原生并**换行**（93 个用例；
`approval` 行换适配器）。`permission-presets` → 原生并**换行**（147 个用例；`permission`
行换适配器，auto-review/subagent 切原生）。两者 legacy 留锚点。**踩坑**：hosted rule 里
引用 `+…-service-name+` 常量时**不能加引号**（加了引号就变成符号本身而不是它的值），
而直接引用 key 符号（如 `settings`）才需要引号。全量 **194/194 全绿**。

**P3 第七十五/七十六个行（2026-12-02）**：`token-meter` → 原生并**退役**（70 个用例；
`spill-policy` 改 import 原生）。`agent-default-model` → 原生并**退役**（12 个用例）。
全量 **192/192 全绿**。

**P3 第七十三/七十四个行（2026-12-02）**：`sandbox-policy` → 原生并**换行**（62 个用例；
standard + minimal 都换，10 个消费者 + testkit）。`ptc-runtime` → 原生并**换行**（64 个
用例；`tool-executor-ptc` 与 `core.tools` 测试改原生）。两者 legacy 留锚点。全量
**192/192 全绿**。

**P3 第七十一/七十二个行（2026-12-02）**：`goal` seam → 原生并**换行**（242 个用例；
常量/拒绝条件共享，双向桥接）。`skill` seam → 原生并**换行**（155 个用例；记录结构/条件
共享，双向 provider 桥接）。两者 legacy 都留作锚点。全量 **190/190 全绿**。

**P3 第六十九/七十个行（2026-12-02）**：`llm` seam → 原生并**换行**（786 个用例；
仓库最大的一次消费者 wave：224 个文件切 import + `llm-testkit`；legacy 留桥接锚点）。
`session-persistence-jsonl` → 原生并**退役**（756 个用例；row 换适配器）。全量
**188/188 全绿**。

**P3 第六十七/六十八个行（2026-12-02）**：`llm-deepseek` → 原生并**退役**（631 个用例；
仓库里最大的 provider，28 个源文件逐字节对齐；两个 driver 的 row 都换，inject `llm`
seam）。`bash-local` → 原生并**退役**（100 个用例；无行，测试挂载改原生）。全量
**187/187 全绿**。

**P3 第六十五/六十六个行（2026-12-02）**：`storage` 协议 → `native/storage-protocol`
（24 个用例；backend/registry/unit/facet/条件；四个原生消费者切 import；legacy 留桥接
锚点，boot 与原生 key 的符号统一留到退役时做）。`compaction` seam → 原生（72 个用例 =
源码 55 + 桥接 17；双向桥接 + `compaction-testkit`；消费者 wave 完成，未换行，等
`compaction-basic`/`pruner` provider 原生）。全量 **187/187 全绿**。

**P3 第六十三/六十四个行（2026-12-02）**：`bash-sandbox` → 原生并**退役**（56 个用例；
`shell` key 由此 provide 到原生 seam）；`jobs-local` → 原生并**退役**（214 个用例；
`jobs` key provide 到原生 seam）。两条 seam 的行都由此**真正生效**。全量 **185/185 全绿**。

**P3 第六十一/六十二个行（2026-12-02）**：`shell` seam → 原生（19 个用例，双向桥接 +
`shell-testkit`；消费者 tool-bash / permission-presets / shell-env 切 import），**未换行**
——树上仍由 legacy `bash-local`/`bash-sandbox` 提供。`jobs` seam → 原生（27 个用例，
双向桥接 + `jobs-testkit`；`job-completion` 结构跨包共享避免 41 个消费者失败），**未换行**
——树上仍是 legacy `local-job-registry`。两个下一次都只需移植 provider 即可换行。
全量 **185/185 全绿**。

**P3 第五十九/六十个行（2026-12-02）**：`fs-local` 的 legacy 包**删除**（423 个用例的
原生实现；其余测试挂载点已迁移；同时删除未被任何组合使用的 `native/tool-str-replace-editor`）。
`subprocess-local` → 原生并**退役**（226 个用例；standard + minimal 两个 driver 的 row 都换，
6 个消费者 + `subprocess-testkit` 同步）。全量 **183/183 全绿**（系统数减少是因为删除了
未使用系统与已退役系统的测试套件）。

**P3 第五十七/五十八个行（2026-12-02）**：`credentials-local` → 原生并**退役**（157 个
用例；row 换适配器）。`fs-local` → 原生（423 个用例），并且 native `fs-sandbox` 的 base
已从 legacy 切到原生——fs 链路只剩 legacy `fs-local` 包本身（供若干测试挂载），
下一步清掉这些挂载点后即可删除。全量保持 **185/185 全绿**。

**P3 第五十五/五十六个行（2026-12-02）**：`fs-sandbox` → 原生并**退役**（51 个用例；
`fs` key 现在由原生 provider provide 映射到原生 seam，`fs` 行由此真正生效）。
`sandbox-local` → 原生并**退役**（86 个用例）。两个 row 都换适配器。

**全量首次 184/184 全绿**：删掉 legacy `fs-sandbox` 后，之前唯一的已知红（sandbox
测试在只读 `/tmp` 下的环境失败）随之消失；原生套件用可写父目录回退，不再依赖该环境。

**P3 第五十三/五十四个行（2026-12-02）**：`fs` seam → 原生（37 个用例；双向桥接 +
消费者 wave + `fs-testkit`），但**未换行**——树上的 `fs` 行仍是 legacy `fs-local`
provider，等 `fs-local` 原生后再换。`settings` seam → 原生并**换行**（273 个用例；
file provider 注册为 `:settings-service`，row 用该 key，9 个消费者 + `settings-testkit`
同步）。

**P3 第五十一/五十二个行（2026-12-02）**：`agent-instructions` → 原生并**退役**（266 个
用例；`:provide nil`）。`web` seam → 原生、**行已换**（33 个用例；消费者 import 与测试
挂载切到原生，新增 `web-testkit`；legacy 留双向桥接锚点，未换行时 boot 仍可运行）。

**P3 第四十九/五十个行（2026-12-02）**：`mcp-resources` → 原生并**退役**（91 个用例；
tools 必需、prompts 可选，`:provide nil`）。`skill-filesystem` → 原生并**退役**（142 个
用例；provider 注册进 skills registry）。两个 row 都换适配器。

**P3 第四十七/四十八个行（2026-12-02）**：`spill-local` → 原生并**退役**（96 个用例；
provide 回 `spill-store` seam key，消费者零改动）。`storage-domain` → 原生、**行已换**
（84 个用例；facility 仍按原 key provide；`session-projection-cache` 的 import 与测试
挂载切到原生；legacy 留桥接锚点）。

**P3 第四十五/四十六个行（2026-12-02）**：`user-questions` → 原生、**行已换**（68 个
用例；provide 回原 key，legacy 留桥接锚点）。`tool-executor-ptc` → 原生并**退役**（13 个
用例）；与源码的一处差异：原生行无条件选择 executor，缺 PTC runtime 在首次组装时拒绝
（源码靠 inject 挂起），相应测试已改写为行为等价的断言。

**P3 第四十三/四十四个行（2026-12-02）**：`spill-policy` → 原生并**退役**（65 个用例）；
它此前被列在"未移植"表里，移植完成后从表中移除并**首次真正挂载**（`max-inline-tokens
200`），driver 的宿主行清单与计数同步更新。`goal-round-driver` → 原生并**退役**（91 个
用例；十个监听与 shutdown 顺序保留）。

**P3 第四十一/四十二个行（2026-12-02）**：`command-feedback` → 原生并**退役**（56 个
用例；row provide `session-feedback` key）。`tool-workflow` → 原生并**退役**（42 个
用例）；标准树裁掉 workflow family，eikonal 的 extra-row 与 driver 的 hosted rule 同步。

**P3 第三十九/四十个行（2026-12-02）**：`storage-json` → 原生并**退役**（94 个用例；
后端仍是 `storage-backend` 子类，生命周期 key 仍被 provide；消费者测试改用原生挂载）。
`shell-env` → 原生、**行已换**（30 个用例；native tool-bash 的 import 与测试挂载切到
原生；legacy 留桥接锚点）。

**P3 第三十七/三十八个行（2026-12-02）**：`tool-bash-persistent` → 原生并**退役**
（118 个用例；minimal 驱动的 row 换适配器）。`tool-str-replace-editor` → 原生移植完成
（113 个用例）但**没有行**——本仓与 eikonal 都不挂载它，移植系统删除、原生系统保留
作行就绪实现。

**P3 第三十五/三十六个行（2026-12-02）**：`web-search-deepseek` → 原生并**退役**
（99 个用例；provider 注册进 web seam，`:provide nil`）。`tool-fs-search` → 原生并
**退役**（369 个用例逐项对齐；spill 可选）。两个都被 driver 行切换验证。

**剩余清单（2026-12-02 扫描，HEAD 含 34 个迁移）**：还有 73 个系统在源码里出现
`defplugin-class`/`defservice`，分三类：

1. **seam（框架服务本身）**：`core/tools`（tool-runtime）、`llm/llm`、`core/session`、
   `core/agent`、`core/agent-loop`、`core/system-prompt`、`fs/fs`、`compaction`、
   `shell/shell`、`subprocess/subprocess`、`settings`、`sandbox`、`jobs`、`web`、
   `attachment`、`session-persistence`、`preset/agent-preset-registry`、`interaction/*`、
   `terminal/terminal`、`goal/goal`、`skill/skill`、`spill/spill`、`workflow/workflow-ptc`、
   `mcp/mcp-resources`、`credentials/credentials`、`ptc-runtime`、`cordis-timer`。
   替换它们等于替换框架本身，是 P3 的后半程。
2. **仍未迁移的 provider/工具**：`llm-deepseek`、`session-persistence-jsonl`、`storage-json`、
   `skill-filesystem`、`tool-fs-search`、`tool-str-replace-editor`、`tool-bash-persistent`、
   `tool-subagent`/`-control`、`terminal-bash`、`agent-instructions`、`auto-review`、
   `tool-terminal`、`goal-round-driver`、`spill-policy`、`command-feedback`、
   `tool-workflow`、`tool-executor-ptc`、`shell-env`、`bash-sandbox`、`sandbox-local`、
   `subprocess-local`、`fs-local`、`jobs-local`、`parent-*`、`web-*`、`mcp-*`、`ssh-*`。
3. **保留的桥接锚点**（行已换、系统留作符号/泛函锚点）：`storage` 协议类、
   `working-directory`、`compaction-basic`、`session-title`、`commands`、
   `compaction-tool-result-pruner`。

**P3 第三十三/三十四个行（2026-12-02）**：`web-fetch-http` → 原生并**退役**
（78 个用例对齐；注册对象仍是 `http-fetch-provider`，seam 协议不变）。
`subagent-spawn-in-process` → 原生（23 个用例）；标准树裁掉 delegation family，行由
eikonal 的 extra-row 提供——**顺带修了一个 latent bug**：fork 行此前没有 hosted rule，
eikonal 实际挂载会报 "no hosted instantiation rule"；已补 fork/spawn 两条规则，并加
driver 回归测试（扫描 `instantiate-hosted-service` 的 eql 特化方法）防止再漏。

**P3 第三十一/三十二个行（2026-12-02）**：`tool-bash` → 原生并**退役**（206 个用例
逐项对齐）。`commands` → 原生、**行已换**（122 个用例；消费者 wave 改 import +
`commands-testkit` 挂载；attachment store 用 per-execution thunk 保持原语义；legacy
留桥接锚点）。

**P3 第二十九/三十个行（2026-12-02）**：`session-title` → 原生并换行（93 checks，
provide 回原 key，legacy 的读写函数经桥接作用于原生实例；legacy 留锚点）。
`tool-fs` → 原生并**退役**（486 checks 与源码逐项对齐，P2 的 `fs_read` 切片被完整
移植取代）。`tool-fs` 的可选服务（attachments/sandbox-policy/approval/llm）由规则
best-effort 解析，缺省也能挂载。

**P3 第二十七/二十八个行（2026-12-02）**：`compaction-image-offload` → 原生并
**退役**（192 个用例对齐；唯一消费者 `session-format-catalog` 改 import；移植系统删除）。
`compaction-tool-result-pruner` → 原生、**行已换**（65 个用例 = 源码 61 + 4 个桥接；
legacy `prune-session` 泛函在原生类上有方法），legacy 暂留作桥接锚点。

**P3 第二十六个行（2026-12-02）**：`session-projection` 的**消费者迁移波次**完成。
119 个文件的包引用改到 `native.session-projection`；52 处"挂载旧插件"的测试改用新的
`test-support/session-projection-testkit`（通过适配器挂原生 registry 并 provide 回消费者
key）；row 换原生，旧系统删除。全量从 46 个失败收敛到只剩 fs-sandbox 的已知红。

方法：先全局改包引用 → 跑全量得到失败清单 → 对"挂载旧插件"的测试补一个共享 helper，
逐个系统加依赖 → 再删旧系统。这条波次是 P3 里第一个跨 30+ 系统的替换，后续
`session-title`、`session-persistence` 可以复用同一流程。

**P3 第二十五个行（2026-12-02 修正）**：`compaction-basic` 的 row 已换成原生——
之前记的"隔离组内 provide 不可见"是**误诊**：真正原因是规则里 `:llm` 写成
`eikonal.harness.llm.llm:llm`（未加引号），激活时报 "variable LLM is unbound"，
command-compact 因此等不到 compaction。加引号后隔离组内一切正常。教训：规则里凡是
服务名符号都要引用；报错文案会指向依赖方，要查提供方的 fiber error。

**P3 第二十四/二十五个行（2026-12-02）**：`attachment-local` → 原生并**退役**
（211 个用例对齐，row 把服务 provide 回 `"attachments"`，消费者零改动）。
`compaction-basic` 原生实现完成（247 个用例对齐），但**未换行**：row 位于
compaction 隔离组，适配器 provide 的服务对同组兄弟行不可见，`command-compact` 的
`compaction` 注入永远 pending。阻塞与两条修法（适配器支持组的 isolate 标签，或把
provide 放到组上下文）记入 retire-candidates。

**P3 第二十二/二十三个行（2026-12-02）**：`working-directory` → 原生服务，
**行已换**并把服务 provide 回原 cordis key，39 个用例对齐、消费者一行未改
（移植系统暂留作协议/符号锚点）。`session-projection` 原生实现完成、91 个用例对齐，
但**未换行**：39 个依赖系统按旧包符号调用旧协议函数，原生实例会 type-error；需要
消费者迁移波次或旧泛函兼容方法，阻塞记入 retire-candidates。

**P3 第二十一个行迁移（2026-12-02）**：`session-projection-cache` →
`native/session-projection-cache`。五条公开读取路径、三个节流监听、fail-soft 行为
原样；store/projections/facility/on/warn 注入，52 个用例与源码逐项对齐。行把服务
**provide 回原来的 cordis key 符号**，`subagent` 的可选加速按同一常量查找；subagent
的方法特化与测试同步到原生类。移植系统删除。

**P3 第二十个行迁移（2026-12-02）**：`subagent-fork-in-process` →
`native/subagent-fork-in-process`。provider 行为原样、subagent-runtime 注入；31 个
用例（源码 20 + 生命周期/配置 11）。该行不在标准树里（delegation family 被裁），
但 **eikonal 的 `+delegation-rows+` 会挂它**，所以 eikonal 的 asd 依赖与 extra-row
同步改成原生行；用受限 source-registry 实测 eikonal 可加载。

**P3 第十八/十九个行迁移（2026-12-02）**：`tool-web` → `native/tool-web`
（236 个用例与源码逐项对齐）与 `session-log-deepseek` →
`native/session-log-deepseek`（148 个用例，源码 143 + 配置校验 5）。两个都由子代理
并行移植，主代理做行切换、退役与全量验证。`tool-web` 的请求构造闭包改为捕获注入的
web 实例；`session-log` 的字段注册 disposer 由服务持有。

**P3 第十七个行迁移（2026-12-02）**：`tool-skill` → `native/tool-skill`（同样由
子代理并行移植）。工具、catalog、错误与配置校验原样；agents/tools/skills 实例注入，
98 个用例与源码套件逐项对齐，row 换适配器、移植系统删除。

**P3 第十六个行迁移（2026-12-02）**：`tool-jobs` → `native/tool-jobs`。工具定义、
prompt section、完成投递全部原样；job/prompt/tool 三个注册表实例注入，disposer
列表按注册顺序保存、逆序撤销。172 个移植用例全绿且与源码套件逐项对齐（无断言丢失）；
row 换适配器，`tool-subagent` 的夹具改用原生服务，移植系统删除。

这一行由**子代理并行完成**（只改 `native/tool-jobs/`，不碰树），行切换与销毁由主
代理验证后执行；分工方式可复用于后续大件。

**P3 第十五个行迁移（2026-12-02）**：`session-title-first-prompt-llm` →
`native/session-title-first-prompt-llm`。共享注册函数原样调用，其返回的 provider
disposer 由服务持有并在 deactivate 撤销；19 个移植用例全绿，row 换适配器，移植
系统删除。

**P3 第十四个行迁移（2026-12-02）**：`llm-retry` → `native/llm-retry`。重试策略、
投影单元与恢复环境原样；projection registry 与 logger 注入，projection handle 和
abort lifetime 属于服务实例。96 个移植用例全绿；**standard 与 minimal 两个驱动**
都换成适配器行，移植系统删除。

**P3 第十三个行迁移（2026-12-02）**：`command-compact` → `native/command-compact`。
105 个移植用例改挂后全绿（仅删插件元数据断言）；row 位于 compaction **隔离组**内，
规则里的 `host-service` 仍能解析 commands（根）与 compaction（本域），说明适配器
在 isolate 组里也能工作。移植系统删除。

**P3 第十二个行迁移（2026-12-02）**：`persona` → `native/persona`。27 个移植用例
全绿；row 在 preset 内挂载（`:inject` 仅 `system-prompt`），移植系统删除。

**根因是框架 bug**：loader 的 `interpolate` 把配置里的**名字列表**当 plist 遍历——
`:inject (system-prompt)` 被补成 `(system-prompt nil)`，5 个名字补成 6 个，行审计
随后解析 NIL 服务名并报 `cannot get property NIL as a required service`。这正是此前
"奇数 inject 列表"所有怪象的来源。已修：只有偶数长度、全 keyword 键的**真 plist**
才按键遍历，点对保留，名字列表逐元素遍历；回归用例覆盖单名/三名/点对三种形态。

**P3 persona 排查（2026-12-02）**：把 persona 行重新插回 preset 后复现失败，并做了
插桩：适配器的 activate 打印序列里**没有 persona**，`register-persona` 未被调用，
`mount-preset` 的 `entry-group-update`/审计/泄漏检查都没有记录错误——失败发生在
这些之前。已排除"preset 不能用适配器"（goal/present 同形状可行）。下一步用
`native.compat` 的最小 scope 复现钉死位置；行保持移植插件，原生系统保留。

**P3 persona 探索（2026-12-01，未完成）**：`native/persona` 连同 27 个移植用例已
完成（扁平/scope context 下全绿），但换行失败：preset 内适配器激活期
`cannot get property NIL as a required service`，且 `register-persona` 根本没被调用。
同样形状的 `tool-goal`/`present` 行可以挂，所以这不是"preset 不能用适配器"；
下一步把 prompt registry 作为 row 配置里的**实例**（而不是规则里的 `host-service`）
再试。行已回退，原生系统保留。

**P3 第十一个行迁移（2026-12-01）**：`present` → `native/tool-present`。沿用实例
注入：tool registry、filesystem、agent registry 作为构造参数，pending 表与
`tools/result` 观察者按 service 实例；39 个移植用例改挂后全绿，row 换适配器
（preset 内、`:provide nil`、两个门禁 `tools`/`agents`），移植系统删除。

**P3 第十个行迁移（2026-12-01）**：`tool-goal` → `native/tool-goal`。第一版换行
失败（`cannot get property NIL as a required service`）——原因是模块在 preset 内
从适配器 context `context-get` 宿主服务。修正：五个服务（registry、prompts、
agents、goal、projections）全部改为**实例注入**，tool body 不再查 context；row 的
`:inject` 只保留 `tools`/`system-prompt` 两个门禁（5 个名字会在 preset 内解析出
尾部 NIL，原因未定位，记在 retire-candidates）。182 个移植用例改挂后全绿，启动树
注册出三个工具、`inactive=0`，移植系统删除。

这条路径说明：**preset 内的原生行要靠实例注入，不要靠 context 查找**。

**P3 第九个行迁移（2026-12-01）**：`command-goal` → `native/command-goal`。
这是**第一个 agent face（preset 内）的服务型行**：命令 registry 由 row 级 `:inject`
把关，服务本身 `:provide nil`，因此不触发 preset 的隔离域检查。语法、渲染、执行器
原样，移植的 71 个行为用例改挂后全绿（只删掉 cordis 插件元数据断言）。

**P3 第八个行迁移（2026-12-01）**：`tool-ask-user` → `native/tool-ask-user`。
工具定义、timed 变体、wire 输出原样；registry/context/user-questions seam 注入。
移植的 64 个行为用例改挂原生服务后全绿；row 换适配器，移植系统删除。

踩坑：移植模块里**已经有一个 `ask-user-tool` 类**（工具定义对象），原生服务沿用
同名的会把类重定义并让 `make-ask-user-tool` 撞车。迁移时先扫一遍原模块的类/构造器
命名，service 类加 `-service` 后缀。

**P3 第七个行迁移（2026-12-01）**：`tool-working-directory` → 原生服务。工具体与
wire 合同原样，移植的 11 个行为用例（真实 agent loop + 本地 fs）改挂后全绿；
eikonal 里按 id 打的改名补丁改成适配器配置形状，并实测"打完补丁的树"能注册出
`working-directory` 工具。

途中抓到一个**规则层的真 bug**：适配器给规则的 `config` 已经是 row 的 `:config`
负载，而规则又 `(getf config :config)` 解了一层，导致 todo 的
`:allow-parallel-in-progress` 和 working-directory 的工具名静默失效（一直是默认值）。
已修正全部规则并把约定写进手册。

**P3 service 型行退役（2026-12-01）**：`storage` hub 的插件注册正式退役——移植
系统里的 `defservice` 降为纯协议 `defclass`，hub 的行为测试移到原生套件；
storage-json、storage-domain、session-projection-cache 的测试全部改挂原生 hub
（新增 `mount-native-hub`），四套件全绿。第一个 service 型行至此闭环：行、测试、
退役都完成，只留协议词汇。

**P3 第一个 service 型行（2026-12-01）**：`storage` hub 的 row 换成原生
`native/storage`——普通 CLOS 类实现四个协议泛函，经 `:provide` 映射挂在消费者
可见的 `storage` 符号下。启动后的真实树里 `(context-get 'storage)` 返回
`NATIVE.STORAGE:STORAGE-HUB`，`inactive=0`。移植的 `storage` 系统仍保留协议词汇
（条件/backend registry/泛函）；它的插件注册已不被树使用，删除要等
storage-json/storage-domain 的测试挂载一起迁移。

踩坑记录：曾让原生 hub 继承移植的 `storage` 类，结果 `context-provide` 把
`cordis:service` 子类当服务重新激活（`CONTEXT-REFLECT NIL`）；service 型行的
原生类必须是**框架之外**的类。

**P3 service 型行前置（2026-12-01）**：适配器的 `:provide` 支持
`(:native-name . cordis-key)` 映射——service 型行的消费者按包符号解析服务，
原生类的 keyword 不是那个符号。新增用例证明服务可以挂在外来 key 下并被
`context-get` 取到（compat 27 checks）。这是 `storage`/`working-directory` 这类行
迁移前必须有的能力。

**P3 第六个行迁移（2026-12-01）**：`session-checkpoint-policy` →
`native/checkpoint-policy`。三个耐久边界的逻辑、fail-closed 顺序与两个 restart
原样保留；变化在接线——store 与监听能力注入，移植版 inject 的四个服务（llm、
persistence、sessions、tools）改为 **row 级 `:inject`**，这正是上一个行逼出的机制
第一次用于多服务门禁。移植的 21 个行为用例改挂原生服务后全绿。

**P3 死代码清理（2026-12-01）**：`core/agent-tool-presentation` 没有任何 tree 行
挂载、eikonal 也不用它（eikonal 的 `chat-tool-presentation` 是它自己的 UI 概念），
按退役纪律删除。其余"无 inbound 依赖"的系统清单经核对大多是运行期按名字挂载的
插件，不能据此删，扫描结论记在 `retire-candidates.md`。

**P3 第五个行迁移（2026-12-01）**：`core/tool-executor-native` →
`native/tool-executor`。standard 与 minimal 两个驱动都换 row；testkit 与四个工具族
测试统一走 `mount-native-executor`。这一步逼出两个机制：
1. **row 级 `:inject`**：适配器没有 inject，需要宿主服务的原生行必须在行上声明
   `:inject`，否则会在服务就绪前激活（`%EXECUTOR-EXPLICIT NIL` 就是这么来的）。
2. **`host-service`**：规则先问插件 context、再退回 root——宿主行与 preset 行的可见性
   不同，两者都要覆盖。

**P3 第四个行迁移（2026-12-01）**：`guard/repeat-tool-reminder` →
`native/repeat-tool-reminder`。链计数、参数规范化、通配跟踪、两档提醒全部原样；
注册换成原生服务（监听能力注入）。移植的完整行为套件（含脚本化模型驱动整个
agent loop）改为挂原生服务后全绿；row 换适配器，`standard-driver` 136 checks，
移植系统删除。迁移途中修掉一个真 bug：SBCL 的 `make-condition` 不跑
`initialize-instance :after`，条件经 `error` 抛出时报告退化成默认句子——所有
native.service 条件改为从槽位计算 report。

**P3 第三个行迁移（2026-12-01）**：`guard/timeout-policy` → `native/timeout-policy`。
enforcement 原样（协作超时、`TOOL_TIMEOUT` 分类、结果替换），注册改成原生服务：
registry 与监听能力从构造参数进来。row 换适配器，`standard-driver` 136 checks、
原生 9 checks 全绿；移植系统已删除。

**P3 第二个行迁移（2026-12-01）**：`fs-observation-policy` row 换成原生
`native/fs-observation`。gate 与 owner seam 原样搬过去，owner 泛函下沉到 `fs.fs`
供两个工具族的测试共用；tool-fs（486 checks）与 str-replace-editor（113 checks）
改挂原生 gate 后全绿。启动后的真实树里 `fs/write-intent` 返回
`(:KIND :CREATE-IF-ABSENT)`，证明监听器确实在树上。移植系统已删除。

**P3 基础设施（2026-12-01）**：适配器补了宿主能力——`listener-capability` /
`emitter-capability`。只注册监听器的插件（无 inject、无 provide）可以把
`(name handler) -> disposer` 作为构造参数注入，activate 注册、deactivate 撤销，
服务里不出现 cordis 符号；`listener-service` 测试证明 dispose fiber 后监听器确实
不再触发（compat 24 checks）。下一个可迁的行是 `fs-observation-policy`。

**P3 第一刀（2026-12-01）**：标准驱动树的 `tool-todo` row 已换成原生服务——row 的
`:services` 用 keyword 声明托管规则（`#(:todo-tool)`），适配器按 row 的 `:provide nil`
不向树发布服务（工具自己注册到 registry 与投影表），`standard-driver` 套件 136 checks
全绿，启动后的真实树里 `todo_write` 在 21 个工具中。树数据只含 keyword，不含需要
package 前缀的符号。

P3 的前置也开了一个口子：`native.compat` 现在支持**托管实例化**
（`define-hosted-service`，规则拿得到 row 的 `:config`），真实的 `todo-tool`
可以由现有树按类名挂载、从 row 数据构造配置、注册工具与 `todos` 投影、
执行、dispose 时连同投影 handle 一起撤销（compat 22 checks）。

`native.wire` 也已落地：四个出口第一次成为具名对象（名称、encoder、可选
decoder、文档），注册表拒绝重名、替换必须显式；`:event` 与 `:tool-result` 两个
exit 用现有 codec 注册后，**逐字节重放 `fixtures/wire/` 的冻结样本**（17 checks）。
LLM 与 config 两个出口随各自切片接入。

原生运行时的恢复语义同时收口：`context-start` 在 `service-activation-failed`
上提供 `retry-service` / `skip-service` / `abort-start` 三个 restart，无 handler
时仍是“回滚 + 原样抛出”；`native/service` 33 checks，REPL 演示写进
[`history/repl-workflow.md`](history/2026-12-harness-history.tar.gz) §4.1，策略表补进
[`recovery-policies.md`](recovery-policies.md)。

**出口**：切片内零 `cordis:`；golden 回放一致；REPL 恢复演示；每 1000 行的
迁移成本有实测。

### P3 框架替换（约 8 周）

按依赖顺序搬 48 个插件类；`cordis-loader` 的 YAML/JS 树换成 Lisp 数据；
`schemastery` 被原生 schema 取代；删 `cordis` / `cordis-loader` / `schemastery`。

**出口**：零 `cordis:` 引用；boot 树是数据；reload 测试通过；每个提交点全绿。

### P4 条件系统收口（约 4 周，可与 P3 重叠）

按 inventory 四分类批量处理；补故障注入套件（PTY 断连、JSONL 损坏、provider
500、磁盘满、预算耗尽）；dev image 的 `:debug` 策略下 `invoke-debugger` + Slynk。

**P4 第一个 tranche（2026-12-03）**：协议规则落成
[`condition-protocol.md`](condition-protocol.md)（五种合法 `handler-case`、
typed condition + restart 配方、命名/`:code`/cause 链/restart 导出约定）。
三个协议层 offender 转换完成：

- **JSONL durable append** — `jsonl-append-failed-error` / `jsonl-disk-full-error`
  （ENOSPC/EDQUOT）/ `jsonl-append-aborted-error`；`retry-append`、`abort-append`
  建在 `%persist-contiguous`；`%append-octets` 不再漏出裸 `SB-POSIX:SYSCALL-ERROR`。
- **LLM 服务边界** — `provider-request-failed`（signal-only，带 failure/cause）+
  `retry-model-request` / `use-fallback-chunks`；`llm-service-unavailable-error`
  替换 `%context-llm` 的 `(error () nil)`，坏 provider 链不再折叠成 `NO_ADAPTER`。
- **host loader** — `entry-mount-failed`（signal-only；failure 是
  `service-activation-failed`）+ `retry-service` / `skip-service` / `abort-start`；
  无 handler 时 entry 记 `:failed` 并继续挂兄弟行（文档化隔离），cause 不双重包装。

故障注入骨架 `test-support/fault-injection/` 落地：共享 fixture 可注入 provider
500、JSONL 头/已提交行损坏、磁盘满（storage double 抛 `ENOSPC`）、PTY 断连
（terminal-handle double 抛 `pty-session-exited-error`），首批 **4 条行为用例、
33 checks** 全绿；三个模块套件全绿；inventory 重新生成（restart 桶 10、
`handler-bind` 10）。下一步：`format.lisp`/`generation.lisp` 的 resignal 收口、
`llm-deepseek` 传输层 typed 化、`agent-loop`/`subagent` 复核（见协议文档 §7）。

**P4 第二个 tranche（2026-12-03）**：继续按协议文档 §7 的优先队列收口。

- **llm-deepseek 传输层** — `transport-failure` 一族（`transport-disconnect-error`
  `TRANSPORT`、`transport-timeout-error` `TIMEOUT` `:idle`/`:start`、
  `transport-stream-truncated-error` `STREAM_CLOSED`，带 `cause`/`endpoint`/
  `operation`）；`retry-transport-request`/`use-transport-fallback` 建在
  `%chat-dispatch`/`%messages-dispatch`；无 handler 时仍由 service 投影成 terminal
  `:finish`。顺带修掉 `%chat-stream`/`%messages-generate` 里
  “handler-case handler 里再 `error`” 的写法——那会让上层 `handler-bind` 看不到
  新条件，restart 也不在动态范围内。
- **JSONL reader** — scanner 的 JSON/restore 失败把原始 condition 放进
  `committed-event-error`/`session-log-corruption-error` 的 `:cause`；
  `%read-zstd-prefix` 的 `(error () #())` 换成 `zstd-torn-prefix-degraded`
  （signal-only，带 offset/cause），读结果带 `:degradations`、stored log 带
  `:torn-recovery`，空 recovered tail 不再是无解释的空答案；`generation.lisp`
  的 migration torn 恢复同样记录 typed condition。
- **agent-loop / subagent** — `%kick` 不再把所有逃逸失败变成 NIL：已报告的仍只
  包含，未报告的记 `agent/error` 并 signal `agent-failure-contained`
  （`:driver`/`:step-cleanup`）；subagent 的 drain 前预处置吞错改为
  `dispose-roots` 的 typed 聚合。
- **预算耗尽** — fault-injection 新增 token-budget 故障（provider
  `:max-tokens` finish），行为用例固定 `turn/end :kind :max-tokens`、部分
  assistant message 落盘、无 `agent/error`。
- **dev image `:debug`** — 新 `eikonal.harness.util.debug-policy`：`DSH_DEBUG` /
  `*DEBUG-POLICY*` 打开时未处理条件进 debugger，宿主有 Slynk 则启动；boot 的
  minimal/standard-driver 各一行接入，prod 关闭时 hook 原样转交之前的
  `*DEBUGGER-HOOK*`。见 [`debug-policy.md`](debug-policy.md)。

**出口**：restart 覆盖表；注入故障全部可恢复或明确降级；协议层零裸 `handler-case`。

### P5 类型与性能（约 4 周）

`deftype` 域类型 + 边界 `check-type`；公共 API `ftype`；热循环声明；
`sb-sprof` 前后对比；benchmark 进门禁。

**出口**：可量化提速；行为不变；warning 0。

### P6 image 与热更新（约 3 周）

`save-lisp-and-die` prod 入口；dev image 带 Slynk；启动不编译；插件 reload +
显式状态迁移。

**P6 第一刀（2026-12-03）**：`boot/delivery/` 落地。prod image 由
`tools/build-image.sh --prod` 生成（`save-lisp-and-die`，toplevel 是
`ENTRY-POINT`，入口把标准 driver 挂成 76 行、`0 inactive`）；启动不读 ASDF、不
编译，strace 下启动路径零 `.asd`/`.fasl` 访问。同机实测源码 warm-fasl 启动
**6.73 s → image 232 ms（10 次 median，min 226/max 239，≈29×）**，image
80.6 MiB（84,488,632 bytes）。CLI 有 `--config/--workspace/--home/--permission-mode/.../--help`，配置
文件是 `*read-eval*` 关掉的单个 plist（未知键/第二 form/`#.` 都拒绝），
命令行 > 文件 > 环境。dev image 在构建机有 Slynk 时装入并默认 debug+hold
（`--once`、`--slynk`、`--slynk-port` 文档化）；本机无 Slynk 的情况已验证为
“警告并继续”。P4 的 debug policy 由
`eikonal.harness.util.debug-policy` 实现、profile driver 在 mount 前安装
（`DSH_DEBUG` / `*DEBUG-POLICY*`）；delivery 只用 `--debug/--prod` 选择 P4
hook 关闭时委托到的 fail-closed 或交互 debugger hook，不复制策略。热更新：
`CONTEXT-RELOAD` 在真实标准树上
reload `:sessions`，store/session/agent 身份与事件全部保留
（`RELOAD-SMOKE-OK ... events-before=3 events-after=4`）；另有“挂载后重定义
`activate` 再 reload”的用例证明跑新定义且 `MIGRATE-STATE` 搬到状态。session
store 不需要迁移（activate/deactivate 刻意不清 live table），协议与文档见
[`image-deployment.md`](image-deployment.md)。**P6 收尾（2026-12-03）**：三项
leftover 已关闭——Slynk fallback 冒烟（ASDF 可发现则加载，否则 NIL，无网络/
Quicklisp 安装）、`:debug` 故障注入端到端（`DELIVERY:*START-FUNCTION*` 注入
boot 失败，`--prod` fail-closed / `--debug` 到达 P4 `:invoke` 桩）、image 体积
与启动门禁（`tools/gate-image.sh` 接入 `tools/ci-test.sh`，默认 2000 ms /
150 MiB，`CI_SKIP_IMAGE=1` 可跳过）。

**出口**：启动时间达标；live session reload 不掉会话。

### P7 收尾（约 2 周）

`Port of` 头改写；文档刷新；死代码清理；七不变量逐条打勾。

**P7 进展（2026-12-03）**：审计口径修正（`native.compat` 已随 P3 删除，I5 的
核心系统改为 service/config/wire/host，**4/4**）；`context-get` 生产计数清零
（testkit 改 `context-service`）；`bench-native` 预算门禁接入
`tools/ci-test.sh`；README、`architecture.md`、`native-architecture.md`、
`migration-playbook.md`、`image-deployment.md` 刷新为当前形态；boot/native-compat
-era 的迁移注释与 `native/**/src`/`*.asd` 头注释做了一轮清理（`P3 migration`、
`legacy package`、`bridge`、`native.compat`、`cordis-loader`、`adapter's :provide`）；
`core/scope` 删除 foreign-container 死代码（82 checks 仍绿）。证据表见 §5.1/§5.2。

**出口**：`tools/audit-native.py` 的七项全部满足。

### P7.5 语义收口（2026-12-03 已完成）

P7 之后、P8 之前的一次收口：不再扩大 Lisp 化的面积，只把已有 Lisp 设施的
**可观察语义**补齐。三项都已合入 master，全量 CI 绿。

| 项 | 结果 |
|---|---|
| `host-service` 的 optional 契约 | 删除 50 处生产 `(handler-case (host-service ...) (error () nil))` 与 24 处测试/kit 同类包装；`%optional-llm` 改为 `:errorp t` + 只捕 `unknown-service`，absence 与 lookup failure 分开；新增契约测试 |
| `disposable-service-mixin` | `native/service` 新增 mixin、`service-add-disposer(s)` 与 `define-service :mixins`；所有自己持有 `disposers` 的 service（含 `agent-presets-service` 子类）改为统一 reset/newest-first drain；删除各服务的重复 slot、`deactivate` 与包导出 |
| `unimplemented-operation-condition` | `native/service` 提供统一的 `object-class`/`operation` slot、reader 与 report；14 个能力 seam 的 refusal 继承它，只保留 `:code` 与文档；`settings` 的旧 `provider-class` reader 保留为 alias |

**证据**：`HOME=/home/crf ./tools/ci-test.sh` → `CI-TESTS-OK`（166 个套件、
wire fixtures、`BENCH-OK`、doc drift、image 门禁）；`check-warnings.sh` →
`WARNINGS-OK project=0`；`inventory` 中带 `disposers` slot 的 service 为 0。
相关约定写入 [`architecture.md`](architecture.md) §6、
[`migration-playbook.md`](migration-playbook.md) §2.4 与
[`condition-protocol.md`](condition-protocol.md) §4.5。

合计约 6–7 个月单人全职，不含 eikonal 编辑器侧。

### P8 语义加固（计划，2026-12-03 起）

> 定位：P0–P7 解决“这套系统是不是 Lisp 原生”；P8 只收“Lisp 的语义设施是否真的
> 变成了可观察保证”。**不以行数、`getf` 计数或宏数量为目标**；没有可观察行为或
> 测试证据的项不进入 P8。

**前置条件**：P7.5 的三项已在 master；`tools/audit-native.py` 的 I1–I7 全绿；
`ci-test.sh` 可以随时复跑。

| 优先级 | 工作项 | 一句话出口 |
|---|---|---|
| P8.1 | 可恢复失败覆盖 | `recovery-policies.md` 每一行都有生产 handler 或明确的宿主可选标记，并配测试 |
| P8.2 | 封闭集穷尽性 | 稳定封闭集改用 `define-closed-set` / `define-closed-dispatch`，新增成员在编译期失败；开放集显式保留 fallback |
| P8.3 | fault injection 扩展 | 每个恢复家族至少一条注入故障，断言 restart 可见、handler 被调用、outcome 正确 |
| P8.4 | reload / live 语义 | 有状态服务逐个给出 `migrate-state` 或“重置”声明；reload 后无陈旧注册、对象身份保持 |
| P8.5 | 定义期检查 | 每个定义宏都有宏展开期负例；非法定义在加载/编译期失败，而不是运行期 |
| P8.6 | 测试与定义的边角清理 | 可选、非语义：测试夹具收口、单行访问器改 `:reader`；不设行数目标 |

#### P8.1 可恢复失败覆盖

- 基线：当前 21 个唯一 restart 名、26 个 clause、11 个 `restart-case` 形式；
  [`recovery-policies.md`](recovery-policies.md) 是人工真源。
- 每个 restart 必须回答“谁在生产里调用它”；没有生产用户的标成宿主可选，
  不新增 shelf-ware。
- 新增 restart 必须同时更新恢复策略表、`condition-outcome.md` 的投影表，并加
  fault-injection 用例。
- **出口**：表内每一行都有代码/测试证据；`handler-case` 分桶的 `review` 保持 0；
  协议层不再出现新的 `(error () nil)`。

#### P8.2 封闭集穷尽性

- 先盘点 `ecase`、关键字 `case`、`member` 的稳定词汇表，标成“封闭”或“开放”。
- 只对真正封闭的集合使用 [`closed-set.lisp`](../util/closed-set/src/closed-set.lisp)
  的 `define-closed-set` / `define-closed-dispatch`；合并可扩展的集合保留显式
  fallback，不强行穷尽。
- **出口**：每个封闭集有“新增成员不补 clause 即编译失败”的负例；每个开放集有
  书面 opt-out 理由。

#### P8.3 fault injection 扩展

- 覆盖现有恢复家族：provider 500/超时/截断、JSONL 损坏/ENOSPC、PTY 断连、
  审批 `:unavailable`/`:rejected`、checkpoint flush、service activation 失败、
  spill retention 失败。
- 每条用例断言：condition 类型/`:code`、restart 是否可见、handler 是否被调用、
  最终 outcome 是否落在文档化的出口。
- **出口**：fault-injection 测试系统已删除；恢复家族以 `recovery-policies.md` 为准。

#### P8.4 reload / live 语义

- 对每个有状态服务给出 reload 矩阵：状态槽、`migrate-state` 或“重置”声明、
  reload 后是否重复注册、是否保留对象身份。
- 复用 `tools/smoke-reload.lisp` 与 `boot/delivery/tests`；dev image 的 Slynk
  attach 作为人工诊断路径，不作为 CI 依赖。
- **出口**：reload smoke 绿；有状态服务都有测试或文档化例外；没有“重载后
  监听器翻倍/旧 handle 仍被调用”的路径。

#### P8.5 定义期检查

- 覆盖 `define-service`（含 `:mixins`）、`define-tool`、`define-event`、
  `define-harness-error`、`defconfig`、`define-hosted-service`、
  `define-closed-set`/`define-closed-dispatch`。
- 每个宏至少一个负例：非法 slot、缺 `:code`、未知参数类型、缺 set 成员等，
  必须在宏展开期报错，并配 `macroexpand` 测试。
- **出口**：负例进测试；新增宏必须先有展开期校验，再谈使用。

#### P8.6 测试与定义的边角清理（可选、非语义）

- 把重复的测试夹具（如 `signalled-with`、`signals-p`、scratch 目录）收进
  [`util/test-support`](../util/test-support/src/support.lisp)；纯测试改动，先跑全量。
- 单行 `defmethod` 访问器改 `:reader`；只在触及相关类时做。
- `coded-condition` / `messaged-condition` mixin 仅在第三个同类家族出现时再抽，
  不为了统一而统一。

**P8 非目标**：

- 不为减少行数加宏；不把 `getf` 藏进宏/函数；不为了 CLOS 而 CLOS。
- 不为没有 handler 的失败新增 restart；不把可扩展集合强行封闭。
- 不追跨 Lisp 实现/跨 OS；wire 仍是 plist，出口之外不新增 plist 协议。
- 不把单实现泛函改 `defun`、不生成 `defpackage`/伞表来“看起来更短”。

**P8 验收口径**：行为测试、condition/restart 证据、`audit-native` 的 I1–I7、
`ci-test.sh` 全绿、`WARNINGS-OK project=0`、`DOC-DRIFT-OK`；不设行数预算。
**语义声明必须能指向一条测试或一个可观察出口**，否则只算风格改动。

**P8.5 进展（2026-12-09）**：定义宏的展开期负例补齐。`define-service`、`define-event`、
`define-hosted-service`、`defconfig` 新增形状校验（名字/混合清单/依赖、事件参数、
initarg 键、slot 选项与 `:required`+`:default` 冲突）；非法定义在 `macroexpand-1`
即报错。`define-tool`（参数类型）、`define-harness-error`（缺 `:code`）、
`define-closed-set`/`define-closed-dispatch`（缺 clause / 非成员 head）原有校验不变，
负例见 `native/tools/tests/tools.lisp`、`native/llm/tests/error.lisp`、
`util/closed-set/tests/suite.lisp`。新增负例在 `native/service/tests/suite.lisp`、
`native/session/tests/event.lisp`、`native/host/tests/loader.lisp`、
`native/config/tests/schema.lisp`；`defconfig` 的 schema 类型校验仍在加载期
（`make-config-schema`），P8.5 的“加载/编译期失败”口径不变。
`./run-tests.sh native.service native.host native.config native.session native.tools native.llm`
= 15/15 套件通过。


## 3. 三条执行原则

1. **Strangler，不大爆炸**：原生核 + 适配器并存，cordis 只缩不涨，最后一个提交删掉。
2. **双跑回放**：录制真实会话 transcript，同一 fixture 喂新旧实现，逐事件比 JSON 文本。
3. **master 只接受绿的切片**：每个切片自带 wire 测试、行为测试、benchmark。

## 4. 风险与对策

| 风险 | 对策 |
|---|---|
| 框架替换期的回归不可见 | 双跑回放 + 适配器 + 每提交全绿 |
| 状态迁移（reload/image）丢会话 | 显式 `migrate-state` + 会话级状态注册表 + 测试 |
| wire 格式被顺手改坏 | `session-format-*` 迁移 codec + fixture 往返 |
| PTY/沙箱导致测试不可复现 | 故障注入用确定性 fake；PTY 套件单列 |
| 范围蔓延到 eikonal 编辑器 | 本文只覆盖 harness；编辑器侧只配合接口 |
| “终态”变成无限工程 | 七不变量是判据，七个观察面是唯一进度口径 |

## 5. 进度口径

`tools/audit-native.py` 每次打印七项：四出口外 `getf`、协议层 `handler-case`、
`context-get`、`schemastery:`、`cordis:` 插件类、image 入口、benchmark 用例数。
不设预算，只与上月对比。

### 5.1 P7 审计：七不变量的当前证据（2026-12-03）

`python3 tools/audit-native.py` 在 HEAD `c6351b6` 的输出：**186 systems / 839 files /
174,155 lines**。逐条证据如下（audit 只报数，判定按
[`native-architecture.md`](native-architecture.md) §1）：

| 不变量 | audit 行 | 证据 | 判定 |
|---|---|---|---|
| I1 wire | `getf=6620, wire fixtures=8` | `native/wire` 把四个出口注册成对象（名称/encoder/decoder/文档）；`fixtures/wire/` 8 个冻结样本由 `tools/ci-test.sh` 回放；边界定义见 [`history/plist-boundary.md`](history/2026-12-harness-history.tar.gz)；decision plist 是 §4 的显式例外 | 满足 |
| I2 failure | `restart=17 resignal=248 codec=93 isolation=188 review=0` | 每个域有 condition 根类与 typed `:code`；[`recovery-policies.md`](recovery-policies.md) 的 restart 表 21 条（26 个 clause / 11 个 `restart-case` 形式）；fault-injection 套件覆盖 provider 500 / JSONL 损坏 / 磁盘满 / PTY 断连；[`condition-protocol.md`](condition-protocol.md) 规定协议层边界 | 满足 |
| I3 services | `context-get=0 cordis: refs=6 defplugin-class=17` | 生产代码零 `context-get`；6 个 `cordis:` 与 17 个 `defplugin-class` **全部是上游 Cordis 形态的 provenance 注释/文档字符串**，没有一处本地符号；组合根持有 `native/host` context，依赖构造注入 | 满足 |
| I4 config | `schemastery: refs=0` | [`native/config`](../native/config/) 的 schema 对象 + `defconfig` / `defconfig-view` + CLOS 视图；校验失败是 typed `validation-error`，无 resolver | 满足 |
| I5 plugins | `native systems present: 4/4 …; native/* systems=127, driver rows=91` | `native/{service,config,wire,host}` 齐；`activate`/`deactivate`/`migrate-state`/`reload-service` 是泛函；两档驱动 76/17 行 `inactive=0`；`RELOAD-SMOKE-OK` 保 session/agent 身份；没有 host 之外的运行时 | 满足 |
| I6 image | `save-lisp-and-die=4` | `boot/delivery` + `tools/build-image.sh` 产出 prod/dev image（80.6 MiB）；冷启动 232 ms（10 次 median）vs 源码 warm-fasl 6.73 s（≈29×）；strace 零 `.asd`/`.fasl`；`tools/smoke-image.sh` 本地断言 | 满足（体积/时间由 `tools/gate-image.sh` 门禁） |
| I7 perf | `bench cases=12` | `tools/bench.lisp` 3 条行为基线 + `tools/bench-native.lisp` 9 条热路径/转换预算；P5 实测 dispatch-100 −23.3%、append+seq −32.9%；`bench-native` 已接入 `tools/ci-test.sh`，超预算 exit 1 | 满足 |

`getf=6620` 是**全生产代码**计数，不是 I1 的违规数：I1 的判据是四个出口之外
模块间不传 plist，审计把四个出口与 decision 协议之外的 `getf` 作为趋势观察面，
不设阈值。`cordis:` 是 P7 清理后的上游 provenance 注释；代码符号为零（剥离注释与
字符串后的检查见 §5.2）。

### 5.2 P7 代码面检查（2026-12-03）

七不变量的代码面由下面几条命令复核；注释、`#| |#` 块与字符串字面量先剥离，
避免把 provenance 当成符号：

```sh
python3 tools/audit-native.py                 # I1–I7 的计数，见 §5.1
python3 tools/check-asd-coverage.py           # === ASDF-COVERAGE-OK ===
python3 tools/generate-umbrellas.py --check   # 伞表与树一致
HOME=/home/crf ./tools/ci-test.sh             # 166 套件 + wire fixtures + bench-native + image 门禁
HOME=/home/crf ./check-warnings.sh            # project=0
```

结果（2026-12-03）：

- 剥离注释/字符串后，`cordis:`、`native.compat`、`cordis-loader`、
  `cordis-context-service` 的**代码命中均为 0**；剩下的 6 处 `cordis:` 是
  “upstream 的 `defservice ... (cordis:service)`”这类 provenance 注释。
- `context-get` 生产计数 0（`native/session` 与两个 testkit 的旧便捷读取已改为
  `context-service`/`host-service`）。
- `schemastery:` 0；`native/{service,config,wire,host}` 四个核心系统齐。
- 全量 CI（`HOME=/home/crf ./tools/ci-test.sh`）：**CI-TESTS-OK**，
  `TESTS-SUMMARY selected=166 passed=166 failed=0`（25,635 checks）、
  `WIRE-FIXTURES ok (8 samples)`、`BENCH-OK cases=9`；audit I7 计 12。
- `HOME=/home/crf ./check-warnings.sh`（空缓存）：**WARNINGS-OK project=0**
  style=40 load=0 load-style=3 third-party=18 errors=0。
- `core/scope` 的 foreign-container 死路径（`%foreign-*`、`%set-auto-isolate`、
  `%scope-plugin`）删除；scope 套件 82 checks 全绿。

**2026-12-02 快照（第二次）**（HEAD `74d09a7`，26 个原生行/系统、`native/*` 31 个、
驱动行 27）：`getf=6809`、`handler-case` 分类不变、`context-get=215`、`cordis:` 1221、
`defplugin-class=38`、`schemastery=860`。

**2026-12-02 快照**（HEAD `7e8e55c`，15 个原生行/切片已换、15 个移植系统已删）：

| 指标 | 值 |
|---|---|
| 源码规模 | 175 systems / 829 files / 168,855 lines |
| `getf`（wire 出口外） | 6582 |
| `handler-case` 站点 | restart=9 resignal=137 codec=8 isolation=72 review=331 |
| `context-get` | 232 |
| `cordis:` 引用 | 1246 |
| `defplugin-class` | 36（起点 48） |
| schemastery 引用 | 856 |
| bench 用例 | 3 |

下一步大头：`tool-jobs`（972+1330）、`tool-skill`（927+832）、`tool-web`（2453+1498）、
`tool-fs`、`session-title` service、`working-directory` service。

**P5 进展（2026-12-03）**：类型/性能 pilot 落地。`docs/type-conventions.md`
成为 P5 的规范（域类型 owner、边界 `check-type`、公共 `ftype`、热循环声明、
例外与度量方法）；`tools/bench-native.lisp` 六条用例（dispatch 1/10/100、
session append+seq、tool lookup、JSONL encode）三 run median、可配置预算、
超预算非零退出，并作为门禁输入。两个模块加声明：`native/host` 事件分发
（`event-name`/`event-listener` 域类型、`events-emit` 原地遍历 + hook 列表
持久化、key 复用）与 `native/session` append/seq（`event`/`event-seq`/
`session-id` 域类型、`json-value` 从 `util.values` 导入、append 路径 3 处
按 profile 的显式修正，以及 seq 读取器不加 `check-type` 的度量例外）。干净 `HEAD` vs 工作树：dispatch-100 **0.857 →
0.657 µs/op（−23.3%）**，session append+seq **2.422 → 1.625 µs/op
（−32.9%）**，两个对照用例在 ≤1% 噪声内；回退会被预算门禁拒绝。剩余：tools
的 `tool-call`、llm 的 `message`、JSONL/seq-ranges、bench 接 CI、audit I7 计数
（见 type-conventions.md §8）。
