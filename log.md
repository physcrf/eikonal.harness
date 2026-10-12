# Deepseek Harness 核心的 Common Lisp 移植

本文件记录项目当前状态。旧版逐批变更日志（约 9700 行）已清空；其内容仍可在 git 历史里取回，
清理前的副本另存在 `/tmp/log.md.bak`。

## 一、项目定位与上游锚点

把 `deepseek-harness/` 里以 TypeScript 写成的核心改写为 Common Lisp。上游分三层，
`vendor/` 是最底层的框架与伴生包，`packages/` 是业务插件。

- 上游副本钉在 **`dsh-v0.1.6-alpha.2`（commit `ddefc45f`）**，`deepseek-harness/` 与 `.trae/`
  一同排除在版本控制之外。下文每一处「上游 N 行」都是这个版本下 `wc -l` 出来的，换版本就要重核。
- 本仓库是 122 个 ASDF 系统，`vendor/` 的六个系统各一个平级目录，`packages/` 的按上游路径镜像
  （如 `util/atomic-write/`、`boot/app-boot/`、`llm/llm-deepseek/`、`storage/storage/`），各有自己的
  `.asd` 与 FiveAM 套件。另加根目录的 `dsh.asd`，一个只列名字的总入口：`(ql:quickload "dsh")` 一次
  编出全部 122 个，它自己没有组件，也不拉任何套件。所以目录里有 123 个 `.asd`，而有源码的系统是 122 个。
- 第三方库按 quicklisp 分发版：`lparallel` 2.8.4、`com.inuoe.jzon` 1.1.4。只有 `util/json` 直接
  依赖 jzon，其余系统经由它间接使用。`dexador` 由 `util/http` 直接依赖（HTTP 传输），
  `plump`（20260101-git 分发版，经 `array-utils`／`documentation-utils`）由 `web/tool-web` 直接依赖
  （HTML 解析，替代上游的 turndown 自带 DOM）。

## 二、覆盖总表（122 个系统）

src／tests 是 CL 侧行数，checks 是该系统 FiveAM 套件的断言数（全量串跑时累加）。下表只列有源码的
122 个系统；根目录的 `dsh.asd` 是它们的名字汇总，没有源码与套件，故不占一行。

| 系统 | 对应上游 | src | tests | checks |
|---|---|---|---|---|
| `cordis/` | `vendor/cordis` | 2828 行 | 1893 行 | 425 |
| `schemastery/` | `vendor/schemastery` | 1553 行 | 541 行 | 207 |
| `cosmokit/` | `vendor/cosmokit`（子集） | 421 行 | 280 行 | 104 |
| `cordis-loader/` | `vendor/loader` | 1882 行 | 852 行 | 145 |
| `cordis-include/` | `vendor/include` | 608 行 | 336 行 | 40 |
| `cordis-timer/` | `vendor/timer` | 452 行 | 259 行 | 30 |
| `cordis-logger-console/` | `vendor/logger-console` | 182 行 | 196 行 | 23 |
| `util/atomic-write/` | `packages/util/atomic-write` | 343 行 | 255 行 | 28 |
| `util/values/` | `packages/util/values` | 326 行 | 241 行 | 83 |
| `util/crypto/` | `packages/util/crypto` | 145 行 | 136 行 | 37 |
| `util/timeout/` | `packages/util/timeout` | 512 行 | 410 行 | 88 |
| `util/home-paths/` | `packages/util/home-paths` | 167 行 | 135 行 | 32 |
| `util/launch-environment/` | `packages/util/launch-environment` | 185 行 | 181 行 | 34 |
| `util/chunked-list/` | `packages/util/chunked-list` | 131 行 | 141 行 | 224 |
| `util/deque/` | `packages/util/deque` | 142 行 | 112 行 | 167 |
| `util/workspace-path/` | `packages/util/workspace-path` | 452 行 | 289 行 | 125 |
| `util/output-retention/` | `packages/util/output-retention` | 452 行 | 381 行 | 91 |
| `util/json/` | 上游没有，本项目新增 | 475 行 | 356 行 | 210 |
| `util/http/` | 上游没有，本项目新增 | 211 行 | 452 行 | 35 |
| `llm/llm/` | `packages/llm/llm` | 4641 行 | 2912 行 | 623 |
| `llm/llm-retry/` | `packages/llm/llm-retry`（决策核心） | 301 行 | 400 行 | 71 |
| `llm/deepseek-llm-api-extensions/` | `packages/llm/deepseek-llm-api-extensions` | 447 行 | 232 行 | 30 |
| `llm/llm-deepseek/` | `packages/llm/llm-deepseek` | 6670 行 | 2747 行 | 496 |
| `llm/token-meter/` | `packages/llm/token-meter`（重放感知的 token 计量：固定密度估算器、按路由计价的 surface 计划／提交、请求期图片与文件替换价、`tokenUsage`／`contextPressure`／`contextBreakdown` 三个投影、单轮精确用量折叠；服务**继承** `dsh.compaction.compaction-basic` 的 `token-meter` 接缝类并注册同一个服务名，故组合只挂本提供方、不挂接缝插件；内部 surface 用向量、`commit` 返回新向量，可选成员按「键在不在」判 presence） | 1556 行 | 511 行 | 70 |
| `boot/app-boot/` | `packages/boot/app-boot` | 2272 行 | 1339 行 | 246 |
| `boot/cmdline/` | `packages/boot/cmdline` | 123 行 | 110 行 | 11 |
| `boot/plugin-manager/` | `packages/boot/plugin-manager` | 479 行 | 296 行 | 121 |
| `boot/minimal-driver/` | `packages/bundle/sdk-app`＋`packages/sdk/server`＋`packages/bundle/headless`（CL 侧自定的最小驱动形态：装树＋一行一帧的 JSON-RPC over TCP＋交互式终端入口） | 1012 行 | 946 行 | 63 |
| `boot/standard-driver/` | `packages/bundle/base/cordis.patch.yml`＋`packages/preset/agent-presets/presets/standard/agent.cordis.yml`（**standard 档驱动**：把上游两棵 YAML 面按削减口径装成 Lisp 行数据（host 面 49 行＋agent 面 15 个顶层条目／19 行含组内子行），经 `dsh.boot.app-boot` 挂载并做 `inactive-entries` 审计；host 面按「base 被模式 bundle 削过之后剩下的那棵」取——`bundle/web-app` 关掉的那批每会话行正是 agent 面重挂的，两棵全挂会重复提供服务；12 处 `!!js` 值在驱动配置里解析；delegation/workflow/webui 三刀之外，40 个 host 行与 13 个 agent 行按「不移植／归 agent 面／削减」三类逐条记明理由。**驱动一挂就查出两处既有缺陷**：`compaction-basic` 把 `llm` 服务名拼成自己包的符号（永远匹配不上提供方）、其 `validate-config` 已解析一次的配置在构造器里被二次解析而空 `modelPolicies` 会读成「声明了非数组」，两处见 §五） | 593 行 | 210 行 | 151 |
| `spill/spill/` | `packages/spill/spill` | 258 行 | 92 行 | 12 |
| `spill/spill-policy/` | `packages/spill/spill-policy` | 190 行 | 103 行 | 25 |
| `spill/spill-local/` | `packages/spill/spill-local` | 856 行 | 936 行 | 94 |
| `identity/anonymous-user-id/` | `packages/identity/anonymous-user-id` | 192 行 | 218 行 | 12 |
| `credentials/credentials/` | `packages/credentials/credentials` | 592 行 | 399 行 | 79 |
| `credentials/credentials-local/` | `packages/credentials/credentials-local`（文件承载的凭据提供方：继承 `credentials` 接缝类并以同一个服务名注册，故 standard 档驱动只挂本提供方；分层为「进程环境（只读、胜出）> `$DSH_HOME/.credentials.json`（提供方可写）> 调用目录 `.env` > `$DSH_HOME/.env`」，每次写入在跨进程写锁下重读文档再只改自己那一项，记录改写把调用方的决定放在同一把锁里跑；0600 模式断言在读之前、扁平布局的一次性迁移、包含式变更扇出。两处削减：无 `chokidar` 监视器（外部编辑改在下一次写入的 reconcile 里折入，也就是上游每次写入前本就要做的那一步），文档是 JSON 而非 YAML（无 YAML 库，见文件头），故注释、空白与空 `env` 映射不保留） | 1295 行 | 1088 行 | 157 |
| `attachment/attachment-local/` | `packages/attachment/attachment-local`（内容寻址的本地附件后端：`$DSH_HOME/attachments/v1` 下的不可变对象树——暂存写入→fsync→硬链接→按摘要去重→`0400`→逐级目录 fsync——加逐字节文件存储（两种分隔符都手剥的叶子名、按 UTF-8 字节截断、Windows 保留名加前缀），引用一律 `sha256:` 寻址、读回时按字节数与摘要校验；请求期图片身份（descriptor 的确定性摘要）与规范化透传判据也照常实现。**一处削减**：不引入原生图像库 `sharp`，故解码与元数据探测、归一化重编码、请求图变换四条路径以专用条件明确拒绝（code 取 `:attachment-write-failed`，可路由），不需要它的路径全部实现；SHA-256 为本仓手写（无 crypto 库），见文件头） | 1824 行 | 991 行 | 197 |
| `settings/settings/` | `packages/settings/settings` | 1670 行 | 1011 行 | 134 |
| `settings/settings-file/` | `packages/settings/settings-file` | 433 行 | 456 行 | 50 |
| `storage/storage/` | `packages/storage/storage`（后端命名表＋数据形态挂载的存储枢纽） | 639 行 | 191 行 | 35 |
| `storage/storage-json/` | `packages/storage/storage-json`（JSON 文件 KV 后端，`single` 与 `per-record` 两种布局） | 1257 行 | 928 行 | 94 |
| `storage/storage-domain/` | `packages/storage/storage-domain`（schema 校验、发事件的数据形态） | 1183 行 | 905 行 | 72 |
| `fs/fs/` | `packages/fs/fs` | 894 行 | 332 行 | 37 |
| `fs/fs-local/` | `packages/fs/fs-local` | 1585 行 | 1768 行 | 371 |
| `fs/fs-observation-policy/` | `packages/fs/fs-observation-policy` | 237 行 | 348 行 | 41 |
| `fs/fs-sandbox/` | `packages/fs/fs-sandbox`（沙箱围栏的文件系统后端：继承 `fs-local`，只在两处写入上按每次调用的策略设栏——`read-only` 全拒、`workspace-write` 需规范化后落在可写根内、`danger-full-access` 放行；拒绝是结构化的 `FS_SANDBOX_DENIED`；包含判定走词法快路加设备/索引节点身份兜底） | 308 行 | 596 行 | 46 |
| `core/scope/` | `packages/core/scope` | 551 行 | 599 行 | 83 |
| `core/session/` | `packages/core/session` | 4333 行 | 3415 行 | 1181 |
| `core/system-prompt/` | `packages/core/system-prompt` | 1118 行 | 1313 行 | 161 |
| `core/agent/` | `packages/core/agent` | 1545 行 | 924 行 | 103 |
| `core/agent-loop/` | `packages/core/agent-loop` | 3583 行 | 8462 行 | 2429 |
| `core/agent-tool-presentation/` | `packages/core/agent-tool-presentation` | 110 行 | 271 行 | 13 |
| `core/agent-default-model/` | `packages/core/agent-default-model` | 184 行 | 168 行 | 7 |
| `core/tools/` | `packages/core/tools` | 5005 行 | 4546 行 | 2010 |
| `goal/goal/` | `packages/goal/goal`（`invariant.ts` 与 `client.ts` 不移植） | 1438 行 | 1464 行 | 195 |
| `goal/tool-goal/` | `packages/goal/tool-goal`（面向模型的 `goal` 工具） | 896 行 | 1000 行 | 184 |
| `goal/command-goal/` | `packages/goal/command-goal`（`/goal` 命令） | 368 行 | 588 行 | 75 |
| `goal/goal-round-driver/` | `packages/goal/goal-round-driver` | 627 行 | 844 行 | 91 |
| `compaction/compaction/` | `packages/compaction/compaction`（接缝；`invariant.ts` 与 `client.ts` 不移植） | 736 行 | 503 行 | 55 |
| `compaction/compaction-basic/` | `packages/compaction/compaction-basic`（后端；`token-meter` 以 `meter.lisp` 的接缝替代） | 2488 行 | 1300 行 | 227 |
| `compaction/compaction-image-offload/` | `packages/compaction/compaction-image-offload`（投影＋插件） | 766 行 | 676 行 | 192 |
| `compaction/compaction-tool-result-pruner/` | `packages/compaction/compaction-tool-result-pruner`（计价取显式 `:estimate-message`） | 555 行 | 420 行 | 57 |
| `compaction/command-compact/` | `packages/compaction/command-compact`（人的 `/compact` 命令） | 198 行 | 424 行 | 107 |
| `session/session-projection/` | `packages/session/session-projection` | 1029 行 | 929 行 | 85 |
| `session/session-format/` | `packages/session/session-format` | 1344 行 | 880 行 | 126 |
| `session/session-format-v0-to-v1/` | `packages/session/session-format-v0-to-v1` | 3845 行 | 1224 行 | 108 |
| `session/session-format-v1-to-v2/` | `packages/session/session-format-v1-to-v2` | 1600 行 | 2043 行 | 218 |
| `session/session-format-v2-to-v3/` | `packages/session/session-format-v2-to-v3` | 1538 行 | 2040 行 | 520 |
| `session/session-format-catalog/` | `packages/session/session-format-catalog` | 305 行 | 572 行 | 171 |
| `session/session-persistence/` | `packages/session/session-persistence` | 911 行 | 379 行 | 61 |
| `session/session-persistence-jsonl/` | `packages/session/session-persistence-jsonl`（JSONL 持久化后端；未移植项见 §4.3） | 4458 行 | 3501 行 | 732 |
| `session/session-checkpoint-policy/` | `packages/session/session-checkpoint-policy`（三处边界的检查点：模型请求前、工具派发前、单步前都把会话日志刷给持久化层；`sessionId` 缺席或会话未知即委托，无异步） | 192 行 | 407 行 | 25 |
| `session/session-log-deepseek/` | `packages/session/session-log-deepseek`（官方式 DeepSeek 请求的增量会话日志字段：把已接受的投递水位折进本会话日志自身，贡献上次接受之后追加的规范事件；接受提交再追加一条 `session-log-deepseek/delivery-accepted`，重启即从该日志恢复水位；`invariant.ts` 伴随插件不移植，见套件头） | 513 行 | 504 行 | 143 |
| `session/session-title/` | `packages/session/session-title`（日志承载的会话标题：首个合规人类消息的确定性回退、至多一个可注册的提供方、显式改名；每个被接受版本是一条仅入日志的 `session/title` 事件，配 `title`／`titleInput` 两个投影，永不进入模型面；提供方调用同步化、自动工作在有标记的模型请求处排空（本仓无微任务队列），`invariant.ts` 不移植，见文件头） | 1292 行 | 815 行 | 91 |
| `session/session-title-llm/` | `packages/session/session-title-llm`（两个模型提供方共用的 route／framing／timeout／assembly／校验策略：把合规消息按 JSON 框住以免破坏分隔符、派发前按字节设限、输出词元上限与一个端到端 deadline，只接受纯 stop 且无工具调用的文本；派发前把原始请求记成仅入日志的 `session/title-llm-request`；调用同步化、`MAX_TIMER_DELAY_MS` 不移植） | 397 行 | 461 行 | 56 |
| `session/session-title-first-prompt-llm/` | `packages/session/session-title-first-prompt-llm`（首条消息模型提供方：一条薄插件，只决定「用首个合规人类消息提议标题」，其余交给 session-title-llm 的共享策略；选择器函数具名导出以便测空请求拒绝） | 114 行 | 274 行 | 23 |
| `session/session-projection-cache/` | `packages/session/session-projection-cache`（持久化投影缓存：`session_projcache` 域上每会话一份投影检查点，三个强制点（创建、`turn/end`、拆除）加计数／间隔节流；零 I/O 列表读、仅标题的前代提示（`asOfSeq -1`）与冷读折叠捷径；日志永远领先，版本不符丢弃不迁移，所有写入 fail-soft；写入同步、间隔节流改为在下一个事件上评估（无计时器），且读回记录先规范化键再交给注册表，见文件头） | 653 行 | 738 行 | 51 |
| `ptc-runtime/ptc-runtime/` | `packages/ptc-runtime/ptc-runtime` | 467 行 | 267 行 | 44 |
| `sandbox/sandbox/` | `packages/sandbox/sandbox` | 1037 行 | 586 行 | 100 |
| `sandbox/sandbox-policy/` | `packages/sandbox/sandbox-policy` | 475 行 | 478 行 | 43 |
| `sandbox/sandbox-local/` | `packages/sandbox/sandbox-local`（本地进程沙箱后端：按平台选 runner 链并把命令 argv 包进该 rung 的 profile，连同 enforcement、denial dialect 与 runner-failure rules 一起交给消费者；宿主没有可用 runner 时以 `SANDBOX_UNAVAILABLE` fail closed，绝不放行未受限命令。只移植 Linux 的 bwrap 一档，Landlock／Seatbelt／win32 ACL 与 windows 侧的写授权机制不移植，见 §4.8） | 569 行 | 412 行 | 81 |
| `interaction/user-approval/` | `packages/interaction/user-approval` | 446 行 | 793 行 | 94 |
| `interaction/commands/` | `packages/interaction/commands`（人的斜杠命令注册表；`invariant.ts` 不移植） | 852 行 | 1062 行 | 122 |
| `interaction/user-questions/` | `packages/interaction/user-questions`（人机问答接缝；评审通道） | 357 行 | 482 行 | 35 |
| `interaction/tool-ask-user/` | `packages/interaction/tool-ask-user`（面向模型的 `ask_user_question` 工具） | 327 行 | 437 行 | 37 |
| `interaction/permission-presets/` | `packages/interaction/permission-presets`（面向用户的权限预置：sandbox 模式与审批策略两个旋钮捆成的 `permissions` 选择；开关先记 `permission/preset` 事件再按各旋钮的规范 setter 写入；`permissions` 会话投影只服务当前值，可选项目录走进程级 catalog；`/permission` 命令；Auto 集成效应域内发布；Typert Remote 面不移植，见 §4.6） | 893 行 | 864 行 | 120 |
| `subprocess/subprocess/` | `packages/subprocess/subprocess`（接缝） | 985 行 | 545 行 | 113 |
| `subprocess/subprocess-local/` | `packages/subprocess/subprocess-local`（自写 CL 后端；PTY 那一半见第四节） | 3017 行 | 1386 行 | 217 |
| `terminal/terminal/` | `packages/terminal/terminal`（接缝） | 1474 行 | 719 行 | 69 |
| `terminal/terminal-bash/` | `packages/terminal/terminal-bash`（常驻 shell 后端；`@xterm/headless` 以窄响应器替代，pwsh 不移植） | 2653 行 | 2303 行 | 979 |
| `shell/shell/` | `packages/shell/shell`（接缝，标准档的 shell 服务） | 664 行 | 232 行 | 19 |
| `shell/shell-env` | `packages/shell/shell-env` | 538 行 | 377 行 | 30 |
| `shell/bash-local/` | `packages/shell/bash-local` | 742 行 | 822 行 | 100 |
| `shell/bash-sandbox/` | `packages/shell/bash-sandbox` | 336 行 | 641 行 | 56 |
| `shell/tool-bash/` | `packages/shell/tool-bash`（标准档的 `bash` 工具） | 1131 行 | 1651 行 | 206 |
| `shell/tool-bash-persistent/` | `packages/shell/tool-bash-persistent`（minimal 档的 `bash` 工具） | 1071 行 | 909 行 | 115 |
| `jobs/jobs/` | `packages/jobs/jobs`（接缝） | 731 行 | 183 行 | 12 |
| `jobs/jobs-local/` | `packages/jobs/jobs-local` | 895 行 | 1407 行 | 195 |
| `jobs/tool-jobs/` | `packages/jobs/tool-jobs`（面向模型的 `job_output` 工具） | 769 行 | 1186 行 | 153 |
| `preset/persona/` | `packages/preset/persona`（标准档 identity 段） | 140 行 | 311 行 | 27 |
| `fs/tool-str-replace-editor/` | `packages/fs/tool-str-replace-editor` | 968 行 | 820 行 | 113 |
| `context/agent-instructions/` | `packages/context/agent-instructions`（未移植项见 §4.3） | 1922 行 | 2047 行 | 260 |
| `test-support/agent-loop-testkit/` | `packages/test-support/agent-loop-testkit`（二十多个包的 spec 共用；见 §4.3） | 440 行 | 240 行 | 21 |
| `util/lazy-require/` | `packages/util/lazy-require` | 58 行 | 55 行 | 3 |
| `attachment/attachment/` | `packages/attachment/attachment`（接缝；提供者 `attachment-local` 见 §4.3） | 1164 行 | 651 行 | 82 |
| `fs/tool-fs-search/` | `packages/fs/tool-fs-search`（检索后端经子进程接缝调系统 `rg`；见 §4.3） | 1753 行 | 2055 行 | 369 |
| `fs/tool-fs/` | `packages/fs/tool-fs`（`read_image` 组合条件注册；provider 未移植，见 §4.3） | 2311 行 | 2551 行 | 422 |
| `plan/plan-mode/` | `packages/plan/plan-mode`（评审通道与 `/plan` 命令尚未接线，两个接缝已落，见 §4.3） | 807 行 | 1069 行 | 117 |
| `subagent/subagent/` | `packages/subagent/subagent`（委派接缝：provider 契约、子代描述符、目录发现、身份与计时投影、一次性 run 结算、续存管理器；`client.ts`／`invariant.ts`／Typert Remote 面不移植） | 5756 行 | 9147 行 | 1020 |
| `skill/skill/` | `packages/skill/skill`（技能 provider 注册表接缝） | 1373 行 | 1362 行 | 154 |
| `skill/tool-skill/` | `packages/skill/tool-skill`（面向模型的 `skill` 工具、会话技能目录、`/name` 手势） | 901 行 | 833 行 | 96 |
| `skill/skill-filesystem/` | `packages/skill/skill-filesystem`（本地文件系统技能 provider；文件监视器与 `yaml` 依赖不移植，见 §4.6） | 1486 行 | 1105 行 | 142 |
| `skill/skill-badge/` | `packages/skill/skill-badge`（内置 `dsh-badge` 技能 provider：一条候选、正文即随包发布的 `assets/dsh-badge.md`，`assets/dsh-badge.png` 原样随附；资源目录经 ASDF 从系统自身相对定位，正文每次 `get` 同步重读） | 164 行 | 142 行 | 18 |
| `web/web/` | `packages/web/web`（网页访问能力接缝：搜索与抓取两个 provider 注册表、六条运行时选择规则、`maxResults` 截断） | 466 行 | 428 行 | 30 |
| `web/web-search-deepseek/` | `packages/web/web-search-deepseek`（DeepSeek 的 Anthropic 兼容 Messages 提供方，用原生 `web_search_20250305`；见 §4.3 对传输接缝与未移植用例的说明） | 700 行 | 660 行 | 92 |
| `web/web-fetch-http/` | `packages/web/web-fetch-http`（公网 HTTP(S) 抓取提供方：URL 与内容类型策略、公网地址策略、受限读取；见 §4.3 对传输接缝、DNS 钉扎与未移植用例的说明） | 1053 行 | 608 行 | 124 |
| `web/tool-web/` | `packages/web/tool-web`（面向模型的 `web_search`／`web_fetch` 两个工具；HTML→Markdown 以 `plump`＋自写序列化器复刻 turndown 与 GFM 表格；见 §4.3 对未移植用例的说明） | 2310 行 | 1365 行 | 221 |
| `todo/tool-todo/` | `packages/todo/tool-todo`（面向模型的 `todo` 工具＋`todos` 会话投影；`client.ts`／`types.ts`／`invariant.ts` 不移植，见 §4.3） | 511 行 | 557 行 | 61 |
| `deliverables/tool-present/` | `packages/deliverables/tool-present`（面向模型的 `present` 工具；`inject` 为 `tools`／`fs`／`sessionProjections`） | 504 行 | 513 行 | 43 |
| `guard/timeout-policy/` | `packages/guard/timeout-policy`（`tools/execute` 协作式超时包装：读工具的 `timeout-ms` 预算，在 body 收到的信号上装 deadline，自己计时器先响时把结果换成结构化的 `TOOL_TIMEOUT`） | 179 行 | 366 行 | 25 |
| `guard/repeat-tool-reminder/` | `packages/guard/repeat-tool-reminder`（每个 agent 的连续重复调用检测：规范化参数后计数、按阈值升级提醒、把提醒折到下游决策上、配置失败即报错） | 530 行 | 551 行 | 52 |
| `feedback/command-feedback/` | `packages/feedback/command-feedback`（人的 `/feedback` 命令与 `sessionFeedback` 服务：七类反馈词表、命令无感的记录生产者、把记录以 `feedback/record` 写进会话日志且不进模型上下文；Typert Remote 面不移植，见 §4.3） | 271 行 | 453 行 | 56 |
| `mcp/mcp-resources/` | `packages/mcp/mcp-resources`（`mcpResources` 服务：按 scope 分层配置的 MCP 服务器、三件共用的模型工具 `list_mcp_resources`／`list_mcp_resource_templates`／`read_mcp_resource`、服务器名进提示词段；二进制负载在渲染时降级为描述文本；PTC 模式用例不移植，见 §五） | 629 行 | 536 行 | 91 |
| 合计 | | 132491 行 | 115362 行 | 21625 |

