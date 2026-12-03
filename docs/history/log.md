# Deepseek Harness 核心的 Common Lisp 移植

> **2026-12-03 当前口径**：186 个生产系统 / 168 个测试套件 / 839 个生产文件 /
> 174,143 行；这些数字以 [`tools/audit-native.py`](tools/audit-native.py) 与
> [`tools/stats.py`](tools/stats.py) 为准，下面带日期的数字都是当时快照，不要再
> 引用为现状。
>
> **平台**：只支持 SBCL + Linux（见 [`README.md`](README.md)）。**上游**：不再
> 考虑与 dsh 的 wire 兼容（[`docs/upstream-strategy.md`](docs/upstream-strategy.md) §6）。
> **验证**：没有静态门禁，只有 tests + 编译零 warning + asd coverage（见
> [`docs/lispification-status.md`](docs/lispification-status.md) §11）；本地全量
> 包装器是 [`tools/ci-test.sh`](tools/ci-test.sh)。**下一步**：
> [`docs/deepening-roadmap.md`](docs/deepening-roadmap.md)。
>
> 2026-12-01 D1 完成：`execution` 对象贯穿 scheduler → pipeline → body，生产
> `(getf exec …)` 归零；审批 `decision` 与 runtime 的 `sandbox-outcome` 也各自
> 成为对象。168/168 套件全绿，umbrella `--check` 通过。
>
> 2026-12-01 D2 探针完成：`experimental/native-probe` 用 CLOS + context struct +
> 宏展开期 schema/predicate 重写 `todo_write`，生产源行数 −58%、测试行数 −85%。
> 决策门落在 **20–40% 档：只换 schema/authoring 层，保留 service 容器**；见
> [`docs/native-probe.md`](docs/native-probe.md)。
>
> 2026-12-01 D3 完成：生产 `handler-bind` 6 处、`restart-case` 5 形式 / 11 条；
> 新增 `request-approval`、`retry-compaction`/`skip-compaction`、
> `retry-checkpoint`/`skip-checkpoint` 与 `plugin-activation-failed`。D3.4 定调
> plan-mode/jobs 的关键字 code 是内部投影。见
> [`docs/recovery-policies.md`](docs/recovery-policies.md)。
>
> 2026-12-01 D4 完成：`inspect-session`/`inspect-turn`、tool/decision 的
> `print-object`，以及可复现的
> [`docs/repl-workflow.md`](docs/repl-workflow.md)（起树 → inspect → restart 恢复）。
>
> 2026-12-01 P0–P2 工程化收口：P0 推送 master，并把验证收口为不依赖托管 CI 的
> 本地入口：`tools/ci-install-quicklisp.sh` + `quicklisp-dist.txt` 固定
> Quicklisp 2026-01-01，`tools/ci-setup.lisp` 安装依赖，`tools/ci-test.sh` 跑全量
> 并只重试已知的 PTY flake。P1 新增
> [`docs/architecture.md`](docs/architecture.md)、
> [`docs/hotspots.md`](docs/hotspots.md)，并刷新 concurrency/lispification/
> package-api 的过期计数。P2 让 `define-tool` 在宏展开期同时生成参数 predicate
> （fast accept + `validate-args` 回退；runtime `:parameters` 覆盖时自动禁用），
> 用 [`docs/decision-protocols.md`](docs/decision-protocols.md) 把剩余 44 处
> decision `getf` 定为有意保留的插件协议，并新增 32-call 并行 dispatch 压力用例。
> 同时修掉 `check-asd-coverage.py`、`tools/bootstrap.lisp` 与伞生成器把
> checkout 内 `.scratch-home` / `.ci-home` 的 Quicklisp 当作本仓源码扫描的问题。
>
> 2026-12-01 原生路线图 P0 开工：按 [`docs/native-roadmap.md`](docs/native-roadmap.md)
> 的七阶段重开 Lisp 化，终态判据见 [`docs/native-architecture.md`](docs/native-architecture.md)。
> 本轮交付：架构与迁移手册、`tools/bench.lisp` 三条热路径基线
> （[`docs/bench-baseline.md`](docs/bench-baseline.md)）、`tools/classify-handler-case.py`
> 与 557 个 handler 站点的四桶清单
> （[`docs/handler-case-inventory.md`](docs/handler-case-inventory.md)）、
> `tools/audit-native.py` 七项观察面；`tools/wire-fixtures.lisp` + `fixtures/wire/`
> 把 event 与 tool-result 两个出口的字节钉住（7 条 fixture，见
> [`docs/wire-fixtures.md`](docs/wire-fixtures.md)）。
> 同日 P1 开工：`eikonal.harness.native.service`（服务对象、构造注入、生命周期、
> 依赖排序、失败回滚、reload 身份保持）与它的 24 个 checks；同日
> `eikonal.harness.native.compat` 落地——原生服务可挂进 cordis 树、cordis
> 插件可在原生上下文里跑（真实叶子插件 `fs-observation-policy` 已通过行为
> 检查），13 个 checks。这是 cordis 替代的第一个切片，见
> [`docs/native-roadmap.md`](docs/native-roadmap.md) §P1。
> P2 开工：`eikonal.harness.native.config`（`defconfig` + schema 对象 + 校验，
> 14 checks）与第一条纵切 `eikonal.harness.native.tool-todo`（配置对象 → 服务 →
> 注册 → 执行 → 撤销，11 checks）；随后补齐会话记录与投影：`todo/write` 快照经
> 可注入 recorder 写入 agent session（无 agent 拒绝），`todos` 投影 fold（last-wins、
> `turn/start` 清零）与 state schema 作为值导出，21 checks 全绿；投影注册留给 boot 接线。
> 同日原生运行时补恢复语义：`context-start` 在 `service-activation-failed` 上提供
> `retry-service`/`skip-service`/`abort-start`，无 handler 时回滚后原样抛出
> （`native/service` 33 checks）；`eikonal.harness.native.wire` 随后落地——出口成为
> 具名 codec 对象，`:event`/`:tool-result` 逐字节重放 `fixtures/wire/`（17 checks）。
> P2 第二条纵切 `eikonal.harness.native.tool-fs` 落地：真实 `file-system` 注入原生
> 工具，`fs_read` 的读取/`FS_NOT_FOUND`/`FS_TOO_LARGE` 全走 registry 的 outcome
> 投影，9 checks；差异（无窗口/流式/图片/observation emit）写在源码头。
> P3 前置：`native.compat` 增加托管实例化（`define-hosted-service`），真实
> `todo-tool` 可由现有树按类名挂载、注册工具、执行、dispose 撤销（compat 20 checks）；
> 规则须从 `(cordis:context-root host)` 读兄弟服务，已写进迁移手册。随后规则
> 拿到 row 的 `:config`，原生 `todo-tool` 也接上投影注册（激活注册、撤销 dispose，
> handle 生命周期有测试），compat 22 checks。
> P3 第一刀：标准驱动树的 `tool-todo` row 换成原生服务（`#(:todo-tool)` 托管规则、
> `:provide nil` 不发布服务），`standard-driver` 136 checks 全绿；启动后的真实树里
> `todo_write` 已在 21 个工具中，树数据只含 keyword、无需 package 前缀的符号。
> 随后原生 todo 补齐行为对齐（描述变体、trim/唯一/并行校验、present-call），
> `native.tool-todo` 25 checks；`todo/tool-todo` 的退役阻塞（eikonal 仍依赖）
> 记在 `docs/retire-candidates.md` §3。随后完成退役：先摘掉 eikonal 的依赖并
> 验证 `eikonal.chat.harness` 可加载，再删除 `todo/tool-todo` 及其测试；`todo/write`
> 事件字节先加入 `fixtures/wire/`（8 条），全量 172/173，唯一红仍是 fs-sandbox。
> 随后 P3 基础设施补宿主能力：`listener-capability`/`emitter-capability`，让只注册
> 监听器的原生服务以构造参数拿到 disposer；`listener-service` 断言 dispose fiber
> 后监听器不再触发（compat 24 checks）。
> 随后迁第二个真实行：`fs-observation-policy` → `native/fs-observation`（gate 原样、
> owner 泛函下沉 `fs.fs`），row 换适配器，启动后 `fs/write-intent` 返回
> `(:KIND :CREATE-IF-ABSENT)`；tool-fs 486 / str-replace-editor 113 checks 全绿，
> 移植系统删除。
> 同日迁第三个行：`guard/timeout-policy` → `native/timeout-policy`（enforcement 原样，
> registry/监听能力注入），row 换适配器，driver 136 + 原生 9 checks 绿，移植系统删除。
> 第四个行 `guard/repeat-tool-reminder` 也迁完：整份行为套件改挂原生服务后全绿，
> 移植系统删除；途中修掉 `make-condition` 不走 `initialize-instance :after` 导致的
> 条件报告退化（改为从槽位计算 report）。
> 第五个行 `core/tool-executor-native` → `native/tool-executor`：standard/minimal
> 两个驱动都换 row，testkit 与四个工具族改用 `mount-native-executor`；由此定下
> row 级 `:inject` 与 `host-service` 两个机制，写进迁移手册。
> 另清掉一个死系统：`core/agent-tool-presentation` 没有任何 tree 行挂载、eikonal
> 也不用；按退役纪律删除（伞表重生成，全量 171/172）。
> 第六个行 `session-checkpoint-policy` → `native/checkpoint-policy`：三个耐久边界
> 原样，四个 inject 服务改由 row 级 `:inject` 把关，store/监听能力注入；移植的
> 21 个行为用例改挂原生后全绿，driver 136 checks，移植系统删除。
> 随后补 service 型行的前置：适配器 `:provide` 支持 `(:native-name . cordis-key)`
> 映射（消费者按包符号解析服务），compat 27 checks。
> 随后第一个 service 型行落地：`storage` hub → `native/storage`（普通类实现协议
> 泛函，`:provide` 映射到 `storage` 符号），启动后 `context-get` 返回原生类、
> `inactive=0`；随后退役其插件注册：`defservice` 降为 `defclass`，hub 测试移到
> 原生套件，storage-json/domain 与 projection-cache 的测试改挂原生 hub，四套件全绿。
> 第一个 service 型行闭环，只留协议词汇。
> 第七个行 `tool-working-directory` → 原生服务，11 个移植用例改挂全绿；eikonal 的
> 按 id patch 改成适配器配置形状，实测打补丁后的树注册出 `working-directory` 工具。
> 同时修掉规则层多解一层 config 的 bug（todo 的并行策略与工具名一直取默认值）。
> 第八个行 `tool-ask-user` → 原生服务，64 个移植用例改挂全绿；row 换适配器、移植
> 系统删除。命名冲突（移植模块已有 `ask-user-tool` 类）记进手册。
> 第九个行 `command-goal` → 原生服务：第一个 preset 内的服务型行，`:provide nil`
> 绕开隔离域检查；71 个移植用例改挂全绿，移植系统删除。
> 同日尝试 `tool-goal`：原生服务与 182 个移植用例完成，但 preset 内换行失败
> （宿主服务解析为 NIL，`mount-preset` 报 required service NIL），行已回退、系统
> 保留，阻塞与下一步（实例注入）写进 roadmap/retire-candidates。
> 次日完成：五个服务改为实例注入，row 的 `:inject` 只留 tools/system-prompt；
> 182 个移植用例全绿，启动树注册出三个 goal 工具、`inactive=0`，移植系统删除。
> 教训：preset 内的原生行靠实例注入，不靠 context 查找。
> 第十一个行 `present` → 原生服务：同一配方（三服务实例注入、pending 按实例），
> 39 个移植用例全绿，移植系统删除。
> 同日尝试 `persona`：原生服务与 27 个移植用例完成，但 preset 内换行仍在激活期报
> `required service NIL`（register-persona 未被调用），行回退、系统保留，阻塞记录。
> 次日插桩排查：persona 行的适配器 activate 从未执行，错误早于 mount-preset 的行
> 审计/泄漏检查；goal/present 同形状可行，因此排除"preset 不能用适配器"。下一步是
> 用最小 scope 复现定位，行仍用移植插件。
> 随后定位并修掉根因：loader 的 `interpolate` 把单名/奇数 `:inject` 列表当 plist 补
> NIL（报 `required service NIL` 的真凶）。修复 + 回归用例后 persona 行以单名
> `:inject` 挂上，27 个移植用例全绿，移植系统删除。
> 第十三个行 `command-compact` → 原生服务（隔离组内同样可挂），105 个移植用例
> 全绿，移植系统删除。
> 第十四个行 `llm-retry` → 原生服务（registry/logger 注入、handle/lifetime 归实例），
> 96 个移植用例全绿，两个驱动的 row 都换掉，移植系统删除。
> 第十五个行 `session-title-first-prompt-llm` → 原生服务，provider disposer 由
> 服务持有；19 个移植用例全绿，移植系统删除。
> 第十六个行 `tool-jobs` → 原生服务（子代理并行移植，172 个用例与源码套件逐项
> 对齐），row 换适配器、`tool-subagent` 夹具改用原生服务，移植系统删除。
> 第十七个行 `tool-skill` → 原生服务（子代理并行移植，98 个用例逐项对齐），
> row 换适配器，移植系统删除。
> 第十八/十九个行 `tool-web`、`session-log-deepseek` → 原生服务（两个子代理并行，
> 分别 236/148 个用例与源码对齐），row 换适配器，移植系统删除。
> 第二十个行 `subagent-fork-in-process` → 原生服务：标准树本就不挂（delegation
> family 被裁），eikonal 的 extra-row 与 asd 依赖同步换成原生行，eikonal 实测可加载。
> 第二十一个行 `session-projection-cache` → 原生服务：52 个用例对齐，服务 provide
> 回原 cordis key，subagent 消费者/测试同步到原生类，移植系统删除。
> 第二十二个行 `working-directory`：行换原生服务（provide 回原 key，39 用例对齐，
> 消费者未改，移植系统暂留作锚点）。第二十三个 `session-projection`：原生实现与
> 91 个用例完成，但换行被 39 个旧协议消费者阻塞，系统暂存、行未换。
> 第二十四个行 `attachment-local` → 原生并退役（211 用例，消费者零改动）。第二十五个
> `compaction-basic`：原生实现 247 用例完成，但隔离组内 provide 对兄弟行不可见，行
> 未换、系统暂存。
> 修正：compaction-basic 换行失败的真因是规则里 llm 符号漏引号（误诊为隔离组问题）；
> 修复后 row 换原生，legacy 暂留作 token-meter 锚点。
> 第二十六个行 `session-projection`：消费者迁移波次完成（119 文件改包引用、52 处旧插件
> 挂载换 testkit helper），row 换原生、旧系统删除，全量回到只剩 fs-sandbox 已知红。
> 第二十七/二十八个行 `compaction-image-offload`（退役）与 `compaction-tool-result-pruner`
> （行换、legacy 留桥接锚点）。
> 第二十九/三十个行 `session-title`（行换、legacy 桥接锚点）与 `tool-fs`（退役，
> 486 个用例对齐，取代 P2 的 fs_read 切片）。
> 第三十一/三十二个行 `tool-bash`（退役，206 用例）与 `commands`（行换、消费者 wave、
> legacy 桥接锚点）。
> 第三十三/三十四个行 `web-fetch-http`（退役）与 `subagent-spawn-in-process`（原生，
> eikonal 行）；补上 fork/spawn 的 hosted rule 并加回归测试。
> 第三十五/三十六个行 `web-search-deepseek`（退役）与 `tool-fs-search`（退役）。
> 第三十七/三十八个行 `tool-bash-persistent`（退役，minimal 行换）与
> `tool-str-replace-editor`（原生就绪但无行，移植系统删除）。
> 第三十九/四十个行 `storage-json`（退役）与 `shell-env`（行换、legacy 桥接锚点）。
> 全量第二次跑 178/179，terminal-bash 一次偶发失败（单跑与复跑均绿），记作 flake。
> 第四十一/四十二个行 `command-feedback`（退役）与 `tool-workflow`（退役，eikonal 行）。
> 第四十三/四十四个行 `spill-policy`（退役并首次挂载）与 `goal-round-driver`（退役）。
> 第四十五/四十六个行 `user-questions`（行换、桥接锚点）与 `tool-executor-ptc`（退役，
> 缺 runtime 的拒绝时机改为首次使用）。
> 第四十七/四十八个行 `spill-local`（退役）与 `storage-domain`（行换、桥接锚点）。
> 第四十九/五十个行 `mcp-resources`（退役）与 `skill-filesystem`（退役）。
> 第五十一/五十二个行 `agent-instructions`（退役）与 `web` seam（行换、消费者 wave、
> 双向桥接锚点）。
> 第五十三/五十四个行 `fs` seam（原生 + wave，未换行）与 `settings` seam（原生 + 换行，
> 9 个消费者 wave）。
> 第五十五/五十六个行 `fs-sandbox`（退役，fs 行生效）与 `sandbox-local`（退役）。
> 全量首次 184/184 全绿（原 fs-sandbox 环境红随 legacy 删除消失）。
> 第五十七/五十八个行 `credentials-local`（退役）与 `fs-local`（原生；fs-sandbox base
> 已切换，legacy 包待测试挂载点迁移后删除）。全量 185/185 绿。
> 第五十九/六十个行：`fs-local` legacy 删除（测试挂载点清完）、`subprocess-local` 退役
> （两个 driver 的 row 都换）。全量 183/183 绿。
> 第六十一/六十二个行：`shell` seam（19）与 `jobs` seam（27）原生 + 消费者 wave，
> 都未换行（等各自 provider 原生）。全量 185/185 绿。
> 第六十三/六十四个行：`bash-sandbox`（退役，shell seam 生效）与 `jobs-local`（退役，
> jobs seam 生效）。全量 185/185 绿。
> 第六十五/六十六个行：`storage` 协议（native/storage-protocol，24）与 `compaction`
> seam（72，未换行）。全量 187/187 绿。
> 第六十七/六十八个行：`llm-deepseek`（退役，两个 driver 的 row 都换）与 `bash-local`
> （退役，无行）。全量 187/187 绿。
> 第六十九/七十个行：`llm` seam（786，换行 + 224 文件 wave）与 `session-persistence-jsonl`
> （756，退役）。全量 188/188 绿。
> 第七十一/七十二个行：`goal` seam（242，换行）与 `skill` seam（155，换行），legacy
> 留桥接锚点。全量 190/190 绿。
> 第七十三/七十四个行：`sandbox-policy`（62，两个 driver 都换）与 `ptc-runtime`（64，
> 换行）。全量 192/192 绿（顺带修 legacy scratch 目录碰撞）。
> 第七十五/七十六个行：`token-meter`（70，退役）与 `agent-default-model`（12，退役）。
> 全量 192/192 绿。
> 第七十七/七十八个行：`user-approval`（93，换行）与 `permission-presets`（147，换行）。
> 全量 194/194 绿（修 rule 常量加引号的错误）。
> 第七十九/八十个行：`plan-mode`（121，换行）与 `system-prompt`（178，换行 + 40+ 消费者）。
> 全量 196/196 绿；eikonal 的 plan-mode 与 asd 依赖同步。
> 第八十一/八十二个行：`agent`（128，换行）与 `agent-preset-registry`（174，换行）。
> 全量 198/198 绿；eikonal 编译加载成功。
> 第八十三/八十四个行：`deepseek-llm-api-extensions`（30，退役）与 `agent-loop`
> （2522，换行）。**新指令：不再兼容 legacy**。全量 199/199 绿。
> 第八十五/八十六个行：`cordis-timer`（32，退役）与 `core/agent-loop` legacy 删除
> （key 搬原生 + 消费者 wave + minimal row）。全量 198/198 绿。
> 第八十七/八十八个行：`fs` 与 `web` legacy 目录删除（协议 re-home 原生）。
> 全量 196/196 绿；terminal-bash 整跑偶发 flake。
> 第八十九~九十二个行：`storage`、`storage-domain`、`shell`、`jobs` 四个 legacy 目录删除。
> 全量 192/192 绿；eikonal 加载干净。
> 第九十三~九十六个行：`goal`、`skill`、`sandbox-policy`、`ptc-runtime` 四个 legacy 目录删除。
> 全量 188/188 绿；terminal-bash 测试时间预算上调以消除整跑假超时。
> 第九十七~一百个行：`core/agent`、`agent-preset-registry`、`user-approval`、`permission-presets`
> 四个 legacy 目录删除。全量 184/184 绿。
> 第一百零一~一百零四个行：`llm`、`compaction`、`compaction-basic`、`compaction-tool-result-pruner`
> 四个 legacy 目录删除。全量 180/180 绿。
> 第一百零五~一百零八个行：`system-prompt`、`plan-mode`、`commands`、`user-questions`
> 四个 legacy 目录删除。全量 176/176 绿。
> 第一百零九~一百一十二个行：`shell-env`、`session-persistence`、`session-title`、
> `session-title-llm` 四个 legacy 目录删除（新增 `native/session-persistence`）。全量 173/173 绿。
> 第一百一十三/一百一十四个行：`working-directory`、`sandbox` legacy 删除；`core/session`
> 原生移植完成（1397 checks，未换行）。全量 173/173 绿。
> 第一百一十五个行：`core/session` 退役（204 文件 wave + 41 挂载点 + 两个 driver row）；
> `core/tools` 原生移植完成（2221 checks，未换行）。全量 173/173 绿。
> 第一百一十六/一百一十七个行：`core/tools` 退役；`agent-preset-integration` 原生移植；
> minimal 驱动 4 个旧 row 修正、可启动。全量 173/173 绿。
> 第一百一十八个行：`preset-standard` 行切换（最后一个 legacy 行），preset 泛函并入原生
> integration，两个 preset legacy 目录删除。全量 171/171 绿。
> 第一百一十九~一百二十二个行：`spill`、`workflow`、`workflow-ptc`、`subprocess`、`terminal`
> 五条 seam 原生化、legacy 目录删除。全量 172/172 绿。
> 第一百二十三~一百二十六个行：`terminal-bash`、`attachment`、`credentials` 原生并退役。
> 全量 172/172 绿。
> 第一百二十七~一百三十三个行：subagent 家族（1087/251/66/31/23）与 schedule/auto-review/
> tool-terminal 原生并退役。全量 171/171 绿。
> 第一百三十四~一百四十七个行：session-query/storage-sqlite/ptc-runtime-node/sdk-protocol、
> ssh 家族、mcp-client、tool-cordis、telemetry、小适配器全部原生；settings/spill/config
> 锚点退役。全量 169/169 绿。
> P3b 第 1/2 步：`native.host`（159）与 `native.config` schema（163，迁移 5 系统）落地。
> 全量 170/170 绿。
> P3b 第 3/4 步：schemastery 清零（58 系统迁移 + defconfig-view 翻转）；core/scope 与
> minimal 驱动切 native.host（inactive=0）。全量 170/170 绿。
> P3b 第 5/6 步：standard driver 切 native.host（76 行 inactive=0）；cordis-bridge 共享化；
> chunked-list 去 schemastery。CI-TESTS-OK，170/170 绿。
> P3b 第 7/8 步：服务层去 cordis（98 src + 232 tests + 100 ASD），compat/bridge 删除；
> eikonal 标准 profile + delegation 全 ACTIVE。CI-TESTS-OK，169/169 绿。
> P3 出口：删除 app-boot 与 cordis*/schemastery 全部 vendor 目录；eikonal 最后 11 处
> cordis 调用改 host。CI-TESTS-OK，warnings 0，两 driver + eikonal 正常。
> P4 第一轮：条件协议 + 3 个 offender + 故障注入套件（33 checks）。P5 第一轮：类型约定 +
> host/session 试点 + bench-native（−23%/−33%），BENCH-OK。CI-TESTS-OK，164/164 绿。
> P4 第二轮 + P6：transport/JSONL/agent-loop/subagent 类型化 + 预算故障 + debug policy；
> prod/dev image（229ms 冷启动）+ 热 reload 冒烟。CI-TESTS-OK，166/166 绿。
> P5 第二轮 + P7：tool/message 类型 + ftype（tool-lookup −76.7%、runtime-get −55%）；
> 七不变量审计全 ✅，文档重写，scope dead path 删除。CI-TESTS-OK，166/166 绿。
> P4/P6 收尾：review 队列清零（317 条规则、6 个真改造）；image 门禁 + debug 故障注入 +
> Slynk 回退测试进 CI。CI-TESTS-OK，166/166 绿。
>
> 第一百零一~一百零三个行：`compaction`、`compaction-basic`、`compaction-tool-result-pruner`
> 三个 legacy 目录删除（key/条件/协议泛函/token-meter seam re-home 原生，双向桥删除）。
> 全量 181/181 绿；eikonal 受限 registry 加载干净。
> 第一百零五/一百零六个行：`commands` 与 `user-questions` 两个 legacy 目录删除
> （key/结构/条件/registry/waits re-home 原生，双向桥删除；tool-ask-user、boot 与
> eikonal 消费者切原生）。全量 176/176 绿；eikonal 加载干净。
>
> 2026-10-19：ASDF 系统名与包名已统一为 `eikonal.harness.*`（总入口
> `eikonal.harness`）；下文历史记录里的 `dsh.*` / `dsh` 是旧名。
>
> 2026-10-20：伞表改为生成物，并拆成无宿主核心与 host 两层；抽出 `boot/turn`，
> 把 minimal 档的 profile 与进程宿主分开。当前数字与口径见下面的「零」。