上游覆盖面（逐步补齐的批次）：`vendor` 七系统、`packages/util` 十六目录中的十一个、
`packages/spill` 三个目录、`packages/llm` 七个目录中的四个、`packages/boot` 的三个、
`packages/core` 的六个、`packages/goal` 的四个、`packages/compaction`（五件齐备：接缝＋basic 后端＋
image-offload＋tool-result-pruner＋`/compact` 命令）、`packages/session` 的七个、
`packages/fs` 七个目录中的六个（`tool-fs` 一族至此齐备，余 `fs-sandbox` 见 §4.3）、
`packages/preset` 的一个、`packages/context` 的一个、
`packages/attachment` 的一个（接缝）、`packages/plan` 的一个、`packages/test-support` 的一个、
`packages/settings` 与 `packages/credentials`、`packages/identity`、
`packages/interaction`（五目录中的四个，余 `permission-presets` 见 §4.6）、
`packages/ptc-runtime`、`packages/sandbox`、`packages/subprocess`、`packages/terminal`、
`packages/skill`（五目录中的三件：`skill`／`tool-skill`／`skill-filesystem`，余 `skill-badge`、
`skill-office` 见 §4.6）、
`packages/shell`（六目录，标准档 shell 一族与 `tool-bash` 已齐）、`packages/jobs`（三目录）、
`packages/subagent`（十目录中的接缝 `subagent` 一件，后端与工具见 §4.6）、
`packages/storage`（三件套已齐）、
`packages/web`（七目录中的四件：接缝 `web`＋`web-search-deepseek`＋`web-fetch-http`＋`tool-web`，余两个可选搜索后端见 §4.6）、
`packages/todo`（一件：`tool-todo`）、`packages/deliverables`（一件：`tool-present`）、
`packages/guard`（两件：`timeout-policy`、`repeat-tool-reminder`），
以及本项目自造的两个地基 `util/json`、
`util/http` 与一个最小驱动 `boot/minimal-driver`。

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

### 4.1 尚未修的既有缺陷

- **`messages-images.lisp` 的 `request-files-resolve` 实参错位**：调用处把实参传错位，
  修正方向已记明但未改。
- **`boot/app-boot` 的测试把 `HTTP_PROXY` 留在进程环境里**：`the-home-layer-may-still-set-a-proxy`
  写 `(setf (uiop:getenv "HTTP_PROXY") …)` 且不还原。在它之后加载且读环境代理的包（如 `dexador`）
  会把这个值快照进 `*default-proxy*`，影响后续测试。涉及 HTTP 的测试因此需自行绑掉 `*default-proxy*`。
- **`core/agent-loop` 的分组失败纪律**（上游失败后不再起新 dispatch 并 `allSettled` 排干在途）：
  当前 `core/tools` 把 dispatch 错误收成 `:final-result`，该分支近乎不可达，故存疑未动。
- **兆字节级字符串写得出读不回**：写出侧不限，读取侧被 jzon 的 1 MiB 单 token 上限拒绝（见 3.1），
  于是一条超过 1 MiB 的载荷——会话行、工具结果、spill 产物——本机写得出却读不回。这与已修的嵌套
  深度那条同一形状，但不能靠给写出侧加界消除，那会拒掉合法载荷；正解是分块，未做。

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

### 4.3 未移植或只做一半的部分

- `vendor/hmr`（要文件监视器）；`util/brand`、`util/package-manifest`（纯类型层或无调用方）；
  `util/http-proxy` 只做策略那一半；`util/native-command` 暂缓；
  `util/values` 的 `WeakMapWithValues` 暂缓。
- `util/lazy-require` 已落（3 checks，58 行 src）：本仓没有运行时模块解析，故加载器改为直接给出
  已加载的值（上游那个「失败不缓存、可重试」的语义无对应），`specifier`／`parent-url` 声明但不起作用；
  其 spec 的「失败不缓存」一条因此不移植。
- `schemastery` 的 `schema-date` 定不移植（时间在本仓库按层分三种表示，历法机器归 `schedule/`）。
- `llm/token-meter`、`llm/llm-pi-ai`、`plugin-package-inventory-deepseek` 定不移植；
  `llm/llm-retry` 只落决策核心，插件不落。
- 各包的 `invariant.ts` 与其 spec 一律不移植（要 `dsh-invariants`）。
- `profile` 的层组合已做，模块解析那一半不做（无模块图）。配置清单随之改成 Lisp 数据
  （`manifest.lisp`、`cordis.patch.lisp`）。
- `fs` 的四个后端已全部落齐（`fs`／`fs-local`／`fs-observation-policy` 三件服务，加 **`fs-sandbox`**：
  沙箱围栏的文件系统后端，继承 `fs-local`，只给 `writeText`／`editText` 两个变更加上按次调用的策略检查、
  拒绝时抛 `FS_SANDBOX_DENIED`，并在委托前重新规范化目标、用新目标写入，避免「此处检查、彼处写入」的窗口；
  住 `/tmp` 与用户临时区则在 `sandbox` 服务的 `writableRoots` 里，两个执行方言共用同一份可写根，故
  「写工具不能写 `/tmp` 而 bash 能」的不对称不会出现），连同三个 `fs` 工具
  （`tool-fs`／`tool-fs-search`／`tool-str-replace-editor`）齐备。
  它读 `ctx.shell.sandboxMode` 式的部署默认模式，per-call 的加宽由审批升级盖一个更宽的策略；
  包含判定先用词法快路，拼写不同时用设备/索引节点身份兜底（识别别名等价根），residual TOCTOU 与上游一样收紧
  到委托前重算、并对该威胁模型接受。`fs-local` 的 `win32.ts` 与四个 `invariant.ts` 不移植。
- `credentials/authorization` 留在上游；`credentials/credentials-local` 已随批次⑫ 落地（见 §二 行注与 §六），
  理由是 standard 档 host 面的 `credentials` 行就指向它；与 `settings-file` 一样，它没有文件监视器
  （`chokidar`）也没有 YAML。
- **`web/tool-web` 的 HTML→Markdown 不是直接移植**：上游用 `turndown`（自带 domino DOM）＋
  `@joplin/turndown-plugin-gfm`，本仓没有 DOM 库也没有 turndown，经用户裁定改为引入 quicklisp 的
  `plump`（2.0.0 分发版，直接依赖 `array-utils`／`documentation-utils`）做解析，再自写 Markdown
  序列化器复刻上游配置的 turndown 行为——ATX 标题、围栏代码块、`-` 列表标记、GFM 表格与删除线、
  `removeNonVisibleContent` 规则（`script`／`style`／`noscript`／`template`／`iframe`／`object`／`embed`、
  `hidden` 属性、`aria-hidden=true`、`input[type=hidden]`、内联 `display:none`／`visibility:hidden|collapse`）、
  以及两条自定义表格规则（单元格不自展 `colspan`、行尾按 `align` 或 `style.text-align` 生成 `:---`／`---:`／
  `:---:` 分隔行）。`exceedsConversionDepth` 的深度预检是纯字符串扫描，逐行照搬。凡因 plump 与 domino
  对畸形 HTML 的纠正规则不同而输出有出入处，记在该系统 `html-to-markdown.lisp` 的文件头。
  **未移植的用例**：`integration.spec.ts` 中依赖 `dsh-tool-call-timeout-policy`（未移植）的超时用例、
  `spill.spec.ts`（依赖未移植的 `spill-policy` 自动留存插件）、以及三条 `vi.spyOn(TurndownService…)`
  用例（改为断言可观察输出）；集成用例的 loopback HTTP 服务器改由两个提供方自己的传输接缝代替。
- `llm-deepseek` 的 Messages `types.ts` 不移植（纯类型）。
- `boot/cmdline` 的 `exitOnStdinEnd` 不移植（CL 的流没有可订阅的 EOF 事件，stdio 应用尚未做）。
- `packages/compaction` 已五件齐备：接缝 `compaction`（事件词表、`CompactionEngine`、checkpoint 来源、
  tool-pairing 平衡）、后端 `compaction-basic`、`compaction-image-offload`、`compaction-tool-result-pruner`、
  人的 `/compact` 命令。`compaction-image-offload` 的投影那半是 jsonl 后端读含 `image/offload` 日志所必需
  的（`dsh.core.session` 的 `+message-projection-event-types+` 把 `image/offload` 列为「没有解释器就拒绝
  折叠」），插件那半（`index.ts`：注册投影＋两个恢复监听器）随接缝一并落地。三处按本仓惯例留的口子：
  `compaction` 的 `invariant.ts`（要 `dsh-invariants`）与 `client.ts`（只有线格式）不移植；
  `compaction-image-offload` 的两个端到端 spec 需真实 agent-loop＋`token-meter`，未移植，两个恢复决策
  改为可直调的函数（照 `llm-retry` 先例）；`compaction-tool-result-pruner` 与 `compaction-basic` 都真依赖
  `@deepseek-ai/dsh-token-meter` 的计价（每条 `compaction/prune` 与每个 checkpoint 的价格都要写进日志），
  该包未移植，故把「谁来计价」做成**显式接缝**而不是自造估算器：pruner 取一个 `:estimate-message` 参数、
  缺它就报 `missing-estimator-error`；basic 后端在 `meter.lisp` 里定义 `token-meter` 服务名与
  `token-meter-measure`／`token-meter-estimate-message` 两个泛型，由组合方实现（同 `llm-retry` 的
  ENVIRONMENT 做法）。
- `packages/session` 的**迁移链与目录已齐全**：`session-format-v0-to-v1`（含修掉的 10 处缺陷）、
  `session-format-v1-to-v2`、`session-format-v2-to-v3`、`session-format-catalog`（把四级 codec 与三级
  相邻迁移装成一张目录，给出 `restoreCurrent`／`restoreTransformedCurrent`／`restoreCurrentHeader`，
  并注册 `compaction-image-offload` 的 `image/offload` 投影）。这一族只差 `session-persistence-jsonl`
  后端本身。
  一处台账订正：`session-format-v0-to-v1` 的**迁移本体（`migration.ts` 448 行）与它的 spec（415 行）
  此前并未移植**，而 §二 曾把它记成已落。catalog 的移植作业先发现「兄弟包不导出 `session-format-v0-to-v1`」，
  核实后把这段搬回兄弟包并补了 spec（该套件 74 → 108 checks）；catalog 只从兄弟包导入，不带私有副本。
- 同名冲突与重命名（catalog 一族）：上游 `sessionFormatCatalog` 的值名与已落接缝里的结构体类型
  `session-format-catalog` 同名易混，故值导出为 `+session-format-catalog+`（与
  `+image-offload-projection+` 同一读法）；`+current-session-message-projections+` 同此。
- `session-persistence-jsonl` 已两阶段落齐（上游 4742 源行／7723 测试行，是全仓单体最大的一件）：
  `format`（文件名、行格式、日志扫描）、`lease`、`storage`（存储运行时：句柄＋后端簿记）、
  `generation`（世代层：适配器、迁移准备、发布、期望前缀）、`migration-verifier` 与 `index`
  （插件本体：配置、世代选择与发布、冷日志备忘、发现、实时路由），732 checks。
  **未移植项**（照例记明理由）：`win32.spec.ts`、`built-migration-worker.e2e.ts`、
  `lease.two-process.e2e.ts`（Windows、需构建出的 worker、需两个 OS 进程）；断言定时器／竞态／mock／
  注入 fsync／注入 flock／注入 `scheduler.yield`／`AbortSignal` 的用例（同步后没有对应接缝）；
  Node 私有解码器那一支（`zstd-private-decoder` 探入流句柄复用原生上下文，本仓只有一个解码器实现，
  故「两条路对等」的用例并成一条）；三个驱动 `ensureJsonlGenerationCurrent` 的 zstd 用例（本仓没有
  这个独立入口，其主题改由迁移路径与 `tests/zstd.lisp` 覆盖，见该两文件文件头）；以及
  `v3-event-admission` 里靠 mock 让存储失败的那圈畸形载荷；
  以及 `jsonl.spec.ts` 的两条 nested-v3 Assistant 后端用例——**这一条是待补的缺口而非
  不可表达**：它要的 llm assistant-stream 夹具是可造的（已落的 v2-to-v3 就在用 `expand-assistant-stream`
  与 `BlockAssembler`），记在此处待补。
  移植中查出的源码缺陷（已修并反映在用例上）：`+discriminant-keys+` 漏了 `:target`，使
  `agent/inbox/spliced` 的 `target` 读回成字符串，而 v2/v3 的代码用 `EQ` 把它与 `:next-step` 比较，
  于是每一个 inbox-splice 的迁移都被误拒；另有扫描器检查点早于正文写入导致 stage 校验误报
  `torn physical tail`、`%list-directory` 把「已存在的非目录」当空目录列举、发现逻辑因
  `uiop:directory-files` 需要目录路径名而返回空。
- jsonl 后端的压缩层**已改为真压缩**（本条推翻早先「只落不压缩那一路」的决定）：新增
  `src/zstd.lisp`，经 **CFFI 直连进程内 libzstd**（`ZSTD_compress2`／`ZSTD_decompressStream`），
  不启子进程、不调 `/usr/bin/zstd`——对位上游的 `node:zlib`，写出的是同一种 libzstd 帧，上游读得回来
  且反之亦然。容器语义照上游：materialize 为「头帧＋首批帧」，每次 append 各成一帧，迁移文件为
  「头帧＋正文一帧」；帧带 `ZSTD_c_checksumFlag` 校验和；末帧被截断时用前缀解恢复已刷盘的完整记录，
  由写路径截断重写。库在加载时惰性载入，载不到只拒 `:zstd`（`zstd-unsupported-error` 带上载入失败
  原因）而不影响不压缩部署；因此上游默认值 `:zstd` 在本仓**可直接用**，部署配置不再必须写
  `:compression :none`。`.asd` 为此新依赖 `cffi`。
  一个实现上的坑：CFFI 的 `with-foreign-objects` 把缓冲区分配在控制栈上，原先 1 MiB 的解码窗口直接
  把 SBCL 的绑定栈打爆（`Binding stack exhausted`，表现为整进程 fatal），故压缩界与解码窗口改为
  `foreign-alloc` 堆分配＋`unwind-protect` 释放，窗口取 `ZSTD_DStreamOutSize()` 的 128 KiB。
  另一个语义要点：libzstd 的块上限是 128 KiB，只有跨多块的帧才能在截断处恢复出完整记录——上游的
  torn 夹具用 30 万字符的噪声记录正是为此，故本仓的恢复用例也用同样大小的记录构造末帧。
- `session-persistence-jsonl` 的三处平台件按仓库惯例替换：`flock` 独占锁改用 `O_EXCL` 锁文件、
  迁移校验的 worker 线程改同步、`win32.ts` 不移植。
- host 面 `shell` 一族已落（标准档 `tool-bash` 的前置）：`shell`（接缝：服务名、退出状态解析、
  渲染）、`shell-env`（额外环境变量的注册表）、`bash-local`（本地 bash 执行器）、`bash-sandbox`
  （经 sandbox 策略受限的执行器），19／30／100／56 checks。`tool-bash` 本身还需 `jobs` 接缝与
  `jobs-local` 提供者，排在下一批；pwsh 那一族（`pwsh-local`／`pwsh-sandbox`／`tool-pwsh*`）按惯例不移植。
  `shell-env` 有一条用例是**改写**而非照搬：上游靠 cordis 的动态 fiber 作用域让「父作用域上注册的插件」
  在子作用域销毁时撤下贡献，本仓的 `context-effect` 归属被交付的那个 context 的 fiber，故用例改写成
  「子作用域上的注册表随该作用域销毁而撤下贡献」，契约相同（已记在 `registry.lisp`）。
- `subprocess-local` 的 `%retained-octets` 修掉一处**数据损坏级**缺陷（由 shell 族的移植作业报出）：
  它用 `loop … for offset = 0 then (+ offset (length chunk))`，而 `loop` 在本次迭代末尾先推进 `chunk`
  再按**新** chunk 计算 `offset`，于是除第一块外每块都落在错误偏移上——任何真实命令（块长由内核决定、
  长度不等）的保留输出都会被插 NUL、丢字节。既有夹具全用等长块（`hello`/`world`、`abcde`/`fghij`），
  错算术恰好得到正确答案，所以全绿也照样漏。已改为显式 `dolist` ＋ `incf` 并补不等长用例（含丢弃队首后
  的窗口），该套件 212 → 217 checks；全仓审计该写法，仅此一处。修好后 `bash-local` 当初被它挡住的
  三条用例（含上游的两写命令）得以照原样移植，该套件 96 → 100 checks。