本文件记录项目当前状态。旧版逐批变更日志（约 9700 行）已清空；其内容仍可在 git 历史里取回，

## 零、2026-10-20 结构精简（当前口径）

四件事，都不改业务代码，只改边界与构建面：

1. **伞表改成生成物。** `eikonal.harness` 与新增的 `eikonal.harness.host` 由
   `tools/generate-umbrellas.py` 从目录树生成：前者 186 个无宿主系统，后者 22 个只服务
   进程外客户端（web 客户端的 HTTP 控制器、投影、检索、桌面集成、插件管理面、进程入口）。
   生成的伞不拉 `/tests`；`--check` 在伞表过期时失败。旧的手写伞表曾拉进 7 个
   `/tests`、漏掉 23 个源系统，头注还写着 122 个。
2. **抽出 `boot/turn`，把 minimal 档拆成 profile 与进程宿主。**
   `eikonal.harness.boot.turn` 是两档共用的「一次回合」API（preset 校验、建/续 agent、
   `run-turn`、`turn-transcript`）；`eikonal.harness.boot.minimal` 只剩 minimal 档的树、
   配置与装/拆；`eikonal.harness.boot.minimal-driver` 只剩 TCP socket、交互终端与
   `START`/`STOP`/`MAIN`。host 包不再 re-export profile/turn 的符号 —— 每档的 API 只从
   它自己的包出，本仓没有外部调用者。eikonal 的聊天后端因此不再依赖 minimal-driver：
   编辑器镜像里没有 socket、没有 terminal、没有 `sb-bsd-sockets`
   （`eikonal/dev/check-structure.lisp` 把这条钉住）。
3. **钩子三件套收敛。** 三个目录里曾各有一份「新代」`run-point` 实现与一份「旧代」
   `run-hook-point` 实现；新代从来没有编译通过（包名还是旧名、events 调用签名也对不上），
   却和旧代共用一个 src 目录、两个 `.asd` 各挑一半编译。删掉新代的 3 个 `.asd` 与
   `run-point.lisp` / `detached.lisp` / `tests/runner.lisp`，只保留实际在跑、91／106／92
   checks 全绿的旧代。
4. **修掉两处从未被构建暴露的缺口。** `speech-to-text` 没导出 `speech-snapshot` /
   `speech-resolve`（`api-speech-to-text` 引用它们，所以 host 伞第一次真正加载才炸）；
   `eikonal.mcclim/looks` 别名与 `eikonal.esclados` 死伞删除。eikonal 的 `chats.lisp`
   在 CHAT-BACKEND 与 STORE 的文档里写明是**显示缓存**，模型上下文的真源是后端自己的日志
   （harness standard 档的 JSONL），两者不是重复真源。

当时数字（2026-10-20）：208 个有源码系统 = 186 核心 + 22 宿主；207 个 `/tests`；210 个 `.asd`。
下面第一～七节按当前口径维护；逐批细节见 §七 的历史索引。

## 一、项目定位与上游锚点

把 `deepseek-harness/` 里以 TypeScript 写成的核心改写为 Common Lisp。上游分三层，
`vendor/` 是最底层的框架与伴生包，`packages/` 是业务插件。

- 上游副本钉在 **`dsh-v0.2.1-rc.2`（commit `687f282e`）**，`deepseek-harness/`（实际在仓库外的 `../_reference/deepseek-harness/`，
  这里留符号链接）与 `.trae/` 一同排除在版本控制之外；0.1.6-alpha.2（`ddefc45f`）是上一轮的基线。下文每一处「上游 N 行」
  都是钉住的那个版本下 `wc -l` 出来的，换版本就要重核。
  **2026-10-25 起副本已快进到 `22ddee3792`（`0.2.1-rc.3` + 8 小时 master）**，但代码口径仍是 rc.2：
  两者的差额与逐文件落地清单见 §八，批一做完并复跑验证后才把本行的锚点改记为 rc.3。