- `jobs` 接缝＋`jobs-local` 提供者与 `shell/tool-bash` 已落（12／195／206 checks），标准档的 shell
  工具至此齐备。`jobs` 依赖的 `dsh-brand`（编译期幻影类型，无运行时对应）与 `dsh-invariants`
  （诊断服务）按本仓既有先例记为不移植，与其 `invariant.ts` 整文件一道留下。`tool-bash` 的
  `apply` 因与 `CL:APPLY` 同符号而改名 `register-bash`；`JobHooks.done` 在同步化后用带锁的
  `job-completion`（settle／listen／await）表达，`wait` 阻塞、`process-job` 把上游的 async IIFE
  放到工作线程上跑；未移植的用例是那 4 条要真 `job_output`／`job_kill` 工具（`tool-jobs` 未落）与
  4 条要循环 append 钩子的升级用例，以及整份 `integration.spec.ts`（它跑 agent 循环）。
- `schemastery` 修掉一处**横切所有插件配置**的缺陷（由 `tool-bash` 的移植作业报出）：声明的默认值会
  顶掉显式 `false`。根因是结构性的——`resolve-dict` 用 `getf` 取值，而本模型里 `false` 与「缺失」都是
  NIL，`schema-resolve` 只看值便无从分辨，于是 `z.boolean().default(true)` 的「保留 false」语义丢失，
  **显式关掉的开关会被打开**。修法是把 presence 问在**容器**上：新增 `%ENTRY-PRESENT-P`（plist 用
  `member`，数组按下标范围——`schema-property` 两处都走它），`schema-property` 把答案以 `:present`
  带进解析，`schema-resolve` 的默认值替换改为只对「数据未持有的成员」生效；直接调用（不带 `:present`）
  仍是原来的读法。该套件 204 → 207 checks，新增用例同时钉住对象成员与数组元素两条路径。修好后
  `tool-bash` 撤掉绕行、恢复上游声明的默认值（202 → 206 checks）。
- `preset/persona`、`fs/tool-str-replace-editor`、`context/agent-instructions` 已落（27／113／260 checks）。
  三条都是标准档的行（identity 段与文件系统工具），也是 agent 面工具族的先行者。
  `agent-instructions` 初版 136 checks，其余用例当初因缺 `agent-loop-testkit` 而被跳过；testkit 落地后
  全部请回（动态嵌套上下文的一整组：attach／replace／remove／dedup、tombstone 重载、符号链接到目录的
  移除、不可用作用域、按会话隔离的版本缓存、版本／SHA-1 快路径、压缩重整、恢复后的历史派生、
  已关闭步的 seed、被忽略的失败／中止／无 agent 结果、监听器释放，以及 inbox 同步与插件导出形状），
  达 260 checks，并因此挖出 **6 处源码缺陷**（`probe-scope-instruction` 把缺失目标报成存在；
  `reconcile-instruction-context` 的收尾错落在逐目录 `dolist` 之内致其恒返 nil；该 `continue` 处用了
  `(return)` 而中断整个目录；pre-step 的 `member` 作用在向量上；被取消的 pre-step 未保留 pending
  context；两个导出名不匹配）。仍留在外的只有 `.e2e.ts`（要真模型）、`MockAdapter` 脚本化的中止用例、
  logger mock、`tools/post-execute`／嵌套派发，与跨会话 inbox 恢复。
- **基础设施决定（本批新立）**：`test-support/agent-loop-testkit` 上游只有 167 行 src，却被**二十多个包**
  的 spec 引用（`subagent/*`、`tool-subagent*`、`todo/tool-todo`、`workflow/workflow-ptc`、`goal/*`、
  `schedule/*`、`api/session-controller`，以及本仓**已落**的 `terminal-bash` 与 `tool-bash-persistent`
  ——它们当初正因缺它而丢了用例）。逐个包绕开不划算，故先把它作为一套系统落下来，供后续各批使用；
  它挂载的服务（agent、agent-loop、llm、session、session-projection、system-prompt、tools、cordis）全都已移植。
- `attachment-local`（图像附件提供者）**已随批次⑫ 第三件落地**（见 §二 行注、§4.6 与 §六）：原生图像库
  `sharp` 按 **zstd 同一先例**处置——不引入外部二进制，需要它的四条路径（解码与元数据探测、归一化重编码、
  请求图变换，以及读回时的头探测）以专用条件 + 可路由 `code` 明确拒绝并记档，不需要它的路径全部实现
  （不可变对象发布协议、逐字节文件存储、压缩上限判据、编码阶梯的判据逻辑、规范化透传判据、请求图身份）。
  另有一处本仓新增：内容寻址要 SHA-256，而本仓没有 crypto 库，故手写了 SHA-256（同 `context/agent-instructions`
  对 SHA-1 的处理）。
  依据有二：其一是既有先例（zstd 那一层就是这么定的——本机有 `/usr/bin/zstd` 也不用）；其二是
  `tool-fs` 的 `read_image` 是**组合条件注册**的（`fs/tool-fs/src/index.ts` 只在 `attachments` 服务
  已挂载时才注册它），所以 `attachment-local` 并不是 `tool-fs` 的前置，`read`／`write`／`edit` 不受影响。
- `llm` 的接缝修掉一处**跨包**缺陷（由 `attachment` 接缝的移植作业报出，核实后修）：上游的附件存储有
  **两个**宿主路径操作——`imageHostPath`（归一化图像对象）与 `fileHostPath`（逐字节存储的文件对象），
  两者 ref 类型与语义都不同，后端可以只对其中之一是宿主文件支撑的。本仓把它们压成了一个
  `attachment-store-file-host-path`，且**图像那条路径也走了它**（`llm-deepseek` 的
  `resolve-image-access`）。后果：只存图像的后端会被读成「无路径」，两者都存的后端会解析到错对象；
  因为默认方法答 NIL，所以不会报错，只会静默降级。已补 `attachment-store-image-host-path` 并改图像
  调用点，`llm-deepseek` 的夹具拆成图像／文件两个槽位、新增用例钉住「图像只认图像操作」（496 checks，
  +2）；这条用例在修前必然失败。
- `fs/tool-fs-search` 的检索后端：上游 `@vscode/ripgrep` 自带 `rg` 二进制，本仓改为**经子进程接缝调系统
  的 `rg`**（`subprocess-resolve-executable` 查 `PATH`，绝对路径作 `argv[0]`），与 `bash-local` 调系统
  `bash` 同一读法；不 vendor 二进制、不移植其下载／版本逻辑，sidecar／Electron-ASAR 的两条 spec
  （`rg-path`／`rg-sidecar`）与那个进程级记忆化 promise 一并留下。代价已记在文件头：**没有 `rg` 的部署
  会以 `rg-not-found-error`（`code SEARCH_FAILED`，报告指名 `"rg"`）失败**，而上游自带副本不会。
- `fs/tool-fs` 已落（419 checks）：`read`／`write`／`edit` 三个工具加组合条件注册的 `read_image`。
  **未移植项**：`read_image` 提供宿主文件路径的那一条（要 `imageHostPath` 为真的 provider，而
  `attachment-local` 未落，故图像用例挂内存记录型 store）；嵌套 PTC-mode 一条（经假 PTC runtime 驱动
  `run_code`，该传输本身归 `core/tools` 自己的套件）；并发两改一条（本仓 dispatch 同步，无 barrier 可
  竞争，陈旧版本用例已从单线程覆盖同一守卫）。结果是 `diff` 以**行级 Myers O(ND)＋三行上下文 hunk
  分组**替代 `diff` npm 包，唯一已知分歧已记在 `src/diff.lisp` 文件头。
- `plan/plan-mode` 已落（117 checks）：按 agent 记的协作状态、指导段、`exit_plan_mode` 与 `plan` 投影。
  两个上游接缝当初未移植——`/plan` 命令（`@deepseek-ai/dsh-commands` 的 `ctx.commands`）与评审通道
  （`@deepseek-ai/dsh-user-questions` 的 `ctx.get('userQuestions')`）——故命令贡献整体略去，exit 工具经
  上游自身的缺席拒绝降级（`degrades-to-the-manual-exit-when-no-user-questions-seam-is-composed` 钉住
  该路径）。**这两个接缝现已落地**（见下一条），降级理由随之失效，但接线与那批未移植用例尚未做，
  故 `%execute-exit-plan-mode` 仍以 `plan-review-unavailable-error` 收尾：这是一件**待接线**的事，
  不是移植缺口。待接的用例：`/plan` 命令整块、五条 PTC 软层，以及需评审通道的 exit 用例（NO_PROVIDER
  降级、runtime-owned-agent 拒绝、批准路径、PTC 评审、批准退出投影、退出刷新叙述、四种
  keep-planning 形状、presentation intent、dismiss／abort 失败、中止信号转发、评审中 disposed）。
- `packages/interaction` 的命令与问答三件本批已落（122／35／37 checks）：`commands`（人的斜杠命令注册表）、
  `user-questions`（人机问答接缝，即上条的评审通道）、`tool-ask-user`（面向模型的 `ask_user_question`）。
  三者的偏差逐条记在各自 `src/index.lisp` 的文件头，要点是：`commands` 的 Typert Remote 面照本仓先例
  不移植（`list`／`execute` 两个 `@Remote` 成员是普通本地函数 `command-runtime-list`／
  `command-runtime-execute`），`brand.ts` 的两个幻影构造子是恒等函数，无事件循环下把 promise 竞速改为
  同步 handler 契约（信号在 lifecycle 开启前与 handler 返回后各查一次，正是上游 `withAbort` 的两个
  检查点），`commands/change` 的「返回被拒 promise」那条警告臂在 CL 无对应（没有 rejection 通道）；
  `user-questions` 的 `restoreUserQuestionError` 没有跨边界的对象可复原，故 `user-question-error`
  原样透传；`tool-ask-user` 不自造条件类（转交接缝的 `user-question-error`，由工具运行时结构化）。
  三包的 `invariant.ts`（要 `dsh-invariants`）与其 spec 照本文件首条不移植。
- **待修的潜在偏差：`schemastery` 的对象型 schema 把 `{}` 读反了**。实测：
  `(schema-validate (schema-object (list :a (schema-default (schema-number) 1))) dsh.util.json:+empty-object+)`
  → `issues = (("expected object but got EMPTY-OBJECT"))`，而同一个 schema 对 `NIL` 会解出 `(:a 1)`。
  两个方向都与本仓的 JSON 值模型相反——`{}` 的拼法是 `+EMPTY-OBJECT+`，且
  `dsh.util.json:json-object-p` 明确认它是对象；而 `NIL` 在本模型里是 `false`。根因是
  `schemastery/src/types.lisp` 的 `resolve-dict` 用 `(or (null data) (cosmokit:is-plain-object data))`
  准入，而 `is-plain-object` 要求 `consp`，于是「空 plist 就是空对象」（该文件注释里的前提）与
  「JSON 的空对象是个关键字」对不上。
  修点不在 schemastery 内部：它是 vendor 移植，只依赖 `cosmokit`／`cl-ppcre`／`closer-mop`，而
  `dsh.util.json` 是本项目自造的地基，从 vendor 反向依赖它会形成层次倒置。当前**不可达**——
  插件 Config 来自 loader 的 Lisp 数据文件（空对象读作 `()`），没有调用方把 JSON 解码出的 `{}` 交给
  schema。故记在此处待修，修法是**在 JSON→config 边界把 `+EMPTY-OBJECT+` 归一为 `NIL`**（standard
  档驱动会引入这条边界，届时一并做掉并补用例）。
- `packages/storage` 三件套已齐全：`storage` 枢纽、`storage-json` 后端（含枢纽的
  `tests/contract.ts` 共享 KV 契约套件，后端 spec 调用它跑）、`storage-domain` 数据形态。该形态
  有两处刻意的偏差。其一是**记录 schema 用 `schemastery`**，上游在这个文件里用 zod（插件 `Config`
  仍是 schemastery），本仓只有一套校验器，第二套会留两个漂移点，故域 spec 的 schema 一律
  schemastery。其二是**插件函数的符号**：上游的插件名 `storage-domain` 在枢纽里已是它的
  `ctx.storage.domain` 取值器的导出符号，两者不能同为一个导出符号（同时使用两套系统的包会在
  `defpackage` 处被拒，而 `defplugin` 直接覆写枢纽的泛函数），故函数写作 `storage-domain-plugin`，
  登记时显式写出上游的插件名 `storage-domain`，配置行照旧拼 `storage-domain`。
- **`skill/skill-filesystem` 已落（142 checks），两处按本仓惯例不做**。其一是**文件监视器**：上游
  `src/index.ts` 里约三分之一的篇幅是 `SkillWatchManager`（Chokidar 句柄、缺失根探测、按项目数上限、
  合并失效），本仓没有文件监视器——`util/home-paths` 因此不移植 `canonicalizeWatchPath`，
  `settings-file` 同样不带 watcher——故监视器、`watch` 一族配置字段（含 `watchUsePolling`／稳定性窗口／
  间隔／项目上限／链接跟随）与整份 `tests/skill-filesystem-watcher.spec.ts` 及 spec 里五条驱动监视器的
  用例一并留下；留下的是目录真正依赖的那一半：发现、解析、取数，以及**首方 `fs/observed` 的同步失效
  通路**（正是上游自己那条 `without a watcher` 用例走的路径）。其二是 **`yaml` 依赖**：上游用 `yaml`
  包解析 frontmatter，本仓没有 YAML 库（`settings-file` 同样「没有 YAML」），故新增 `src/yaml.lisp`
  读一个**记档的子集**（块映射与嵌套、标量块 `|`／`>`、单双引号标量、流集合、核心 schema 的
  标量与整数解析；锚点／别名／标签／多文档／合并键／复杂键／跨行标量一律**报错**而非读成别的东西），
  子集之外只丢该文件一个，与上游「解析失败丢该文件」的结局相同。另有三处形态差异记在文件头：
  provider 同步（信号在入出两侧各查一次）、`dispose` 只落一个标志位（无监视器可关）、以及无 fs 服务时
  的宿主回退改为走 `dsh.fs.fs-local` 的 `directory-entry-names` 与 `read-whole-text`（故该路径下二进制
  样本也是 `FS_NOT_TEXT`，上游 `readFile(…, "utf8")` 会替换非法字节）。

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
  只剩一次同步调用。
- 未挂持久化后端时 disposal 不关写路径，这与上游「恒有 handle」的差异是一处挂载差异而非缺陷。

### 4.5 摘要算法与格式偏差

- 会话目录名与上传索引的命名空间摘要用 **MD5**，不是上游的 SHA-256（前者只是本机表里的键／
  目录名，无外发语义）。
- `settings-file` 写紧凑 JSON（上游 `JSON.stringify(root, undefined, 2)` 缩进）。
- 目录列举排序是码点序（上游 `localeCompare` 依赖 locale）。
- `fs-local` 的版本令牌降到秒级（上游带纳秒）。

### 4.6 「standard mode」的判据（目标 `实现 dsh 的 standard mode`）

上游把这个模式定义在 `packages/preset/agent-presets/presets/standard/`：`preset.yml` 的名字是
**标准模式**，描述为「功能完整的编码 Agent，支持文件编辑、Shell、文件与网页检索、Skills、计划、目标、
子代理和工作流」。组成是 **agent 面**（`agent.cordis.yml`，32 行 `- id:`，266 行）加上 **host 面**：
共享核心 `packages/bundle/base/cordis.patch.yml`（89 行 `- id:`，512 行）、模式 bundle
`packages/bundle/web-app/cordis.patch.yml`（101 处行编辑，516 行），以及 app bundle 的 5 行。注册表本身、
sandbox 与审批栈、持久化、模型路由归 host，不进 preset。`agent-presets` 那一行把 `config.default` 设为
`standard`，它由 app 层（`apps/*` 的启动脚手架）注入，`packages/bundle` 里没有这一行。

**所以这个目标 = 让一个 standard 档驱动把 host 面与 agent 面整棵树挂起来，且每一行都解析得到。**
（2026-10-02 起改为**削减口径**：不做子代理，`delegation` 组整块与 `workflow` 一族一并去掉，见下。）
作为尺度对照，本仓已落地的 minimal 档来自 `packages/bundle/sdk-minimal/cordis.patch.yml` 的 32 行。
按行清点：

- **已具备（agent 面）**：`persona`、`agent-instructions`、`tool-bash`、`tool-fs`、`tool-fs-search`、
  `skill-filesystem`、`tool-skill`、`planning`＋`plan-mode`、`tool-ask-user`、`goal` 一族四件
  （`goal`／`goal-round-driver`／`command-goal`／`tool-goal`）、`tool-jobs`、
  `compaction` 一族四件（接缝 `compaction`／后端 `compaction-basic`／`tool-result-pruner`／
  人的 `/compact` 命令）、`subagent`（委派接缝本体，`packages/subagent/subagent`；其后端与工具见下条）。
  注意 `present` 一行对应的 `deliverables/tool-present` 是另一个包，已移植的
  `core/agent-tool-presentation`（表现层服务）不是它。
- **已具备（host 面）**：`sandbox`／`sandbox-policy`、`approval`（`interaction/user-approval`）、
  `ptc-runtime`、`shell-env`／`tool-bash`／`bash-sandbox`、`fs-observation-policy`、
  `llm`／`deepseek-llm-api-extensions`／`llm-deepseek`／`llm-retry`、`session` 一族（含
  `session-persistence-jsonl`、`session-projection`）、`commands`、`user-questions`、`jobs`
  （`dsh-jobs-local`）、`subprocess`、`spill-local`／`spill-policy`、`storage`／`storage-json`／
  `storage-domain`、`settings`（`dsh-settings-file`）、`plugin-manager`、`timer`、`agent`／
  `agent-loop`／`system-prompt`／`tools`／`agent-default-model`、`skill`、`image-offload`；
  `tool-fs` 一族的 host 侧行同上。
- **未移植（agent 面，16 个包）**：`delegation` 一族六件——`tool-subagent`、
  `tool-subagent-control`（`list-agents` 是它的子路径）、`subagent-fork-in-process`、
  `subagent-spawn-in-process`、`subagent-codex`、`subagent-claude-code`（接缝本体 `subagent`
  已落；其 `subagent-in-process-driver` 后端与 `subagent-acp`／`subagent-dsh-sdk` 仍未移植，
  三者不在本族的件数内）；
  `workflow` 一族四件——`workflow`、`workflow-ptc`、`tool-workflow`、`tool-ralph`；
  外围六件——`tool-todo`、`tool-web`、`tool-present`（批次⑥）、`interaction/permission-presets`、
  `fs-sandbox`（批次⑧）五件已落地，`skill-badge` 已随批次⑬ 落地；`preset/agent-presets`（名册机制本身）与
  `boot/plugin-manager` 的 `tools` 子路径（`tool-plugin-manager` 行）经批次⑬ 审计判为**无活跃实例**（见下），
  不再在列。
- **未移植（host 面，台账此前未记的 16 个包）**：`session-title`、
  `session-title-first-prompt-llm`、`session-query-sqlite`、`session-projection-cache`、
  `session-telemetry-otel`、
  `typert/registry`、`typert/loader`、`api/gateway`（即 `typert-gateway` 行）。
  其中 `web/web`、`web/web-search-deepseek`、`web/web-fetch-http` 三件已随批次⑥ 落地，
  `timeout-policy`、`repeat-tool-reminder`、`command-feedback`、`session-checkpoint-policy`、
  `mcp-resources` 五件已随批次⑦
  （`guard/timeout-policy`、`guard/repeat-tool-reminder`、`feedback/command-feedback`、
  `session/session-checkpoint-policy`、`mcp/mcp-resources`）落地，
  `session-log-deepseek` 已随批次⑨ 落地，均不再在列。
  `tool-ralph`、`tool-todo`、`tool-web` 三行在
  host 面与 agent 面各出现一次，按一件计。
- **§4.3 判不移植、但 host 面的行仍引用（原 6 个包，已落三件，余三件）**：已落的三件是
  `llm/token-meter`（批次⑫ 首件；它有一半的着落早就写明——`compaction-basic` 的 `meter.lisp` 定义了
  它的服务名与两个泛型 `token-meter-measure`／`token-meter-estimate-message`，任何实现只要注册那个名字
  就能被后端读到，缺实现时在计价点报错，本包即该实现）、`credentials/credentials-local`（批次⑫ 第二件；
  它正是 `credentials` 行的提供方）与 `attachment/attachment-local`（批次⑫ 第三件；它正是
  `attachment-local` 行的提供方，削减只有原生图像库那一件）；余下 `vendor/hmr`、`llm/llm-pi-ai`、
  `llm/plugin-package-inventory-deepseek` 三件。这些行要满足「每一行都解析得到」，就得补移植，或按
  minimal 档先例列出来并在文件头写明为何不会有活跃实例。
- **Windows 专属，不移植**：`tool-pwsh`、`pwsh-local`／`pwsh-sandbox`、`terminal-pwsh`、
  `tool-pwsh-persistent`——上游这些行以 `process.platform` 判定，本仓按既有惯例不落。

规模（上游 `src`／`spec` 行数，`src` 不含 spec）：

| 分组 | 包数 | src | spec |
|---|---|---|---|
| agent 面 `delegation` 一族 | 6 | 3914 | 11745 |
| agent 面 `workflow` 一族 | 4 | 3115 | 3601 |
| agent 面外围 | 6 | 4906 | 6624 |
| host 面（此前未记） | 16 | 12637 | 18226 |
| §4.3 判不移植而行仍引用 | 6 | 9594 | 13069 |
| 合计 | 38 | **34166** | **53265** |

上表是**削减前的全量口径**（38 包，留作对照），本节的结论已改用下文的削减口径。对照本仓当时的
116992／102926／101 系统，全量落齐约 149299／155386／137；与更早记的 14743 差别在三处——
`delegation` 一族按 `tool-subagent` 一件（1563）少算了整个 `subagent` 栈、`tool-jobs` 与
`tool-present` 未进合计、host 面被当成「差不多」而漏了那 17 个包。

**削减口径（2026-10-02 决定，取代上面的全量目标）**：不做子代理。上游 standard 档把整块委派与工作流放在
preset 的同一个 group 里，`packages/preset/agent-presets/presets/standard/agent.cordis.yml` 的
`- id: delegation`（L169-241）内含 `tool-subagent-control`、`list-agents`、`tool-subagent`、
`subagent_fork`、`codex`／`claude-code` 两个可选后端，以及 `workflow-ptc`、`tool-workflow`、`tool-ralph`。
`workflow` 一族四件都挂在委派接缝上——`workflow-ptc` 与 `tool-ralph` 的 `inject` 各含 `subagents`，
前者启动时对提供方做存在性校验、缺注册报 `AGENT_START`——没有 subagent 提供方就挂不上，故随之一并去掉。
host 面对应的十行同样不列：`subagent`、`subagent-spawn-in-process`、`subagent-fork-in-process`、
`tool-subagent-control`、`list-agents`、`tool-subagent`、`tool-subagent-fork`、`workflow-ptc`、
`tool-workflow`、`tool-ralph`（见 `bundle/base/cordis.patch.yml` L335-373 与
`bundle/web-app/cordis.patch.yml` L464-493）。已落的接缝本体 `subagent/subagent` 遂无活跃实例，
代码留在仓里但驱动不再挂载它，那 5468 源行／9147 测试行／1020 checks 是沉没成本。
未移植规模由 39 包／34526／54156 减为 **29 包／27497 源行／38810 测试行**（减 delegation 6 件 3914／11745
与 workflow 4 件 3115／3601）。对照本仓 120496／105727／105 系统，落齐约 144748／140048／127。
（2026-10-02 起这 29 包已开工，已落：批次⑥ 六件 `web/web`、`web-search-deepseek`、`web-fetch-http`、
`tool-web`、`todo/tool-todo`、`deliverables/tool-present`；批次⑦ 五件 `guard/timeout-policy`、
`guard/repeat-tool-reminder`、`feedback/command-feedback`、`session/session-checkpoint-policy`、
`mcp/mcp-resources`；批次⑧ 两件 `fs/fs-sandbox`、`interaction/permission-presets`；批次⑨ 首件
`session/session-log-deepseek`。上游与本仓行数、checks 见 §二，checks 合计见 §五。）
批次⑨ 第二件 `session-title` 一族三件一并移植（2026-10-03）：上游三件为 `session-title`
（src 1095／tests 1584，其中 `invariant.ts` 不移植）、`session-title-llm`（src 296／tests 365）、
`session-title-first-prompt-llm`（src 40／tests 275）。第三件硬依赖第二件
（`registerSessionTitleLlmProvider` 与 `SessionTitleLlmConfigFields`），而第二件此前不在台账的未移植
清单里，故三件必须一并移植，第二件在台账里记为**新发现的支撑包**——`bundle/base/cordis.patch.yml`
L55／L62 正是这两行
（id 分别为 `session-title` 与 `session-title-llm`，后者的 name 是
`@deepseek-ai/dsh-session-title-first-prompt-llm`）。勘察结论：服务注册 `title`（stateVersion 1）与
`titleInput`（stateVersion 3）两个投影、注入 `sessions`／`sessionProjections`、provider 契约
（`automatic` 取 `first-prompt`／`all-prompts`）、五处监听（`session/event`、`llm/stream`
global＋prepend、`session/disposed`）、以及 `session-title-llm` 的 route／framing／timeout／assembly
策略与 `SESSION_TITLE_TIMEOUT` 码。本仓无事件循环，Promise 与 AbortController 的并发机制按
`session-checkpoint-policy` 先例同步化（在途工作的取代／去重退化为普通的同步调用与状态守卫）。
**这一族三件已全部落并全绿**：`session/session-title` 91 checks、`session/session-title-llm` 56 checks、
`session/session-title-first-prompt-llm` 23 checks（后两件的插件名分别是 `session-title` 与
`session-title-first-prompt-llm`，`session-title-llm` 是被两者共用的策略库、不单独占一行配置）。按本仓
惯例的偏离：①提供方 `generate` 是同步函数，取代与陈旧用修订号＋信号守卫表达；②自动工作不在微任务
上，而在有标记的 `llm/stream` 请求处排空——`session/event` 监听器不得向其观察的会话追加
（`APPEND-REENTERED-ERROR`），故 `request/header` 起跑一路没有对应物，宿主可在任何请求之前显式
`refresh`；③`timeoutMs` 的 `MAX_TIMER_DELAY_MS` 上界不移植（时长在本仓一律按秒），deadline 用
`make-deadline`＋`deadline-signal` 表达并在此边界把毫秒换算成秒；④模型调用同步化，`for await` 变成对
`llm-stream` 所答块向量的一次遍历，deadline 在派发前、逐块、以及流结束后各查一次；⑤首条消息提供方的
选择器具名导出，使「空请求」这条不可能的边界可被直接测到，而不必像上游那样 spy `register`；
⑥上游用假计时器测超时，本仓无假计时器，改为协作式适配器（等信号被中止）与超预算的慢适配器，用真实
时间断言 `SESSION_TITLE_TIMEOUT`。

**批次⑨ 余下的三件，一件落、两件判不移植（2026-10-03）。**

`session/session-projection-cache` **已落并全绿（51 checks）**，是 `session_projcache` 域的第一个消费者
（此前 `storage-domain` 只有自身套件）。四处按本仓惯例偏离：①写链同步，`await put` 就是 `kv-table-put`；
②间隔节流没有计时器，改为每事件评估「自首次变脏是否已过间隔」，完全静默的会话推迟到下一个强制点；
③读回记录先经 `RECORD-FROM-STORED` 把记录自有成员与行内状态规范成关键字，投影键保持字符串——磁盘
JSON 的键一律是字符串，而本仓的投影状态与检查点行是关键字 plist，不去规范化则重启后的行会被注册表
当作不可用；④记录 schema 的 `created-at` 不标 `SCHEMA-REQUIRED`：`schema-object` 的必填只认声明的
关键字名，而磁盘文档的键是字符串，故必填由身份匹配来落实（缺 `created-at` 的行与活会话头不可能相等）。
另有一处已记的既有性质被本轮撞见：`schema-object` 对字符串键的记录实际上是「未声明键照留」，所以
`+checkpoint-record-schema+` 对磁盘记录基本不设防；真正拦住陈旧/异源行的是文档版本、行 `ver` 与身份
匹配三道，`invalid-records: backup-and-skip` 因此在本仓很少触发——套件改了首例的断言，改测「畸形记录
读作缺席」而非备份文件。上游那 4 份归档 JSON fixture（v3/v4/v5）不移植，本仓的持久拼写是 kebab 关键字，
不再是上游的 camelCase。

`session-telemetry-otel` 与 `session-query-sqlite` 两行**判为不移植、无活跃实例**（见 §六 审计要点）：
两者各自硬依赖一个本仓未移植的接缝（`session-telemetry` src 473／tests 809，`session-query`
src 2185／tests 2927），前者还要整包 OTel JS SDK（Quicklisp 无对应系统，忠实移植等于重写 SDK），后者的
SQLite/FTS5 半边在 `bundle/base/cordis.patch.yml` L136-140 的 standard 配置里本就是 `path: ':memory:'`、
`openAt: never`，而 base＋agent 两棵树里没有一处读 `ctx.sessionQuery`／`ctx.sessionTelemetry`。故驱动
届时按 minimal 档 `llm-retry` 先例把这两行列进「不列并注明原因」，不补接缝也不补后端。
剩下的 host 面 16 个包逐个查过，`inject` 里没有一个带 `subagents`，这道切口不向内扩散；
preset 文本里「子代理和工作流」两项描述随之失效，驱动要按 minimal 档先例在文件头写明为何不列那些行。

**Typert 一族三行判为不移植、无活跃实例（2026-10-03）。** ⑩ `typert/registry`＋`typert/loader` 与
⑪ `api/gateway`（即 `typert-gateway` 行）整体收敛为「不列并注明原因」，理由是这条链只为 Host↔Client 的
带类型 RPC 而存在，而削减口径已经切掉了 client：

- `typert/registry`（src 904／tests 597）在运行时存生成物的反射、惰性 schema 工厂与调用描述符，供
  `ctx.typert` 读取；`typert/loader`（src 464／tests 723）把 Loader 组合里各包的生成物自动登记进去；
  `api/gateway`（src 4370／tests 7476）的 host 半边 `typertGateway` 把标了 `@Remote` 的业务方法按描述符
  校验后调用，client 半边 `ctx.remote` 才是对端。三者都消费 `typert/protocol`（src 987／tests 450），
  本仓 §4.3 已记该接缝不移植。
- 无 webui 即无 client，也没有 `bundle/web-app/cordis.patch.yml` L62-186／L263-264 那条把
  `typert-gateway` 绑到 `/api` 的传输；`base` L46-53 的三行在削减档里没有任何一端。
- base＋agent 两棵树里没有一处读 `ctx.typert`／`ctx.typertGateway`／`ctx.remote`（`core/agent`、
  `core/session` 只 import 协议的类型与装饰器；业务侧的 `@Remote` 在本仓早已改成普通本地函数：goal、
  commands、subagent、plugin-manager、credentials、permission-presets、feedback 各自文件头有记）。
- `typert/generator` 是构建期 TypeScript/tsdown 工具，本仓没有打包步骤，也不在待移植清单里。
  §4.6 全量口径里 `api/gateway` 那 4370 源行由此从「待补」移出。

**批次⑫ 里三件判为不移植、无活跃实例（2026-10-03）。** `hmr`、`llm-pi-ai`、
`plugin-package-inventory-deepseek` 各自的前提在本仓不存在，且都不是 standard 档运行的必需行：

- `boot/hmr`（src 723）在运行期热替换 ESM 模块与 profile 配置（`chokidar`＋`picomatch`＋
  `@babel/code-frame`，共用一条重载队列）。本仓是编译镜像：没有模块文件监视，也没有源码重编译；
  `cordis` 的 fiber dispose/reload 不涉及文件或模块。开发期工具，驱动不列。
- `llm/llm-pi-ai`（src 4090）把 `@earendil-works/pi-ai` 的 provider 目录／自建网关适配成 llm 路由，
  还带 OAuth/交互式登录与跨进程刷新锁。忠实移植等于重写该 SDK；standard 档的模型提供方是
  `llm-deepseek`（已落），该行不列。
- `llm/plugin-package-inventory-deepseek`（src 224）枚举 **npm 包图**：`node:fs` 读 `package.json`、
  `createRequire` 解析裸包、Loader 的 ESM entry tree、`ctx.pluginPackages`，可选时还动态 `import`
  `agent-presets` 的 `standingMountFor`。本仓没有 npm 包解析、没有 `package.json`，Loader 的 entry
  命名的是 Lisp 系统与插件而非包，因此这份 `dsh_plugin_packages` 清单没有可枚举的对象；该贡献本身是
  `deepseek-llm-api-extensions` 注册表里的**可选字段**，缺它只是官方请求里没有这个字段。
  故不补 `agent-presets` 依赖也不补该行。

**批次⑬ 首件 `skill/skill-badge` 已落并全绿（18 checks，2026-10-03）。** 内置 `dsh-badge` 技能 provider：
一条候选、正文即随包发布的 `assets/dsh-badge.md`，`assets/dsh-badge.png` 原样随附。两处按本仓惯例偏离：
①资源目录用 `asdf:system-relative-pathname` 从系统自身相对定位，取代上游的 `import.meta.url`；②正文每次
`get` 用 `uiop:read-file-string` 同步重读，取代 `await readFile`。上游那条用 SHA-256 钉住 PNG 字节的用例
没有对应物——本仓没有 SHA-256 实现（`context/agent-instructions` 只有手写 SHA-1），故改为钉 PNG 签名、
IHDR 尺寸（726×120）与精确字节长度三项。

**批次⑬ 余下两件经审计判为「不移植、无活跃实例」（2026-10-03）。** 两件都不是削减后 standard 档的活跃行，
证据是它们在各棵树里的行状态：

- `tool-plugin-manager`（`@deepseek-ai/dsh-plugin-manager/tools`，`boot/plugin-manager` 的 `tools` 子路径）
  在上游**三处出现、三处都 `disabled: true`**：`bundle/base/cordis.patch.yml` L16-17、
  `bundle/web-app/cordis.patch.yml` L394、以及每个 preset 的 agent 面包括
  `presets/standard/agent.cordis.yml` L264-265。全仓再无一处启用它（`packages/` 全目录 grep 只有这三处
  加上 `presets/cordis` 与 `presets/ptc` 两个非 standard 名册）。它的 `tools.ts` 注入
  `tools`／`pluginManager`／`sandboxPolicy`，每次调用都要 `danger-full-access` 升级审批——是交互式
  profile 管理面（webui 的插件管理页）的模型侧入口，与削减后的驱动无关，故不补 `tools` 子路径。
- `agent-presets`（`@deepseek-ai/dsh-agent-presets`，2511 源行／约 6624 测试行）**只被
  `bundle/web-app/cordis.patch.yml` L513-516 挂载**（`config.default: standard`），而那一整棵 patch
  是「不做 webui」那一刀切掉的。它在别处的出现全是 `import type {}` 的类型引用（`subagent/subagent`、
  `host/plugin-inventory`、`webhook/webhook` 的 package.json 依赖与类型导入），而 `subagent` 一族同属
  削减。它做的事——发现 `$DSH_HOME/.agent-presets` 与随包 system 根、解析 `preset.yml` + `agent.cordis.yml`、
  把一份 preset 作为 standing scope 挂载（`mount.ts`，模板里带 `subagents` 注入）、给设置面与客户端提供
  名册/展示/远程面——在削减档里由**驱动直接挂 agent 面**取代（同 minimal 档驱动直接挂 base 树的先例），
  故不移植；这条替代关系同时是 ⑭ 驱动文件头要写明的事。

**批次⑫ 首件 `llm/token-meter` 已落并全绿（70 checks，2026-10-03；复查轮修掉两处缺陷、补三处保真后
由 62 升到 70）。** 它是 compaction 计价点的实际
实现：接缝 `token-meter` 由 `compaction-basic` 定义，本包继承该接缝类并 `:provide` 同一个服务名，故
standard 档驱动只挂 `token-meter-runtime`、不挂接缝插件；四处落地差异（服务名与接缝继承、向量式
surface 与返回新向量的 `commit`、可选成员的 presence 判定、弱表与不再克隆）见 §六 该条。

**批次⑫ 第二件 `credentials/credentials-local` 已落并全绿（157 checks，2026-10-03）。** 上游是
`bundle/base/cordis.patch.yml` L104-105 那两行（id `credentials`、name `@deepseek-ai/dsh-credentials-local`）
的提供方，单文件 src 935 行＋五个 spec 1504 行。它是本仓第二个「文件承载的提供方」，与 `settings-file`
同形：继承接缝抽象类并 `:provide` 接缝名（`credentials`）、`initialize-instance :before` 从 config 解析
绝对路径、`:after` 装拆除效应再读文档、写路径在 `with-file-lock` 下先 `reconcile` 再只改自己那一项。
按本仓惯例的偏离（文件头逐条写明）：①**无文件监视器**——上游 `chokidar` 的热发布整半去掉，`watch` 与
`debounceMs` 不再是配置键，外部编辑改在下一次写入的 reconcile 里折入（上游每次写入前本就要做这一步，
reconcile 本身保留）；②**文档是 JSON 不是 YAML**——本仓无 YAML 库，默认名 `.credentials.json`，并新增一条
上游没有的扩展名检查（非 `.json` 被明确拒绝，而不是把用户从上游带来的 `.yaml` 当 JSON 读、报一个
「某字符处解析失败」），故注释／空白／引号拼写不保留，空 `env` 映射与缺失 `env` 归一（两者在缝里
都是「没有环境值」），重复键由 JSON 读取器的「后者胜」吞掉而无法报错（上游 `uniqueKeys` 能报）；③**无
操作链**——写是同步的，写锁仍排除其他进程，拆除时没有在途操作可排空，故 `drain` 那半没有对应物，
拆除只把 `closed` 置位使句柄上的写失败；④**缺文件由文件系统判定**——读失败只在文件不存在时读作缺席，
权限拒绝与「文档位置是目录」照旧上抛，权限位检查走 `sb-posix` 自己的 errno，父组件是普通文件时报
ENOTDIR 而不是「还没有凭据」；⑤**写路径把记录整份准入**——上游只查 api-key 的 key／env 与 grant 的
payload，本仓在渲染前把标签与字段白名单也一并判掉（读路径本来就拒绝它们），并给空 `env` 归一；
⑥ `assertJsonValue` 的三种理由（非有限数／循环／无 JSON 拼写）在本仓收敛成一条 `is-json-value` 判定，
故写路径的诊断是同一句「holds a value JSON cannot represent」，且**从不引用值或任何嵌套值**；
读路径的 `.inf` 与别名环在 JSON 里根本写不出来，对应用例没有对应物。未移植的 spec 用例：驱动监视器的
整份 `watcher.spec.ts`、以及跨进程迁移竞态那一条（同步写路径无法确定性地调度第二个线程停在锁里，
该决策改由识别器的拒绝路径覆盖，见 `tests/migration.lisp` 尾注）。

**批次⑫ 第三件 `attachment/attachment-local` 已落并全绿（197 checks，2026-10-03）。** 上游是
`bundle/base/cordis.patch.yml` L125-126 那两行（id `attachment-local`、name
`@deepseek-ai/dsh-attachment-local`）的提供方，九个源文件 1552 行、十个 spec 1793 行。落地形态是
「不可变对象发布协议 + 逐字节文件存储 + 一切不需要光栅解码的判据」：暂存写入 `<root>/tmp`、fsync 暂存
文件、硬链接进摘要目标、EEXIST 时回读按摘要去重、`0400`、把目标的父目录逐级 fsync 到 root（含
`%ensure-durable-home` 的每进程一次证明）；文件存储按 `storedFilePath` 的「摘要目录 + 净化叶子名」落位，
两种分隔符手剥、控制字符删除、Windows 非法字符改写、按 UTF-8 字节截断到 255、保留设备名加前缀；读回是
**有界分块**（64 KiB 一读）并在读到末尾时校验字节数与摘要，形态改为「答一个取下一块的无参函数」。
一处削减：**不引入原生图像库 `sharp`**（zstd 先例），故 `detectImage`／`probeImage`、归一化重编码、
请求图变换四条路径以 `NATIVE-IMAGE-UNSUPPORTED-ERROR` 拒绝——它是接缝 `attachment-error` 的子类，
code 取上游在该处本就会用的 `:attachment-write-failed`，故按 class 或 `IS-ATTACHMENT-ERROR` 路由的消费者
仍认；字节上限判定、批次上限、媒体类型白名单、`can-pass-through-normalization`、`initial-dimensions`、
`encoded-alpha-is-compatible`、`encode-first-within-limit`／`is-exhausted-encoding`、
`requestImageVariantId` 全部照常实现且可测。另有两处本仓新增：①内容寻址要 SHA-256，本仓无 crypto 库，
故 `sha256.lisp` 手写 FIPS 180-4（同 `context/agent-instructions` 对 SHA-1 的处理），并用规范向量、
分块一致性、55/56/64/65 字节边界与百万 `a` 五组测试钉住；②`CompressionLimiter` 的队列在同步写路径下
无法形成（一个任务在下一个调用开始前就已返回），故并发数仍解析与校验、队列不移植，同 `credentials-local`
的操作链先例。未移植的 spec 用例是 `image.spec`／`normalization*.spec`／`request-image*.spec`／
`lazy-sharp-failure.spec` 里需要 `sharp` 的那些，改由拒绝断言覆盖（`tests/store.lisp` 与
`tests/service.lisp`）。