- 本仓库是 **208 个有源码的 ASDF 系统**（2026-10-25 因执行器插件重数；另有 207 个 `.../tests`
  系统，目录里共 205 个 `.asd`），`vendor/` 的七个系统各一个平级目录，`packages/` 的按上游
  路径镜像（如 `util/atomic-write/`、`boot/app-boot/`、`llm/llm-deepseek/`、
  `storage/storage/`），各有自己的 `.asd` 与 FiveAM 套件。总入口是两个**生成**的伞文件：
  `eikonal.harness`（无宿主核心，186 个系统）与 `eikonal.harness.host`（只服务进程外
  客户端的 22 个系统）；`(ql:quickload "eikonal.harness")` 一次编出核心那 182 个，它自己
  没有组件，也不拉任何套件。
- 第三方库按 quicklisp 分发版：`lparallel` 2.8.4、`com.inuoe.jzon` 1.1.4。只有 `util/json` 直接
  依赖 jzon，其余系统经由它间接使用。`dexador` 由 `util/http` 直接依赖（HTTP 传输），
  `plump`（20260101-git 分发版，经 `array-utils`／`documentation-utils`）由 `web/tool-web` 直接依赖
  （HTML 解析，替代上游的 turndown 自带 DOM）。`cl-quickcheck`（20200610-git）只由 `util/json`
  的套件依赖（随机性质测试），不进程运行时依赖图。


## 二、结构（2026-10-20 快照，208 个系统）

系统名与包名同形；每个系统目录一份 `.asd`，源系统在前、`.../tests` 在后。两个伞**由目录树生成**
（`tools/generate-umbrellas.py`；新增/删除系统后重跑，`--check` 在过期时失败）：

| 伞 | 系统数 | 内容 |
|---|---|---|
| `eikonal.harness` | 186 | 无宿主核心：vendor、util、llm、boot（app-boot／turn／minimal／standard-driver）、core、session、fs、tools、skill、web、subagent、ssh、lsp、mcp、workflow…… |
| `eikonal.harness.host` | 22 | 只服务进程外客户端：HTTP 控制器、web 客户端投影与检索、桌面集成、插件管理面、CLI 与 minimal-driver |

按目录（括号内为其中属于 host 伞的数量）：

| 目录 | 系统 | 目录 | 系统 | 目录 | 系统 |
|---|---|---|---|---|---|
| acp | 1 | api | 3 (3) | apps | 1 (1) |
| attachment | 2 | boot | 10 (6) | compaction | 5 |
| computer-use | 1 | context | 3 | core | 8 |
| credentials | 4 | deliverables | 2 (1) | experimental | 20 (5) |
| extensions | 1 | feedback | 1 | fs | 7 |
| goal | 4 | guard | 2 | host | 1 (1) |
| identity | 1 | interaction | 5 | jobs | 3 |
| llm | 7 | lsp | 3 | mcp | 2 |
| plan | 1 | preset | 4 | ptc-runtime | 2 |
| sandbox | 3 | schedule | 2 | sdk | 1 |
| session | 18 (1) | session-query | 2 (2) | settings | 1 |
| shell | 6 | skill | 5 | spill | 3 |
| ssh | 4 | storage | 4 | subagent | 7 |
| subprocess | 2 | telemetry | 1 | terminal | 2 |
| test-support | 1 | todo | 1 | util | 19 (1) |
| web | 6 | workflow | 3 | workspace | 1 (1) |
| vendor（cordis 等 7 个） | 7 | | | | |

六层依赖方向：`eikonal.sdl2` → `eikonal.mcclim` → `eikonal`（GUI）→ 可选
`eikonal.chat.harness` → `eikonal.harness`（核心）。harness 不依赖任何 GUI 系统。

逐系统的依赖、行数与 checks 不在本文件维护：`.asd` 的 long-description、各套件与 git 历史是来源。
2026-10-20 之前的覆盖总表（135 系统 × src/tests/checks）见该文件的旧版本（`git log -p -- log.md`）。

## 三、关键约定

### 3.1 JSON 的值模型与 `util/json`

`util/json` 是本项目自造的包（上游 `JSON.parse`／`JSON.stringify` 是运行时的一部分）。**读那一半
用 `jzon`，写那一半仍是本包自己的**，这是两条独立的选择：

- **读用 jzon**。词法、字符串解码与转义、数字扫描、代理对、以及畸形文档抛什么条件全交给它，
  本包只把 jzon 的值模型翻成本项目的。装配走流式解析器（`jzon:make-parser`＋`parse-next`），
  不走 `parse`——plist 的次序就是文档的次序，而 `parse` 造的哈希表留不住插入顺序。
- **写仍自己写**，理由是一个调用者：`core/tools` 用 `json-stringify` 引 Python 字符串字面量，
  要求孤立代理转义成小写 `\uXXXX`（测试期望 `"a\ud800b"`），而 jzon 的写出器把代理原样写出、
  把控制字符写成大写十六进制。写出器的转义集是 `JSON.stringify` 的（C0 与未配对代理，小写）。

值模型是 jzon 的，全仓统一：

```
object    plist（键是字符串或符号）     array   一般向量
false     NIL                          true    T
null      符号 CL:NULL                  {}      +EMPTY-OBJECT+（关键字）
string    字符串                        number  整数或有限浮点
```

这样 Lisp 自己的真值判定与 JSON 一致（一个 false 载荷就是 `if` 的假支），而 `null` 是一个任何
真值判定都不会与 false 混淆的值。**后果是凡 `typeof === 'boolean'` 或 `!= undefined` 语义的字段
都必须显式问 presence**——`NIL` 无法再区分「缺席」与「false」，不改就会把 `{"x": false}` 静默当成
「没写 `x`」。已按此改过的例子：`additionalProperties`（`%closed-object-p`）、`has_more`、
`is-seeded`、`startsSeries`、`reasoningEffort`、`adapterDefaults`、`%member-present-p` 一族。

读法与上游运行时共有四处不一致：jzon 报行与列（本项目把行／列换算成字符偏移，jzon 的两个内部
访问器只在一处出现）；`-0` 读成浮点 `-0.0d0`（上游读法给整数 0）；孤立低代理 `\uDC00` 可读入
（SBCL 的 `character` 装得下，上游读法在入口拒绝，写回仍转义，故原样往返）；**单个字符串 token
超过 1 MiB 时 jzon 拒绝**（报 `Maximum string length exceeded`，实测 1,048,576 字符可读、
1,050,000 拒绝），而上游 `JSON.parse` 没有这个上限，本项目写出侧也没有。另有两处是照抄而不是
选的：重复键保留最后值（首位次、末值），字符串里的 C0 必须转义。

### 3.2 代码端与数据端的真假值

- **代码端的真假值一律用 `T`／`NIL`**（非 `NIL` 即真），现成的布尔直接用它的返回值。
- **JSON 的数据端**按 3.1 的模型：`T`／`NIL`／符号 `CL:NULL`。不再有 `:false` 这个布尔哨兵——
  它现在只是普通关键字，写作字符串 `"false"`。全仓 `*/src/*.lisp` 里已无 `:false`。
- 判 JSON 值用 `is-json-value`／`snapshot-json-value`（`util/values`），判对象用 `json-object-p`
  （`util/json`），读线键用 `json-object-field`（返回「值＋是否写明」两个值）。

### 3.3 命名与代码风格

- Lisp 命名一律 **kebab**（`seed-length`、`%member-present-p`），不用 camelCase。
- 关键词用于封闭词汇表与 wire 键；字符串键只用于上游就是字符串的 wire 字段。
- 裸 `(error "…")` 不写：错误走定义好的条件类（`define-condition`）。
- 测试里不用 `ignore-errors` 掩盖失败；收尾函数自行报告错误并返回布尔。
- 每个源文件头写「与上游的差异」清单；改动与说法不符时改说法（旧日志里多处「后续更正」据此而来）。


## 四、已知边界与未决事项

> 本节只保留**当前仍成立**的结论。行文里对旧 `§二` 逐系统行注、`§4.x`、`§7.x` 的引用
> 指向已压缩的逐批记录，可在 git 历史里按编号检索（见 §七）。

### 4.1 尚未修的既有缺陷

（本节 2026-10-12 按全仓审计的修复结果订正过一遍；每条都给出现在的状态与所在批次。）

- **`messages-images.lisp` 的 `request-files-resolve` 实参错位** —— **已修**（§4.17 ㉔.8）。
- **`boot/app-boot` 的测试把 `HTTP_PROXY` 留在进程环境里** —— **记录已过期**：`the-home-layer-may-still-set-a-proxy`
  现在只往 home 的 `.env` 写文件，全仓没有 `(setf (uiop:getenv "HTTP_PROXY") …)`，进程环境只剩 `DSH_HOME`
  且由 `unwind-protect` 还原。与代理有关的 HTTP 测试仍可自行绑掉 `*default-proxy*`（`util/http` 的
  deadline 线程现在会把调用方的动态绑定带进去，见 §4.21 ㉘.1）。
- **`core/agent-loop` 的分组失败纪律** —— **已评估，不改**：`core/tools` 确实把 dispatch 错误收成
  `:final-result`，该失败分支现在只能经**超时**路径到达，而超时路径上「不排干在途」是有意的（等一个已证明
  不会返回的 body 没有意义）；另在 §4.21 补记了「拆除会阻塞」这一面（`end-kernel :wait t` → `:wait nil`，
  §4.19 ㉖.3）。
- **兆字节级字符串写得出读不回** —— **仍未修**，理由不变（正解是分块，不能靠给写出侧加界消除）。
- **`web-fetch-http` 的响应上限过去不是内存上界** —— **已修**（§4.23 ㉚.1：上限交给传输，声明超限直接拒、
  否则最多读「上限 + 一元组」）。
- **`schemastery` 把 `{}` 读反（`+EMPTY-OBJECT+` 仍被 `resolve-dict`/`resolve-object` 拒）** —— **仍未修**；
  出货的两个驱动都不经过该边界（配置来自 Lisp 数据），见 §4.3。
- **`util/lazy-require` 的 specifier 失败不缓存、`home-paths` 的 `canonicalizeWatchPath` 等未移植项** —— 见 §4.3。


### 4.2 运行环境相关的门禁

- **沙箱对 `/dev/ptmx` 的放行按窗口翻转**：同一命令在不同窗口可能一个报
  `TRAE Sandbox Error: Not allow operate files: /dev/ptmx…`、另一个放行。整棵树的冷构建若在一个
  sbcl 镜像里从头跑，会拒掉 `/dev/ptmx`，真终端用例整批失败。跑 terminal 系列测试要
  带 `dangerouslyDisableSandbox`，并按当次输出里的门禁报文判断结果。
- **SBCL 的 `:pty t` 不执行 `setsid`**：需用 `setsid -c -w` 启动子进程，pty 才成为子进程的控制
  终端（否则 `tpgid` 恒 0、bash 报 "no job control"）；读 PTY 要直接读主端描述符，不用
  `process-pty` 流。
- **本机 bwrap 建不了 namespace，workspace-write 因此整体 fail-closed**（2026-10-07 实测）：
  `/proc/sys/kernel/unprivileged_userns_clone` 是 1、`max_user_namespaces` 也够，`unshare -U true`
  能过，但 `bwrap` 连 `bwrap --ro-bind / / -- true` 这种最小 profile 都报
  `No permissions to create a new namespace, likely because the kernel does not allow
  non-privileged user namespaces`（`apparmor_restrict_unprivileged_userns` = 1，bwrap 被 AppArmor 挡）。
  这不是移植缺陷：探测如实返回「不可用」，`sandbox-local` 于是以 `SANDBOX_UNAVAILABLE` 拒绝每一次
  `workspace-write` 包裹，绝不退回未受限 argv；standard 档真回合里 bash 工具把这条拒绝原样报给模型
  （见 §4.8）。要在本机真跑受限命令，需放开该 AppArmor 开关或补 Landlock 那一档；在此之前 eikonal
  侧靠 `~/.eikonalrc` 的 `DSH_PERMISSION_MODE=danger-full-access` 让工具可用（危险档按设计绕过沙箱）。
- **沙箱内 root 拥有的文件一律呈现为 uid/gid 65534，ssh 因此拒读系统配置**（2026-10-09 实测）。
  这次 bash 工具确实跑在 bwrap 里（`/proc/1/cmdline` = `bwrap --ro-bind / / --dev /dev --unshare-pid
  --proc /proc --die-with-parent --tmpfs /tmp --bind <workspace> <workspace> -- bash -c …`，与上游
  `bwrapProfileArgs` 一字不差），所以本机这条「建不了 namespace」的门禁**未必**每次都挡：能包裹时它
  包裹，包裹后就有下面这个副作用。沙箱里 `id -u` = 1000、自己建的文件也是 1000，但 `/etc/passwd`、
  `/usr/bin/ls`、`/usr/bin/env` 这些 root 拥有的文件全报 **65534**（`/proc/self/uid_map` 只映射一个
  uid，root 落进溢出值），宿主终端看则是正常的 0。后果是 **ssh 客户端读配置时的属主校验失败**：
  `Bad owner or permissions on /etc/ssh/ssh_config.d/20-systemd-ssh-proxy.conf` —— 该文件其实是
  `root:root`、`644`，而检查条件是 `(st_uid != 0 && st_uid != getuid()) || (st_mode & 022)`，沙箱里
  65534 与 0、1000 都不等，于是每一条走 ssh 的 `git push`/`fetch`（含 eikonal 聊天面板里那个 agent 的
  push）都在沙箱内报错，宿主终端完全不受影响。处置：`~/.gitconfig` 写
  `core.sshCommand = ssh -F /dev/null`（给了 `-F` 之后 OpenSSH 连系统级 `ssh_config` 一起忽略；本机没有
  `~/.ssh/config`，因此没有别的配置被跳过），2026-10-09 由用户确认保留。

- **`fs/fs-sandbox` 的 containment 用例需要一个可写的 home（2026-10-12 实测）**：夹具的
  `outside-temp-parent` 刻意把 scratch 放在临时授权之外——先取 `uiop:temporary-directory` 的父目录，若那就是
  文件系统根（本机 `/tmp` 正是如此）就退回 home。本机 home（`/home/crf`）在会话沙箱的 workspace 之外，只读，
  于是 `(sb-posix:mkdir …)` 报 `Read-only file system (30)`，该套件整批失败（**与代码无关**）。要在本机跑它，
  要么给 home 写权限，要么把 `TMPDIR` 指到一个其父目录可写的位置。

### 4.3 与上游的已知差异

移植覆盖了 0.2.1-rc.2 的非 GUI 决策面；逐系统差异写在各自文件头的
“Differences from the original”，2026-10-12 的逐条缺口表已归档在 git 历史里
（`git log -p -- log.md`）。这里只留跨系统的口径：

- **明确不做**：`client/*`、Windows 一族（`pwsh-*`、`win32`、`sandbox-windows-acl`）、
  `native/`、`apps/`、`website/`、桌面/Electron、`*invariant.ts` 伴随插件。