**第二次削减（2026-10-02 追加）：不做 webui。** 上游 standard 档的 host 面由共享核心
`packages/bundle/base/cordis.patch.yml` 与模式 bundle `packages/bundle/web-app/cordis.patch.yml`
两棵补丁叠成，后者就是浏览器界面那一棵：`webserver`、`frontend-static`、`open-in-app`／
`ui-open-in-app`、`directory-picker`、`plugin-inventory`、`ui-settings-*`，以及把 `typert-gateway`
的 node 半边绑到 `/api` 的 web 传输（该文件 L62-186、L263-264）。这一整棵 patch 不再列，驱动只挂
`bundle/base/` 的 host 面＋ agent 面两棵树；app bundle 那 5 行同为界面脚手架，一并去掉。
这一刀不碰 agent 面的网页检索工具：`web`、`web-search-deepseek`、`web-fetch-http`、`tool-web` 与
`tool-todo` 都记在 `bundle/base/` 里（L458-472），仍属批次⑥ 的范围内。
一处待定：`base` 自身有 `typert-gateway` 行（L52），它的传输对端本是浏览器，无 webui 后该行只剩
node 半边，批次⑪ 再定是补移植还是按 minimal 档先例列出并注明不会有活跃实例。

驱动落地的形态已定：照 `boot/minimal-driver/src/tree.lisp` 的做法——行是 Lisp 数据（loader entry 的
option plist），写进临时文件后由 `dsh.boot.app-boot` 挂载；standard 档驱动默认走 host 面＋agent 面两棵树。
（原先要求它把 `:compression :none` 明写进配置，是因为压缩层只落不压缩那一路；`zstd` 已真落地后
这条限制取消，配置留空即取上游默认的 `:zstd`，见 4.3。）未移植的行要么不列，要么列出并在文件头说明为何它不会有
活跃实例——minimal 档里 `llm-retry` 与 `sessions` 两行就是这么处理的。

驱动还要顺手做掉 §4.4 记的那件事：若它从 JSON 读配置，**必须在交给 schema 之前把 `+EMPTY-OBJECT+`
归一为 `NIL`**（或在同处补上「空对象」的准入），否则 `{}` 会被 `schemastery` 的对象型 schema 拒绝。

## 五、验证现状

- **方法：逐系统各起一个独立 sbcl 进程**（早先是单镜像串跑）。122 个套件全过、0 报红、0 无套件，
  checks 逐系统累加得 **21625**（批次⑮ `sandbox/sandbox-local` 并入后为 21615，本批
  `fs/tool-fs` +3、`fs/fs-sandbox` +3、`core/agent-loop` +4，三处新增回归共 +10），
  与 §二合计一致；单系统亦可用 `asdf:test-system`（通过时逐条报告、
  失败以非零退出）。改法的原因：`cordis-include/tests` 跑完给进程留下状态，使随后挂载的
  `subagent/subagent` 栈里一个 inject 纤程以 `invalid number of arguments: 2` 失败（单跑该套件全过，
  属跨套件的测试卫生问题而非被测代码缺陷）；逐系统进程互不干扰。上一版记的 17408 是表值而非串跑值。
  （2026-10-03 复核实测：沙箱内 `/home/crf/.cache` 只读，新建系统的 fasl 无处落盘，故本批起用
  `ASDF` 输出翻译把缓存改写到仓内 `/.fasl/`（已入 `.gitignore`），仅影响本次沙箱内的编译缓存位置。
  本轮重跑了 `standard-driver`、`compaction-basic` 与 `token-meter` 三套（见下），其余系统的 checks 沿用此前逐系统实测值。）
- **`/dev/ptmx` 的间歇门禁**仍会打断四个真终端套件（`subprocess-local`／`terminal-bash`／
  `tool-bash-persistent`／`boot.minimal-driver`）。逐系统跑里它们若被打断只计到 193／968／101／50，
  重跑各得 217／979／115／63 全过，累加值已按重跑结果计入。跑 terminal 系列须带
  `dangerouslyDisableSandbox`，并按当次输出里的门禁报文判断结果。
- **计数订正**：`cordis` 由陈值 421 改为实测 425。§二标题的「N 个系统」数的是 `dsh.asd` 的
  `depends-on` 名字（122），目录里 123 个 `.asd`（含 `dsh.asd` 自身），表 122 行，三者已对齐。
- **逐批 checks 实测值**（各起独立进程跑全过，明细见 §二）：批次① `interaction` 三件 194；
  批次② `skill-filesystem` 142；批次③ `goal` 四件＋`tool-jobs` 698；批次④ `compaction` 五件 638（`compaction-basic` 复跑 227）；
  批次⑤ `subagent` 接缝 1020；批次⑥ 六件 571；批次⑦ 五件 249；批次⑧ 两件 163；
  批次⑨ 首件 `session-log-deepseek` 143、`session-title` 一族三件 91＋56＋23、
  `session-projection-cache` 51；批次⑫ 首件 `token-meter` 70（复查轮 62→70）、第二件 `credentials-local` 157、
  第三件 `attachment-local` 197（两件在复查轮各补了一批回归，见下）；批次⑬ 首件 `skill-badge` 18；批次⑭ `standard-driver` 151
  （整树挂载审计，见下）。其中 `web-fetch-http`、
  `tool-web`、`tool-todo`、`tool-present` 四套另经独立重跑复核；`tool-web` 还以脚本逐条比对上游
  `tool-web.spec.ts` 的 16 条转换断言与两处精确截断断言，逐字符一致。
- **⑭ 开工前的整树实测**（2026-10-03）：把 `dsh.asd` 的全部 `.asd` 用 `asdf:load-asd` 注册后
  `asdf:load-system "dsh"`，**120 个系统在同一镜像里全部编译通过、0 条 warning**（19 条 style-warning，
  与上面那条既有清单同类，无新增），`cordis::*plugins*` 注册表得 **93 个插件名**；该清单是 §4.7 行映射的
  依据（留在 `.fasl/plugins.txt`，属编译缓存目录、不入库）。
- **⑭ `standard-driver` 已落并全绿**（2026-10-03，src 593／tests 210／151 checks，`asdf:test-system` 强制全编退出 0、
  零新诊断；`main` 入口实跑输出「standard driver: 64 rows declared, 0 inactive」；随后
  `asdf:load-system "dsh"` 把 122 个系统在同一镜像里加载（`sandbox-local` 并入后重跑；当时是 121），
  退出 0、0 error／0 warning，注册表 93 个插件）：驱动把两棵上游面装成 Lisp 行数据后经 `dsh.boot.app-boot` 挂载，测试的判据就是目标本身——
  `(dsh.boot.app-boot:inactive-entries ctx)` 必须为空，即 host 面 49 行＋agent 面 19 行全部激活；另有行数守恒断言
  （已列＋未列＝上游 89／32）、id 不重复、每个行都带插件名。**首次挂载就暴露 5 行不激活，其中 2 行是真缺陷**
  （见上一条 `compaction-basic` 2 处），另 3 行是组合问题：`system-prompt` 与 `persona` 争夺同一提示词段
  （按 web-app bundle 的做法把 persona 文本放回 host 行）、`storage-domain` 的行名要写 spec name 而非类名。
  行归属规则、未列条目与理由见 §4.7。
- **落地后的代码复查（2026-10-03，三个系统并行深读 + 一次跨系统审计）**：复查对象是刚入库的 `standard-driver`、
  `credentials-local`、`attachment-local`（`token-meter` 一轮也在其中）。查出并修掉的都在下面，全部有复现证据，
  且每处都补了回归：

  **`credentials-local` 2 处缺陷**（144→**157** checks）：①写 api-key 记录时若 `:env` 是 JSON 的 `{}`
  （`+EMPTY-OBJECT+`，一个关键字），`(copy-list env)` 直接抛 `TYPE-ERROR`——文档与函数文档串都写着「空 env 归一掉」，
  写路径却相反；改成按 `%plist` 判空。②**所有变更通知都在写锁内扇出**（`%write`／`modify-record`／`delete-record`／
  `reconcile`）：监听器若自己写凭据会重入 `with-file-lock`，等满 30 秒锁上限后其拒绝又被接缝的包含式扇出吞掉，
  于是**监听器的写静默丢失**且卡 30 秒（上游靠 `enqueue` 把重入操作排在当前操作之后，永不阻塞）——改为
  `%reconcile-from-disk` 只**返回**变更主体、由调用方在释放锁之后统一扇出。另两处保真度：`{"version":1.0}` 被
  `eql` 拒（JS `1.0 === 1` 接受）、迁移时文件在识别与加锁之间消失被当成空文档（上游锁内重读会 rethrow ENOENT）。
  测试侧另修：目录占位测试因目录是 0775 而在模式检查处就失败、**为错误的理由通过**（改 0700 并钉住「读失败」）、
  删掉一段无断言的死代码、补上锁等待界与「监听器可写」两条回归。

  **`attachment-local` 4 处缺陷**（181→**197** checks）：①空图片漏了 `inspectMetadata` 的 `byteLength === 0`
  检查，报成服务端故障码 `:attachment-write-failed` 而非可纠正的 `:invalid-image`；②`%digest-string-p` 用
  `digit-char-p`，于是**任何 Unicode 十进制数字**（阿拉伯-印度数字、全角）都能混进 `sha256:` 摘要，而上游是
  `[a-f0-9]{64}`；③`:bytes` 未校验就用 `=` 比较，缺失或非数字时抛裸 `TYPE-ERROR` 而不是 `:attachment-corrupt`
  （改成 `eql`）；④分块读取器**在调用时就 open**，建了不读的读取器会漏 fd（上游生成器首次 `next()` 才开），
  改为首次读时打开。另四处保真度：目录 fsync 多同步了一层 root（与文件头自述的「不含 root」矛盾）、
  `initial-dimensions` 用精确有理数而 JS 用 double（22×10 配长边上限 15 会得 15 而非 14）、
  去空白只去 ASCII 而 JS `trim()` 去整个 WhiteSpace 集（NBSP 等）、`checkedInteger` 少了 JS
  安全整数上界。测试补：阶梯惰性（此前没有「通过后仍有候选」的用例）、畸形 `:bytes`、Unicode 数字摘要、
  空图片、未调用读取器的 fd 数、NBSP 归零、**把请求图变体 id 钉成与 node 逐字节一致的常量**、中止信号。

  **`token-meter` 2 处缺陷＋3 处保真度**（62→**70** checks）：①**兄弟服务读错上下文**——
  `%llm-service` 在计量服务自己的 ctx 上 `context-get 'llm`，而 `llm` 不是它的注入（上游
  `static inject = ['sessionProjections']`，只靠 `this.ctx.get('llm')` 的可选语义），于是
  `handler-case` 把 `cannot-get-error` 静静吞成 NIL，**按路由的图片价与文件文本价永久不生效**，
  固定密度启发式的数字被当成路由价报出去（上游语义是「挂不到就 NIL、不报错」）；改为从
  `context-root` 读，并把同一个 root 交给 `llm-image-request-pricing`／`llm-file-request-text`
  （在插件 ctx 上调用会在助手内部再信号一次）。端到端复现：同一会话挂一个假 adapter 后
  `measure` 得 120，不挂得 50。②**报出的 usage 与日志别名**——锚点里的 `:usage` 直接放进测量值，
  而契约写着「不与活动日志状态共享」；上游用 `structuredClone`＋`deepFreeze`。锚点与基线各取
  一份 `copy-list`。另三处保真度：`%offload-mark` 取代 `:offloaded` 而不是 `append`（上游展开
  对象是**替换**该键，追加会留下两对而结构价只剥第一对，于是重复 offload 同一张图会继续为
  路由已不发送的成员计价）；`%sync` 在日志缺该 seq 时报错而不是把 NIL 当未知事件折进去、
  静默跳过缺口（上游是 `session.eventAt(seq)!`；本仓 `session-next-seq` 就是日志长度，
  连续日志契约使这条断言不可达，属不变量自查）；`estimate.lisp`
  文件头改成如实说明「图片块本仓 40／上游 TS 等价 JSON 39」的拼写差。测试侧另把三处
  `signals-p`（只问「有没有报错」）收紧成断言**具体的拒绝文本**、补上「兄弟 llm 服务可见」
  「测量值脱钩」「挂 llm 运行时后按根上下文取价」「重复 offload 只留一个标记」四条回归
  （末条直接驱动折点，因为 `image/offload` 是投影事件词、入日志须挂 offload 插件的投影定义）。
  顺手清掉 `%fold-event` 从未使用的
  `meter` 形参（上游本就是 `_foldEvent(state, event)`），强编至此不再留 STYLE-WARNING；
  测试包定义里 6 个从未引用的 `:import-from` 符号也一并删掉。

  **跨系统注入审计**：注册表 103 个 `:inject` 对 55 个 `:provide`，**0 例**「消费者在自己包里拼同名符号而提供方
  在别包」（即 `compaction-basic` 那类符号身份错配已无残留）；9 条注入名由运行时 `context-provide` 提供
  （`"fs"`／`subprocess`／`sandbox`／`storage-domain`），由 standard 档整树 0 inactive 反证可解析。
- **移植口径**（各批一致）：逐文件读上游源码与文件头「Differences from the original」、对着
  `src/*.ts` 与 spec 逐点核接口与语义、最后做 `:force t` 强编（含依赖零诊断）。各批的未移植项
  与替代方案见 §二 行注与 §4.3／§4.6。
- **批次⑤ `subagent/subagent`（委派接缝）**：provider 契约与能力预检、子代描述符（持久化在子会话
  自己的日志里）、父子目录发现、身份与计时两个投影、一次性 run 的结算路径、续存管理器（Activation
  登记表、子代优先的拆除、结算监视、中断与唤醒）。**未移植**：`client.ts`（纯线类型再导出）、
  `invariant.ts`、Typert Remote 面（三个 `@Remote` 改为普通本地函数，`RemoteError` 改为条件类）；
  同族的后端与工具仍待移植，见 §4.6。测试侧最大的一份 `continuation.spec.ts`（3806 行）已补齐，
  端口对照见 `tests/continuation.lisp` 文件头（门控模型调用改为函数值脚本条目、held 子代改为注入
  未认领 `next-step` 消息、`vi.spyOn` 改为替换协作者或 `agent-cancel` 的 `:around` 追踪）。
- **批次④ `compaction` 五件**：接缝 `compaction`（`CompactionEngine` 抽象服务、`compaction/*` 事件词表、
  checkpoint 来源、tool-pairing 平衡折叠及其按会话弱键缓存）、后端 `compaction-basic`、投影＋插件
  `compaction-image-offload`（后随接缝解封由 174 增至 192 checks）、无模型的确定性
  `compaction-tool-result-pruner`、人的 `/compact` 命令。**未移植项的替代方案**见 §4.3：不是自造估算器，
  而是把「谁来计价」做成显式接缝（pruner 取 `:estimate-message`，basic 在 `meter.lisp` 定义
  `token-meter` 服务名与两个泛型，缺实现时在计价点报错）。
- **批次③ `goal` 四件＋`jobs/tool-jobs`**：`goal`（同会话目标服务，流严格折叠、写入按修订号 CAS）、
  `tool-goal`、`command-goal`（`/goal` 命令）、`goal-round-driver`（一轮收敛后至多预定下一轮）、
  `tool-jobs`（`job_output` 工具）。按惯例留下 `goal/goal` 的 `invariant.ts` 与 `client.ts`，同 §4.3 首条。
- **批次② `skill/skill-filesystem`**：本地文件系统技能 provider——项目／自定义／用户三档根与项目根
  （最近 `.git`）解析、`SKILL.md` 目录包与扁平 `<name>.md` 两条发现路径、frontmatter 解析（含清单里那条
  `fs/observed` 同步失效通路）。两处按惯例不做（文件监视器整半与 `yaml` 依赖）见 §4.3；未移植的 spec
  用例为五条驱动 Chokidar 监视器的与整份 `skill-filesystem-watcher.spec.ts`，「载入中转发取消」一条按
  同步接缝**改写**（注入的读在半途中止查找自己的信号，provider 在出口看到该原因）。
- **移植中查出并修掉的既有缺陷**（皆为上游 spec 夹具覆盖之外、全绿也照样漏的类型）：
  **`session-format-v0-to-v1` 10 处**（套件 49→74，后随补入的迁移 spec 到 108）——早退缺失、
  `(minusp nil)`、JSON 数组当 Lisp 列表（`sourceEventSeqs`／`messageSeqs`／`inserted`）、列表交给写入器、
  `(return)` 结束整条 `loop`、默认支要求字符串、字符串比较写成 `EQ`；两处由 v1-to-v2 作业撞上，其余由
  「找出所有 `cond` 非所在体末式」与「对照上游 `for...of`／`Array.isArray`／`indexOf`」两次定向审计补齐。
  **`plan/plan-mode` 10 处**（107→117）——`cl-ppcre:scan` 返回值少绑、`:report` 引号、
  `:parameters`／`:arguments` 用 `'()` 代 `+empty-object+` 共 10 处（后两类是 §3.1 值模型的误用）。
  **`context/agent-instructions` 6 处**（testkit 落地请回用例后挖出）、**`commands` 读取器级**
  `command-runtime-register` 文档字符串未转义双引号（`undefined variable: NAME`／`HINT`，只污染编译期）。
  另四条见 §4.3（`subprocess-local` 偏移错算、`schemastery` 默认值顶掉 `false`、`llm` 附件宿主路径
  压成一个、`session-persistence-jsonl` 的 `+discriminant-keys+` 漏 `:target`）。
  **`compaction-basic` 3 处**（复跑 227 checks 全绿，套件为此补了一条「已解析配置必须能再解析一次」的回归）——前两处由 ⑭ 的整树挂载审计挖出，第三处由随后的代码复查挖出，是「单系统套件全绿也照样漏」的又一例：
  ①它的 `+llm-service-name+` 写成自己包的符号 `'llm`，而本仓按**符号身份**解析服务名，提供方 `dsh.llm.llm` 注册的是
  它自己的 `llm`，于是这一行永远 pending on `LLM`（`llm-deepseek`、`session-checkpoint-policy` 都从该包 import 了
  `llm`，只有它没有）；②`validate-config` 返回**已解析**的配置作为服务 config，构造器又解析一次，而解析结果里
  `:model-policies` 空列表会渲染成 NIL，第二次解析便把它读成「声明了非数组」而整行失败——改成只在非空时列该键，
  使「已解析的配置」仍是 `RESOLVE-CONFIG` 能接受的配置；③同一处的**另一半**：那只补了空列表，而解析结果里的
  `modelPolicies` 是**列表**（`resolve-model-policies` 的 `nreverse`），原始输入却是**向量**，于是带非空策略的配置
  第二次解析照样报「must be an array」——现已同时接受两种拼写（显式 NIL 仍拒绝，同上游 `Array.isArray(null)`），
  并补测试钉住「解析两次结果一致」。
  另有一条被报为缺陷实则不成立——`string=` 走 CL 的 string designator 协议，`(string= nil "x")`
  返回 NIL 而不报错，与上游可选链同为假。
- **编译期诊断**：既有 7 条，未新增——`llm/llm` 的 `SERVICE`、`messages-images.lisp` 的 `FILES`、
  `spill-local/cleanup.lisp` 的 `MODE`、`spill-policy/tests` 的 `INDEX` 三处、`redefining
  %UNIMPLEMENTED`（已逐条核对归属）。一处订正：`session-format-v0-to-v1` 的
  `%assert-no-unresolved-tools` 另有一条 `note: deleting unreachable code`（`(error …)` 之后的死
  `(return)`，HEAD 就有，属 note 非 WARNING），本批顺手删掉死形式，该系统的 src 强编现零诊断。
- 上游对照：`deepseek-harness/` 是只读参考副本，测试夹具与用例名尽量与被移植 spec 一一对应。

## 六、版本控制状态

- **最近提交**：批次㉓ `fs/fs-local`：字面编辑再加「空白归一」与「锚定模糊」两级，并在全不中时把文件里
  最接近的一段写进 `FS_EDIT_NOT_FOUND`（§4.16，`fs/fs-local` 379→399、`fs/tool-fs` 429→434 checks）
  ——哈希随本文件的计入而变，即 `git log -1`，不在此写死。本次已 **push 到 `origin/master`**（其后这条
  记账只动本文件的提交也在同一分支上）。