- **没有对应设施**：文件监视器（`settings`/`skill` 不带 watcher）、YAML 读取器、
  IANA 时区库、OTel SDK、Node link 模式与模块图、`AbortSignal`（用可轮询的
  `util/timeout` 代替）。需要这些的上游用例一并记档。
- **只做接缝、不落实现**：`llm-retry` 的决策核心、`compaction` 的计价接缝
  （`token-meter` 由组合方挂）、`profile` 的层组合；模块解析那一半不做，配置清单是
  Lisp 数据。
- **平台与语义差异**：JSON/整值浮点、目录排序（码点序）、摘要用 MD5、`fs-local` 的
  秒级版本令牌、同步而非事件循环的回合——细节见 §4.4、§4.5 与各文件头。
- **`sandbox-policy` 的 `:EXTRA-ROOTS` 是本地扩展**：`workspace-write` 除工作区 root
  之外还允许写这些绝对目录；`boot/standard-driver` 把驱动配置的 `:extra-roots` 传给
  `sandbox-policy` 行，fs 围栏并进 `WRITABLE-ROOTS`，bwrap 逐个 `--bind`（先
  workspace，再 extra）。eikonal 用它把 `~/.quicklisp/local-projects` 与 fasl 缓存
  变成常驻工作区（见 eikonal 的 CHANGELOG 2026-11-26）；不配它的部署解析结果与上游
  逐字相同。
- **已补齐、不再列缺口**：`mcp-client`、`session-persistence-jsonl`、`token-meter`、
  `lsp`/`ssh`/`acp`/`workflow`/`session-query`/`storage-sqlite` 都已落地；旧表把它们
  记成“未移植”，以本仓系统目录为准。

### 4.4 同步化与并发带来的差异

- **没有事件循环**：驱动在 `followup` 返回前就跑完收敛，取消只能在回调里落地（chunk 帧之后、
  瀑布监听器里、会话事件观察者里、工具体里、被脚本化的模型调用里）。上游若干「睡眠后从用例体
  里取消」的用例因此没有对应物。
- **取消原语是可轮询的信号**（`util/timeout`），不是 `AbortSignal`；工具调度的取消判断落在几处
  明确窗口里。
- **只有 dispatch 段真并发**（`lparallel`）：一组并行调用里只有工具体的那次 `funcall dispatch`
  交给工作线程，扇入端单线程，所以「按模型序提交结果」不需要锁。容器哈希表与 fiber store 仍
  全无锁，多线程使用需自行串行化；唯一例外是 cordis 的事件钩子表（`:synchronized t`）。
- SBCL 的计时器回调是**中断**而不是另一个线程，会抢占武装它的线程；
  `MAX_TIMER_DELAY_MS` 不移植。
- `flush` 是同步的；`spill-local` 的启动 sweep 是同步的；`settings` 没有写队列与观察者串行化。
- `storage-domain` 的**写入没有队列也没有排干窗口**：上游为每个域维护一条 promise 写链，写入排队、
  `close` 以链为排干屏障、链节以 `then(noop, noop)` 落定以防毒化。本仓每次后端操作直接答值，写入
  在发起它的那次调用里跑完，两次写入不可能交错，故链与屏障无事可做；它们保证的「按调用序落地、
  失败不留残渣」由构造保证。`disposing` 与 `closed` 两个标志也因此并成一个。
- SSE 分帧自写（上游用 `eventsource-parser`）；流式与空闲看门狗整体缺席，两个协议适配器因此
  只剩一次同步调用。**2026-12-01 定为 non-goal**：界面若要逐字输出，需在
  `llm-deepseek` 另开 chunk 回调切片（见 README「非目标」）。
- 未挂持久化后端时 disposal 不关写路径，这与上游「恒有 handle」的差异是一处挂载差异而非缺陷。

### 4.5 摘要算法与格式偏差

- 会话目录名与上传索引的命名空间摘要用 **MD5**，不是上游的 SHA-256（前者只是本机表里的键／
  目录名，无外发语义）。
- `settings-file` 写紧凑 JSON（上游 `JSON.stringify(root, undefined, 2)` 缩进）。
- 目录列举排序是码点序（上游 `localeCompare` 依赖 locale）。
- `fs-local` 的版本令牌降到秒级（上游带纳秒）。


### 4.6 standard 档的口径

目标：一个驱动把 host 面与 agent 面两棵树整棵挂起来，且 `inactive-entries` 为空。

- **成分**：host 面 54 行（53 行 + 本端口新增的 `agentPresets` 注册表行、上游 0.2.1 的 `tool-executor-native` 行）、agent 面
  15 个顶层条目／19 行；行是 Lisp 数据，经 `boot.app-boot` 挂载。
- **2026-10-02 削减**：不做 webui（只取 `bundle/base` 的 host 面，不列 `bundle/web-app`
  那棵补丁）；不做 delegation／workflow（`agent.cordis.yml` 的 `delegation` 组与
  `workflow` 一族整块去掉）。`boot/standard-driver/src/tree.lisp` 里这些行标 `cut` ——
  **不是没移植**：subagent 一族与 workflow 系统后来都落了，只是标准档不组合它们。
- **运行**：`(asdf:test-system "eikonal.harness.boot.standard-driver")` 断言整树 0 inactive；
  `main` 打印 `standard driver: N rows declared, 0 inactive`。
- **判据**：任何一行 pending 都算失败；新增/删除行要同时改 `+omitted-host-rows+`／
  `+omitted-agent-rows+` 的理由表。

## 五、验证

> 2026-12-01：本仓的静态门禁（12 个守卫与全部预算）已撤销，验证只剩伞表、
> 编译零 warning、全部测试与 asd coverage；见
> [`docs/lispification-status.md`](docs/lispification-status.md) §11。

- 规模：`python3 tools/stats.py`（只打印）
- 伞：`python3 tools/generate-umbrellas.py --check`
- 全仓编译：`(asdf:load-system "eikonal.harness")` / `(asdf:load-system "eikonal.harness.host")`
- 单系统：`(asdf:test-system "…")`（失败以非零退出）
- 四仓结构门禁（含编辑器构建）：`eikonal/dev/check-all.sh`；`--full` 加聊天后端审计
- **2026-10-20 实测**：核心伞 181 与 host 伞 22 均加载通过；编辑器在 no-chat／standard／minimal
  三种配置下构建通过；结构 14/14；聊天后端审计 43/43；钩子 91／106／92；`boot/turn` 30；
  `boot/minimal-driver` 66；SDL2 自检与 McCLIM SDL2 后端 135 全过。
- 历史：批次①～㉓ 的 21625 checks 是 2026-10-12 前的口径，不再逐个复述；checks 以现跑为准。
- 环境门禁（`/dev/ptmx`、bwrap/AppArmor）见 §4.2。

## 六、版本控制

- 本 checkout 是独立 git 仓库（无 remote）；`deepseek-harness/` 与 `.trae/` 排除在版本控制之外。
- 2026-10-20 的结构改动在工作树里未提交，`git status` 可见；提交历史即逐批变更记录。
- 本文件只保留当前口径与里程碑索引；旧版本（含逐批细节）在 git 历史里。

## 七、历史索引

旧版按批次记录每次落地（§4.7～§4.53、§7.1～§7.329，约 7000 行）。压缩后只留里程碑；
按日期或关键词检索旧版本：

```sh
git log --oneline -- log.md          # 每次改动
git log -p -- log.md                 # 旧条目全文
git log -S "§4.48" -- log.md         # 按旧编号找
```

| 时间 | 里程碑 |
|---|---|
| 2026-09-29～10-02 | minimal driver；standard 档的削减口径（不做 delegation / webui） |
| 2026-10-03 | standard 档驱动落地；credentials-local、attachment-local、token-meter 复查 |
| 2026-10-07 | fs-sandbox／sandbox-local；bwrap 门禁判明 |
| 2026-10-08～12 | 全仓审计与 P0/P1/P2 修复；http 超时、连接池、SBCL 绑定栈 |
| 2026-10-13～16 | session V4 迁移链；真增量投递；传输失败原因；llm-retry |
| 2026-10-15～17 | delegation 一族（subagent 接缝、spawn/fork、codex/acp）；sdk/protocol |
| 2026-10-17～19 | 上游 0.2.1 跟进（working directory、presence/typed boundaries、restarts、线程词汇） |
| 2026-10-18～19 | session-query、mcp-client、lsp、ssh、acp、workflow、storage-sqlite；性能六批 |
| 2026-10-20 | 结构精简：生成伞、host 层拆出、boot/turn 抽取、钩子双代清理（§零） |
| 2026-10-25 | 参考树推进到 `22ddee3792`（rc.3）；批一清单落地（§八） |

## 八、批一执行清单：对齐 0.2.1-rc.3（2026-10-25 起）

> 参考树 `../_reference/deepseek-harness/` 于 2026-10-25 14:05 从 `687f282e`（`dsh-v0.2.1-rc.2`，
> 本仓锚点）快进到 `22ddee3792`（`0.2.1-rc.3` + 8 小时 master，179 个 first-parent merge）。
> 增量里非 GUI 面是 1884 个文件、+63942 / −13986 行（不含 `packages/client` 与 `locale`）。
> 本节只拆**骨架四件**（A1～A4）与它直接牵动的测试；其余增量见 §8.6 的索引，逐条另开批次。
> 锚点在批一落地并复跑验证后再从 rc.2 改记为 rc.3，§一 的数字与「上游 N 行」届时重核。

### 8.0 依据与出口判据

| 主题 | 上游依据 | 升级指南 |
|---|---|---|
| 执行器插件 | 新包 `packages/core/tool-executor-{native,ptc}`；`packages/core/tools/src/{executor,pipeline,batch}.ts`；`packages/bundle/base/cordis.patch.yml:497-502` | `v0.2.1-rc.2/tool-executor-plugins` |
| 条件工具 | `tools/src/contracts.ts:105-137`（`ToolActivationContext`／`ToolRegistrationOptions`／`ResolvedToolSet`）；`tools/src/index.ts:240-317`（`executable`／`resolve`／`definitions`／`schemas`） | `v0.2.1-rc.2/conditional-tools` |
| 投影句柄 | `session/session-projection/src/index.ts:51-70, 283-400`；`core/agent/src/projection.ts` | `v0.2.1-rc.2/session-projection-handles` |
| 依赖重排 | `core/agent/src/index.ts:253, 298-307`（`inject`、注册、`turnBoundaryOf`）；approval／token-meter 的 `inject` | `v0.2.1-rc.2/approval-projection-dependency`、`v0.2.1-rc.1/agent-instructions-chain-budgets` |

出口判据（四项全绿才算批一完成）：

1. `python3 tools/generate-umbrellas.py --check` 通过（2026-10-25 已是 204 = 182 + 22：新增 `tool-executor-native`；PTC 执行器系统落地后还要 +1，
   §零、§一 与 §4.6 的计数同批订正）。
2. `(asdf:load-system "eikonal.harness")`、`(asdf:load-system "eikonal.harness.host")` 通过。
3. 下列 `asdf:test-system` 全绿：`core.tools`、`core.agent-loop`、`core.agent`、`core.system-prompt`、
   `session.session-projection`、`interaction.user-approval`、`llm.token-meter`、`plan.plan-mode`，
   以及新增的 `core.tool-executor-native`、`core.tool-executor-ptc`。
   （计划里的 `test-support.tool-testkit` 没有落：工具夹具仍在 `core/tools/src/testing.lisp`，
   独立系统要等有人真要从别的包引它时再拆。）
4. standard 与 minimal 两档 `inactive-entries` 仍为空（§4.6），`eikonal/dev/check-all.sh` 无回归。

### 8.1 A1 工具执行插件化

**现状（行号已核）**

| 位置 | 事实 |
|---|---|
| `core/tools/src/index.lisp:484-518` | 配置 `:mode`（`:native`／`:ptc`）与 `:max-parallel-sub-calls`，两者都是本包自己的概念 |
| `core/tools/src/index.lisp:1041-1081` | `tool-runtime-present-as`：按 scope 声明呈现档，注册 `tools:sdk`／`tools:ptc-only` 两个 section |
| `core/tools/src/index.lisp:1143-1262` | collapse 判定、`run_code` 保留、折叠后的 wire schema、`sdk-schemas` |
| `core/tools/src/index.lisp:1575-2036` | 执行流水线全体（`create-`／`prepare-`／`dispatch-`／`post-execute`／`finalize-`／`complete-`），`tool-runtime-scheduler` 1997-2018、`tool-runtime-execute` 2020-2036 |
| `core/tools/src/index.lisp:892-893` | 向 `system-prompt` 注册 schema 提供者（`wire-schemas`） |
| `core/agent-loop/src/tool-calls.lisp:342-389` | 批次调度实际在这里：`execute-tool-calls` 按 `tool-runtime-execution-mode` 分组 |
| `core/agent-loop/src/dispatch-pool.lisp` | 并行组的 lparallel 池（`:parallel` 取剩余全部，`:exclusive` 自成一屏障） |

**目标接口（Lisp 侧命名）**

- `tool-executor` 协议：泛型 `tool-executor-describe (executor definitions)` → `(:schemas … :known-names …)`，
  `tool-executor-execute (executor batch-input)` → `tool-batch-result`；可选槽 `sections`（随执行器注册/释放的
  prompt section 列表）。
- 数据：`make-tool-batch-input (&key calls signal max-parallel-tool-calls agent tool-set log)`、
  `tool-batch-result`（`results`／`additional-contexts`／`concluded`）、`tool-call-result`（`call-id`／`result`）。
  `agent` 可缺省（服务直调）；`log` 缺省即不写根 call/result 事件。
- 服务：`tool-runtime-set-executor (registry ctx executor)`，每个 scope 一个，重复注册报错；卸载后该 scope 重新
  变成「无执行器」。`tool-runtime-executor (registry scope)` 读当前选择。
- 条件：`tool-executor-unavailable-error`（code `TOOL_EXECUTOR_UNAVAILABLE`）、
  `tool-batch-execution-error`（带 `partial`，排干后抛）。
- 调度：`execute-tool-batch` 进 `core/tools`，保留现有语义（head-of-line 提交、跳过调用补合成结果、
  失败即排干、`uncommitted-tool-calls-error`）。

**`core/tools` 文件重排**

| 新文件 | 来源 | 内容 |
|---|---|---|
| `src/executor.lisp` | 新写 | 协议、批次输入/结果结构、两个新条件、`execute-tool-batch` 的入口声明 |
| `src/pipeline.lisp` | 从 `index.lisp:1575-2036` 切出 | 三段式流水线（`prepare`／`dispatch`／`complete`）与 `tool-runtime-scheduler` |
| `src/batch.lisp` | `core/agent-loop/src/tool-calls.lisp:106-389` + `dispatch-pool.lisp` | 计划、分组、池、提交顺序、取消与补结果 |
| `src/index.lisp` | 余下 | 注册、scope 视图、restrict/guard、执行器选择、provider 注册 |
| `src/{ts,py}-types.lisp` | **移出**，见 PTC 系统 | 两个 SDK 渲染器只服务 PTC |

配套改动：`.asd` 组件表加 `executor`／`pipeline`／`batch`，`:depends-on` 去 `ptc-runtime`、加 `lparallel`
（`batch` 曾随 `agent-loop` 走 `util.threads`，迁移后由 `tools` 直接依赖其一，二者择一但要在 `.asd`
`long-description` 里写明选择）；`package.lisp` 去掉 `ptc-runtime` 的 7 个 import，`ts-types`／`py-types`
相关导出（`render-tools-sdk`、`render-tools-sdk-py`、`+ptc-sdk-languages+`）整体移交。

**新系统 1 `eikonal.harness.core.tool-executor-native`**

| 文件 | 内容 |
|---|---|
| `eikonal.harness.core.tool-executor-native.asd` | 依赖 `cordis`、`schemastery`、`eikonal.harness.core.tools`、`eikonal.harness.llm.llm`；`/tests` 子系统 |
| `src/package.lisp` | 导出 `native-tool-executor`、`make-native-tool-executor`、`native-tool-executor-describe`、`native-tool-executor-execute` |
| `src/index.lisp` | 类 + `describe`（`project-tool-schema`，不投影执行回调）+ `execute`（`execute-tool-batch`）+ cordis 插件入口（`apply` 里调 `tool-runtime-set-executor`） |
| `tests/` | 选择、重复注册报错、卸载后不可用 |

上游 `src/index.ts` 只有 35 行，原生执行器本身没有语义，全部行为在 `execute-tool-batch` 里——移植时照此保持薄壳，
不要在这里复制调度逻辑。

**新系统 2 `eikonal.harness.core.tool-executor-ptc`**

| 文件 | 从 `core/tools` 迁入 |
|---|---|
| `src/config.lisp` | `:max-parallel-sub-calls`（默认 10，含 `max-parallel-sub-calls-error`） |
| `src/ptc.lisp` | `create-run-code-tool`、`require-ptc-runtime`、`+ptc-transport+`（现 `index.lisp:2441` 一带） |
| `src/ptc-calls.lisp` | PTC 子调用 lane 与 `tools/ptc-dispatch-log`（现 `index.lisp:1385-1405`） |
| `src/ts-types.lisp`、`src/py-types.lisp` | 两个渲染器原文件整体搬走 |
| `src/errors.lisp` | `ptc-runtime-missing`、`sdk-renderer-missing`、`unsupported-runtime-language`、`run-over-not-dispatched` |
| `src/index.lisp` | `ptc-executor`：`describe` 只给 `run_code`；`execute` 走同一 `execute-tool-batch`；`sections` 注册 `tools:ptc-only` 与 `tools:sdk`；`reject` 拒模型直呼非 `run_code` 的名字 |
| 依赖 | `core.tools`、`ptc-runtime.ptc-runtime`、`core.system-prompt`、`core.session`、`llm.llm` |

`run_code` 传输留在 PTC 系统（上游也是「保留传输属于执行器，不进注册表」）：注册表只保留「保留名不可注册」
这一条不变式，`tool-runtime-register` 的 1294-1295 行校验原样保留。

**新系统 3 `eikonal.harness.test-support.tool-testkit`**

上游 92 行，只有工具定义与执行的夹具。批一只做两件事：把 `core/tools/src/testing.lisp` 的 `make-tool` 一族
挪过来（`core/tools` 保留兼容再导出一版，避免一次改 30 多个测试文件），并给批次用例提供「带 `when` 的定义」
与「计数执行器」两个新夹具。不追平上游的 `ToolTestkit` 形状，理由写进 `.asd` 的 `long-description`。

**`core/agent-loop` 的编辑**

1. `tool-calls.lisp` 只剩参数解析（105-110）与 `tool/call`／`tool/result` 行写入（57-99）；`%run-group`、
   `%commit-settled`、`execute-tool-calls` 与 `dispatch-pool.lisp` 整体迁走，`package.lisp:262` 的
   `execute-tool-calls` 导出删除。
2. `agent.lisp:622-635` 改为调 `tool-runtime-execute`（`core/tools` 的入口），批次输入带
   `:max-parallel-tool-calls`（配置仍在 `agent-loop`：`index.lisp:125-137`、`435-442`、`477-480`），
   实时改动只影响下一批。
3. 无执行器时以 `tool-executor-unavailable-error` 结束该步，不再有「配置缺省就 native」的兜底。
4. `.asd` 去掉不再使用的组件；`lparallel` 若随池迁走则从依赖里去掉。

**驱动**

- `boot/standard-driver/src/tree.lisp:271` 的 `("tools" "tool-runtime")` 之后加
  `("tool-executor-native" "tool-executor-native")`；PTC 行默认 `:disabled t`，与上游 `bundle/base` 一致。
- `boot/minimal/src/tree.lisp:140` 的 `tool-runtime` 条目之后同样加一条。
- 两档的 `+omitted-*-rows+` 理由表若因此变化，按 §4.6 的判据同时改。

**测试**

- `core/tools/tests/ptc.lisp` 整文件迁到 PTC 系统；`tests/execution-mode.lisp` 改测「执行器选择 + 分组」，
  不再测 `:mode` 配置。
- 新增批次用例：跳过调用补合成结果、`partial` 抛错、`log` 缺省不写根事件。
- `test-support/tool-testkit`（上游 92 行）提供 `make-tool-definition` 一类夹具，先只做 port 侧现有
  `core/tools/src/testing.lisp` 的收口，不追平上游 API。

### 8.2 A2 条件工具与按步准入

1. 定义加一个 `"when"` 键（函数，收 plist `(:agent :model-selection :signal)`）；`tool-runtime-register`
   （`index.lisp:1268-1299`）接第二参数 options（`:when`），与现有 `define-tool` 的选项分开——`when` 属于注册，
   不属于定义。
2. 新增 `tool-runtime-resolve (registry context)`：按 scope 视图逐个求值，任一抛错包成
   `tool-activation-error`（code `TOOL_ACTIVATION_FAILED`）并中止；结果是 `resolved-tool-set`
   （`dispose` + `view`，冻结：注册在求值后被替换或移除的名字不再可见）。
3. `tool-runtime-executable`（现 1136-1141 的 `tool-runtime-get`）、`tool-runtime-definitions`、
   `tool-runtime-schemas`、`wire-schemas`、`sdk-schemas`、`tool-runtime-execution-mode` 全部加可选
   `tool-set`；无 set 时只有无条件的注册可执行（其余答 `unknown-tool`）。
4. `system-prompt-assemble`（`core/system-prompt/src/index.lisp:709-802`）：瀑布载荷
   （`785-787` 的 `:tools`）移出，改由 provider 收集后**在瀑布之后**附加；监听器读到
   `(getf assembly :tools)` 变成 `nil`。全仓 `system-prompt/assemble` 监听器逐个改：工具过滤改成注册时的
   `when`，工具指引改成读 `context` 里的 `:tool-set`。
5. `core/agent-loop/src/agent.lisp` 的 `%pre-step`（336-365）改成：先 `resolve` 出 set，再 `assemble`
   （把 set 放进 context），再 `agent/pre-step`；批结束（628-635）后 `dispose`。
6. `plan/plan-mode/src/index.lisp:348` 改成带 `:when`（会话已进过 plan mode 的标志）；`exit-plan-mode-inactive-error`
   保留给直调，但常规请求不再列出该工具。上游同批把 `exit_plan_mode` 的披露时机写进了指南，注释同步。
7. 新错误类落在 `core/tools/src/errors.lisp`。`run_code` 是保留名、不可注册，所以条件工具里永远不会出现它——
   准入和 PTC 传输是两条独立的门。

### 8.3 A3 投影句柄

1. 新结构 `projection-handle`（`definition`、`cells`（eq 弱表，session → unit-cell）、`registry`、
   `disposed`）与 `projection-handle-state-of`／`projection-handle-dispose`。
2. `session-projection-registry-register`（`index.lisp:254-306`）返回值从 disposer 改为句柄；disposer 仍由
   `context-effect` 持有（fiber 卸载即释放），句柄里的 `dispose` 转调它。
3. **保留读**：句柄自带 cells，释放后仍按原 definition 折叠新事件；注册表内的 cells 仍只在存活期维护。
4. `snapshot`／`cached-snapshot`／`checkpoint`／`restore` 只看存活注册（不变），补一条「最后一个注册释放后
   单元退出快照/检查点」的用例。
5. `session-projection-registry-state-of`（328-340）标废弃但批一保留：全仓 32 个文件引用它，逐个在 §8.4
   的迁移里换掉，最后再决定是否删除。

### 8.4 A4 依赖重排

| 包 | 改动 |
|---|---|
| `core/agent` | 新增 `src/projection.lisp`，把 `core/agent-loop/src/index.lisp:178-234` 的 schema、fold 与 `+turn-boundary-projection-definition+` 整体搬来；`defservice`（`index.lisp:130-145`，现在无 `:inject`）加 `:inject (… session-projections)`；`initialize-instance :after`（`:147-167`）里注册并留句柄；导出 `turn-boundary-of`。`.asd` 加 `session.session-projection` 依赖与 `projection` 组件。 |
| `core/agent-loop` | 删 `index.lisp:178-234` 与 `:505-506` 的注册；`agent.lisp:174` 改读 `agent-registry-turn-boundary-of`；`package.lisp:212` 删导出；**8 个引用方**（`context/agent-instructions`、`deliverables/tool-present`、`goal/tool-goal`、`plan/plan-mode`、`preset/agent-preset-registry`、`session/session-title`、`session/session-title-first-prompt-llm` 及本包测试）改从 `core.agent` import。 |
| `interaction/user-approval` | `defservice`（`index.lisp:195-207`，现在无 inject）加 `:inject session-projections`；注册一个 `approval` 单元（策略覆盖 + 当前回合），`approval-service-override-of`（`:226-235`，现在是倒扫日志）改读句柄；`:approval/policy` 事件照写。**注意** `interaction/permission-presets` 已经把同一事件折进 `"permissions"` 单元（`:98`、`:247`、`:628-644`）：两者要么合并、要么明确分工（预设读策略、审批读覆盖），不能留两份同源状态。 |
| `llm/token-meter` | 三个注册（`index.lisp:328-330`）现在丢弃返回值，改成保留句柄；新增 `token-meter-context-pressure`（同步读 `contextPressure` 单元），替掉 `session-projection-registry-state-of` 直读。 |
| `preset/agent-preset-registry` | 补 `preset-for-session`（上游 `ctx.agentPresets.presetForSession`），让消费方不再经注册表读 key。 |

迁完再核一遍 `session-projection-registry-state-of` 的引用面（`terminal/terminal-bash`、`subagent/subagent`、
`subagent/tool-subagent`、`interaction/permission-presets`、`context/time-context` 仍有），能换句柄的换，
换不了的记进 §4.3。

### 8.5 提交顺序

| # | 内容 | 理由 |
|---|---|---|
| 1 | A3 句柄（含保留读用例） | 纯内部，后续三步都靠它 |
| 2 | A4 迁移（agent／agent-loop／approval／token-meter／preset） | 跨 8 个引用方，早做早暴露 |
| 3 | A1 的 `core/tools` 侧：协议、`pipeline.lisp`、`batch.lisp`、`set-executor`，先内联一个 native 默认保住编译 | 不拆包也能先绿 |
| 4 | 拆出 native 系统 + 两档驱动加行 | 有 1～3 打底，这步只搬空壳 |
| 5 | A2 条件工具（定义、resolve、set 贯穿、瀑布载荷、plan-mode） | 依赖 3 的 `tool-set` 通道 |
| 6 | 拆出 PTC 系统（配置、传输、两个渲染器、两个 section） | 依赖 5 的准入与 3 的协议 |

每步结束跑一次 §8.0 的 2、3 两条；第 4、6 步后加跑伞表 `--check`，并在同一提交里改 §零、§一、§4.6 的计数。

**进度**

| 提交 | 状态 | 证据 |
|---|---|---|
| 1 A3 句柄 | 2026-10-25 落地（工作树，未提交） | `session.session-projection` 91/91；`core.agent-loop` 2432/2432 |
| 2a A4 回合边界归属 | 2026-10-25 落地（工作树，未提交） | `core.agent` 103/103；`core.agent-loop` 2432/2432；七个引用方与两档驱动见下 |
| 2b A4 依赖重排 | 2026-10-25 落地（工作树，未提交） | `user-approval` 93/93；`token-meter` 70/70；`agent-preset-registry` 174/174 |
| 3a A2 准入数据面 | 2026-10-25 落地（工作树，未提交） | `core.tools` 2106/2106；`core.agent-loop` 2432/2432 |
| 3b A2 准入行为面 | 2026-10-25 落地（工作树，未提交） | `core.system-prompt` 161/161；`core.agent-loop` 2436/2436；`plan-mode` 121/121 |
| 3c A1 批次下沉 | 2026-10-25 落地（工作树，未提交） | `core.tools` 2106/2106；`core.agent-loop` 2436/2436（行为不变） |
| 3d A1 执行器接缝 | 2026-10-25 落地（工作树，未提交） | `core.tools` 2120/2120（含 6 条新用例）；`core.agent-loop` 2436/2436；`plan-mode` 121/121 |
| 3e A1 原生执行器系统 | 2026-10-25 落地（工作树，未提交） | 新系统 6/6；standard-driver 136/136（0 inactive）；minimal-driver 66/66 |
| 3f A1 PTC 执行器 + 退役 `:mode` | 2026-10-25 落地（工作树，未提交） | `core.tools` 2120/2120；`core.agent-loop` 2436/2436；`agent-tool-presentation` 13/13 |
| 3g A1 PTC 独立系统 | 2026-10-25 落地（工作树，未提交） | 新系统 8/8；`core.tools` 2120/2120（PTC 用例改挂新系统的行） |

1 号提交的实际形状：`session-projection-registry-register` 现在答 `projection-handle`
（`definition`／`cells`／`release`／`released-p`），`projection-handle-state-of` 拿句柄自带的 cells 折叠
（释放后仍读得到释放之后追加的事件），`projection-handle-dispose` 幂等，fiber 卸载也会把句柄标成已释放。
内部把 `%cell-for (session registration)` 泛化成 `%cell-in (session definition cells)`，注册表与句柄共用同一套
惰性折叠，于是「保留读」不是第二套实现。`session-projection-registry-state-of` 行为不变（仍答两值），
只是不再是唯一读法——它的迁移留给 2 号提交。三个直接用 disposer 的测试改调 `projection-handle-dispose`
（`session/session-projection/tests/registry.lisp`、`core/agent-loop/tests/{inbox,suite}.lisp`），
另补两条用例：释放后继续折叠、重复释放无副作用。