- **其前**：批次⑳～㉒（三件：`fs/fs-local` 的字面编辑对只差缩进的引用容错、§4.15；`fs/tool-fs`
  的 `edit` 锚点放宽扩到 `FS_STALE_VERSION`、§4.14；`boot/minimal-driver` 的 `turn-transcript` 给
  `:text` 行加 `:final`，供 eikonal 面板只摊开正式回答）。再其前批次⑲ `util/http` 的传输层请求超时
  （§4.12：`*REQUEST-DEADLINE-SECONDS*` 默认 300 秒、超时抛 `HTTP-REQUEST-TIMEOUT-ERROR`；`util/http`
  套件 35→37）。再其前批次⑯～⑱（三件修复：
  `fs/tool-fs` 的 `edit` 收到 `FS_NOT_OBSERVED` 时按
  `old_string` 锚点自读放行、`fs/fs-sandbox` 的子类补声明 `:config` 校验器、`core/agent-loop`
  的并行工具派发加 180 秒有界等待；详见 §4.9～§4.11）。再其前依次 `55c7030`（log：沙箱内 root 文件呈现 uid 65534 的 ssh 读门禁）、
  `0aa4c59`（复查修复：sandbox-local confine 漏 canonical 归一）、`339e496`（批次⑮
  `sandbox/sandbox-local` 落地，standard 的 `sandbox` 行改指 `local-sandbox-provider`、
  `llm-deepseek` 行补 `:fetch`）、`6c81d5e`（复查修复：token-meter 路由计价）、`be392d0`（复查修复：
  credentials-local 静默丢写）、`ffbf380`（批次⑭ standard 档驱动）、`04d2837`（批次⑫～⑬ 四件）、
  `60cab63`（批次②～⑨ 并账，30 个系统）、`1a0416c`（log.md 记账）。
- **工作区状态**：批次②～㉒ 的全部成果均已 commit 并 push 到 `origin/master`，工作区无未提交项
  （`.gitignore` 覆盖 `deepseek-harness/`、`.trae/`、`*.fasl`、`/.fasl/`）。各批的 src／tests／checks
  见 §二，checks 合计见 §五。
- `(ql:register-local-projects)` 已在**沙箱外**重建 `system-index.txt`；`plump` 是批次⑥ 新引入的第三方
  直接依赖，也在沙箱外取回。`(ql:quickload "dsh")` 实测能解析并编译全部 112 个系统；本批新系统只在
  沙箱内以 `asdf:load-asd` 注册（见 §五），其名字已进 `dsh.asd`。
- §4.6 那份未移植规模随登记口径多次更正（由 14743 起，经 48087／69702／49、44882／65382／44、
  41954／59786／40、34526／54156／39，到本批的 **34166 源行／53265 测试行／38 个包**，对照基数
  97→98），都是账面更正而不涉及既有代码；`subagent/subagent` 由「未移植」转入 §二。
- **批次⑥ 的六点登记**（网页与待办一族）：① 两件提供方的传输都是 provider 选项里的 `:fetch`
  （默认 `dsh.util.http:http-request`），这是本仓为「上游调平台 `fetch`」补的接缝；② 上游
  `redirect.spec.ts` 的真服务器用例与 `egress.spec.ts` 的代理用例不移植（前者是 `dsh.util.http` 自身的
  保证、已由它的套件 `a-redirect-is-answered-rather-than-followed` 断言，本仓只测「3xx 到 provider 层
  即报错」）；③ `web-fetch-http` 的 `network.ts` 只移植纯地址策略（IPv4/IPv6 解析、网段判定、NAT64、
  `resolvePublicAddresses`），`requestPinned` 一族是给 dispatcher 用的连接钉扎，本仓没有可钉的
  dispatcher，地址校验退化为「联网前预检」，**DNS 重绑定保护因此缺失**（该接缝下的固有弱化，已记在
  该系统 `network.lisp` 文件头），默认解析器走 `sb-bsd-sockets:gethostbyname`；④ 上限施加在**已解码的
  字符串**上（无字节流），字符集只校验不解码，`timeoutMs` 与 `maxRedirects` 被 schema 校验但不读取
  （无 `WEB_FETCH_TIMEOUT`），取消只在检查点观察；⑤ `tool-web` 的 HTML→Markdown 用 `plump`＋自写
  序列化器替代 `turndown`＋GFM 插件（见 §一与 §4.3），未移植的超时／spill／spy 用例见 §4.3；
  ⑥ `tool-todo`／`tool-present` 按先例不移植 `invariant.ts`（要 `dsh-invariants`），`tool-todo` 另不移植
  `client.ts`／`types.ts`，其 `integration.spec.ts`／`loader-composition.spec.ts` 与 `tool-present` 的
  `built-errors.e2e.ts`（探测构建产物 `lib/index.js`，本仓无打包步骤）均未移植，其 `zod` 参数 schema
  改由 `define-tool` 的 plist／JSON-Schema 表达。
- **两行判不移植的审计要点**（2026-10-03，`session-telemetry-otel` 与 `session-query-sqlite`）：
  ①两者的接缝都不在本仓——`packages/session/session-telemetry`（src 473／tests 809）与
  `packages/session-query/session-query`（src 2185／tests 2927）在 `dsh.asd` 里没有任何对应系统；
  ②`session-telemetry` 的 `SessionTelemetryBackend` 是抽象 Service，没有子类就不注册任何实例，且
  base＋agent 两棵树里没有一处读 `ctx.sessionTelemetry`（唯一读者 `extensions/tool-cordis` 不是 base 行）；
  ③`session-query-sqlite` 的 SQLite/FTS5 半边在 `bundle/base/cordis.patch.yml` L136-140 的 standard 配置里
  是 `path: ':memory:'`、`openAt: never`，契约就是「挂上 `ctx.sessionQuery`、永不打开 SQLite」，且 base＋
  agent 无读者（web-app／subagent／webui 三处读者都已削减）；④OTel JS SDK 无 Quicklisp 对应系统，
  「忠实移植」等于重写 SDK；SQLite 侧虽有 `cl-sqlite`＋FTS5（本机 libsqlite3 3.46.1 实测可用），但会新引入
  一个 CFFI 外部依赖去伺候一条 standard 配置永不打开的路。故按 §4.6 与 minimal 档 `llm-retry` 先例列入
  「不列并注明原因」，不补接缝、不补后端。
- **Typert 一族的审计要点**（2026-10-03，`typert`／`typert-loader`／`typert-gateway` 三行）：
  这条链只为 Host↔Client 的带类型 RPC 而存在——`typert/registry` 存生成物反射、惰性 schema 工厂与调用
  描述符，`typert/loader` 把 Loader 组合里各包的生成物自动登记，`api/gateway` host 半边 `typertGateway`
  按描述符校验并调用 `@Remote` 方法、client 半边 `ctx.remote` 才是对端；三者都消费本仓 §4.3 已记不移植的
  `typert/protocol`。削减口径切掉 webui 后既无 client，也无 `bundle/web-app` L62-186／L263-264 那条把
  `typert-gateway` 绑到 `/api` 的传输，base＋agent 两棵树无一处读 `ctx.typert`／`ctx.typertGateway`／
  `ctx.remote`（`core/agent`／`core/session` 只 import 协议类型，业务 `@Remote` 早已改成普通本地函数）；
  构建期的 `typert/generator` 不在待移植清单。故三行按 §4.6 列入「不列并注明原因」，
  全量口径里 `api/gateway` 的 4370 源行移出「待补」。
- **批次⑫ 三件不移植的审计要点**（2026-10-03，`hmr`／`llm-pi-ai`／
  `plugin-package-inventory-deepseek`）：①`boot/hmr`（src 723）热替换 ESM 模块与 profile 配置，
  依赖 `chokidar`／`picomatch`／`@babel/code-frame`；本仓是编译镜像，没有模块监视与源码重编译，
  `cordis` 的 fiber 装卸不等同于模块热替换——开发期工具，驱动不列；②`llm/llm-pi-ai`（src 4090）是
  `@earendil-works/pi-ai` 的适配层（含 OAuth 与跨进程刷新锁），忠实移植等于重写该 SDK，而 standard 档的
  提供方是已落的 `llm-deepseek`；③`llm/plugin-package-inventory-deepseek`（src 224）枚举的是 **npm 包图**
  （`node:fs`＋`createRequire`＋`package.json`＋Loader 的 ESM entry tree＋`ctx.pluginPackages`，可选地动态
  `import` `agent-presets`），本仓没有 npm 包解析与 `package.json`，Loader entry 命名 Lisp 系统/插件，
  该 `dsh_plugin_packages` 字段本身是 `deepseek-llm-api-extensions` 的**可选**贡献，缺它只是请求无此字段。
- **批次⑬ 两件不移植的审计要点**（2026-10-03，`tool-plugin-manager` 与 `agent-presets`）：
  ①`boot/plugin-manager` 的 `tools` 子路径（`@deepseek-ai/dsh-plugin-manager/tools`）在上游三处出现、
  三处都 `disabled: true`（base L16-17、web-app L394、`presets/standard/agent.cordis.yml` L264-265），
  全仓无一处启用，且它每次调用都要 `danger-full-access` 升级审批，属 webui 插件管理面的模型侧入口；
  ②`@deepseek-ai/dsh-agent-presets`（src 2511）只被切掉的 web-app patch L513-516 挂载，别处全是
  `import type {}`，其「发现 preset 根 → 解析 → standing scope 挂载（`mount.ts` 带 `subagents` 注入）→
  名册/展示/远程面」在削减档里由驱动直接挂 agent 面取代（minimal 档先例）。两件因此都不补，驱动不列。
- **⑫ 首件 `token-meter` 已落并全绿**（2026-10-03，src 1556／tests 511／70 checks，`asdf:test-system` 退出 0；
  复查轮修掉两处缺陷、补三处保真后由 62 升到 70）：
  固定密度估算器、按路由计价的 surface 计划／提交、请求期图片与文件替换价、`tokenUsage`／
  `contextPressure`／`contextBreakdown` 三个投影、单轮精确用量折叠，以及 `measure`／`estimate-message`
  两个接缝泛型的实现。四处落地差异：①服务**继承** `dsh.compaction.compaction-basic` 的 `token-meter`
  接缝类并 `:provide` 同一个服务名，组合只挂本提供方、不挂接缝插件（同挂会 `duplicate-service-error`），
  接缝的 `token-meter-measure` 泛型只有两个必填参，故带 `requestHeader` 的调用走本包的
  `TOKEN-METER-RUNTIME-MEASURE`；②内部 surface 用向量、`COMMIT-SURFACE-TOKENS` 返回新向量（上游原地
  splice），breakdown 折叠把节点覆盖成紧凑 plist，`plan` 只经两个内部泛型读 `seq`／价格；③投影状态的
  可选成员一律按「键在不在」判 presence（`%STATED-P`），因为 0 是合法值而 `GETF` 无法区分缺席与 0；
  ④每会话折叠用 EQ 弱表（上游 WeakMap），测量值是本次调用构造的 plist，不再另做 `structuredClone`。
  另记一处上游语义：单轮用量若既无 `totalTokens` 又缺任一 cache 桶即整轮无法证明（套件据此把默认夹具
  写成显式 `:cache-read-tokens 0`／`:cache-write-tokens 0`）。另补一处**数值保真边界**：估算器按
  「块的 JSON 拼写长度」计价，本仓写的是本仓自己的拼写（多词键是 kebab-case，上游是 camelCase），
  于是同一图片块本仓算 40、TypeScript 那侧等价 JSON 算 39——算式与结构照上游，数值随本仓实际写出的
  JSON（见 `src/estimate.lisp` 文件头）。
- **⑫ 第二件 `credentials-local` 已落并全绿**（2026-10-03，src 1295／tests 1088／157 checks，
  `asdf:test-system` 退出 0）：文件承载的凭据提供方，`bundle/base/cordis.patch.yml` L104-105 的
  `credentials` 行即指向它；继承接缝抽象类、`initialize-instance :before` 解析绝对路径、`:after` 先装
  拆除效应再读文档，写路径在 `with-file-lock`（30 秒，与上游 `DOCUMENT_LOCK_WAIT_MS` 同）下先 reconcile
  再只改自己那一项，记录改写把调用方的决定放进同一把锁。六处落地差异（无监视器、JSON 而非 YAML、无操作链、
  缺文件由文件系统判定、写路径整份准入记录、`assertJsonValue` 三理由收敛为一条判定）见 §4.6 该批注。
  模式断言（`mode & 0o077`）、扁平布局的一次性迁移、包含式扇出三处都按上游语义保留；未移植的 spec 是
  整份 `watcher.spec.ts` 与跨进程迁移竞态一条。
- **⑫ 第三件 `attachment-local` 已落并全绿**（2026-10-03，src 1824／tests 991／197 checks，
  `asdf:test-system` 退出 0）：内容寻址的本地附件后端，`bundle/base/cordis.patch.yml` L125-126 的
  `attachment-local` 行即指向它；不可变对象发布协议（暂存→fsync→硬链接→按摘要去重→`0400`→逐级目录
  fsync）、逐字节文件存储、请求图身份、规范化与编码阶梯的纯判据全部照常实现；唯一削减是不引入原生图像
  库 `sharp`，四条需要它的路径以 `NATIVE-IMAGE-UNSUPPORTED-ERROR` 拒绝（接缝 `attachment-error` 的子类，
  code 同上游该处的 `:attachment-write-failed`）。两处本仓新增：手写 SHA-256（无 crypto 库，同
  `context/agent-instructions` 对 SHA-1 的处理）与 `CompressionLimiter` 队列不移植（同步路径无并发窗口）。
  详细差异见 §4.6 该批注；未移植的 spec 是需要 `sharp` 的那几份，改由拒绝断言覆盖。
- **⑭ `boot/standard-driver` 已落并全绿**（2026-10-03，src 593／tests 210／151 checks，`asdf:test-system` 退出 0）：
  standard 档驱动——host 面 49 行（base 被模式 bundle 削过之后剩下的那棵）＋ agent 面 19 行（standard preset 减去
  `delegation` 组与 disabled 行），12 处 `!!js` 值在驱动配置里解析，行名以注册表 spec name 为准；40＋13 个未列条目
  按「本仓没有插件／归 agent 面／削减或 Windows 专属」三类逐条记明理由（见 §4.7）。挂载审计
  （`inactive-entries` 为空）就是目标判据本身。**它同时是第一次「整树解析」的检查**：首次挂载查出 5 行不激活，其中
  `compaction-basic` 的两处是真缺陷（`llm` 服务名写成自己包的符号、解析过的配置被二次解析且空 `modelPolicies`
  被读成「声明了非数组」），另三处是组合归属问题；两处缺陷的修复已写进 §五 该条。
- **其后批次**见 §4.6：批次⑦、⑧、⑨已收口（⑨ 的 `session-telemetry-otel`／`session-query-sqlite` 两行、
  ⑩ 的 `typert` 两行与 ⑪ 的 `api/gateway` 均已判无活跃实例）；⑫ 的 `hmr`、`llm-pi-ai`、
  `plugin-package-inventory-deepseek` 三件同判；⑬ 首件 `skill/skill-badge` 已落并全绿，余下两件
  （`agent-presets`、`boot/plugin-manager` 的 `tools` 子路径）经审计判为无活跃实例（见上）；
  ⑫ 三件实移植（`token-meter`、`credentials-local`、`attachment-local`）均已落并全绿；
  ⑭ standard 档驱动（削减版）已落并全绿——**目标的批次清单至此全部收口**（见 §4.7 与 §五）。

### 4.7 ⑭ standard 档驱动：行归属与落地结果（2026-10-03）

⑭ 开工前的实测侦察（把 `dsh.asd` 的全部 `.asd` 注册后 `asdf:load-system "dsh"`：120 个系统 0 warning
编译通过，插件注册表 **93 个插件名**，清单留在 `.fasl/plugins.txt`）得到一条必须先定的规则：**上游 standard
档的 host 面不是 `bundle/base` 单棵，而是 `base` 被模式 bundle 削过之后剩下的那棵。**

- `bundle/web-app/cordis.patch.yml` 里有一组 `disabled: true` 正是为了把 host 面上的「每会话工具行」让给
  agent 面：`tool-plugin-manager`、`tool-bash`、`tool-pwsh`、`tool-jobs`、`tool-fs`、`tool-fs-search`、
  `skill-filesystem`、`tool-skill`、`command-goal`、`tool-goal`、`plan-mode`、`compaction-basic`、
  `command-compact`、`tool-result-pruner`、`agent-instructions`、`tool-todo`、`tool-web`（外加削减掉的
  delegation 那批）。而这些正是 `presets/standard/agent.cordis.yml` 里以裸条目重新挂上的行——两棵树同时
  全挂必然 `duplicate-service-error`。所以「只挂 base＋agent 面」这句要按 web-app 的叠加结果读：host 面 =
  base 减去模式 bundle 关掉的那些行（再减去 web 专属行），agent 面 = standard preset 减去 `delegation`
  组与 `disabled: true` 的 `tool-plugin-manager`。
- agent 面的三处 `isolate:` 组（`planning`／`compaction`／`delegation`）是「同一份 preset 被多个 scope 挂载」
  的隔离机制；削减档只挂一次，但组的 `isolate` 仍照抄，本仓 `cordis-loader/src/isolate.lisp` 已具备该支持。
- 插件名映射以注册表为准（行 id → 本仓插件名）：`timer`→`timer`、`llm`→`llm-runtime`、
  `session`→`session-store`、`session-projection`→`session-projection-registry`、`agent`→`agent-registry`、
  `agent-default-model`→`agent-default-model-config`、`jobs`→`local-job-registry`、`settings`→
  `file-settings-provider`、`credentials`→`credentials-local-provider`、`attachment-local`→
  `local-attachment-store`、`session-persistence-jsonl`→`jsonl-session-persistence`、`storage`→`storage`、
  `storage-json`→`storage-json`、`storage-domain`→`storage-domain-plugin`、`subprocess`→
  `local-subprocess-runtime`、`sandbox`→`local-sandbox-provider`（本批改；原表写 `sandbox-provider`，
  那是接缝里的抽象基类，没有 `sandbox-confine` 方法，调用即 `no-applicable-method`，见 §4.8）、`sandbox-policy`→`sandbox-policy`、
  `bash-sandbox`→`sandbox-bash-executor`、`approval`→`approval-service`、`permission`→
  `permission-preset-service`、`shell-env`→`shell-env`、`tool-bash`→`tool-bash`、`tool-jobs`→`tool-jobs`、
  `tool-fs`→`tool-fs`、`tool-fs-search`→`tool-fs-search`、`skill`→`skill-registry`、
  `skill-filesystem`→`skill-filesystem`、`tool-skill`→`tool-skill`、`commands`→`command-runtime`、
  `goal`→`goal-service`、`goal-round-driver`→`goal-round-driver`、`plan-mode`→`plan-mode-controller`、
  `token-meter`→`token-meter-runtime`（**不是**接缝 `token-meter`）、`compaction-basic`→
  `basic-compaction-engine`、`command-compact`→`command-compact`、`ptc-runtime`→`ptc-runtime`、
  `timeout-policy`→`timeout-policy`、`spill-local`→`local-spill-store`、`session-checkpoint-policy`→
  `session-checkpoint-policy`、`tool-result-pruner`→`tool-result-pruner`、`image-offload`→
  `compaction-image-offload`、`tool-todo`→`tool-todo`、`tool-goal`→`tool-goal`、
  `repeat-tool-reminder`→`repeat-tool-reminder`、`web`→`web-runtime`、`web-search-deepseek`→
  `web-search-deepseek`、`web-fetch-http`→`web-fetch-http`、`tool-web`→`tool-web`、
  `mcp-resources`→`mcp-resource-runtime`、`tools`→`tool-runtime`、`system-prompt`→`system-prompt`、
  `agent-loop`→`agent-loop-service`、`fs-sandbox`→`sandboxed-file-system`、`llm-deepseek`→`llm-deepseek`、
  `persona`→`persona`、`tool-ask-user`→`tool-ask-user`、`present`→`tool-present`、
  `compaction`（agent 面接缝）→`compaction-engine`、`agent-instructions`→`agent-instructions`、
  `session-title`→`session-title`、`session-title-llm`→`session-title-first-prompt-llm`、
  `session-log-deepseek`→`session-log-deepseek`、`session-projection-cache`→`session-projection-cache`、
  `command-feedback`→`command-feedback`、`command-goal`→`command-goal`、
  `deepseek-llm-api-extensions`→`deepseek-llm-api-extensions`。**两行在注册表里没有插件，已核实原因**：
  `plugin-manager` 行（`@deepseek-ai/dsh-plugin-manager`）在本仓只有服务/操作库（`boot/plugin-manager/src`
  五个文件无 `defservice`），且上游该行本身就是 `disabled: !!js "!ctx.get('profileContext')"`——削减档没有
  `profileContext` 服务，恒 disabled；`spill-policy` 行（`@deepseek-ai/dsh-spill-policy`）在本仓只有 notice
  拼写与扫描那半（`spill/spill-policy/src/notice.lisp`；§4.3 早已记明「自动留存插件」未移植），故两行都不列。