2a 的实际形状：`turnBoundary` 的定义连同 schema、fold 从 `core/agent-loop/src/index.lisp` 搬到新的
`core/agent/src/projection.lisp`（73 行），`AgentRegistry` 现在 `:inject session-projections`、在
`initialize-instance :after` 里注册并留句柄，导出 `agent-registry-turn-boundary-of`；`agent-loop` 不再注册它，
`make-react-loop-agent` 改经该服务读上一回合。七个测试包改从 `core.agent` import 定义
（`tool-present`、`agent-instructions`、`tool-goal`、`plan-mode`、`agent-preset-registry`、`session-title`、
`session-title-first-prompt-llm`），三个把 registry 单独挂起来的夹具补挂 projection 注册表
（`core/agent/tests`、`core/agent-loop/tests` 的 `loop-ctx`、`terminal/terminal/tests`）——`inject` 让「只挂
registry」的旧夹具停在 inactive，这是本提交唯一的行为外溢。

2b 的实际形状：三个服务都改成「注册一个单元、留一个句柄、只经自己读」。

- `interaction/user-approval`：新增 `approvalState` 单元（`:policy` + `:turn-open`，`state-version 1`，
  与上游 `approvalStateDefinition` 同形），服务 `:inject session-projections`、在 `initialize-instance :after`
  里注册并留句柄；`approval-service-override-of` 与审计对的前置判断（原 `%has-open-turn` 的倒扫）都改成
  读 `%state-of`。**一处行为更正**：策略现在来自投影 fold，不再是每次读都扫日志。测试侧给 `load-plugin`
  加了 `ensure-projections`（组合缺注册表就先挂一个），两个直接 `make-instance` 的用例显式走它。
  单元状态里的策略存**线上字符串**（`"ask"`／`"never"`），不是关键字：状态要进投影缓存、经 JSON 读回，
  而关键字往返会变成同名串——`schema-const :ask` 只认关键字，恢复时必然 `expected ASK but got ask`。
  `policy-wire`／`policy-keyword` 在边界转换，公开 API 仍是关键字。已用一次 CPR（checkpoint → JSON →
  keywordize 键 → restore）验证：行被当作可用行、`(:POLICY "ask" :TURN-OPEN T)` 通过校验。
- `llm/token-meter`：三个注册改留句柄，新增 `token-meter-runtime-context-pressure`（上游
  `ctx.tokenMeter.contextPressure(session)` 的对应物），host 侧不必再读注册表键。
- `preset/agent-preset-registry`：注册时留句柄，新增 `agent-preset-registry-preset-for-session`
  （上游 `ctx.agentPresets.presetForSession(session)`）。

**同类风险（待核）**：`interaction/permission-presets` 的 `permissions` 单元 schema 也用
`schema-const` 约束关键字（`:read-only`／`:never` 等），状态里若出现关键字值，JSON 往返后同样会在
`restore` 的 schema 校验里失败。本轮没有构造出它的完整状态做实证（它的状态还要 `:preset` 等字段），
下一轮连同 2c 一起验；若成立，处置方式与 approval 相同：持久状态存串、边界转换。

3a 的实际形状（A2 的 registry 侧，还不接线）：工具定义不变，**注册**多一个可选 `:when`
（谓词，收 `(:agent :model-selection :signal)` 的 activation plist），存在 `%tool-layer` 的
`conditions` 表里——可用性是注册的属性，不是定义的：同一个定义可以在一个部署里被门控、在另一个里无条件挂载。
`view` 把条件按与定义相同的遮蔽规则合并（近层重注册成无条件会清掉远层的门），所以 `tool-runtime-get`
仍然只看可见性。新 API：`tool-runtime-resolve` 每步求值一次、答 `resolved-tool-set`（冻结的
name→definition，`resolved-tool-set-view` 会重验身份，`resolved-tool-set-dispose` 关集合），
`tool-runtime-executable` 有集合时按集合判、没有集合时只有无条件的注册可执行。条件失败包成
`tool-activation-error`（`harness.error` 根，code `TOOL_ACTIVATION_FAILED`，带原 cause），
`tool-executor-unavailable-error`（`TOOL_EXECUTOR_UNAVAILABLE`）与 `tool-batch-execution-error`
（带 `partial`）一并落好；`tests/activation.lisp` 九条用例覆盖准入/排除/失败/关闭集合/注册后移除。

**顺带修的一处回归**：3 的 `user-approval` 变成必需 `session-projections` 之后，`core/tools` 的
approval 夹具（`asking`）只挂了服务、没挂注册表，服务停在 inactive，15 条 approval-dispatch 用例
记成 `ASKED = 0`。夹具补挂注册表后 `core.tools` 2106/2106。这条是本轮跑全套才暴露的——以后改
服务依赖必须连同其它切片的套件一起跑。

3b 的实际形状（接线）：`%pre-step` 在**装配之前**用 `tool-runtime-resolve` 求出本步的准入集合
（上下文 `(:agent agent :model-selection selection :signal)`，selection 取 agent 的 provider/model），
把它放进 `assemble-context-for` 的 `:tool-set`，并在替换/回合结束时 `resolved-tool-set-dispose`——
集合挂在 `react-loop-agent` 的 `step-tool-set` 槽上，回合收尾（`%kick` 的 unwind）与下一次 pre-step
都会关掉上一份。`system-prompt-assemble` 的瀑布载荷按上游 rc.2 的 `PromptPresentation` 拆开：监听器
只看到 sections/contexts/variables，返回的 `:tools` 被丢弃，工具声明一律由执行器注册的 provider 产出
（`wire-schemas` 接 `:tool-set` 过滤，`known-names` 仍是全量，供顺序校验用）。`plan-mode` 的
`exit_plan_mode` 改成注册时带 `:when`：会话第一次进入 plan mode 的步骤起披露，并且按会话latch住，
离开 plan mode 不撤回（用例 `discloses-the-exit-tool-only-after-plan-mode-is-entered`）。

3c 的实际形状（A1 的第一步）：批次调度连同它跑的 worker 池，从 `core/agent-loop` 搬到
`core/tools`——`batch.lisp`（原 `tool-calls.lisp` 的 389 行，入口改名 `execute-tool-batch`）与
`dispatch-pool.lisp`（原样，池名从 agent-loop 改成 tools），`+default-max-parallel-tool-calls+`
与两个批次错误（`uncommitted-tool-calls-error`、`dispatch-timeout-error`）一并落到工具层。
`core/tools` 因此接 `lparallel` 与 `eikonal.harness.util.threads`，组件顺序 `index` → `dispatch-pool`
→ `batch`。`core/agent-loop` 只留一个五行的 `execute-tool-calls` 包装，`package.lisp` 把池、常量、
两个错误 import 进来再 export，所以循环与既有测试的调用点一个没改；`constants.lisp` 变成空文件
（值随池走，import 就是定义）。验收是行为不变：`core.tools` 2106/2106、`core.agent-loop` 2436/2436。

3d 的实际形状（A1 的接缝）：新增 `executor-protocol.lisp`（两个 `defgeneric`：`tool-executor-describe`
答 `(:schemas :known-names)`，`tool-executor-execute` 收 batch-input plist 答 `(:concluded p)`）与
`executor.lisp`（`tool-executor` 基类、`native-tool-executor`、`make-native-tool-executor`、
`tool-runtime-executor`／`tool-runtime-set-executor`／`tool-runtime-clear-executor`）。**声明开始由执行器产出**：
`wire-schemas` 的 native 分支改调 `tool-executor-describe`（`known-names` 仍由注册表给，顺序校验不看准入）；
**派发开始按准入**：batch 把 `:tool-set` 拷进每次调用的 exec，`resolve-execution` 与 `create-execution`
改走 `tool-runtime-executable`。agent-loop 的 `execute-tool-calls` 只解析执行器并转交，`%step` 把本步的
set 传进去；没有执行器时按 `tool-executor-unavailable-error` 失败。
`tool-runtime-set-executor` 只允许一次显式选择（`tool-executor-conflict-error`），disposer 恢复内建 native。

**一处链路漏接（跑跨包套件才暴露）**：`create-execution` 会把入参重建成 `exec` plist，我起初只在入参上加了
`:tool-set`，于是准入在 `prepare` 之后的每个阶段都读不到——`plan-mode` 的 5 条直接调用用例因此答
`unknown tool`（而不是走到自己的拒绝分支）。`exec` 的 base plist 补上 `:tool-set` 之后 121/121。

3e 的实际形状：新增 `core/tool-executor-native/`（`.asd` + 两源文件 + 套件），一个 `defplugin` 把
`tool-runtime-set-executor` 包进 `context-effect`，所以卸载时回到内建 native；执行器类本身仍在
`core/tools`（上游那个 35 行的包也只做这件事，类在它的批次子路径里）。两档驱动各加一行：
standard 的 `(row "tool-executor-native" "native-tool-executor")` 与 minimal 的对应条目，驱动 `.asd`
各加依赖；standard 的行数口径 53→54、`+post-baseline-host-rows+` 3→4（第四行是上游 0.2.1 的执行器行），
`+host-face-ids+` 同步。伞表因此 203→204／181→182，§零、§一、§二、§4.6、§8.0 的计数已改。

3f 的实际形状：执行器协议加 `tool-executor-mode`（基类默认 `:native`，`native-tool-executor` 显式答
`:native`）；新增 `ptc-executor`（`describe` 只给 `run_code`，`execute` 走同一条批次）与插件
`ptc-tool-executor`。**`tool-runtime-set-executor` 成为模式的唯一写者**：选中 PTC 执行器时把
`%default-mode` 置 `:ptc` 并注册 `tools:ptc-only`／`tools:sdk` 两个 section，disposer 撤回自己加的那两个
并恢复内建 native。`+config-schema+` 删掉 `:mode`（0.2.1-rc.3 的字段退役），`initialize-instance` 不再按
模式注册 section；装配、派发拒绝、SDK 渲染仍按 `mode-for` 读，所以行为不变，只是**执行形式由组合挂哪一行
决定**。

3g 的实际形状：新系统 `core/tool-executor-ptc/`（`.asd` + `src/{package,index}.lisp` + `tests/`），
`ptc-executor` 类、`make-ptc-executor` 与插件 `ptc-tool-executor` 从 `core/tools` 搬过去；`describe` 改调
工具层新导出的 `tool-runtime-transport-schema`（传输工厂按上游留在 `dsh-tools/src/ptc.ts`，所以留在
`core/tools`）。`core/tools` 的套件改为依赖新系统、PTC 用例按新包名挂行。伞表 204→205／182→183。

**还留在工具层的**（新系统 `.asd` 的 long-description 已写明）：两个 SDK 渲染器（`ts-types`／`py-types`，
1022 行）、`tools:ptc-only`／`tools:sdk` 两个 section，以及 `present-as`。它们读 `mode-for`／
`sdk-schemas`／`require-ptc-runtime`，要搬得先加 `tool-executor-sections` 这类钩子；这是纯打包，
行为已经就位，留作批一之后的整理。

**测试跟着契约走**：tools 的 `ptc-mounted` 改为「挂 `ptc-tool-executor` 行」而不是传 `:mode`；
`a-mixed-both-mode-is-rejected` 换成「第二个执行器选择被拒」；`a-ptc-mode-without-a-runtime…` 改成
「选了 PTC 但没运行时」；`run-code-captures…` 显式挂 PTC 行。`agent-tool-presentation` 里那条
`presents-both-forms-when-asked-for-both` 是**本来就失效**的（`+tool-presentation-modes+` 早没有 `:both`），
改成断言退役的 `:both` 在挂载时被拒。

**新增系统还得登记**：`~/quicklisp/local-projects/system-index.txt` 是 quicklisp 查找本地系统的索引，
新目录不进去 `ql:quickload` 就报 SYSTEM-NOT-FOUND（`ql:register-local-projects` 会重扫）。本轮手动加了
一行，之后每加系统都要么重扫、要么补行。

**一处 CLOS 坑（值得记）**：把内建的安装写成第二个 `initialize-instance :after` 方法会**替换**注册表自己那个
同名同特化的方法（CLOS 按 qualifier+specializers 覆盖，不叠加），结果 `%layers` 一直是 NIL、整个套件
144 条失败。改成 `tool-runtime-executor` 首次读取时惰性安装，`tool-runtime-clear-executor` 之后不再
自愈（「没有执行器」是契约里名状的状态）。

**两处测试改判**（都是契约变更的正当结果）：`core/system-prompt` 的
`canonicalizes-before-the-assemble-waterfall` 改成断言瀑布拿不到 `:tools`、且最终装配仍是规范化后的
provider 列表；`core/agent-loop` 的 `keeps-each-local-header-distinct…` 与 `plan-mode` 的
`leaves-foreign-assemble-additions-alone` 里「监听器往装配里塞工具」那半段改成断言**被丢弃**。

**2b 留下的**：`tool-present`、`agent-instructions`、`agent-preset-registry`、`tool-goal`、`session-title`、
`plan-mode` 六个源包仍按注册表键 `"turnBoundary"` 读，而不是上游的 `ctx.agents.turnBoundaryOf(session)`；
单位现在由 `agent` 拥有，只要组合挂了 `agent` 就读得到，但仍是「绕过属主读别人的键」。这一步（2c）要把
`+agents-service-name+` 加进这六个包的 inject 与测试夹具，下一轮做。



**补：workflow 一族补齐（2026-10-25，批二收口之后）**

按“真缺口补齐”的要求，把唯一一处**功能级缺口**补上：`workflow/workflow`、`workflow-ptc`、`tool-workflow`
此前只有决策代码、没有任何可挂载入口（三个包 grep 不到 `defplugin`／`defservice`，两档驱动都标 cut）。现在：

- `workflow/workflow`：seam 补齐——`workflow-meta` 与 `workflow-meta-from-json`（kebab-case 名、单行描述、
  phases 校验）、`workflow-error`（11 个稳定 code + fatal 标志，从 workflow-ptc 上移）、抽象类
  `workflow-engine-base`（带 `workflow-engine-start` 与 `workflow-emit-event`，事件经 cordis 广播且整体容器化：
  一个进度监听器失败不会带走脚本）、`+workflow-engine-service-name+`（服务名归 seam 所有，避免跨包同一名字
  两个符号的老坑）。
- `workflow/workflow-ptc`：新增 `plan.lisp` 与 `engine.lisp`——**计划解释器**与插件 `workflow-ptc`，提供
  `workflow-engine` 服务。计划是 JSON 数据：`agent`／`parallel`／`pipeline`／`phase`／`log` 五种步骤；子代理通过
  `subagent` seam 启动，默认 runner 可被部署替换；上限 `maxTotalAgents`（默认 1000）与 `maxItemsPerCall`
  （默认 4096）；一次 `start` 发一个 `workflow/start`、一个 `workflow/end`，失败/取消按 `:error`／`:cancelled` 落定。
- `workflow/tool-workflow`：新增模型面 `workflow` 工具（参数 `meta` + `plan`）、显式请求才使用的指引段、结果渲染
  （复用既有 `render-workflow-result` 与 `stop-reason-error`）。

**与上游的三处语义差异**（都写在各自文件头）：

1. **计划代替脚本**：上游在 VM realm 里跑 JavaScript，本仓没有 JS 引擎，且在 harness 进程里 eval 模型写的代码
   等于开一个沙箱口子；因此编排以 JSON 计划表达，同能力、零代码执行。工具描述里就地写清五种步骤。
2. **串行执行**：`parallel` 按计划顺序跑并返回同样形状的数组——本仓 agent loop 与会话状态是单线程的
   （§4.4），真正的并发是组合的取舍，不是这个引擎的。
3. **pipeline 的阶段拿“当前项作为上下文”**：计划算不出提示词，所以引擎把当前项的 JSON 追加到阶段提示词后；
   上游的阶段函数自己拼。

**怎么挂**（标准档仍按上游口径 cut 掉整个家族，但现在是“可挂”）：

```lisp
(row "workflow-engine" "workflow-ptc")   ; 提供 workflow-engine 服务
(row "tool-workflow"   "tool-workflow")  ; 需要 tools + system-prompt
```

与 eikonal 的既有工具**同名冲突**：eikonal 自己在 `code/chat/harness/harness.lisp:498` 注册了名为
`"workflow"` 的顺序工作流工具。**已按 Lisp 风格改名挂上**：eikonal 的 `+workflow-rows+` 把引擎与工具作为
`workflow-ptc`／`tool-workflow` 两行挂进标准档，工具名 `workflow-plan`（kebab-case），与原生 `workflow`
并存——线性串联用 `workflow`，扇出编排用 `workflow-plan`。为此 `tool-workflow` 的指引段改成按配置名插值
（`workflow-guidance`），否则它会对模型说“用 workflow 工具”而实际名字是另一个。
eikonal 侧实测：标准树挂起后工具列表含 `workflow-plan` 与 `workflow`，指引段出现 “workflow-plan tool”，
`audit-tree` 为空，拆树干净退出。

**工具名的 Lisp 风格（2026-10-25，同批）**

eikonal 的模型面工具名统一成 kebab-case，为此给三个 port 插件加了**只改名字**的配置（缺省仍是上游名，
模型面 API 的默认值不动）：`tool-subagent-control` 的 `:send-message-tool-name`／`:interrupt-agent-tool-name`、
`tool-subagent-list-agents` 的 `:tool-name`、`tool-working-directory` 的 `:tool-name`。eikonal 里：
`subagent-fork`、`send-message`、`interrupt-agent`、`list-agents`、`working-directory`、`editor-buffers`／
`editor-read`／`editor-write`（后三个是 eikonal 自己的工具，连同提示词、fold 标签、README 与审计脚本一起改）；
`tool-working-directory` 是驱动树里的行，eikonal 用 `:patches` 按 id 改名。

坑记一笔：同一包里 `resolve-tool-names`／`+config-schema+` 各被 index 与 list-agents 定义了一次，后加载的
悄悄覆盖前一个，症状是“配置给了却不生效、工具名变 NIL”——重命名后解决。另外，描述文本里原本写死的
`send_message`／`interrupt_agent` 改成按角色称呼（“a message send”“the control tool”），否则改名后模型读到的
是同名但不存在的工具。

验证：port 侧 `subagent.tool-subagent-control` 66、`session.tool-working-directory` 11、
`subagent.tool-subagent` 252、`boot.standard-driver` 136、workflow 两套 35／79；两个伞照旧。
eikonal 侧标准树实测工具名全 kebab：`("working-directory" "send-message" "interrupt-agent" "list-agents"
"subagent" "subagent-fork" "workflow-plan" "workflow")`，`check-chat-harness` 63/63、`check-editor-tools` 27/27、
`check-chat-fold` 62/62（`audit-tools` 需要 CLIM 窗口，headless 跳过）。

验证：`workflow.workflow` 17、`workflow.workflow-ptc` 79（新增 7 条引擎用例）、`workflow.tool-workflow` 35
（新增 5 条端到端用例）、`boot.standard-driver` 136；两个伞 208 = 186 + 22 加载通过。

**批二收口（2026-10-25）**

§8.6 的十组增量逐组落地，另加三处途中发现的上游项。最终状态：

**已落地（12 组）**，每组证据见上面 §九 的表格：

1. `context/agent-instructions`：每条链各自预算（#6400）——`context.agent-instructions` 266。
2. `jobs/tool-jobs`：完成通知内联未读输出（`inlineOutputBytes` 默认 2048）+ `job_output` 的 wait 遇用户 steer
   让出——`jobs.tool-jobs` 167；底下的 peek／claim 原语在 `jobs.jobs-local` 214。
3. `subagent/tool-subagent`：`modelSelectionSettings` → `modelSelection`——252。
4. `fs/fs-local` 的 `~` 展开——403；`shell/tool-bash-persistent` 的 `set +H`——118。
5. `web/web-fetch-http` 去地址解析器与私网拦截——78；`web/tool-web` 的 `searchSummaryMaxChars`——231。
6. `web_fetch` 按 provider readiness 准入——`web.web` 33、`web.tool-web` 235。
7. `compaction/compaction-basic` 换模型先压缩 + 定价带 header——242。
8. `util/plugin-detail` 新系统——67。
9. `util/time` 新系统 + schedule 接上（两条稳定诊断）——53、284。
10. `util/official-bundles` 从 app-boot 拆出——13、335。
11. `cordis-timer` 对齐 timer 1.1.7 的 dispose 守卫——32。
12. `subagent` 的修复：`policy-wire` 接受 wire 串、`tool-subagent` 注册改 `context-inject`、两处投影读取降级——
    1083。

**两处不适用**（上游的层移植仓刻意没有，已在上文记档）：`schedule` 的 `deleteInactive`／`resolve-agent`
（Host remote 与会话控制器层）、`sdk/protocol` 的 `approval/request`（server→client 类型化方法表）。

**两处顺延**：`experimental/subagent-oar` + `tool-subagent-oar`（约 3000 行、上游标为 experimental，§8.6 里也是
“可选”）；`ptc-runtime-node` 的 per-call 绑定等待（上游是 410+/587- 的握手重写，引入 `rpc.ts` 与
`connection.ready()`，去掉 pending 集合的 drain；移植仓的 Node 运行层是另一套 channel 实现，需要先设计对应的
connection/rpc 抽象再搬）。两者各自成批。

**收口判据**：本批涉及的全部套件与两个伞都绿——`agent-instructions` 266、`jobs-local` 214、`tool-jobs` 167、
`tool-subagent` 252、`fs-local` 403、`tool-bash` 206、`tool-bash-persistent` 118、`web-fetch-http` 78、`web` 33、
`tool-web` 235、`compaction-basic` 242、`plugin-detail` 67、`time` 53、`schedule` 284、`official-bundles` 13、
`app-boot` 335、`cordis-timer` 32、`token-meter` 70、`agent-loop` 2436、`core.tools` 2120、两档驱动 136／66；
伞表 208 = 186 + 22，`--check` 通过。

**批一收口（2026-10-25）**

§8.0 的四条判据现状：

1. 伞表 `--check` 通过，**205 = 183 核心 + 22 宿主**（新增 `tool-executor-native`、`tool-executor-ptc`）。
2. `eikonal.harness`（183）与 `eikonal.harness.host`（22）均加载通过。
3. 判据列的十二个套件全绿：`core.tools` 2120、`core.agent-loop` 2436、`core.agent` 103、
   `core.system-prompt` 161、`session.session-projection` 91、`interaction.user-approval` 93、
   `llm.token-meter` 70、`preset.agent-preset-registry` 174、`plan.plan-mode` 121、
   `core.tool-executor-native` 6、`core.tool-executor-ptc` 8、`boot.standard-driver` 136、
   `boot.minimal-driver` 66。
4. 两档驱动 `inactive-entries` 为空（驱动套件断言）。

四件骨架的结果：**A3 句柄**、**A4 依赖重排**、**A2 条件工具（数据面／声明面／派发面／plan-mode 披露）**、
**A1 执行器插件化（批次下沉、协议、native 与 PTC 两个系统、驱动行、`:mode` 退役）**。留下的三处已知差异
都记在上文：2c 的六个源包仍按注册表键读 `turnBoundary`；PTC 的渲染器与两个 prompt section 仍住在
`core/tools`；`test-support/tool-testkit` 没有独立成系统。批二（§8.6 的十组增量）另开目标。

## 九、批二：对齐 rc.3 的非骨架增量

批一（§八）收口后，§8.6 列的十组增量按主题逐批做。每组只改一个包、跑它自己的套件加相邻套件，
不重排系统边界，所以伞表不变（205 = 183 + 22）。

| 组 | 状态 | 证据 |
|---|---|---|
| `fs/fs-local`：请求路径的 `~` 展开 | 2026-10-25 落地 | `fs.fs-local` 403/403（新增一条） |
| `shell/tool-bash-persistent`：`set +H` | 2026-10-25 落地 | `shell.tool-bash-persistent` 118/118（新增两条断言） |
| `web/tool-web`：`searchSummaryMaxChars`（默认 800） | 2026-10-25 落地 | `web.tool-web` 231/231（新增三条） |
| `context/agent-instructions`：每条链各自预算 | 2026-10-25 落地 | `context.agent-instructions` 266/266（新增一条差分用例） |
| `util/official-bundles`：从 `boot/app-boot` 拆出 | 2026-10-25 落地 | 新系统 13/13；`boot.app-boot` 335/335 |
| `jobs/jobs`：未读输出的 peek／claim 原语 | 2026-10-25 落地 | `jobs.jobs-local` 214/214（新增三条） |
| `jobs/tool-jobs`：完成通知内联未读输出 + `inlineOutputBytes` | 2026-10-25 落地 | `jobs.tool-jobs` 163/163（新增四条、改一条） |
| `jobs/tool-jobs`：wait 遇用户 steer 让出 | 2026-10-25 落地 | `jobs.tool-jobs` 167/167（新增两条） |
| `subagent/tool-subagent`：配置项改名 `modelSelection` | 2026-10-25 落地 | `subagent.tool-subagent` 252/252 |
| `web/web-fetch-http`：去掉地址解析器与私网拦截 | 2026-10-25 落地 | `web.web-fetch-http` 78/78（删掉 12 条网络策略用例） |
| `cordis-timer`：timer 1.1.7 的 dispose 守卫 | 2026-10-25 落地 | `cordis-timer` 32/32（新增一条） |
| `util/plugin-detail`：新系统（详情文档、图片、文件源） | 2026-10-25 落地 | 新系统 67/67 |
| `util/time`：新系统（即时／日历词汇）+ schedule 接上 | 2026-10-25 落地 | 新系统 53/53；`schedule` 284/284 |
| `compaction/compaction-basic`：换模型时先压缩 + 定价接口带 header | 2026-10-25 落地 | `compaction.compaction-basic` 242/242（新增三条） |
| `web/web` + `web/tool-web`：`web_fetch` 按 provider readiness 准入 | 2026-10-25 落地 | `web.web` 33/33；`web.tool-web` 235/235（新增各一条或两条） |
| A4 回归清理：注册表守卫 + 测试组合补挂投影 | 2026-10-25 落地 | 七个包恢复全绿（见下） |

- **`agent-instructions` 的双链预算**：发现阶段给文件打 `:chain`（`~/.dsh/AGENTS.md` 是 `:user`，
  root→cwd 走到的都是 `:project`），`render-agent-instruction-set` 按链分组、**每组各用一份 `maxBytes`**
  渲染再拼接；未打标签的文件归入同一条匿名链，所以只给裸列表的调用者行为不变。这实现的是上游 #6400：
  两条链都在时总量可达配置值的两倍；反过来，若按并集预算，一个啰嗦的仓库会挤掉操作者自己的全局文件。
  差分用例：同样两个文件，带链时都留下、都不截断；去掉 `:chain` 后同预算下更宽的那条被 `:omitted`。

- **`official-bundles` 拆包**：`official-bundles.lisp` 从 `boot/app-boot` 搬到新系统
  `util/official-bundles`（两个 on-demand 条目 + 标题/描述/内联图标，仍是数据），app-boot 的两个组件
  （源与测试）一并移除，目录里的旧文件删掉，测试随包搬到新系统的套件。伞表因此 **206 = 184 + 22**；
  §零、§一、§二、§4.6、§8.0 的计数同步。（上游同批把 plugin-manager 的受保护包列表也放进了这个包，
  移植仓还没有那份列表，等做 plugin-manager 的视图字段时一起引。）

- **jobs 的 peek／claim**：`tracked-job` 多一个 `pending-output` 槽（哨兵 `+no-peeked-output+` 区分「没 peek 过」
  与「peek 到了空串」）。`job-registry-peek-output` 第一次把生产者的 delta 抽干并停在 job 上，之后重复 peek
  答同一段文字；`job-registry-read` 优先认领这段（不会丢）；`job-registry-claim-peeked-output` 供完成通知
  内联时取走。活着的 **最终输出型** job 不缓存 peek 结果，否则结算到达的 outcome 会被一句「还什么都没」挡掉。
  三条用例钉住：peek 两次同一段、read 认领、claim 后 read 重新问生产者；最终输出型的 peek 在结算后答
  outcome。
- **A4 回归清理**：批一把 `turnBoundary` 收进 `AgentRegistry` 后，`agent-registry` 的构造要投影服务；一批
  测试组合只挂 agent-registry 不挂投影，于是 `%REGISTRATIONS NIL`／`%STORE NIL` 报错。修法三条：
  ①注册表构造在服务缺席时不注册单元（`turn-boundary-of` 答 NIL），直接 `make-instance` 的组合不再炸；
  ②`tool-subagent` 的 route-policy 注册改走 `context-inject`，没投影就只是「没记录策略」；
  ③七个包的测试 harness 补挂 `session-projection-registry`（加 `.asd` 依赖、用限定符号）。恢复全绿的：
  `jobs.jobs-local` 214、`jobs.tool-jobs` 152、`shell.tool-bash` 206、`skill.tool-skill` 98、
  `interaction.tool-ask-user` 64、`interaction.user-questions` 68、`compaction.compaction-image-offload` 192、
  `subagent.subagent` 1083。另修 `policy-wire` 接受字符串（续跑日志里 `approval/policy` 是 wire 串），
  以及 `subagent` 的两处投影读取在服务缺席时降级。