- 需要把 `!!js` 表达式换成具体值的行（minimal 档先例：值在驱动配置里解析、写进数据文件）：
  `session-persistence-jsonl.root`＝`<home>/sessions`、`storage-json.root`＝`<home>/storages`、
  `sandbox-policy` 的 `mode`（`DSH_PERMISSION_MODE`，默认 `workspace-write`）与 `workspaceRoot`（cwd）、
  `approval.policy`（同模式的 `never`／`ask`）、`agent-default-model` 的 provider/model、
  `llm-deepseek` 的 key/endpoint（走 credentials 接缝与 `DEEPSEEK_BASE_URL`）、`web-search-deepseek.apiKeyEnv`、
  `bash-sandbox.timeoutMs`、`tool-fs-search.sampleOverCapGlobResults`、`plan-mode.section`（长文本，照抄）、
  `permission.presets`（三段预设映射）、`spill-policy.maxInlineBytes`、`tool-result-pruner` 三值、
  `tool-todo.allowParallelInProgress`、`repeat-tool-reminder.thresholds` 与 `argumentsPreviewChars`、
  `web.searchProvider`／`fetchProvider`、`tool-web.fetch`／`searchTimeoutMs`、`session-title` 与
  `session-title-llm` 的几个字节／词数上限、`session-projection-cache` 的两个节流值、
  `system-prompt.personaPrefix`（`''`）、`agent-loop.agents`（空）。`skill-badge` 与 `tool-ralph` 上游即
  `disabled: true`，削减档不列。

**落地结果（`boot/standard-driver`，570 src／197 tests／150 checks，`asdf:test-system` 退出 0）。** 行表按上表建好后，
一次挂载就把整棵树解析完；落地过程中定下四条细则：

- **host 面＝base 减去模式 bundle 关掉的行**（49 行），agent 面＝standard preset 减去 `delegation` 组与 disabled 行
  （15 个顶层条目／19 行），两侧共 40＋13 个未列条目逐条写明理由；断言「未列条数＋已列条数＝上游 89／32」，
  所以漏一行或悄悄多一行都会失败。
- **`system-prompt` 与 `persona` 的归属**：`persona` 注册的是 `deployment:persona-prefix` 段，而 host 面的
  `system-prompt` 行本来就有这个段（base 的 `personaPrefix: ''`），两棵全挂会「already registered」。上游靠 preset
  自己的 scope 去 shadow 部署默认；削减档只挂一个 preset 且挂在根上，没有那个 scope，所以 persona 文本放回 host 的
  `system-prompt` 行（**这正是 web-app bundle 做的事**：它把 `system-prompt` 重述成 `personaPrefix`／`personaSuffix`），
  agent 面的 `persona` 行不列并记明理由。
- **agent 面的 `planning`／`compaction` 两个 `isolate` 组按普通组挂**：隔离是为「同一份 preset 被多个 scope 各挂一份」
  准备的，削减档只挂一次，没有第二个实例要分开；组结构保留（那是 preset 自己的声明），host 面已把 `planMode`／
  `compaction`／`toolResultPruner` 三个服务让出来，故不会撞。
- **行名以注册表的 spec name 为准，不是类名**：`find-plugin-by-name` 按 `plugin-spec-name` 匹配，`storage-domain`
  这一行的类名是 `storage-domain-plugin` 而 spec name 是 `storage-domain`——行表照 spec name 写，并把 85 个 spec name
  与 67 个行名做了一次全量比对（唯一不一致即此）。
- **未列行分三类**：①本仓没有插件的（`hmr`／`typert*`／`session-query-sqlite`／`session-telemetry-otel`／
  `plugin-package-inventory-deepseek`／`llm-pi-ai`／`llm-retry`／`spill-policy`／`plugin-manager`）；②归 agent 面的
  （base 里那批每会话行）；③削减的（delegation 一族、workflow 一族、`tool-ralph`）与 Windows 专属（`tool-pwsh`／
  `pwsh-sandbox`）。上游即 `disabled: true` 的 `skill-badge`／`tool-ralph`／`tool-plugin-manager` 同样不列。
  批次⑤（`subagent` 接缝）与全量口径下的 delegation／workflow 一族均已作废，不再推进。

**落地后第一次真跑就抓到一个：`llm-deepseek` 行漏了 HTTP transport（2026-10-03，eikonal 那边开窗实测）。**

把 standard 档接到 eikonal 的聊天框、真发一条消息，第一回合面板上只有用户那句、没有回复。查会话记录
（`~/.dsh/sessions/--home-crf-.quicklisp-local-projects-eikonal---/session-*/session.v3.jsonl.zstd`）：

```
assistant/attempt → chunk finish reason=error:
  "DeepSeek Messages request to https://api.deepseek.com/anthropic failed", code=TRANSPORT
turn/end → error
```

`request/header`（seq 10）到 `assistant/attempt`（seq 13）只隔 **8ms** —— 不是网络超时，是本地就断了。

- **根因**：`llm-deepseek` 的 `fetch` 配置默认是 `NO-HTTP-TRANSPORT`
  （`llm/llm-deepseek/src/chat-adapter.lisp`：`(fetch (or (adapter-options-fetch config)
  #'no-http-transport))`）。挂 `llm-deepseek` 行的树必须把 transport 传进去：minimal 树的
  `llm-deepseek` 行带了 `:fetch 'dsh.util.http:http-request`，**standard 树的 `tree.lisp` 漏了**。
  于是这一行永远拿默认的 `no-http-transport`，每次请求当场报错、被 `chat-adapter` 的 handler-case
  包成只有 code 的 `TRANSPORT`（消息里看不出「没装 transport」这一层）。
- **修法**：`boot/standard-driver/src/tree.lisp` 的 `llm-deepseek` 行补上
  `:fetch 'dsh.util.http:http-request`（与 minimal 同一符号；树要能从数据文件读回来，所以写的是
  包限定符号而不是函数），并在 `dsh.boot.standard-driver.asd` 的 `:depends-on` 里声明
  `dsh.util.http`（minimal 的 `.asd` 早已有这一条）。
- **落地时的验证为什么没抓到**：`main` 的审计只证明「68 行都挂上了」——挂树不需要 transport；
  150 条套件断言里 LLM 那一侧用脚本化 adapter 顶替，没真发请求。**这一条只有「真跑一个回合」照得出来。**
  修完按此补跑：standard 档真回合回 `"收到"`（eikonal 侧 `eikonal.chat.dsh`，provider
  `deepseek-official`／model `deepseek-flash`）。
- **教训（写给下一条驱动）**：行表「每一行都解析得到」不等于「每一行都接得通」。像 `:fetch` 这种
  「服务装上了但没插线」的配置默认值，只有端到端跑一次才暴露；standard 档的判定口径里值得加一条
  「至少真跑一个最小回合」。另：eikonal 那一侧也补了一手 —— dsh 把回合的出错原因记在「回合」上而
  不是记成一条消息，`TURN-TRANSCRIPT` 因此一行都没有，eikonal 原来直接把空结果当「没有回复」，
  现在落一条 `:error` 消息（见 eikonal 的 `local-progress.md` 2026-10-03 之四）。

### 4.8 ⑮ `sandbox/sandbox-local`：进程沙箱后端落地与 standard 行改指（2026-10-07）

上游 `packages/sandbox/sandbox-local` 移植为 `sandbox/sandbox-local/`（系统 `dsh.sandbox.local`，
src 569／tests 412／81 checks），注册为 `sandbox` 服务；standard 档的 `sandbox` 行同时从抽象的
`sandbox-provider` 改指 `local-sandbox-provider`（§4.7 的行映射已改）。只移植 Linux 的 bwrap 一档
（Landlock／Seatbelt／win32 ACL 与 windows 侧的写授权／私有临时目录那一整套不移植），并按文件头记的
两条自主决定：唯一候选也做功能探测（上游只探「多候选」），探测用 UIOP 起进程加自己的时限（UIOP 的
`:timeout` 在本实现不切断等待）。runner 事实是 plist／向量，policy 是 plist、mode 是 keyword。

**本批抓到的四个缺陷（两个在源里，两个在测试侧）：**

- **runner 词汇表一半 keyword、一半字符串。** `+PLATFORM-CHAINS+` 的值写成 `"bwrap"`，而
  `+STATIC-ENFORCEMENT+`／`+DENIAL-SIGNATURES+`／`+RUNNER-FAILURE-RULES+` 三张表与
  `%PROBE-RUNNER`／`%RUNNER-ARGV` 的 `case` 都用 `:bwrap`。链上取回来的 runner 于是永远探测不到，
  任何 `workspace-write` 都 fail closed——套件 54 条断言里 27 条红，一大半是它。修法：链值改
  `:bwrap`，与「TS 字符串字面量联合体在本仓落成 keyword」的既定约定一致（`mode` 同例，
  见 `sandbox-policy` 文件头：闭集合是 keyword，`case` 才能按 EQL 派发）；测试里从上游 spec 照抄的
  `:chain '("bwrap")`／`'("landlock")` 一并改 keyword。
- **`(dolist (signature signatures) …)` 遍历的是向量。** schema 的数组默认值是 `#()`，配置校验后
  `:runner-failure-signatures` 是向量，`dolist` 对向量报 `expected-type: LIST`。后果不只是那一条校验：
  任何带 `runner-command` 的配置都在 `initialize-instance :after` 当场炸，测试的 `plug-provider` 把
  TypeError 当「拒绝」返回，于是套件看到的全是类型错误而不是 provider。修法：`(coerce signatures 'list)`。
- **测试侧的挂载惯用法与其它套件不一致。** `context-plugin` 返回的是 fiber 不是实例；启动失败记在
  fiber 上，要 `fiber-state` 判 `:failed` 再 `fiber-await` 重抛，实例从 `context-get` 按接缝自己的名字取
  （与 `sandbox-policy`／`user-approval` 各套件的 `load-plugin`／`mounted` 同法）。原 `plug-provider`
  直接 `fiber-await`，拿到的是 fiber，`make-provider` 之后的每一条断言都跟着错位。
- **两处照抄上游 spec 抄错的账。** `(format nil "one~atwo")` 少一个参数（本意是 `\r` 那张用例，改
  `~C` + `#\Return`）；profiles 里 `(subseq args (- (length args) 4) (- (length args) 2))` 位移错一位
  ——共享前缀是 9 个参数，「`--tmpfs /tmp`」那对在 `-5/-3`（顺手把 `--bind ROOT ROOT` 也断言上）。

**验证（本机）：**

- `asdf:test-system "dsh.sandbox.local"` → **81 checks 全过**，含那条宿主相关用例；本机它落的是
  fail-closed 分支（见 §4.2 的 bwrap 门禁），wrap 本身的正确性由套件把 seam（`:chain`／
  `:probe-bwrap`）钉住后逐项断言：包好的 argv、enforcement、denial dialect、runner-failure rules。
- 相关四套 `dsh.sandbox.sandbox`／`dsh.sandbox.local`／`dsh.shell.bash-sandbox`／
  `dsh.boot.standard-driver` 全过（后者 151 checks）；`asdf:load-system "dsh"` 122 个系统 0 error／
  0 warning（此处 warning 指 WARNING 级；冷编仍有既有系统若干 STYLE-WARNING，非本批引入）。
- **整树实测**（eikonal 侧 `.sandbox-tree-check.lisp`，不经模型）：standard 档挂起来 `inactive=NIL`，
  `sandbox` 行上的实例是 `DSH.SANDBOX.LOCAL:LOCAL-SANDBOX-PROVIDER`；以 `workspace-write` 要一份
  confined argv 得到的是 `SANDBOX_UNAVAILABLE` 拒绝，不是未受限的 argv。
- **真回合**（`.e2e-sandbox.lisp`，eikonal 的 `eikonal.chat.dsh`，provider `deepseek-official`／model
  `deepseek-flash`，`:permission-mode :workspace-write`）：模型调 bash 工具，工具把上面那条拒绝原样
  回报，没有命令被未受限地执行——这正是上一节「端到端才照得出来」那条口径的第二次应用。
  在本机 bwrap 放开之前，「真跑一个 bwrap profile」只能走到拒绝这一支；两条 eikonal 侧的临时脚本与
  日志都不入库。

**复查（2026-10-08）：**

- **`SANDBOX-CONFINE` 漏了 workspace 根的 canonical 归一（真缺陷）。** 上游 `confine()` 第一步是
  `policy = { ...policy, workspaceRoot: canonicalPath(policy.workspaceRoot) }`，两条分支都用归一后的根；
  本仓把调用方的 policy 原样交给 `bwrap-profile-args`，全程没有 `canonical-path`。而
  `profiles.lisp` 里「policy 携带 canonical 绝对串」并不成立——唯一生产者 `sandbox-policy` 的
  `%resolve-workspace-root` 只查 `absolute-path-p`，刻意保留书写（同上游 `resolveWorkspaceRoot`），
  于是**没有任何一处**为 bwrap 路径做归一：工作区根含符号链接（或尾斜杠）时，bwrap 的 `--bind` 两侧会
  与 fs-sandbox 走的 `writable-roots`（会归一）不一致，正是 `roots.lisp` 想避免的「写工具与 bash
  不一致」。本机 bwrap 不可用（fail closed），套件照不出来。修法：`sandbox-confine` 先
  `(copy-list policy)` 再 `(setf (getf policy :workspace-root) (canonical-path …))`（copy 保住调用方
  plist），并把 `canonical-path` 引进本包；补一条回归——workspace 根设成指向真实目录的符号链接，
  断言 `--bind` 两侧是解析后的路径而非链接的书写。套件 81→84 checks。
- **`+static-enforcement+` 成了运行期死表。** 本仓对独苗候选也 probe、`%probe-runner` 对 `bwrap`
  直接回 `:full`，该表运行期无人读（只被 totality 测试读）；docstring「selected WITHOUT a probe」已不
  成立。按事实改注释：本仓每条 rung 都 probe、运行期值来自 `%probe-runner`，该表保留用于「每条链上的
  runner 都在表里」的词汇表完整性断言。行为不变。
- **记账更正。** §一 仍写「112 个系统／113 个 `.asd`」、`dsh.asd` 文件头仍写「the 121 systems」，与本批
  已更新的 §二 122 不一致；改为 122／123／122。§4.8 的「0 warning」加注为「指 WARNING 级，冷编仍有既有
  STYLE-WARNING」。
- **观感。** `sandbox-local-error` 基类 `:report` 用 `~(~a~)` 渲染 keyword 会带前导冒号；改走
  `(string code)` 去掉冒号（子类各自覆写 `:report`，此路不可达）。

### 4.9 ⑯ `fs/tool-fs` 的 `edit`：`old_string` 对得上就放行（2026-10-10）

**偏离上游的一点。** 默认的 `fs-observation-policy` 拒绝改一个本会话没 `read` 过的目标
（`FS_NOT_OBSERVED`，见 `fs/fs-observation-policy`），而**用 shell 看文件不算读**：`sed`／`cat`／
`grep` 都走子进程，`fs/observed` 那条观察记不下。于是「用 `sed` 看了要改的那几行、紧接着 `edit`
并**逐字复述**那段正文」这种很常见的用法会被拒。eikonal 面板里的模型反复撞这一条：2026-10-09
就把这条规则写进了它的 system prompt，2026-10-10 又撞 —— 事后验过，那条规则在拼出来的 prompt 里
出现**两次**（eikonal 那节排第 3 / 16，dsh 自己的 `tool:edit` 那节里也写着），模型照样犯规，
所以真正能动的是这一侧。

现在 `edit` 补一张网：收到 `FS_NOT_OBSERVED` 时，若 `old_string` **确实在文件当前的正文里**，
工具自己把目标读一遍（这次读就是那条观察，与 `read` 工具同一条路径）、再重试一次；`old_string`
不在文件里就照旧拒绝 —— 那正是闸要拦的「盲改」（模型的印象本身就是错的）。`write` 是全量覆盖、
没有可复述的锚点，**要求一点没变**（仍旧得先 `read`）。

- **位置**：`fs/tool-fs/src/edit.lisp`（文件头「Differences from the original」记了这一条），新函数
  `%OBSERVE-ANCHORED-EDIT-TARGET` 与 `:execute` 里那个 `flet` 的 `attempt`／`refuse`。
  `fs/fs-observation-policy` 与 `fs/tool-fs/src/error.lisp` 一个字没动：策略照旧拒绝，是工具侧
  放行。
- **测试**：`fs/tool-fs/tests/integration.lisp` 原来那条「没读就改必须拒」改成「锚点对得上就放行」
  （并断言文件真的改了），另加一条「锚点不在文件里仍旧拒」（`FS_NOT_OBSERVED` + 那句 remedied
  文本）；`default-a-direct-provider-read-records-no-observed-state` 原来拿「没读过的 `edit` 被拒」
  当探针，现在改用 `write` 钉同一条不变量（它没有锚点，要求没变）。
- **验证**：`asdf:test-system "dsh.fs.tool-fs"` → **422 checks 全过**（原 419 + 新增 3）；
  `dsh.fs.tool-str-replace-editor` **113 全过**（另一个编辑工具，未改、行为不变）；
  `dsh.boot.standard-driver` **151 全过**（挂 `edit` 工具的那棵树）；`asdf:load-system "dsh"`
  无新 warning。

### 4.10 ⑰ `fs/fs-sandbox`：子类漏声明 `config`，覆盖既有文件必炸（2026-10-10）

**现象。** eikonal 面板里的模型调 `write` **覆盖一个已存在的文件**时报
`Error: The value NIL is not of type REAL`（SBCL 的 `simple-type-error`），工具结果标红、回合
卡住。**新建**文件（目标先前不存在）不炸，所以只有「全量覆盖」这一支会撞。

**根因。** standard 档挂的是 `sandboxed-file-system`（`fs-sandbox`），它继承 `local-file-system`
的写入实现。本地写入在「既有文件」这一支要算一次 diff 基准的字节上限：`fs/fs-local/src/index.lisp`
里 `(and existing (< (%utf8-byte-length content) limit))`，`limit` 取自
`(getf (cordis:service-config filesystem) :diff-basis-max-bytes)`。这份 config 由服务声明里的
`:config` 校验器补齐 schema 默认值（10 MiB）。

上游 TypeScript 里 `static Config` 是**继承**的：`SandboxedFileSystem.Config` 就是
`LocalFileSystem.Config`。但本移植把校验器按**类名**登记（`cordis:defservice` 的 `:config` 键），
子类不继承，而 `sandboxed-file-system` 的 `defservice` 没写 `:config`，于是 `SERVICE-CONFIG` 就是
那一行原样的配置（standard 树的 `fs-sandbox` 那行根本没给配置 → `NIL`），`limit` 读到 `NIL`，
`(< 字节数 NIL)` 抛 REAL 类型错。**新建能过**是因为 `and` 在 `existing` 为假时短路，根本没走到那个
`<`。真机上挂标准树验过：`fs` 的 `SERVICE-CONFIG` 是 `NIL`、覆盖必炸；同一棵树里 `edit` 不受影响
（走 `file-system-edit-text`，不算这个限）。

**修法。** 给 `sandboxed-file-system` 的 `defservice` 补一行
`:config #'dsh.fs.fs-local:validate-config`（与本地后端同一个校验器，同 tool-str-replace-editor
测试里 `test-file-system` 的写法），并在文件头「Differences from the original」记下这个偏差。

- **位置**：`fs/fs-sandbox/src/index.lisp`（`defservice` 的 `:config` 行 + 文件头说明）。
- **测试**：`fs/fs-sandbox/tests/suite.lisp` 新增 `an-overwrite-of-an-existing-workspace-file-lands`：
  在 `workspace-write` 下先建一个文件、再无条件覆盖它，断言覆盖落地且 `operation` 为 `:update`。
  原来的用例只测「新建落地」和「越界被拒」，**覆盖既有文件这条恰好没人测**，所以这个 bug 漏到现在。
- **验证**：`dsh.fs.fs-sandbox` **46 checks 全过**（原 43 + 新增用例 3）；`dsh.fs.fs-local` **371
  全过**；`dsh.fs.tool-fs` **422 全过**；`dsh.boot.standard-driver` **151 全过**；另用真机树探针
  确认覆盖后 `fs` 的 `SERVICE-CONFIG` 为 `(:CWD … :DIFF-BASIS-MAX-BYTES 10485760)`、写入成功。

### 4.11 ⑱ `core/agent-loop`：并行工具派发加**有界等待**，卡住的工具不再把回合挂死（2026-10-10）

**现象。** eikonal 面板反复出现「回合跑完没有输出 / 又停住了」。查现场：dsh 会话日志里
`step/start` 比 `step/end` 多一（16/15、52/51、82/81），`turn/end` 从不写；卡住那一步发起的并行
工具调用（实测是两条 `read`）**只写了 `tool/call` 行、永远没有 `tool/result`**；进程所有线程睡在
`futex`、CPU≈0。即：**某个并行工具 body 在 lparallel 工作线程上卡住不返回，回合线程就永远等在
`receive-result` 上** —— 没有 `turn/end`，面板一个字都出不来。