- **通知内联**：`fit-completion-notice` 现在接 `:unread` 与 `:inline-bytes`，答两个值（文本、是否内联）。
  文本形状：`background job <id> (<kind>: <label>) finished <status>.` 后面接三种之一——`Output:` + 未读输出
  （放得下时）、`No new output.`（没有输出）、`Read its output with job_output.`（放不下，走原来的有界截断）。
  上限是 `inlineOutputBytes`（默认 2048）与生产者 `outputLimitBytes` 的较小者；`0` 关闭内联。标签只取首行、
  上限 120 字符。只有**内联时**才 `claim` 掉 peek 的文本，所以没内联的输出仍能被 `job_output` 读到——
  两条新用例分别断言「内联后 read 为空」和「放不下时 read 仍拿到那段输出」。监听器把 owner 作为 caller
  传给 peek／claim（否则触发 `JOB-FOREIGN-ACCESS-ERROR`，`ignore-errors` 会把它吞成「没有输出」）。
- **一个值得记的包错误**：`jobs-local` 的 `defmethod` 用了没 import 的符号，于是 CL 在 `jobs-local` 里新建了
  一个同名泛型——`jobs-local` 自己的用例（测试包也从 `jobs-local` import）照样通过，但 `tool-jobs` 调的是
  `jobs/jobs` 里那个只有默认方法的泛型，报「does not implement peek-output」。修法是给 `jobs-local` 的
  `:import-from` 补两个名字。**新泛型的实现在消费包里必须 import 它的符号**，否则静默分叉。

- **wait 遇 steer 让出**：`job_output` 的 `wait: true` 不再是一次整段阻塞，而是把总时限切片（每片 100ms）后
  循环：每片结束看三件事——job 结算了、**当前步**有用户消息排队（chat steer）、还是到了总时限；steer 优先于
  等待，此时把 `steered: true` 放进工具输出，状态行渲染成 `[status: running, user steered]`。只为**下一步**排队
  的输入（`next-turn`）不算让出——用户排给下一轮的话不是"现在别等"。移植仓的 inbox 是投影状态、不是通道，
  所以用切片轮询而不是事件；100ms 既够及时也不会空转。两条用例分别钉住「steer 让出且 job 仍在跑」与
  「下一轮的输入不让出」。

- **`modelSelection` 改名**：部署配置键 `:model-selection-settings` 改成 `:model-selection`，四条错误文案里的
  `modelSelectionSettings` 一并改成 `modelSelection`，测试与 `.asd`／包注释同步。改名不动行为：这个开关仍然表示
  「允许顶层 Session 为子代理选路由」，决定的是 `model-selection-enabled` 定义与它捕获的路由策略。
  **`modelDiscovery` 没有跟着落**：上游把这个能力放进 `agentOptions` 广播给子 Session；移植仓的
  `resolve-child-agent-options` 只合并 provider／model／effort／max-tokens／subagent-depth，没有能力位，
  而 `list_subagent_models` 本来就是随定义按策略注册的（`list-models.lisp`，套件已有），多一个无人读的开关
  只会是死配置。等移植仓的 `agentOptions` 真需要广播能力位时再加。

- **web_fetch 不再做地址预检**：上游 #2f01ad549c（`fix(web)!: let web_fetch reach non-public destinations`）的理由是
  —— 按主机名解析、拒绝非公网答案、再把连接钉到该地址，既**会拒绝 TUN 模式 fake-IP DNS 之后的每个页面**，
  又**并没有约束住一个本来就有 shell 网络访问的模型**；于是整块 `network.ts` 与 `HttpFetchResolver` 参数、
  `fakeIpRanges` 配置一并删除，请求直接走代理 dispatcher 与系统解析器。移植仓照做：删 `network.lisp`（422 行）
  与 `resolve-public-addresses`，`provider` 不再在 fetch 前预检，`index` 不再注入解析器，包导出与 `.asd` 组件
  同步；测试删掉「公网策略」一组与 loopback 拦截那一条。**这是有意的安全性下降**，与上游一致：隔离归 sandbox，
  不归 fetch provider；`WEB_BLOCKED_URL` 仍拦凭据与非 http(s) 方案，只是不再按地址拦。

- **timer 1.1.7 的 dispose 守卫**：上游把「已 dispose 就不再调度」的判断移进 wrapper（`if (isDisposed) return`），
  并把 `noTrailing` 从「初始化成已 dispose」改成触发器内部判断。移植仓原来把两者混在一个 `disposed` 标志上，
  结果是**已 dispose 的 throttle 再被调用时仍会走立即执行分支**（只要距上次调用超过 delay）。照上游改法：
  `%schedule-callable` 的 wrapper 先查 `disposed`，`timer-throttle` 的触发器自己看 `no-trailing`；新增一条用例
  「dispose 后再调用不执行」钉住它。`interval(delay)` 的多等待者队列没有对应物——移植仓的 TICKER 是阻塞式
  单消费者 API，写不出并发 `next()`，这条差异保留在文件头。

- **`plugin-detail` 新系统**：上游 rc.3 新增的 `packages/util/plugin-detail`（485 行 TS）——包页要显示的 Markdown
  详情文档，按语言链选 `locale/<lang>.json` 里的 `meta.detail`，没有就回落到 README；文档旁的图片按文档路径解析；
  文件源两个实现（本地包目录、npm 已发布版本走 jsdelivr／unpkg／npmmirror 三档 CDN），另加图片路由的响应构造函数。
  移植仓按 1:1 落地：`files.lisp`（`detail-files` 协议、`:local` 与 `:npm` 两个源、`fetch-body` 的同源重定向、
  `encode-path`、`readme-name`）、`document.lisp`（`language-chain`、`detail-path`、`markdown-of` 去 BOM 与 YAML
  front matter、`read-package-document`、`detail-image`）、`response.lisp`（`detail-image-response`，含 `nosniff`
  与 sandbox CSP），`errors.lisp` 的 `detail-failure` 带 `:too-large/:network/:denied/:git-unavailable/:invalid`。
  伞表 **207 = 185 + 22**。
  移植时踩到两处语言差异，都值得记：①端口 JSON 对象是**字符串键**的 plist，而 `getf` 用 EQL 比较，必须走
  `json-object-field`；②`uiop:directory-files` 要传目录 pathname（`ensure-directory-pathname`），否则把路径当文件模式。
  另有三条用例的**期望**写错了、实现是对的（`Readme.md` 排在 `README.markdown` 前；`docs/../x` 归一化后在根内属合法；
  `"# Body~%"` 是字面量不是格式串），已按上游语义改正。

- **`util/time` 与 schedule 的两条诊断**：上游 rc.3 把散落在 Session 格式／schedule／time-context 的时间解析收进
  `util/time`（`instant.ts` 313 行 + `duration.ts`），schedule 的 `scheduledAt` 校验改为调用共享词汇并区分两条
  稳定文案：形状不对 → `scheduledAt must be a canonical four-digit-year RFC 3339 UTC instant`；形状对但日历上没有
  这一天 → `scheduledAt is not a real UTC calendar instant`。移植仓照做：新系统 `util/time` 提供
  `parse-offset-instant`、`parse-local-calendar`、`four-digit-year-epoch`、`is-four-digit-year-instant`、
  `format-four-digit-year-instant` 与两个范围常量，结果一律是 `(:kind :accepted :epoch N)`／
  `(:kind :rejected :reason …)`；日历换算用 Hinnant 的 `days_from_civil`／`civil_from_days` 自己算，**不走
  `encode-universal-time`**（它表示不了公元 1 年，也不保证 1900 年以前可用）。schedule 的 `decode-instant` 改为调
  `four-digit-year-epoch` 并映射两条文案，新增一条用例钉住第二条。
  **区域那半没搬**：`canonicalizeTimeZone` 依赖 `Intl`、`resolveLocalInstant` 依赖 `Temporal`，移植仓两者都没有，
  而唯一的消费者 schedule 自己用进程时区解析墙钟；没有时区数据库就只能近似，所以明确不提供，写在 `.asd` 的
  long-description 里。CL-PPCRE 的具名组需要 `*allow-named-registers*`，因此扫描器一律用具名组改成**编号组**。

- **换模型压缩**：上游 rc.3 在 `compaction-basic` 里把 `compactIfNeeded` 拆成「按**提议的**请求信封定价」的核心
  `compactPressure(agent, header, signal, requireBelowThreshold)`，并挂一个 `agent/request` 的 **prepend** 监听：
  等路由监听器给出最终选择后，若 provider/model 与已提交的信封不同，就用提议的信封给历史定价，必要时压缩；压缩
  失败**不吞**，包装成 `MODEL_SWITCH_COMPACTION_FAILED` 的 `llm-error`，消息里写明「保留原请求模型」。移植仓照做：
  `%compact-pressure` 取代原来的压力分支，`token-meter-measure` 的泛型与 token-meter 实现都加了可选
  `request-header`（上游 `measure(session, header)`），`require-below-threshold` 时「选不出能降到阈值以下的范围」
  从静默返回变成报错。三条新用例：换 provider 触发压缩并留下 summary、定价失败被包装成带稳定 code 的 llm-error
  且已提交信封不变、同一个模型不发压缩。
  一个反直觉的测试发现：`huge-summary-engine` 的「大」摘要在 1000 窗口下其实**小得足以降到阈值以下**，所以
  「换模型压不下去」这条不能靠它构造，改用「路由压根没有 adapter」来触发包装路径。

- **`web_fetch` 的 provider readiness 准入**：上游 #103dac1b3c 的理由是——Web 搜索开关会同时选中 DeepSeek 的
  Search 与 Fetch API，两者默认复用 chat key；此前两个 provider 都不回答 readiness，于是**没有可用 key 的步骤照样
  被提供 `web_search`／`web_fetch`，每次调用都失败**。修法是给 provider 一个可选的 `ready(llmProvider)`、给 web
  运行时加 `fetchReady()`（只问 `fetch()` 会选中的那个 provider，选不出来答 true，因为调用会以结构化错误报出来），
  再让 `tool-web` 用**步骤级准入**注册 `web_fetch`：不能取的步骤在声明、指引、PTC 绑定里都看不到它，直接调用报
  `UNKNOWN_TOOL`；没有 `ready` 的 HTTP provider 保持准入。移植仓用批一的 `:when` 实现了同一条链：新增
  `web-fetch-provider-ready-p`／`web-search-provider-ready-p`（默认 T）与 `web-runtime-fetch-ready-p`／
  `-search-ready-p`（选不出 provider 时 T），`tool-web` 注册 `web_fetch` 时带 `:when`，把 `:model-selection`
  里的 provider 传下去。`web-search` 的指引本来就会检查 `web_fetch` 是否可见，所以降级成 search-only 文案是自动的。
  测试侧跟着改了：条件工具需要**步骤准入的 tool-set** 才能派发，`call-tool` 与那条直接 `tool-runtime-execute`
  的用例都改成先 `tool-runtime-resolve`；`tool-runtime-schemas` 的第二参数是 scope 不是 set，声明断言改用
  `wire-schemas … :tool-set`。
- **两处上游项在移植仓不适用**（记档，不再单列）：`schedule` 的 `deleteInactive` 与 `schedule/resolve-agent` 属于
  Host 的 remote/会话控制器层——移植仓的 schedule 只有决策函数与工具面，没有 service 与 sessionController，投递是
  组合传入的回调；`sdk/protocol` 的 `approval/request` 属于 server→client 的类型化方法表——移植仓的 `sdk/protocol`
  只是 JSON-RPC 行传输，没有那层类型定义。两者都不是“能补的实现”，而是移植仓刻意没有的层。

细节：

- **`fs-local` 的 `~`**：`local-display-path` 先把请求路径过一遍
  `util.home-paths:expand-home-path`，所以裸 `~` 与 `~/…` 展开到宿主 home，而 `~user`、路径中段的 `~`、
  以及名为 `~…` 的目录项保持字面——与上游 rc.2 一致。展开只发生一次、只在开头，`..` 的物理拼写规则不变。
  用例断言了这四种情形（`~`、`~/notes.txt`、`~other/…`、`a/~/b`）。
- **持久 bash 的历史展开**：初始化命令从 `stty -echo` 变成 `stty -echo; set +H`，注释写明只做这两件事
  （提示符仍归后端，readiness 检测不受影响）。用例里加了 `echo bang!here`：`!` 原样抵达命令而不是被
  展开成历史事件。PTY 用例在本机照常跑过（118 checks）。
- **`web_search` 的摘要上限**：`format-search-output` 接 `:summary-max-chars`，`%source-line` 按
  「含 `…` 共 N 字符」截断（截 N-1 加一点），`0`／NIL 表示不截。配置项 `searchSummaryMaxChars` 默认 800，
  校验为非负整数（`0` 合法，负数在挂载时以 `tool-web-config-error` 失败）。

### 8.6 批一之外的增量（各自成批）

- `context/agent-instructions`：`maxBytes` 改成每条链各自预算（#6400）。
- `jobs/tool-jobs`：完成通知内联输出（`inline-output-bytes` 默认 2048）；`job_output` 的 wait 遇用户 steer
  提前返回。
- `subagent/tool-subagent`：`modelSelectionSettings` → `modelSelection`，新增 `modelDiscovery` 与
  `list_subagent_models`。
- `schedule`：投递改走 `resolve-agent`。
- `sdk/protocol`：server→client 的 `approval/request`。
- `fs/fs-local` 的 `~` 展开；`shell/tool-bash-persistent` 的 `set +H`；`web/web-fetch-http` 去地址解析器；
  `web/tool-web` 的 `searchSummaryMaxChars`。
- `compaction/compaction-basic` 的换模型压缩（目标模型容量 + 原路由模型摘要）。
- `vendor` 的 cordis timer 语义与 resolver 限额；`ptc-runtime-node` 的 per-call 绑定等待。
- `util/official-bundles` 与 `util/plugin-detail` 的拆分（`boot/app-boot`、`boot/plugin-manager` 跟随）。
- `experimental/subagent-oar` + `tool-subagent-oar`（可选）；`session/message-quotes`、`util/file-drag`、
  `experimental/liveshare-protocol`、`client/*` 一并不做（GUI 面）。

### 8.7 风险

- **`core/tools` 一次性切开 2555 行**：先做 3 号提交的「内联默认执行器」，让 `tools` 在拆包前就能编译与自测，
  否则 A1 与 A2 的错误会互相掩盖。
- **`system-prompt` 的瀑布载荷是公开协议**：批一之后任何仍读 `:tools` 的监听器都会静默拿到 `nil`（上游也是
  同一坑），全仓 grep 一遍 `system-prompt/assemble` 再改。
- **测试 import 面**：`+turn-boundary-projection-definition+` 有 8 个包引用，改归属会同时动它们，建议单独一个
  提交只做 import 迁移，便于回滚。