**根因。** `%run-group`（`tool-calls.lisp`）用 `(dispatch-pool-receive channel)`（=
`lparallel:receive-result`，**无超时**）等工作线程 settle。本移植**没有上游的 idle watchdog**
（见 `session-log-deepseek` 文件头与 eikonal 看门狗），所以这条等待没有上限：任何卡住的 body 都会
把整回合挂死。排除过的：lparallel 用法没错（channel 归属正确，读了 lparallel 20160825 源码）；
fs-observation-policy 的弱哈希表并发（8 线程压 6 秒不挂）也不是成因。

**修法**（都在 `core/agent-loop`）：
- `dispatch-pool.lisp` 加 `*DISPATCH-TIMEOUT-SECONDS*`（默认 180，短于 eikonal 看门狗的 300）、
  新 `DISPATCH-POOL-TRY-RECEIVE`（封装 `lparallel:try-receive-result` 带超时）、新
  `DUMP-ALL-THREAD-BACKTRACES`（打断全部线程、各打各的栈到 `*error-output*`；用
  `*DUMP-THREAD-BACKTRACES-ON-TIMEOUT*` 可关）。
- `tool-calls.lisp` 的 `settle-one` 改用有界接收：超时即 dump 全部线程栈并记一条新条件
  `DISPATCH-TIMEOUT-ERROR`（带卡住的 call-id 与秒数），外层 loop 见到 failure 就收尾 —— 回合
  **带着结构化错误结束**，面板因此出得来一条错误消息，不再无声挂死。
- `errors.lisp` 加 `DISPATCH-TIMEOUT-ERROR`（`:code :dispatch-timeout`）。

**语义取舍。** 超时走既有 failure 路：已 started 的调用保留 `tool/call` 行、**不补结果**（与别的
failure 一致，会话可 replay）。卡住的工作线程**不会被杀**（SBCL 安全杀线程难），是资源泄漏但不影响
正确性。180 秒内没有任何结果的长工具会被误判 —— 但没有栈就区分不了「卡住」与「很慢」，只能保守
取一个较大的值；要调就改 `*DISPATCH-TIMEOUT-SECONDS*`。

- **位置**：`core/agent-loop/src/{dispatch-pool,tool-calls,errors,package}.lisp`。
- **测试**：`tests/tool-calls.lisp` 新增 `a-stalled-parallel-body-fails-the-group-instead-of-
  blocking-the-turn`（假 tool body 睡 1 秒、超时绑 0.2 秒，断言抛 `DISPATCH-TIMEOUT-ERROR`、有
  `tool/call` 行、无 `tool/result`）。
- **验证**：`dsh.core.agent-loop` **2429 全过**（原 2425 + 新增 4）；`dsh.boot.standard-driver`
  **151 全过**；`EIKONAL_RUN=0 ./run.sh` → `BUILD-OK` + `CHAT-BACKEND-LOADED: dsh (STANDARD)`。

### 4.12 ⑲ `util/http`：模型请求加传输层超时，卡住的 SSL 写不再把回合挂死（2026-10-10）

**现象。** eikonal 面板的回合又一次「跑着跑着不出东西」。这次**加固后的看门狗成功触发了**（300 秒
后写说明 + dump 全部 15 条线程的栈），栈证实根因与 §4.11 那条（并行派发）**不同**：跑回合的
「eikonal chat turn」线程卡在 `STREAM-FORCE-OUTPUT` → `poll(:OUTPUT)`，正在**写 HTTP 请求体**去
DeepSeek 的 socket（`DEXADOR.BACKEND.USOCKET:REQUEST :METHOD :POST` → usocket → cl+ssl；fd 41，
timeout -1 无限等）。其余 14 条线程全闲等（10 条 lparallel 工作线程、轮询、时钟、main）。

**根因。** `util/http` 的 `HTTP-REQUEST` 直接 `dex:request`，**没有任何超时**（文件头原来就写着
「a request that hangs hangs」）。dexador 自己会约束 connect 与每次 read（其
`*default-read-timeout*` 为 10 秒），但**请求体的写没有约束** —— 对端不再读时，CL+SSL 的
`STREAM-FORCE-OUTPUT` 在 `poll` 里无限等。`streamIdleTimeoutMs`（config 里解析、默认 300000）在这
个移植里一直没人读。

**修法**（都在 `util/http`）：
- 新 `*REQUEST-DEADLINE-SECONDS*`（默认 300，与 provider 默认同值同义；NIL 关掉，即旧行为）。
- 新 `%CALL-WITH-DEADLINE`：把 `dex:request` 放到一条自己的线程上跑，用
  `sb-thread:join-thread :timeout` 等它；超时则抛新条件 `HTTP-REQUEST-TIMEOUT-ERROR`（带秒数）。
  跨线程边界传递的是线程的**返回值**（`(:ok …)`/`(:failed …)`）—— 别用被闭包捕获的外层变量
  （`let` 的 init 形看不见新绑定，实测返回过 NIL；用返回值即对）。
- `HTTP-REQUEST` 用这个 helper 包住原来的 handler-case。`errors.lisp` 加
  `HTTP-REQUEST-TIMEOUT-ERROR`（`:code "HTTP_REQUEST_TIMEOUT"`）；文件头那条「没有超时」改写。

**语义取舍。** 这是**整条请求**的上限，不是 idle 上限：一次健康的流式响应若单次请求超过 300 秒
会被中止（一次 API 调用 = 一个 model step，正常远短于 300 秒）。之所以这么取，是因为 dexador 不暴露
socket 的 send timeout，无法只约束「写」这一段；要真正做 idle 超时得改用 `:want-stream` 逐块读，
代价更大。超时后那条请求线程被**遗留**（无法安全打断一个阻塞的写），是资源泄漏但不影响正确性。

- **位置**：`util/http/src/{http,errors,package}.lisp`。
- **测试**：`tests/transport.lisp` 新增 `a-request-that-outlasts-the-deadline-is-abandoned`
  （responder 睡 5 秒、deadline 绑 0.3 秒，断言抛 `HTTP-REQUEST-TIMEOUT-ERROR` 且带秒数）。
- **验证**：`dsh.util.http` **37 全过**（原 35 + 新增 2）；`dsh.llm.llm-deepseek` **496 全过**；
  `EIKONAL_RUN=0 ./run.sh` → `BUILD-OK` + `CHAT-BACKEND-LOADED: dsh (STANDARD)`。

### 4.13 ⑳ **试过又回退**：给内联（独占）调用加有界等待的两条路都不成立（2026-10-12）

§4.11 的并行有界等待只覆盖走 channel 的并行组。`edit`/`write`/`bash` 都是独占、**内联在回合
线程上跑**的（`cap`=1、不开 channel），§4.11 那条超时碰不到它们。于是尝试把有界等待扩展过去，两条路
都被证伪，**改动已全部回退**（套件恢复 2429/2429），记在这里免得以后再试：

- **路一：把内联 body 挪到一条新线程上跑，`sb-thread:join-thread :timeout` 有界等它。**
  **证伪**：新线程丢掉调用线程的全部动态绑定。套件里 `a-cooperative-tool-boundary-settles-from-the-
  explicit-turn-signal` 直接挂 —— 它的 body 调 FiveAM 的 `is`，而 `is` 在 `sb-thread:make-thread`
  的新线程上**直接抛错**（实测），于是 body 没跑、`agent-cancel` 没调用、回合以 `:error` 结束。
  该测试的注释本就写着一条契约：「A tool body that cancels its own turn must run on the calling
  thread」—— 内联路径要的就是调用线程的动态环境（不止 `is`，还有 `*standard-output*` 等）。
- **路二：留在调用线程，用 `sb-sys:with-deadline` / `sb-ext:with-timeout` 兜。**
  **证伪**：SBCL 2.6 的 deadline **打不断阻塞在系统调用里的线程**。实测：`with-deadline` 1 秒包一个
  「无数据管道上的 blocking `unix-read`」，进程一直挂到外部 `timeout 25` 才被杀，deadline 从未触发
  （Lisp fd-stream 的 `read-byte` 同形）。
- **另外查清**：`sb-thread:interrupt-thread` **能**打断（1.00 秒准时醒）阻塞在系统调用里的线程。但
  用它「注入一个超时错误」不成立 —— body 外面还包着工具注册表的 error→result 壳，注入的错误会被它
  吞成一条普通工具错误，于是超时无法被调度器归类。并行路之所以干净，正是因为它在 body **外面**
  （`settle-one` 的 channel 接收）判超时，从不往 body 里注入。

**结论。** 内联 body 可以阻塞在不可移植打断的系统调用上，且**没有**既保留调用线程语义、又能可靠归类
超时的办法。要治这种挂死，只能在**阻塞源**上设超时（HTTP 那条已在 §4.12 修掉；工具侧如 `bash` 本就
有超时机制），而不是给内联派发套一层通用上限。**并行路（§4.11）与 HTTP 路（§4.12）两处修复保留。**

### 4.14 ㉑ `fs/tool-fs`：`edit` 的锚点放宽扩到 `FS_STALE_VERSION`（2026-10-12）

**现象。** 用户又一次报「写文件之前不读」。面板最后那条工具结果确认是 `FS_STALE_VERSION`：
`Error: cannot edit "…/eikonal/documentation/local-progress.md": file changed since it was read — re-read the file, then retry`。
触发序列是模型先 `bash grep` 找行号、再直接 `edit`，而它早先读过的版本已经过期（这个文件整个面板 AI
一直在改）。注意 dsh 的 system prompt 里**本来就有** `eikonal:tool-usage-guidance`：「Read a file with
the read tool before editing it: the default filesystem observation policy refuses an edit to a file that
has not been observed in this session, and inspecting a file through the shel…」——所以不是提示词缺，是
模型没照做，用 `bash grep` 代替了 `read`。

**根因。** §4.9 给 `edit` 加的锚点放宽（`%OBSERVE-ANCHORED-EDIT-TARGET`）**只覆盖 `FS_NOT_OBSERVED`**，
`FS_STALE_VERSION` 没覆盖，于是「读过但过期」这一路又被拒。

**改法**（`fs/tool-fs/src/edit.lisp`）：放宽判据从「错误码 = `+FS-NOT-OBSERVED-CODE+`」改成
`MEMBER`「`+FS-NOT-OBSERVED-CODE+` 或 `+FS-STALE-VERSION-CODE+`」，其余逻辑一字未改。安全性仍靠那条
锚点：只有 `old_string` **确实出现在当前正文里**才重读并重试一次，重试是拿**重新读到的整份正文**做字面
替换，所以别处的改动不会丢；锚点不在就照旧拒绝。`write` 一点没放宽（整覆写没有锚点可查）。

- **位置**：`fs/tool-fs/src/edit.lisp`（判据与注释、helper 的 docstring）。
- **测试**：`tests/integration.lisp` 新增两条 —— `…an-anchored-edit-survives-a-stale-version`（过期但锚点
  仍在 → 编辑成功且别处改动保留）与 `…still-refuses-a-stale-version-without-the-anchor`（过期且锚点没了
  → 仍拒 `FS_STALE_VERSION`）。原有那条「文件被删 → `FS_STALE_VERSION` 照拒」不受影响。
- **验证**：`dsh.fs.tool-fs` **427 全过**（原 422 + 新增 5）；`dsh.fs.tool-str-replace-editor` **113
  全过**；`dsh.boot.standard-driver` **151 全过**；`EIKONAL_RUN=0 ./run.sh` → `BUILD-OK` +
  `CHAT-BACKEND-LOADED: dsh (STANDARD)`。
- **没验到的**：真窗口里再撞一次「读过但过期」的 `edit`（要模型再犯一次同样的事才会走到）；也没解释
  这次那个重试 `edit` 为什么会**卡住 9 分钟不返回**（没有栈——第二次 dump 因 eikonal 侧 `:IDLE` 未写，
  见 §4.13 与 eikonal §8）。

### 4.15 ㉒ `fs/fs-local`：字面编辑对「只差缩进」的引用容错（2026-10-12）

**现象。** 用户报 eikonal 又出错，这次是 `old_string not found`。会话记录（`~/.eikonal.d/chats.lisp`）
里那条工具结果是 `Error: old_string was not found in "…/eikonal/code/chat/chat.lisp"`：模型要在
`:turn-open-p` 那段后面追一个 `:waiting-p` 分支，`old_string` 引的是同一段，但**每行前面多了一个空格**
（21 vs 文件里的 20）。`search` 是字面的，差一格就整个不命中，于是报 `FS_EDIT_NOT_FOUND`。

**根因。** `apply-literal-edit` 用精确 `search`（上游 `replaceAll(oldString, newString)` 同款）。模型
把「人眼看是同一段、逐字符却差一格缩进」的引用当成逐字引用，是这类编辑工具最常见的失败，精确匹配治不了。

**改法**（`fs/fs-local/src/fsio.lisp`）：`apply-literal-edit` 走两级匹配。先精确（`%EXACT-SPANS`）；
精确一条没有时，退到**忽略每行行首空白**的整行匹配（`%INDENT-INSENSITIVE-SPANS`）——把引用和正文都按
行切、各自剥掉行首空格/制表符再逐行比，命中一段连续正文行才算数。替换用的是**正文自己的那几行**（含
它的真实缩进），不是模型的转写；末行的换行按「引用本身有没有以换行结尾」决定，免得把下一行的缩进也吞掉。
命中数与多命中的处理与原先一致：没有命中仍 `FS_EDIT_NOT_FOUND`，多命中且没开 `replace_all` 仍
`FS_AMBIGUOUS_EDIT`。原 `%COUNT-OCCURRENCES`/`%REPLACE-ALL-TEXT` 并入 `%EXACT-SPANS`/`%REPLACE-SPANS`。

- **与上游的分歧**：记在 `fs/fs-local/src/fsio.lisp` 文件头（`Nine differences` → `Ten differences`）。
- **边界**：`fs/tool-fs` 的锚点检查 `%OBSERVE-ANCHORED-EDIT-TARGET` **仍是精确**。所以「没读过 / 读过但
  过期」的引用若只差缩进，仍会先被拒并按 `FS_NOT_OBSERVED`/`FS_STALE_VERSION` 的措辞请模型 `read`；
  模型照做之后重试就会走这条新回退而成功。这是有意的：未读的编辑先要一次明确的读，容错只用在**已获授权**
  的那一步。
- **位置**：`fs/fs-local/src/fsio.lisp`（文件头、`%EXACT-SPANS`、`%ENDS-WITH-NEWLINE-P`、
  `%STRIP-LINE-INDENT`、`%SPLIT-INTO-LINES`、`%INDENT-INSENSITIVE-SPANS`、`%REPLACE-SPANS`、
  `apply-literal-edit`）。
- **测试**：`fs/fs-local/tests/fsio.lisp` 新增五条 —— 缩进多一格 / 少一格都命中、引用以换行结尾时不吞
  下一行缩进、只差缩进之外的文本仍拒、忽略缩进后重复出现仍拒；`fs/tool-fs/tests/integration.lisp` 新增
  一条端到端的「引用缩进差一格仍编辑成功」。
- **验证**：`dsh.fs.fs-local` **379 全过**（原 374 + 新增 5）；`dsh.fs.tool-fs` **429 全过**
  （原 427 + 新增 2）；`EIKONAL_RUN=0 ./run.sh` → `BUILD-OK` + `CHAT-BACKEND-LOADED: dsh (STANDARD)`。
  **要重启 eikonal 才生效。**

### 4.16 ㉓ `fs/fs-local`：字面编辑再加空白归一与锚定模糊两级，不中时给出「最接近的一段」（2026-10-12）

**现象。** 用户说 `old_string not found`「应该出现好几次了」。会话记录（`~/.eikonal.d/chats.lisp`）
里本次会话出现三次：`s1.425` 的 `code/gui/mcclim-esa/chat.lisp`、`s1.2651` 的 `code/chat/chat.lisp`、
`s1.2929` 的 `documentation/local-progress.md`（另加两次 `FS_STALE_VERSION`）。前两次是**每行缩进差一格**
（§4.15 已修，但 eikonal 没重启，跑的还是旧代码）；第三次是引用**中间一行少写了「等用户」三个字**，
精确匹配与「忽略行首空白」两级都不命中，于是报错，回合就停在那条工具结果上。

**根因。** §4.15 只放宽到每行的**行首**空白，而模型的转写漂移不止缩进：行内空格不同、中间掉字或掉括号
都会让整段不命中；而拒绝时只说「没找到」，模型手上没有可照抄的原文，重试仍可能再错。

**改法**（`fs/fs-local/src/fsio.lisp`）：`apply-literal-edit` 的匹配从两级扩到四级，并在全不中时把
文件里最接近的一段写给模型。

- **第三级** `%WHITESPACE-INSENSITIVE-SPANS`：整行比较时把每行**所有空白串并成一个空格**再比，行内空格
  不同的引用也命中；替换仍用正文自己的那几行（`%WHOLE-LINE-SPANS` 是二、三级共用的骨架）。
- **第四级** `%ANCHORED-FUZZY-SPANS`：要求引用的**首行、末行与正文逐字相等（空白归一后）**——这是定位的
  锚；中间若干行只要求「够像」（Levenshtein 相似度 `1 - 距离/较长长度 ≥ 4/5`，常量
  `+FUZZY-SIMILARITY-FLOOR+`）。首尾是锚，所以中间掉字/掉括号不会把编辑挪到别处；边界对不上照旧拒绝。
  至少三行才走这一级；引用 ≤200 行 / 8000 字符、边界候选 ≤32 个、Levenshtein 表 ≤200 万格，超出即弃权
  （不让一次失败编辑变成二次方卡顿）。
- **提示**：四级都不中时，`FS_EDIT_NOT_FOUND` 的消息追加「the closest text in the file is at lines A-B」＋
  编号的正文原文，再指出第一处不同的行、把两边围绕差异的片段都摘出来（`%CLOSEST-BLOCK-HINT`／
  `%FORMAT-CLOSEST-BLOCK`）。只有最接近的窗口至少一半的行（空白归一等）对得上才给，免得对毫不相干的
  文字瞎指路。
- **安全边界没动**：`fs/tool-fs` 的锚点检查 `%OBSERVE-ANCHORED-EDIT-TARGET` 仍是精确；`write` 照旧整覆写、
  不查锚点。行内空白归一后，「字符串字面量里差一个空格」这类引用也可能算命中——靠「全文件唯一」兜底，
  重命中仍 `FS_AMBIGUOUS_EDIT`。

- **位置**：`fs/fs-local/src/fsio.lisp`（文件头 `Ten differences` → `Eleven differences`；常量
  `+FUZZY-*+`／`+CLOSEST-*+`；`%COLLAPSE-LINE-WHITESPACE`、`%SPLIT-INTO-LINES`（改回向量，顺手去掉每行
  `NTH` 的二次方遍历）、`%LINE-STARTS`、`%BLOCK-SPAN`、`%WHOLE-LINE-SPANS`、`%WHITESPACE-INSENSITIVE-SPANS`、
  `%EDIT-DISTANCE`、`%SIMILARITY`、`%FUZZY-INTERIOR-SIMILAR-P`、`%ANCHORED-FUZZY-SPANS`、
  `%FIRST-DIFFERENCE-INDEX`、`%CLIP-AROUND`、`%FORMAT-CLOSEST-BLOCK`、`%CLOSEST-BLOCK-HINT`、
  `apply-literal-edit`）。
- **测试**：`fs/fs-local/tests/fsio.lisp` 新增八条 —— 行内空白不同命中、中间掉字命中、首行变拒、
  末行变拒、中间差太远拒、忽略后重复命中仍拒（`FS_AMBIGUOUS_EDIT`）、不中的消息带最接近段与第一处差异、
  毫不相干的引用不带提示；`fs/tool-fs/tests/integration.lisp` 新增两条端到端 —— 引用中间掉字仍编辑成功、
  拒绝的消息带最接近段。
- **验证**：`dsh.fs.fs-local` **399 全过**（原 379 + 新增 20）；`dsh.fs.tool-fs` **434 全过**
  （原 429 + 新增 5）；`dsh.fs.tool-str-replace-editor` **113 全过**；`dsh.boot.standard-driver`
  **151 全过**；`EIKONAL_RUN=0 ./run.sh` → `BUILD-OK` + `CHAT-BACKEND-LOADED: dsh (STANDARD)`。
  另把本次会话那条真实失败引用（`documentation/local-progress.md` 里少「等用户」那段）单跑
  `apply-literal-edit`：现在 `replacements=1`，编辑落在正文自己的三行上。
- **没验到的**：真窗口里再让模型犯一次「中间掉字」的编辑（要模型再犯才走到）；第四级会不会在「模型幻觉
  出一段不存在的文字、而正文里恰有同首尾的相似块」时误落——首尾锚、全文件唯一、相似度 4/5 是现有三道闸，
  但没有真实样本；也没在十万行级超大文件上量第四级与提示的耗时。

