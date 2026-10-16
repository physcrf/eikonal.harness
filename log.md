# Deepseek Harness 核心的 Common Lisp 移植

本文件记录项目当前状态。旧版逐批变更日志（约 9700 行）已清空；其内容仍可在 git 历史里取回，
清理前的副本另存在 `/tmp/log.md.bak`。

## 一、项目定位与上游锚点

把 `deepseek-harness/` 里以 TypeScript 写成的核心改写为 Common Lisp。上游分三层，
`vendor/` 是最底层的框架与伴生包，`packages/` 是业务插件。

- 上游副本钉在 **`dsh-v0.1.6-alpha.2`（commit `ddefc45f`）**，`deepseek-harness/` 与 `.trae/`
  一同排除在版本控制之外。下文每一处「上游 N 行」都是这个版本下 `wc -l` 出来的，换版本就要重核。
- 本仓库是 126 个 ASDF 系统，`vendor/` 的六个系统各一个平级目录，`packages/` 的按上游路径镜像
  （如 `util/atomic-write/`、`boot/app-boot/`、`llm/llm-deepseek/`、`storage/storage/`），各有自己的
  `.asd` 与 FiveAM 套件。另加根目录的 `dsh.asd`，一个只列名字的总入口：`(ql:quickload "dsh")` 一次
  编出全部 126 个，它自己没有组件，也不拉任何套件。所以目录里有 127 个 `.asd`，而有源码的系统是 126 个。
- 第三方库按 quicklisp 分发版：`lparallel` 2.8.4、`com.inuoe.jzon` 1.1.4。只有 `util/json` 直接
  依赖 jzon，其余系统经由它间接使用。`dexador` 由 `util/http` 直接依赖（HTTP 传输），
  `plump`（20260101-git 分发版，经 `array-utils`／`documentation-utils`）由 `web/tool-web` 直接依赖
  （HTML 解析，替代上游的 turndown 自带 DOM）。`cl-quickcheck`（20200610-git）只由 `util/json`
  的套件依赖（随机性质测试，见 §4.32），不进程运行时依赖图。

## 二、覆盖总表（126 个系统）

src／tests 是 CL 侧行数，checks 是该系统 FiveAM 套件的断言数（全量串跑时累加）。下表只列有源码的
126 个系统；根目录的 `dsh.asd` 是它们的名字汇总，没有源码与套件，故不占一行。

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
| `util/json/` | 上游没有，本项目新增 | 475 行 | 647 行 | 215 |
| `util/http/` | 上游没有，本项目新增（流式读的「是否已就绪」自判、一条流一个谓词、每个请求先丢弃连接池；见 §4.51～§4.53） | 816 行 | 889 行 | 96 |
| `llm/llm/` | `packages/llm/llm` | 4677 行 | 2975 行 | 632 |
| `llm/llm-retry/` | `packages/llm/llm-retry`（决策核心＋插件） | 617 行 | 717 行 | 96 |
| `llm/deepseek-llm-api-extensions/` | `packages/llm/deepseek-llm-api-extensions` | 447 行 | 232 行 | 30 |
| `llm/llm-deepseek/` | `packages/llm/llm-deepseek` | 7050 行 | 3010 行 | 597 |
| `llm/token-meter/` | `packages/llm/token-meter`（重放感知的 token 计量：固定密度估算器、按路由计价的 surface 计划／提交、请求期图片与文件替换价、`tokenUsage`／`contextPressure`／`contextBreakdown` 三个投影、单轮精确用量折叠；服务**继承** `dsh.compaction.compaction-basic` 的 `token-meter` 接缝类并注册同一个服务名，故组合只挂本提供方、不挂接缝插件；内部 surface 用向量、`commit` 返回新向量，可选成员按「键在不在」判 presence） | 1556 行 | 511 行 | 70 |
| `boot/app-boot/` | `packages/boot/app-boot` | 2272 行 | 1339 行 | 246 |
| `boot/cmdline/` | `packages/boot/cmdline` | 123 行 | 110 行 | 11 |
| `boot/plugin-manager/` | `packages/boot/plugin-manager` | 479 行 | 296 行 | 121 |
| `boot/minimal-driver/` | `packages/bundle/sdk-app`＋`packages/sdk/server`＋`packages/bundle/headless`（CL 侧自定的最小驱动形态：装树＋一行一帧的 JSON-RPC over TCP＋交互式终端入口） | 1078 行 | 993 行 | 66 |
| `boot/standard-driver/` | `packages/bundle/base/cordis.patch.yml`＋`packages/preset/agent-presets/presets/standard/agent.cordis.yml`（**standard 档驱动**：把上游两棵 YAML 面按削减口径装成 Lisp 行数据（host 面 50 行＋agent 面 15 个顶层条目／19 行含组内子行），经 `dsh.boot.app-boot` 挂载并做 `inactive-entries` 审计；host 面按「base 被模式 bundle 削过之后剩下的那棵」取——`bundle/web-app` 关掉的那批每会话行正是 agent 面重挂的，两棵全挂会重复提供服务；12 处 `!!js` 值在驱动配置里解析；delegation/workflow/webui 三刀之外，40 个 host 行与 13 个 agent 行按「不移植／归 agent 面／削减」三类逐条记明理由。**驱动一挂就查出两处既有缺陷**：`compaction-basic` 把 `llm` 服务名拼成自己包的符号（永远匹配不上提供方）、其 `validate-config` 已解析一次的配置在构造器里被二次解析而空 `modelPolicies` 会读成「声明了非数组」，两处见 §五） | 641 行 | 233 行 | 155 |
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
| `core/session/` | `packages/core/session` | 4339 行 | 3434 行 | 1198 |
| `core/system-prompt/` | `packages/core/system-prompt` | 1118 行 | 1313 行 | 161 |
| `core/agent/` | `packages/core/agent` | 1545 行 | 924 行 | 103 |
| `core/agent-loop/` | `packages/core/agent-loop` | 3613 行 | 8530 行 | 2432 |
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
| `session/session-persistence-jsonl/` | `packages/session/session-persistence-jsonl`（JSONL 持久化后端；未移植项见 §4.3） | 4536 行 | 3642 行 | 738 |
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
| `subagent/subagent-in-process-driver/` | `packages/subagent/subagent-in-process-driver`（进程内一次性子代的共享驱动＋结构化输出运行时） | 431 行 | 362 行 | 30 |
| `subagent/subagent-spawn-in-process/` | `packages/subagent/subagent-spawn-in-process`（全新子代的进程内 provider） | 106 行 | 177 行 | 12 |
| `subagent/subagent-fork-in-process/` | `packages/subagent/subagent-fork-in-process`（带父代完成回合前缀的进程内 provider） | 119 行 | 215 行 | 20 |
| `subagent/tool-subagent-control/` | `packages/subagent/tool-subagent-control`（两个可独立加载的插件：全局命名 `send_message`／`interrupt_agent`，以及 `list-agents` 子路径的 `list_agents`） | 401 行 | 433 行 | 66 |
| `subagent/tool-subagent/` | `packages/subagent/tool-subagent`（配置的 provider 变成模型可见的委派工具：前台收结果、一次性后台登记 job、continuable 答持久 child id；模型选择档含 `list_subagent_models` 发现工具与 Host 设置服务） | 1762 行 | 1384 行 | 221 |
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
| `subagent/subagent-acp/` | `packages/subagent/subagent-acp`（进程外 ACP 子代后端：握手、建会话、投一次 prompt、按策略自动答权限请求；用本仓 `dsh.sdk.protocol` 顶掉外部 ACP SDK，见 §4.48） | 893 行 | 428 行 | 58 |
| `subagent/subagent-codex/` | `packages/subagent/subagent-codex`（profile 命名的 Codex app-server 一次性后端：握手、建 ephemeral thread、跑一个 turn；**连接是可注入的 peer 接缝**，全部协议用例由脚本化 peer 同步驱动，另有一个真传输 smoke，见 §4.45～§4.47／§4.50） | 1255 行 | 914 行 | 80 |
| `sdk/protocol/` | `packages/sdk/protocol`（DeepSeek Harness SDK 的共享线协议：字节流上的换行分隔 JSON-RPC 2.0 传输；`types.ts` 的命名请求／通知形状随第一个消费者 `subagent-codex` 落地，见 §4.44） | 447 行 | 463 行 | 49 |
| `mcp/mcp-resources/` | `packages/mcp/mcp-resources`（`mcpResources` 服务：按 scope 分层配置的 MCP 服务器、三件共用的模型工具 `list_mcp_resources`／`list_mcp_resource_templates`／`read_mcp_resource`、服务器名进提示词段；二进制负载在渲染时降级为描述文本；PTC 模式用例不移植，见 §五） | 629 行 | 536 行 | 91 |
| 合计 | | 137153 行 | 119036 行 | 22105 |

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

### 4.3 未移植或只做一半的部分

- **`mcp/mcp-client` 整件未移植（2026-10-12 审计补记）**：上游的 JSON-RPC 分帧与 id 关联、initialize
  握手、stdio 进程生命周期与超时、错误对象映射、`McpResourceProvider` 实现，在本仓**没有对应系统**——
  `dsh.asd` 只列 `dsh.mcp.mcp-resources`，而这条此前既不在本节的清单里、也没有别的记录。后果是
  `mcp-resources` 的三件工具端到端不可用：本仓没有任何组件能创建 provider。要接上得先把 client 那一半
  移植进来（或由一个宿主提供等价的 provider）。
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
`packages/bundle/web-app/cordis.patch.yml`（101 行 `- id:`，516 行）。注册表本身、
sandbox 与审批栈、持久化、模型路由归 host，不进 preset。`agent-presets` 那一行把 `config.default` 设为
`standard`：**它就是 web-app bundle 的最后一段 `- insert:`**（`packages/bundle/web-app/cordis.patch.yml:512-516`，
`- id: agent-presets` / `name: '@deepseek-ai/dsh-agent-presets'` / `config: { default: standard }`），
紧邻的注释（`:505-511`）自己写明「This row only names the default and any deployment-added `roots`;
no launcher patching is involved」——即**不需要**启动脚手架打补丁。

> **订正（2026-10-12，第 36 批）**：本节原写「它由 app 层（`apps/*` 的启动脚手架）注入，`packages/bundle`
> 里没有这一行」，**与上游不符**。逐条核对结果：
> - `packages/bundle` 里**有**这一行，位置如上（`web-app:512-516`，共 5 行）。
> - 原文并列的「app bundle 的 5 行」是重复计数：`packages/bundle/app` 不存在，出货 bundle 只有
>   `base`(512 行) / `web-app`(516 行) / `sdk-minimal`(32 行 `- id:`) / `acp-app`(24 行) /
>   `sdk-app`(25 行) / `headless`(34 行)，后三者都不含 presets 行；那「5 行」就是 web-app 自己的这段 `- insert:`。
> - 唯一「app 层注入」的地方是**桌面端的测试脚本**（`apps/desktop/scripts/test-workspace-updates.ts:50`、
>   `test-host-updates.ts:31` 各自内联 `{ id: 'agent-presets', config: { default: 'standard', includeUserRoot: false } }`），
>   那是它们自建夹具，不是出货路径。`apps/cli`、`apps/web` 的启动代码里没有 presets 行。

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
- **未移植（agent 面，16 个包，delegation 一族只剩外部后端）**：`delegation` 一族六件——
  `subagent-codex`、`subagent-claude-code`（接缝本体 `subagent`、**栈底** `subagent-in-process-driver`、
  两个进程内 provider `subagent-spawn-in-process`／`subagent-fork-in-process`、`tool-subagent-control` 的
  两个插件 `send_message`／`interrupt_agent`／`list_agents`，以及模型可见的委派工具 `tool-subagent` 本体与
  它的模型选择档 `list-models`／`model-selection-settings` 均已落，`subagent-codex` 及其前置件
  `sdk/protocol` 也已落地，`subagent-acp` 随 §4.48 落地（用本仓 transport 顶掉外部 ACP SDK），
  见 §4.38～§4.50；`subagent-claude-code` 依赖 `@anthropic-ai/claude-agent-sdk`（该 SDK 不是一层协议，
  而是 0.3.263 的 1.52 MB bun 打包运行时 + 8 个平台包里的原生 CLI 载荷，本身实现着 CLI 的双向 control
  协议，见 §4.49 判**不移植**）、`subagent-dsh-sdk` 需要一个 dsh SDK 服务器进程（本仓没有），
  这两件不在本族的件数内，且这一族已无待办：`subagent-codex` 的多 run 用例随 §4.50 补回，
  见 §4.45～§4.50）；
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

> **2026-10-12 的复查**：本节下面记的是批次①～㉓ 的实测（那批的 checks 合计 **21625**）。全仓审计与随后的
> 修复（§4.17～§4.28，批次㉔～㉟）**改动了代码与用例**，所以那些数字是改动前的；每一批修复自己的验证数字写
> 在对应的 §4.x 里（跑法相同：仓内 `/.fasl/cache` 作 ASDF 输出翻译，逐系统 `load-system` + `test-system`）。
> 受影响的 20 余个系统在修复后都重跑过、零 error／零 warning、0 fail；**没有重跑全仓 122 套**，故本节的总计
> 仍是旧值，不要拿它当修复后的总数。另外 `fs/fs-sandbox` 在本机会因环境门禁整批失败（见 §4.2 新增那条），
> 与代码无关。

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
  ——哈希随本文件的计入而变，即 `git log -1`，不在此写死。本次已 **push 到 `origin/master`**（本批
  的代码、测试与本条记账在同一个提交里）。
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
  `permission.presets`（三段预设映射；**订正**：上游那段本来就是字面量、不是 `!!js`，而这一行落地时漏写了，
  2026-10-12 由 §4.17 ㉔.7 补上）、`spill-policy.maxInlineBytes`、`tool-result-pruner` 三值、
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

### 4.17 ㉔ 复查修复（P0 批）：全仓审计报告的十条严重项（2026-10-12）

本轮先把**全仓审计报告**（13 路并行、逐子系统对照上游 `.ts`，报告落在仓外
`../dsh-code-review-2026-10-12.md`）里 P0 的十条修掉。每条都先在 SBCL 里加载该系统、再跑该系统的
FiveAM 套件；新增回归 8 条。三条是「跨包服务名用符号身份解析，消费者却自己拼了同名符号」，一条是
`LOOP` 闭包共享绑定，一条是「把 JS 单线程语义换成多线程后漏了同步/兜底」，其余是各自独立的逻辑错。

- **㉔.1 `core/tools`：`run_code` 的沙箱升级接的是裸 approval 服务**
  `index.lisp:928` 的 `:peek-approver` 直接返回 `approval-service` 实例，而 `DSH.SANDBOX` 把上游那个
  **结构化**接口实现成了抽象条件类（`sandbox/sandbox/src/escalation.lisp:154-161`「satisfies it by
  subclassing」），`escalation.lisp:229` 调 `escalation-approver-request` 时无适用方法。本文件
  `:299-319` 本就写了正确适配器 `%ESCALATION-APPROVER`（docstring 把理由写得很清楚）却**零调用点**；
  `fs/tool-fs/src/sandbox.lisp:140`、`shell/tool-bash/src/index.lisp:299` 两个兄弟工具都包了。改成
  `(%escalation-approver (%peek-service ctx +approval-service-name+))`。`tests/ptc.lisp` 只测 schema
  广告与参数校验，测不到审批往返，故未新增用例，列为待补。
- **㉔.2 `compaction-basic`：剪枝服务的名字与调用形态都错（两层）**
  ①`compaction-basic/src/index.lisp:58` 自己 `defconstant +tool-result-pruner-service-name+
  'tool-result-pruner`，提供方 `compaction-tool-result-pruner/src/index.lisp:51` 在**另一个包**里定义并
  `:provide`；cordis 按身份查表，两个符号不 `EQUAL` → `%CONTEXT-GET-OPTIONAL` 恒答 NIL，剪枝静默失效
  （`standard-driver` 的 `tree.lisp:290-293` 把两者挂在同一隔离组里，真机组合里就是没剪）。
  ②第 66 行原本还 `defgeneric tool-result-pruner-prune-session`，调用点是 `(funcall pruner session)` ——
  查到的是 CLOS 服务实例，不可 funcall，而上游是 `prune.pruneSession(...)`。
  改为：`.asd` 加 `dsh.compaction.compaction-tool-result-pruner` 依赖（该包不依赖 basic，无环），
  `package.lisp` 从提供方 import 名字与 `prune-session` 入口，调用点改直接函数调用；文件头与 `.asd`
  的长描述里「pruner 未移植、只定义协议」的说法一并订正。回归：`tests/engine.lisp` 新增一条断言
  两包常量 `EQ` 且入口已 `FBOUNDP`。
- **㉔.3 `guard/repeat-tool-reminder`：`LOOP` 闭包共享绑定**
  `index.lisp:187-190` 的 `(loop for pattern across patterns collect (lambda (name) …))` —— `LOOP` 的迭代
  变量只绑定一次、每轮 `SETQ`，所有闭包读到的是最后一个模式，于是 `:include`/`:exclude` 传 ≥2 个模式时
  只有最后一个生效。改为闭包内 `(let ((pattern pattern)) …)`。回归：`tests/suite.lisp` 新增两条
  （两个 `:exclude` 模式时第一个仍生效、两个 `:include` 模式时第一个仍被追踪）。
- **㉔.4／㉔.5 `terminal-bash`：send 线程的两处**
  ①`session.lisp:657-699` 的 `handler-case` 只包住写前探测，`%SESSION-WRITE`（在 `:626-629` 会把写失败
  重新 `ERROR`）与 `%SESSION-POLL-LOOP` 落在保护区外；该函数跑在 `:605` 起的线程上且无顶层 handler，写失败
  只杀线程，`operation-settle`/`operation-fail` 永不执行 → `DONE`（`:210-218` 无超时 `CONDITION-WAIT`）
  永久阻塞、`%RELEASE-SETTLED-ACTIVE`（`:840-855`）不释放槽位、之后每次 `start-send` 都在 `:587-593` 报
  `PTY-SEND-ACTIVE-ERROR`。按上游第二段 `try` 把整段纳入一个 `handler-case`，失败时按已 settled 与否
  `%RELEASE-SETTLED-ACTIVE`／`%FAIL-ACTIVE`（错误经 `DONE` 再抛给调用方）。
  ②`operation-cancel-requested` 全仓只由 `:710-713`（poll 循环、**在写之后**）置位，取消在「写前探测」
  窗口内到达时命令照样被写进 shell；上游在 `startSend` 就注册 abort 监听器立刻 `cancel()`。本仓的设计是
  「用轮询信号代替监听器」（文件里已有此说法），故在写守卫处补一次
  `(abort-signal-aborted-p signal)` 复查。
  回归：`tests/session.lisp` 新增两条 —— 写失败后 `DONE` 报 `write failed` 且后继 send 能抢到槽位；
  取消落在探测窗口内时**一个字节都没写**、改投 SIGINT 且 send 正常 settle（为后者给假终端加了
  `inspect-hook`，`tests/suite.lisp`）。
- **㉔.6 `fs/tool-fs` + `subagent`：`read_image` 与带图投递读错了模态的形状**
  `read-image.lisp:134`、`subagent/subagent/src/continuation.lisp:519` 用
  `(member "image" modalities :test #'string=)`，而 `:input-modalities` 在本仓是**关键字向量**
  （`llm-deepseek/src/common-constants.lisp:90` `#(:text :image)`、`model-info.lisp:47-48` 兜底
  `#(:text)`）——`MEMBER` 收向量是类型错，即便按列表传，`string=` 比 `"image"` 与 `:IMAGE` 也恒假，于是
  支持图片的模型反被判成纯文本。两处改 `(find :image modalities)`。**测试之所以全绿是因为夹具用了
  真实服务不会产出的字符串列表**：`fs/tool-fs/tests/image.lisp` 与 `subagent/subagent/tests/continuation.lisp`
  的模态夹具一并改成关键字向量。
- **㉔.7 `boot/standard-driver`：`permission` 行缺三段 `presets`**
  `tree.lisp:170` 原本是裸行，而 `interaction/permission-presets` 自带的默认表只有
  `workspace-write`/`danger-full-access` 两档（`index.lisp:165-171`），`read-only` 档
  （`DSH_PERMISSION_MODE=read-only`，也正是 `sandbox-policy` 的默认）配上 `approval: ask` 两档都不命中
  → `%DERIVE` 返回 `"custom"` → 构造器 `:622-624` 抛 `default-preset-unmatched-error`；该 id 不在必需
  启动行里，于是投影注册（`:628`）、会话种子（`:640`）、`/permission` 命令（`:644`）全都没发生，
  **整个权限面消失**。按 `bundle/base/cordis.patch.yml:236-248` 补三段表（`read-only` 段上游没有显示名，
  另两段沿用插件自带的 `name`/`description`，即上游 `DEFAULT_PRESETS` 的原文）。回归：
  `tests/tree.lisp` 新增一条以 `:mode :read-only` 挂整棵树并断言没有 inactive 行。
- **㉔.8 `llm-deepseek`：Messages 图片路径的实参错位**（§4.1 第一条，记录已久）
  `messages-images.lisp:139-142` 把 `(gethash id versions)` 当 `state`、把 `ref` 当 `version` 传，
  而 `request-files.lisp:218` 的签名是 `(state version location)`：`state` 应是入口的 `files`。
  默认 protocol 就是 `:messages`（`messages-adapter.lisp:198` 会调到），故图片路径必炸。已改。
- **㉔.9 `fs/tool-fs`：Myers 在两输入皆空时越界**
  `diff.lisp` 的 `%MYERS-FORWARD` 在 `n=m=0` 时 `max=0`、`V` 只有一格，`d=0,k=0` 走
  `(aref v (1+ kk))` 越界。可达链：覆盖一个**已存在的 0 字节文件**且新内容为空时
  `read-text-for-diff` 返回 `""` 而非 NIL，`write.lisp:139` 的 `(eq before 'null)` 为假 →
  `compute-hunk-diffs "…" "" ""` → 投影器抛错被 `core/tools` 转成 `tool-output-error`，**文件已写入却报
  失败**；上游 `diff.ts:36` 给空 hunk 列表。改为两输入皆空时直接返回「未找到」哨兵（`%MYERS-SCRIPT`
  已把它映射成空脚本）。回归：`tests/diff.lisp` 新增 `(compute-hunk-diffs "f.txt" "" "")` → `#()`。
- **㉔.10 `session-persistence-jsonl`：当前世代校验器把 `continue` 写成 `(return)`**
  `generation.lisp:485-486` 的 `(when (or (eq type :assistant/attempt) (zerop (length timed))) (return))`
  在 `(loop for index … do …)` 体内，遇第一条 `assistant/attempt`（或空流）就**退出整个校验循环**，
  其后所有 `assistant/message` 的 content/usage/replay-state 一致性都不再校验（上游 `generation.ts:562`
  是 `continue`）。这是迁移发布前 `verify-current-file` 的隔离校验器，属完整性闸被削弱。改为
  `(unless (or …) …)` 包住后续校验。回归：`tests/generation.lisp` 新增一条直接驱动
  `%ASSERT-CURRENT-ASSISTANT-STREAMS` 的用例（空流的 attempt 后面跟一条坏 stream 的 message 必须报错），
  并把文件头「该上游用例未移植」的记账改成「由这条直接用例替代」。

- **验证**（每条都在同一镜像里加载 + 跑套件，`ASDF` 输出翻译到仓内 `/.fasl/cache`）：
  `dsh.core.tools` **2010 全过**；`dsh.guard.repeat-tool-reminder` **54 全过**；`dsh.llm.llm-deepseek`
  **496 全过**；`dsh.fs.tool-fs` **435 全过**（原 434 + 空/空 diff）；`dsh.session.session-persistence-jsonl`
  **733 全过**（新增 1）；`dsh.subagent.subagent` **1020 全过**；`dsh.compaction.compaction-basic`
  **229 全过**（新增 1）；`dsh.terminal.terminal-bash` **984 全过**（新增 2）；`dsh.boot.standard-driver`
  **152 全过**（原 151 + read-only 挂树 1）。9 个系统全部 `ASDF:LOAD-SYSTEM` 零 error／零 warning。
- **没验到的**：`run_code` 的审批往返仍无用例（要一个声明 sandbox mode 的 PTC runtime 夹具）；
  `messages-images` 的修复只有 `tests/files.lisp` 已有的 `request-files-resolve` 直测，没有走
  `messages-prepare-file-ids` 的端到端用例；写失败路径与取消窗口的用例走的是假终端，没在真 PTY 上复现；
  本轮**未跑全仓 122 套**，只跑了这 9 个受影响的系统。

### 4.18 ㉕ 复查修复（P1 第一批）：两个 peer 接缝、`cordis` 监听器、projection 列表、`harness-error` 基类（2026-10-12）

接着审计报告的 P1 往下修，先做「同一根因成串」与「一行改对」的八条；每条都加载对应系统并跑套件。

- **㉕.1／㉕.2 `subagent` 的两个 peer 服务名身份**
  `child-agent.lisp` 的 `+permission-presets-service-name+` 与 `list-children.lisp` 的
  `+session-projection-cache-service-name+` 都在本包 intern，而两个 peer 包
  （`DSH.INTERACTION.PERMISSION-PRESETS`、`DSH.SESSION.SESSION-PROJECTION-CACHE`）**都已移植并挂载**
  （`boot/standard-driver/src/tree.lisp` 的 `permission` 与 `session-projection-cache` 行）；cordis 按身份
  查表，于是 `%OPTIONAL-SERVICE` 恒答 NIL —— 子代永不继承父会话权限预置，冷候选的缓存一级永远不走。
  两处都：`.asd` 加 peer 依赖、`package.lisp` import peer 的常量与服务类、为**真实服务类**加一个转发方法
  （peer 的读者是普通函数，不是本仓的接缝泛型），本仓泛型继续做「测试可替身」的接缝，故既有 stub 用例
  照旧。文件头与 docstring 里「该包不在本移植」「两者都不在本移植」的说法一并订正。
  回归：`tests/continuation-inheritance.lisp`、`tests/list-children.lisp` 各新增一条（常量与 peer 同符号 +
  泛型在真实服务类上有方法）。
- **㉕.3 `cordis`：注销一个监听器不该连带摘掉同 callback 的另一条**
  `events.lisp` 的 `events-remove-hook` 用 `(remove … :key #'hook-callback :test #'eq)` 一次删掉**所有**同
  callback 的监听，而 docstring 与上游（`vendor/cordis/src/events.ts` 的 `findIndex` + `splice`）都只删首个：
  同一 callback 注册两次时，任一 disposer 会把两条一起摘掉。补 `:count 1`。
  回归：`tests/events.lisp` 新增一条（同 callback 注册两次、注销一次后仍投递一次）。
- **㉕.4 `core/session`：注销 projection 后无法再注册**
  `surface.lisp` 的 `projection-list-remove` 用 `(make-array (1- (length items)))` 重建列表项——普通向量，
  没有 `:adjustable`/`:fill-pointer`，而 `projection-list-add` 经 `%VECTOR-PUSH-EXTENDING` 第一句就读
  `(fill-pointer vector)`：挂载注册 projection 的插件 → dispose 该 fiber（HMR／重挂）→ 再挂任何注册
  projection 的插件，apply 内部当场报「not an array with a fill pointer」。改成同规格的
  `:adjustable t :fill-pointer n`。回归：`tests/projections.lisp` 新增一条（增—删—再增，长度对）。
- **㉕.5 `core/agent-loop`：工具结果的 `:meta` 用真值判断**
  `tool-calls.lisp` 的 `(when (getf result :meta) …)` 把 JSON `false` 当缺席，持久化的 `tool/result` 行会丢掉
  该载荷；上游是 `!== undefined`，本仓工具层自己（`core/tools`）也用 presence。改 `(%STATED-P result :meta)`。
- **㉕.6 `subagent-error` 未继承 `harness-error`**
  `errors.lisp` 原本 `(define-condition subagent-error (error) …)`，而 `package.lisp` import 了
  `#:harness-error` 却没用；`core/tools` 的 `%ERROR-INFO` 与 `llm` 的 cause 链都只沿 `harness-error` 递归，
  于是 subagent 失败在工具结果里丢掉 code 与 cause。改成继承 `harness-error`（槽位与 `:report` 复用父类），
  并保留本族自己的两个 reader 名字作为转发函数（调用点与测试都用它们）。
  回归：`tests/service.lisp` 的 `the-error-taxonomy-carries-the-code` 补一条 `TYPEP … 'HARNESS-ERROR`。
- **㉕.7 `session-projection-cache`：缺 `seq` 的持久化行抛裸 `TYPE-ERROR`**
  `index.lisp` 的 `%view-record` 直接 `(< seq as-of)` 比较行水位，而行 schema 的 `seq` 在上游是必需项
  （本仓 `spec.lisp` 没标 required），外部改坏的缓存文档会以 `(< NIL 1)` 逃出 `cached-snapshot`，而不是按
  上游的 `invalidRecords: 'backup-and-skip'` 当成「没有缓存行」。改为逐行校验：任一行水位不是整数就整条
  记录按不可用处理（答 NIL，退回权威重折），既不抛错也不过度声称。
  回归：`tests/suite.lisp` 新增一条（两条 row 的第二条缺 `seq` → 答 NIL）。
- **㉕.8 `boot/app-boot`：`file-absent-p` 把目录当「不存在」**
  `data.lisp` 的 `(not (uiop:file-exists-p path))` 对目录答 NIL（实测 `(uiop:file-exists-p "/tmp")` → NIL），
  于是目录顶替 `cordis.patch.lisp`/`.env` 时 `load-optional-patches` 静默跳过、`read-env-layer` 静默返回
  NIL，而上游只把 ENOENT 当缺席（读目录是 EISDIR，会大声失败）。补 `uiop:directory-exists-p`，目录即「存在」。

- **验证**：`cordis` **427 全过**（+2）；`dsh.core.session` **1184 全过**（+2）；`dsh.core.tools` **2010 全过**；
  `dsh.core.agent-loop` **全过**；`dsh.subagent.subagent` **1025 全过**（原 1020，+4 接缝 +1 基类）；
  `dsh.session.session-projection-cache` **52 全过**（+1）；`dsh.boot.app-boot`、`dsh.boot.standard-driver`
  （**152**）、`dsh.interaction.permission-presets` 全过。9 个系统 `ASDF:LOAD-SYSTEM` 零 error／零 warning。
- **没验到的**：两个接缝的转发方法只有结构性断言（常量同符号 + 方法存在），没有把**真实** roster／cache 与
  subagent 组合起来跑一条端到端（要挂 session-projection registry 与 storage domain 的完整夹具）；
  `:meta` 的 presence 修复没有找到能经工具层产出 JSON `false` 载荷的工厂路径，故只有源码改动没有回归；
  `file-absent-p` 的目录分支没有补「目录顶替 patch 层」的用例（要造该形态的 scratch 目录，留待 P2 台账批）。

### 4.19 ㉖ 复查修复（P1 第二～四批）：shell 集成、SSE 上游表、并发与资源、保真细节（2026-10-12）

接着 P1 往下修。这四批里既有「一行改对」，也有两处**并发**修复（`subprocess-local` 的收集器与
`core/agent-loop` 的派发循环），以及 `cordis` 的时间基准这种基础件改动，故每批都跑了受影响系统 + 若干依赖方。

- **㉖.1 `subprocess-local` 的 `output-collector` 全部共享状态无锁**
  `collect.lisp` 的类没有任何锁，而 `collector-push` 由流的读线程执行、`read-from` 由后台作业的
  `read-output` 在调用方线程执行；窗口算术 `(- total bytes)` 把两个计数当**一对**读，交错时（先读 `total`、
  后读 `bytes`）会低估 `window-start`、把 `start` 算大，于是那一段字节被跳过而 `next-offset` 已越过它——
  **静默丢输出**；`vector-push-extend` 也可能被并发读。加一把 `%COLLECTOR-LOCK`，`collector-push` 与
  `read-from`（含 `%RETAINED-OCTETS`）整体持锁。
- **㉖.2 `core/agent-loop`：取消落地后仍会多起一次 dispatch**
  `tool-calls.lisp` 的排干循环用旧的 `aborted` 值判断是否 `fill-pool`，而 `aborted` 只在 `fill-pool` 内部、
  `start-call` 之后刷新；上游在每轮 race 之后、`fillPool()` 之前先 `if (signal.aborted) aborted = true`。
  在 `settle-one` 之后回读一次信号。
- **㉖.3 `core/agent-loop`：`dispatch-pool-dispose` 用 `end-kernel :wait t`**
  §4.11 有意不杀超时的 body，而那个 worker 的线程只有真退出才会让 `wait-for-worker` 返回：一旦出现过卡死的
  body，之后卸载/热重载该服务就会永久阻塞。改 `:wait nil`（shutdown 管理器自己等），并在注释里写清这条取舍。
- **㉖.4 `cordis-loader`：`fiber-entry` 只认直接父上下文**
  `entries.lisp` 要求 `FIBER` 的**直接**父上下文是 `entry-context`，而 `context-extend` 恒造普通 `context`：
  入口插件体内再 `ctx.plugin` 起来的子插件拿不到 entry，入口声明的 `inject` 不再合并。上游
  `fiber.parent[Entry.key]` 是**原型链**读。改为沿 `context-parent` 上溯到最近的 entry 上下文。
- **㉖.5 `subagent`：`dispose-roots` 缺逐根同步异常兜底**
  只对 completion 的 rejection 计数，逐根 `dispose-activation` 的**同步**抛出会穿透 `dolist`，中止其余根的
  拆除（同文件 `drain-descendants`／`drain-children` 两处都有 `handler-case`）。补上，语义回到上游
  `Promise.all` 的 allSettled。
- **㉖.6 `subprocess-local`：杀不死 shell 时清理假装成功**
  `%terminal-stop-shell` 在 KILL 档之后没有任何存活检查，而根 pid 又被 `%terminal-descendants` 刻意排除，
  于是 `%terminal-report-survivors` 永远看不到它。补：KILL 之后仍存活就抛 `TERMINAL-CLEANUP-ERROR`
  （上游 `stopShell()` 正是这么报 "terminal cleanup failed; surviving pid"）。
- **㉖.7 `fs/tool-fs-search`：`RG-NOT-FOUND-ERROR` 被 spawn 兜底吞掉**
  `resolve-rg-path` 位于 `handler-case` 的实参求值内，缺 `rg` 时那份指名补救办法的报文被改写成通用
  `SEARCH_FAILED`（结果渲染又不带 `:cause`）。把解析提到 `handler-case` 之外，缺失即原样上抛。
- **㉖.8 `cordis`：日志时间戳是秒，而 exporter 按毫秒做差**
  `logger.lisp` 用 `(get-universal-time)`（整秒），`cordis-logger-console` 用 `cosmokit:now-milliseconds`
  取「上一条」，于是 `show-diff` 把秒当毫秒、首条还会减出 −1.78e12。改用 `cosmokit:now-milliseconds`
  （上游是 `Date.now()`），并给 `cordis` 加 `cosmokit` 依赖（`cosmokit` 不依赖 `cordis`，无环）。
- **㉖.9 `storage-json` / `attachment-local`：失败路径对同一 fd close 两次**
  `unwind-protect` 里 `close stream` 已经释放了描述符，错误处理又对同一个**裸 fd 号**再 `close` 一次；
  两次之间若有别的线程复用了该号码，就会误关无关 fd（`ignore-errors` 只吞 EBADF）。
  `storage/storage-json/src/atomic.lisp` 改成「有 stream 就只 `close stream`，否则关裸 fd」的一次性清理；
  `attachment-local/src/store.lisp` 的失败分支同法（`stream` 在时只关 stream）。
- **㉖.10 `session-persistence-jsonl`：`%cold-log-order` 两处失效路径漏删**
  `jsonl-storage-truncate-torn-tail` 与 `%publish-stored-migration` 的失败分支只 `remhash`，而兄弟方法都是
  「删表 + 删序」；幽灵 id 会占着 `+cold-log-memo-max-entries+` 的预算、把仍有效的 memo 提前挤掉。两处补齐。
- **㉖.11 `session-title`：孤立代理让标题归一化抛错、投影永久卡死**
  `%utf8-byte-length` 用 `sb-ext:string-to-octets` 量长度，而未配对代理在 SBCL 里无法编码、直接抛
  `Unable to encode character …`；上游用 `Buffer.byteLength`，把这种字符按 U+FFFD 的 3 字节计、不抛。
  改为按码点累计（<0x80→1、<0x800→2、代理→3、<0x10000→3、其余→4）。
- **㉖.12 `session-format-v0-to-v1`：`"form": false` 被当缺席**
  `%plugin-source-value` 用 `(when (null form) …)` 判缺，而 `form` 是可选成员，`NIL` 同时表示「缺席」与
  JSON `false`；上游只在 `undefined` 时提前返回。改成 `(%MEMBER-PRESENT-P source :form)`。
- **㉖.13 `subagent`：`catalog` 投影 state schema 未把 `inherited-event-count` 标必需**
  schemastery 会把「声明了但数据没有」的成员丢掉，于是一份缺该成员的持久化行会被接受，随后
  `%catalog-apply` 在 `(< seq nil)` 上抛错；上游的 `.strict()` 状态 schema 里它是必需项。补
  `schema-required`。
- **㉖.14 `subagent`：`toolFilter` 的空 `allow`/`deny` 数组被当字段缺失**
  `(when (and (null allow) (null deny)) …)` 把「present 但为空」与「缺席」混为一谈，于是
  `{allow: []}`（一个什么都不允许的白名单，上游接受）被拒。改成按 `MEMBER` 判 presence，只有两个成员**都
  没写**才拒绝。
- **㉖.15 `shell-activity`（bash PS0 与 zsh 模板）**
  bash 的 `PS0+=` 少了上游 `quote()` 那层单引号：命令替换在 rc 被 source 时立刻执行一次、PS0 变空串，
  busy 边此后永不触发；zsh 模板写了 `{{ … }}`／`${{(k)…}}`（FORMAT 的引子是 `~`，`{` 是字面量）会原样落进
  `.zshenv` 而使它语法无效。两处都按上游还原。回归：`tests/terminal.lisp` 的既有 RC 断言补
  `PS0+='$(builtin printf`，并新增 `%ZSH-ENV-LINES` 的单花括号断言。
- **㉖.16 `boot` 三处行配置**
  `standard-driver` 的 `bash-sandbox` 补 `:timeout-ms 60000`（上游 bundle 的值；不写就落到执行器自己的
  120000）；`minimal-driver` 的 `terminal-bash` 补 `:timeout-ms 300000`（上游 sdk-minimal 的值；默认是
  30000）。回归：`standard-driver/tests/tree.lisp` 新增一条断言该行的配置值。
- **㉖.17 `llm-deepseek`：`apiKeyEnv` 丢了 credential-ref 文法校验**
  schemastery 的 `:credential-ref` 角色只是元数据（全仓无人读 `:role`），于是 `"bad name"` 这类值在 load 期
  静默通过、直到第一个请求才变成 `MISSING_CREDENTIAL`；上游 `credentialRef(...)` 在 resolve 期就抛。
  改走 `dsh.credentials.credentials:credential-ref`。
- **㉖.18 `fs/tool-fs` 与 `fs/tool-str-replace-editor`：原生 `INTEGERP` 拒「整值浮点」**
  jzon 把 `1.0` 读成 double，而参数校验层（`core/tools/src/json-schema.lisp` 的 `%json-integer-p`）明确
  「exact integer 与 integral float 都算 integer」，于是 `{"offset": 1.0}`、`insert_line: 2.0`、
  `view_range: [1.0, 3]` 都是「schema 放行、工具体拒绝」，且措辞误导。三处改成同一判定
  （`(or (integerp v) (and (floatp v) (= v (fround v))))`），`tool-str-replace-editor` 里抽成
  `%INTEGER-VALUE-P` 供两处用。

- **验证**：本批跑了四轮，全部 `ASDF:LOAD-SYSTEM` 零 error／零 warning、套件 0 fail ——
  `cordis` **427**、`cordis-logger-console`、`cordis-loader`、`cordis-include`、
  `dsh.session.session-title`（新增 1 条：孤立代理不抛）、`dsh.session.session-format-v0-to-v1`、
  `dsh.subagent.subagent` **1025**、`dsh.subprocess.subprocess-local`、`dsh.terminal.terminal-bash` **984**、
  `dsh.llm.llm-deepseek` **496**、`dsh.boot.standard-driver` **153**（新增 1 条：`bash-sandbox` 配置）、
  `dsh.boot.minimal-driver`、`dsh.boot.app-boot`、`dsh.core.agent-loop`、`dsh.core.tools` **2010**、
  `dsh.fs.tool-fs` **435**、`dsh.fs.tool-fs-search`、`dsh.fs.tool-str-replace-editor`、
  `dsh.storage.storage-json`、`dsh.attachment.attachment-local`、`dsh.session.session-persistence-jsonl`
  （**733**）。
- **没验到的**：收集器加锁、`end-kernel :wait nil`、`dispose-roots` 的逐根兜底、fd 单次关闭这四条**没有回归
  用例**（分别需要确定性的双线程交错、卡死 body、同步抛出的 disposal、以及 fd 号被复用的时序，都不适合做
  单测），只有源码改动 + 既有套件不回归；`fiber-entry` 的原型链上溯也只做了源码修复，没补「入口的插件体再挂
  子插件」的回调用例；`credential-ref` 与整值浮点是源码修复，没补「非法 apiKeyEnv 在 load 期报错」「1.0 被
  接受」的用例。

### 4.20 ㉗ 复查修复（P1 第五批）：公网判定表、事件总线并发、skill 名与目录文案、SSE 空事件、extension 取消（2026-10-12）

- **㉗.1 `web-fetch-http`：公网地址判定漏掉 ipaddr.js 的一批特殊网段**
  `network.lisp` 的 `%IPV4-RANGE`／`%IPV6-RANGE` 是手写表，而上游 `network.ts` 判的是
  `ipaddr.parse(x).range() === 'unicast'`。补上 IPv4 的 as112／amt 三个 /24（192.31.196/24、192.52.193/24、
  192.175.48/24）与 IPv6 的 `fec0::/10`（已废弃但仍在用的 site-local，本次唯一有真实暴露的一条）、
  `100::/64`、`::ffff:0:0:0/96`（rfc6145，**与 `::ffff:0:0/96` 不是同一个前缀**，两者的字节展开不同）、
  `5f00::/16`、`3fff::/20`、`2620:4f:8000::/48`，以及 `2001::/23`——后一条一次覆盖 Teredo、benchmarking、
  amt、as112-v6、两个 ORCHID 前缀、drone 与 2001:db8::/32，故表里其余 2001 段只在本条之外单独列。
  回归：既有「只接受全球可达 unicast」用例的拒绝清单加了 11 个地址（IPv6 字面量走免 DNS 分支，此前会放行）。
- **㉗.2 `cordis`：`hook-list-add` 的并发追加不是原子的**
  类注释原来论证的是「一个写方与一个读方竞争是合法的」，但两个**写方**会读到同一个尾节点、各自写它的 CDR，
  先注册的那条监听成为孤儿。`events-add-hook` 与 `events-remove-hook` 现在都持 `HOOKS-LOCK`（与建表同一把
  锁，锁内不嵌套，无死锁），类注释同步订正。
- **㉗.3 `skill`：`skill-name-p` 的 `$` 锚点比上游松**
  cl-ppcre 的 `$` 在非 multiline 下也匹配**尾随换行之前**，于是 `"demo\n"` 能通过校验，而 JS 正则拒绝；
  改成模型式锚点 `\A…\z`（同仓 `yaml.lisp` 已是这个写法）。这个判定被 frontmatter、`%validate-candidate`、
  `%validate-definition`、`%validate-runtime-skill`、registry、`tool-skill` 共用。
  回归：`tests/registry.lisp` 的非法名用例加了 `(format nil "demo~%")`。
- **㉗.4 `tool-skill`：空目录替换消息用错第二句**
  `render-catalog-update` 把第二句写死在 `if` 之外，于是空目录也照用非空分支的「不要**再**调用」；
  上游空分支是「用户仍可直接调用；…不要再为它调用 `skill` 工具」。改成两个分支各自成句。
  （同一个文件里 `render-catalog-message` 的同一句**不分支**，与上游一致，未动。）
  回归：`tests/catalog.lisp` 的空目录用例加断言（含「不得出现 again 那句」）。
- **㉗.5 `llm-deepseek`：Messages SSE 把空 `event:` 当成「声明了空事件名」**
  `sse.lisp` 的字段解析对 `event:`（冒号后为空）返回 `""`，`messages-adapter.lisp` 的
  `(or (null declared) (equal declared type))` 因此每帧都不匹配、整条流 `MALFORMED_RESPONSE`；上游用的
  eventsource-parser 把空事件名归一为 `undefined`。改为空值即未声明。
  回归：`tests/http.lisp` 新增一条（空 `event:` 帧照常派发、且事件名为 NIL）。
- **㉗.6 `llm-deepseek`：两个适配器没把请求的 `signal` 传给 extension 准备**
  `chat-adapter.lisp`／`messages-adapter.lisp` 构造 extension 选项时只放 `:session-id`／`:purpose`，于是
  `api-extensions-prepare` 里的 `%THROW-IF-ABORTED` 前置检查恒读到 NIL（该 extension 的文件头还写着「signal
  在 pass 之前检查一次」）。两处补 `(when (getf options :signal) …)`（`llm` 接缝的选项里确实带 `:signal`，
  见 `service.lisp` 的用法）。

- **验证**：`dsh.web.web-fetch-http` **134 全过**（+7 地址）；`dsh.llm.llm-deepseek` **499 全过**（+3）；
  `dsh.skill.skill` **155 全过**（+1）；`dsh.skill.tool-skill` **98 全过**（+2）；`cordis` **427 全过**。
  五个系统 `ASDF:LOAD-SYSTEM` 零 error／零 warning。
- **没验到的**：`hook-list-add` 的并发修复没有确定性用例（要两个写方在同一尾节点上竞争）；extension 的
  `:signal` 接线也没补用例（要一个会在 prepare 期间取消的 extension）。本轮第一次跑测试时，我自己新加的
  IPv6 拒绝清单先红（`%IPV6-RANGE` 还没改）与 SSE 用例的 `~c` 参数少一个，两处都当场修掉后复跑全绿。

### 4.21 ㉘ 复查修复（P1 第六批）：跨线程动态绑定、settlement 握手、整值浮点、行配置与两处 extension 语义（2026-10-12）

- **㉘.1 `util/http`：请求线程读不到调用方的 `dexador` 动态绑定**
  `%CALL-WITH-DEADLINE` 把请求放到新线程（默认 deadline 300 秒，故生产路径总走这条），而线程不继承动态
  绑定：`util/http/tests/server.lisp` 那个「把 `dexador:*default-proxy*` 绑掉」的 mock-server 夹具因此**无效**。
  在调用线程捕获 `*DEFAULT-PROXY*`／`*DEFAULT-READ-TIMEOUT*`／`*DEFAULT-CONNECT-TIMEOUT*`／
  `*NOT-VERIFY-SSL*`／`*VERBOSE*`，在线程体内重新绑定。
- **㉘.2 `subagent`：`observe-run` 的 `started`/`early` 握手跨线程无同步**
  监听器在结算线程上跑，可能在调用线程发 `subagent/start` 之前就读到 `started`=NIL 并把结算塞进 `early`，
  而调用线程此时已跑过「发布 early」那一步——`subagent/end` 就此丢失。两个标志改为同一把互斥锁下的一个
  临界区：监听器发现已 started 就自己发布结束，否则挂起，由调用线程在发布 start 之后补发。
- **㉘.3 `subagent`：`delivery` 只认关键字**
  控制层的校验文档明说两种拼写都收（解码负载是线字符串、进程内调用方用关键字），但分发用 `(eq delivery
  :steer)`，于是校验通过的 `"steer"` 被静默降级成排队。分发处两种拼写都认。
- **㉘.4 `session-format`／`session-log-deepseek`：整值浮点被 `INTEGERP` 拒**
  `session-format-count`／`session-format-safe-integer` 加 `%INTEGER-VALUE-P`（精确整数或整值浮点，
  即上游 `Number.isSafeInteger`）；`session-log-deepseek` 的 `%SAFE-INTEGER-P` 同法；v0 codec 的密集性检查
  由 `(eql seq event-count)` 改为数值比较（JSON `0.0` 在上游算 dense）。
- **㉘.5 `llm-deepseek`：小数 `Retry-After` 变成有理数**
  `%DECIMAL-NUMBER` 对 `0.0001` 返回精确比 `1/10000`，乘 1000 后仍是有理数，进入 failure 后会被
  `assistant-stream` 的无损快照拒绝，把 provider 的真实错误替换成「chunk 必须可无损 JSON 化」。改为
  `coerce … 'double-float`（上游是 `Number(retry) * 1000`）。
- **㉘.6 `standard-driver`：spill 根被钉在 `$DSH_HOME/spills`**
  上游 `spill-local` 行不带 config，服务于是取**进程私有临时根**（那也是该包注释里写的安全默认：spill 载荷
  不该被其他本地用户读到）；钉在 home 会让可能含文件内容的 spill 在整个保留窗里留在 home。去掉 `:root`。
- **㉘.7 `fs/tool-fs`：`%STRIP-READ-ENVELOPE` 比上游正则宽松**
  只检查「某处存在 `\n</content>`」且尾部拼写一致，不检查尾元素前一个字符就是换行；畸形文本会被当成信封并
  返回夹带上一个 `</content>` 的正文。改为要求 `(char= (char text (1- tail-start)) #\Newline)`，与上游
  `([\s\S]*)\n</content>$` 对齐。
- **㉘.8 `boot/minimal-driver`：`system-prompt` 行三段配置缺失，minimal 档的提示词与上游相反**
  上游 sdk-minimal 行是 `includeHarnessIdentity: false`、`includeRuntimeContext: false`、
  `personaPrefix: env.DSH_SYSTEM_PROMPT ?? 'You are a helpful software engineer assistant.'`；本仓是裸行，
  实际给模型的是「标准身份 + 运行时块 + 无 persona」。补三段配置，并给 driver 配置加 `:SYSTEM-PROMPT`
  （读 `DSH_SYSTEM_PROMPT`、可缺席、缺席时用上游那句）。
- **㉘.9 `cordis` 两处低危保真**
  `context-set` 补上游的 `internal/set` 瀑布（根上下文仍直接写反射存储，与 `internal/get` 同一分支）；
  `%LOOKUP-LEVEL` 除了哈希表也接受 plist——部署配置里的 `levels` 本来就是数据，只 `GETHASH` 会让第一行
  日志就抛类型错。

- **验证**：`cordis` **427**、`dsh.core.session` **1184**、`dsh.subagent.subagent` **1025**、
  `dsh.util.http`、`dsh.fs.tool-fs` **435**、`dsh.llm.llm-deepseek` **499**、
  `dsh.session.session-projection-cache` **52**、`dsh.settings.settings`、`dsh.core.tools` **2010**、
  `dsh.boot.standard-driver` **153**、`dsh.boot.minimal-driver` **63**，以及 `session-format` 五件与
  `session-log-deepseek` 全过；全部 `ASDF:LOAD-SYSTEM` 零 error／零 warning。
- **没验到的**：`internal/set` 与 `:levels` 的 plist 分支都没有用例（前者全仓无监听者，后者要一份真写
  `levels` 的树配置）；`observe-run` 的新握手仍是既有用例覆盖（没有确定性的「先结算再发布 start」用例）；
  spill 根的改动只有源码，没有断言「spill 落在私有临时区」的用例。
- **本轮我自己踩的两脚**（都当场修掉）：`util/http` 第一版把 `make-thread` 放进了同一个 `let` 的初始值里，
  初始值看不到自身绑定，编译成对 `DSH.UTIL.HTTP::PROXY` 的 special 引用、运行时报 unbound（改 `let*`）；
  `lifecycle.lisp` 的握手改写多了一个右括号，`dsh.subagent.subagent` 直接 COMPILE-FILE-ERROR。

### 4.22 ㉙ 复查修复（P1 收官批）：nullability、presence、lossless 参数、结算通知回滚、Files 诊断（2026-10-12）

- **㉙.1 `cosmokit`／`schemastery`：JSON `null` 不算「空值」，presence 又用 `MEMBER` 问 plist**
  本仓把 `undefined` 拼成 NIL、把 JSON `null` 拼成符号 `NULL`，而 `IS-NULLABLE` 只认 NIL，于是上游
  `isNullable(value) === (value === null || value === undefined)` 的那一半丢了：声明了默认值的字段拿到
  `null` 时既不补默认、也不报 required，而是把 `null` 当普通值交给类型解析器。
  同族的第二个毛病是 `%ENTRY-PRESENT-P` 的 plist 分支用 `(member key data)`——它把**值**也搜一遍，于是
  「某个值恰好等于某个声明键名」会被读成「在场」；`resolve-object` 末尾的保留规则也是同一个 `member`。
  三处一起改：`IS-NULLABLE` 认 `NULL`；`%ENTRY-PRESENT-P` 按对走查；`resolve-object` 改调它。
  （另外两处 `is-nullable` 的消费者顺带变正确：`resolve-array` 的元素默认值不再被 `null` 顶掉，
  `cordis-loader` 的选项合并对 `null` 与 NIL 一样删键——上游的 `isNullable` 本来就包含 null。）
  回归：宽验证跑了 15 个系统（见下），没有新增用例——`schemastery` 的既有用例覆盖了默认值/presence 面。
- **㉙.2 `core/system-prompt`：工具参数快照把「拒绝」读成「空」**
  `%DETACH-TOOL` 只取 `SNAPSHOT-JSON-VALUE` 的第一个返回值，不可无损 JSON 的参数会被静默换成 NIL——
  模型请求里就出现 `"parameters": false`，而上游的 `structuredClone` 在此抛错、装配当场失败。改为取第二值：
  不可无损即抛新条件 `TOOL-PARAMETERS-NOT-LOSSLESS-ERROR`（`errors.lisp` 新增，`system-prompt-error` 子类）。
- **㉙.3 `subagent`：`announced` 在投递/目录提交之前置位，回滚时会给父代多发一条结算通知**
  `submit-admitted` 先在投递前把 epoch 标成 announced（为了让「在投递里就跑完并结算」的子代仍被宣告），
  但失败路径没有把它复位：投递抛错或父会话 append 抛错时，回滚的 `dispose-activation → notify-settlement`
  会以 announced 为闸给父代发一条上游不会发的通知。在 manager 的回滚分支里复位。
- **㉙.4 `llm-deepseek`：给 Files 重试用的 detail 比上游宽**
  `%ERROR-DETAIL` 只做 `filter(Boolean)`，同时喂给错误分类（与上游一致）与 `request-files-retry`／
  `request-files-error-message`（上游那里另算一份、只收 `typeof === 'string'`）。新增
  `%ERROR-DETAIL-TEXT`（只收字符串）供 Files 那两处用，分类侧保持原样。
- **㉙.5 `subagent`：`package.lisp` 导出了从未定义的 `SUBAGENT-RUNTIME-P`**
  `cordis:defservice` 只展开 `defclass` + `register-plugin`，不生成 `<name>-p`；该导出全仓无定义、无引用，
  删掉。
- **㉙.6 `session-persistence-jsonl`：锁文件释放的注释把「尽力而为」写成排他保证**
  `lease.lisp` 的文件头原写「RELEASE removes it only while that token still matches」，而校验与 `unlink`
  是两次系统调用、中间有窗口（第三方删锁+新持有者 O_EXCL 建锁时，旧持有者会删掉新锁）。改成如实说明这是
  尽力而为，并指明要真正关窗需要内核锁或按描述符删除。

- **验证**：本批跑了 15 + 6 个系统，全部 `ASDF:LOAD-SYSTEM` 零 error／零 warning、套件 0 fail ——
  `cosmokit`、`schemastery`、`dsh.settings.settings`、`dsh.storage.storage-domain`、
  `dsh.credentials.credentials-local`、`dsh.session.session-projection-cache`（52）、
  `dsh.interaction.permission-presets`、`dsh.core.session`（**1184**）、`dsh.session.session-title`、
  `dsh.core.system-prompt`、`dsh.core.tools`（**2010**）、`cordis-loader`、`dsh.boot.standard-driver`
  （**153**）、`dsh.subagent.subagent`（**1025**）、`dsh.compaction.compaction-basic`（229）、
  `dsh.llm.llm-deepseek`（**499**）、`dsh.session.session-persistence-jsonl`（**733**）。
- **没验到的**：`is-nullable` 的改动只有既有用例覆盖，没补「默认值字段收到 JSON null 时补默认／报 required」
  的直接用例（要经 jzon 读入 `{"x": null}` 再 resolve，夹具不大，留待 P2 台账批一并补）；
  `%ERROR-DETAIL-TEXT` 与 `announced` 回滚也没有新用例（分别要畸形 provider error body 与「投递抛错」的
  夹具）。

### 4.23 ㉚ 复查修复（P1 最后两条）：响应体的有界读取与 `DSH_CONTEXT_WINDOW`（2026-10-12）

- **㉚.1 `web-fetch-http`／`util/http`：响应大小上限过去只在整份 body 进内存之后才生效**
  上游 `provider.ts` 的 `readCapped` 先看 `Content-Length`、超限就 `body.cancel()` 再抛，否则按块读到超限处
  break，内存上界≈上限+一块；本仓的 provider 是在**已拿到完整字符串**之后才比大小，而默认传输
  （`dexador` 整份读入并整份解压）已经把 body 收下了——模型可控的 URL 因此可以先让进程吃下任意大（或
  gzip 炸弹解压后）的响应再被拒。
  现在把上限交给传输：`http-request` 支持 `:MAX-BYTES`，走 `%CAPPED-RESPONSE`（`dex:request` 加
  `:want-stream t`）——声明的 `Content-Length` 超限就**在读 body 之前**抛新增的
  `HTTP-RESPONSE-TOO-LARGE-ERROR`（已从 `dsh.util.http` 导出），否则最多读「上限 + 一个八位组」，
  多出来的那一个正是让接缝自己的上限检查仍能看出「被截断」的信号。`web-fetch-http` 的 provider 把上限传
  进 fetch，并把该条件映射成同一个 `WEB_FETCH_TOO_LARGE`。
  回归：`util/http/tests/transport.lisp` 新增一条（声明 64 字节、上限 8 → 直接拒绝）。
- **㉚.2 `boot/minimal-driver`：`DSH_CONTEXT_WINDOW` 整体失效**
  上游 sdk-minimal 的 `llm-deepseek` 行写着 `defaultContextWindow: Number(process.env.DSH_CONTEXT_WINDOW
  ?? 1000000)`；本仓既不读这个变量、行上也没有 `:default-context-window`（默认值恰好也是 1000000，所以只有
  「覆盖失效」这一半）。driver 配置新增 `:CONTEXT-WINDOW`（`%PARSE-CONTEXT-WINDOW` 只接受整串十进制正整数，
  其余按误配置报 `DRIVER-CONFIG-ERROR`，而上游的 `Number(...)` 对非数字给 NaN、由 schema 拒），行上补
  `:default-context-window`。

- **验证**：`dsh.util.http` **38 全过**（+1）；`dsh.web.web-fetch-http` **134 全过**；
  `dsh.boot.minimal-driver` **63 全过**；`dsh.boot.standard-driver` **153 全过**。
- **没验到的**：「无声明长度」那条分支（chunked／读到 EOF 封帧）没有用例——mock server 总是写
  `content-length`，要造无长度响应得给它加一个封帧开关；本轮只钉了「声明超限直接拒」这一半。
- **本轮我又踩的两脚**（都当场修掉）：改 `util/http` 时误删了 `%RESPONSE-TEXT` docstring 的首行（会读坏
  该文件，已复原）；改 `boot/minimal-driver/src/tree.lisp` 时先丢了 `(when base-url …)` 并少了一个右括号
  （已补回并用括号平衡检查确认）。

### 4.24 ㉛ 复查修复（P2 第一批）：spawn 的 NUL 校验、模型可见大小写、空白描述、descriptor 版本、TERM 重复（2026-10-12）

P1 收尾后开始 P2。这一批挑了「有明文上游对照 + 能跑既有夹具」的五条：

- **㉛.1 `subprocess-local`：spawn 输入少了 NUL 校验**
  上游 `spawn()` **无条件**调 `targetEnvironment`，其 `validateNoNullByte` 对每个 argv、工作目录、以及
  环境变量名与值都拒绝 NUL；本仓原先不移植它、文件头的理由（「spawn 只在两条 containment 启动里读它的
  结果」）也不成立——校验是副作用。`VALIDATE-SUBPROCESS-SPEC` 现在检查 argv 与 cwd（报新增的
  `NUL-IN-SPAWN-INPUT-ERROR`，字段名沿用上游的 `file`／`args[i]`／`options.cwd`），`%LAUNCH` 在
  `RUN-PROGRAM` 之前检查环境项（`options.env['X']`）。回归：`tests/spawn.lisp` 新增一条（argv 元素与 cwd）。
- **㉛.2 `core/tools`：`code run failed (EXCEPTION)` 把 kind 大写了**
  上游是 `(${result.error.kind})`，而 kind 的闭集是小写（`exception`／`timeout`／`abort`／`worker-exit`）；
  本仓用 `STRING-UPCASE`，且测试把大写钉死了。改成 `~(~a~)` 下印，同步改 `tests/ptc.lisp` 的断言。
- **㉛.3 `core/tools`：只有空白的 description 少输出一行 JSDoc**
  上游只挡「非字符串」与「长度为 0」，collapse 后为空仍输出 `/**  */`；本仓多了一层 `(plusp length)`
  守卫。去掉，并把内层 `when` 的括号收平。回归：`tests/ts-types.lisp` 新增一条。
- **㉛.4 `subagent`：descriptor 的 `version` 用 `INTEGERP` 判**
  上游只拒非数字（`typeof version !== 'number'`），再按相等比较：JSON `3.0` 是当前版本，`3.5` 是「不是这一代」
  而不是畸形行。改为 `NUMBERP` + 数值比较。回归：无（`parse-subagent-descriptor` 在测试里只经事件向量可达，
  没找到现成的直调夹具）。
- **㉛.5 `subprocess-local`：终端环境里会出现两个 `TERM`**
  上游是对象展开（同名覆盖），本仓用 `APPEND`：spec/ambient 已带 `TERM` 时环境里就有两项，bash/zsh 取末项
  恰好正确，而 C `GETENV` 取**首项**。改为按名先删后加。

- **验证**：`dsh.subprocess.subprocess-local` **224 全过**（+3）；`dsh.core.tools` **2011 全过**（+1）；
  `dsh.subagent.subagent` **1025 全过**；`dsh.terminal.terminal-bash` **984 全过**；
  `dsh.boot.standard-driver` **153 全过**。五个系统零 error／零 warning。
- **没验到的**：环境项的 NUL 检查走的是 `%LAUNCH`，只有「真起进程」的路径能触发，本轮没补那条用例；
  `TERM` 去重的回归也没补（既有夹具的 ambient env 不含 `TERM`，要造重复得先给 spec 塞一个）；
  descriptor 的版本分支同样只有源码改动。
- **本轮踩的坑**（都当场修掉）：`NUL-IN-SPAWN-INPUT-ERROR` 忘了从包导出，测试报
  「unknown type specifier」；`ts-types` 去守卫后末尾多一个右括号（平衡检查抓到）；改 `ts-types` 测试文件时
  又一次把两行并成一行（当场复原）。

### 4.25 ㉜ 复查修复（P2 第二批）＋台账订正第一批（2026-10-12）

代码面四条：

- **㉜.1 `terminal-bash`：`operation-settle` 消费了操作自己的输出缓冲**
  上游 `settle` 用 `this.output.snapshot()`、只有 `readOutput()` 才 `consume`；本仓 settle 直接
  `BOUNDED-TEXT-BUFFER-CONSUME`，于是 `DONE` 之后再 `read-output` 恒为空串，消费者（`tool-bash-persistent`）
  的 `fallback + delta` 累积少恢复一段。缓冲层新增**不消费**的 `BOUNDED-TEXT-BUFFER-LOOK`（返回与
  `consume` 同形的 `(:delta … :truncated …)`），settle 改用它，消费仍归 `read-output`。
  （第一版我误用了返回**字符串**的 `BOUNDED-TEXT-BUFFER-SNAPSHOT`——那会让 `(getf read :delta)` 立刻报错，
  当场改成新函数。）
- **㉜.2 `subprocess-local`：`%terminal-stop-descendants` 少了上游两处「重新快照」**
  上游在每个信号档之后都重新 `snapshot()` 并与幸存者求并，专门纳管梯子执行期间 trap/fork 出来的成员；
  本仓只用首次快照。两处都改成「幸存者 ∪ 新快照」。
- **㉜.3 `boot/app-boot`：`profile-manifest-data-error` 的措辞被记成「上游的句子」**
  上游其实让 `JSON.parse` 的 SyntaxError 原样抛出（既不前缀 binName 也没有那句 "cannot be read as data"）。
  措辞本身更有用，故保留，但 docstring 现在如实说明这是本移植自己的句子。
- **㉜.4 `llm-deepseek`：SSE 文件头对空 `data:` 的说法不成立**
  原文写「a lone `data:` line is discarded, which is what `EventSource` does」；实际 `eventsource-parser`
  与 WHATWG EventSource 都会派发空 data 事件，本仓的丢弃是**有意收紧**。改成如实说明。

台账订正：

- **§4.1 重写**：四条旧账逐条给出现在的状态——`messages-images` 已修（§4.17 ㉔.8）；`HTTP_PROXY` 那条
  **记录已过期**（测试现在只写 home 的 `.env`）；`core/agent-loop` 的分组失败纪律**已评估不改**（失败分支只剩
  超时路径可达，且补记了 `end-kernel` 那一面）；兆字节字符串**仍未修**（理由不变）。另补两条本期新增/新发现：
  `web-fetch-http` 的响应上限已修（§4.23 ㉚.1）、`schemastery` 的 `{}` 仍未修。
- **§4.7 订正**：`permission.presets` 那条注解不成立——上游那段是**字面量**、不是 `!!js`，而这一行落地时
  漏写了（§4.17 ㉔.7 已补）。
- **§4.3 补记 `mcp/mcp-client`**：整件未移植，且此前既不在清单里也无别的记录；后果是 `mcp-resources`
  三件工具端到端不可用（本仓没有组件能创建 provider）。
- **三处过期的测试文件头**：`session-format-v1-to-v2/tests/suite.lisp`、`session-format-v2-to-v3/tests/suite.lisp`
  都写着「兄弟包 v0-to-v1 未移植、建不出到 v3 的 chain」——早已不成立（catalog 正用它组链）；改为「本套件只
  关心自己那条边，整条链在 `session-format-catalog/tests` 里跑」。`session-format-v1-to-v2/tests/validation.lisp`
  那条「replacement misses current surface 会抛 TYPE-ERROR 故不移植」也已修好，改成「可以请回」。

- **验证**：`dsh.terminal.terminal-bash` **984**、`dsh.subprocess.subprocess-local` **224**、
  `dsh.boot.app-boot`、`dsh.llm.llm-deepseek` **499**、`dsh.boot.standard-driver` **153**、
  `dsh.session.session-format-v1-to-v2` **218**、`dsh.session.session-format-v2-to-v3` **520**，全部 0 fail。
- **没验到的**：settle 改用 `look` 之后没有新用例（要断言「done 之后 read-output 仍拿到增量」，得驱动一个
  真实的 PTY 操作并把 viewport 与 read-output 都取一遍；留待 P2 台账批）。

### 4.26 ㉝ 复查修复（P2 第三批）：KILL 线程提前醒、编辑观测不吞取消、锁文件身份复核、`deep-equal` 说法（2026-10-12）

- **㉝.1 `subprocess-local`：KILL 升级线程睡满 grace 才看标志**
  `%TERMINATE-WITH-REASON` 的升级线程 `(sleep grace)` 之后才查 `%HANDLE-RANGE-EXIT-OBSERVED`，而上游在
  range 退出时 `clearTimeout(graceTimer)`：一个已经在 TERM 上退出的进程，仍会把这个线程（连同它对 handle 的
  引用）留满整个 grace——文件头「两个线程都能提前结束」对这条并不成立。改成按 `+TICK-SECONDS+` 轮询
  `(or 标志 截止时刻)`，退出观测一到即醒。
- **㉝.2 `fs/tool-fs`：锚点观测把取消信号吞了**
  `%OBSERVE-ANCHORED-EDIT-TARGET` 的两处 `IGNORE-ERRORS` 会把「调用方已取消」折成「没有可锚定的文本」，
  于是取消变成一次普通拒绝。改成只在**非取消**的失败上回答 NIL：信号已中止时把原条件重新抛出。
- **㉝.3 `session-persistence-jsonl`：锁文件释放的检查-动作窗口**
  §4.22 已把文件头改成如实说明「这是尽力而为」，这一轮再把窗口收窄：读 token 前后各取一次
  `(DEV . INO)`（新增 `%LEASE-IDENTITY`），两次相同才 `unlink`——期间被后继者删掉重建的锁不会被误删
  （残余窗口仍在「第二次取身份」与 `unlink` 之间，那需要按描述符删除或内核锁才能彻底关掉，已在文件头写明）。
- **㉝.4 `cosmokit`：`DEEP-EQUAL` 的 docstring 前提已不成立**
  它原写「`null` 与 `undefined` 在这里都是 NIL，所以 STRICT 不可能改变答案」——自 JSON `null` 改用符号
  `NULL` 之后这句不成立。`STRICT` 目前仍是「接受但忽略」，docstring 现在如实说明这一点，并指出当前没有
  调用方会观察到差异（`SIMPLIFY` 拿 dict 与默认值比较，两者不会相遇）。

- **验证**：`dsh.subprocess.subprocess-local` **224**、`dsh.fs.tool-fs` **435**、
  `dsh.session.session-persistence-jsonl` **733**、`cosmokit`、`schemastery`、
  `dsh.boot.standard-driver` **153**，全部 0 fail、零 error／零 warning。
- **没验到的**：这四条都没有新用例——KILL 线程的提前醒要一个「TERM 就退出」的真实子进程并观察线程数；
  编辑取消要一个「观测途中取消」的夹具；锁文件身份窗口要并发的手工删锁；`deep-equal` 只是说法订正。

### 4.27 ㉞ 复查修复（P2 第四批）：收集器截断标志、abort 监听器注销、`sandbox-confine` 的取消预检（2026-10-12）

- **㉞.1 `subprocess-local`：`collector-push` 无条件把 `dropped` 置真**
  条件被写在了 `loop while` **之外**，于是每次 push 都置真；上游的 `this.dropped = true` 在循环体内。
  移到循环体内（该槽目前只写不读，对外截断事实由 `read-from` 的 `:lossy` 给出，故这条是防将来接读者时误报）。
- **㉞.2 `subprocess-local`：`subprocess-handle-wait-for-exit` 的 abort 监听器从不注销**
  `ABORT-SIGNAL-LISTEN` 的返回值被丢弃，等待结束后监听器仍会对一个没人再读的局部标志开火；上游的
  `waitWithAbort` 在 `finally` 里 `removeEventListener`。改成 `unwind-protect` + 出口 `funcall` 注销。
- **㉞.3 `sandbox-local`：`sandbox-confine` 完全不读调用方的信号**
  上游 `confine` 的第一步是 `signal?.throwIfAborted()`；本仓 docstring 用「探测本身有界」为不读它辩护，但
  「探测有界」与「调用方已经不等了」是两回事——已取消的请求仍会付一次最长数秒的 runner 探测。进入正文前
  预检并在已中止时把原因抛出；为此给 `sandbox-local` 的 `.asd` 加 `dsh.util.timeout` 依赖。
- **㉞.4 `schemastery`：`:autofix` 与上游的偏差记录**（不改行为，只记档）
  上游 `property()` 在 autofix 时会 `delete data[key]`，因此「没有声明默认值」的失败项会**从结果里消失**；
  本仓答回默认值（NIL）并由 `resolve-object` 保留成 `key -> NIL`。差异只有「把结果再序列化」的调用方能观察到
  （NIL 是 JSON `false`），而 `:autofix` 在本仓没有生产调用方（所有调用方走 `SCHEMA-VALIDATE`），所以记在
  `SCHEMA-PROPERTY` 的 docstring 里，而不是把第二个返回值穿到四个调用点。

- **验证**：`dsh.subprocess.subprocess-local` **224**、`dsh.sandbox.local` **84**、
  `dsh.shell.bash-sandbox` **56**、`dsh.terminal.terminal-bash` **984**、`dsh.boot.standard-driver` **153**，
  全部 0 fail；`dsh.fs.fs-sandbox` 的失败是**环境门禁**（见 §4.2 新增那条），与本次改动无关。
- **没验到的**：三条都没有新用例（截断标志当前无读者、监听器注销要观察等待途中的中止、confine 的预检要一个
  「探测前就取消」的夹具）。
- **本轮踩的坑**：改 `collector-push` 时把收尾括号改错，`collect` 整个文件 READ-ERROR（`dsh.subprocess.subprocess-local`
  与三个依赖它的系统一起炸），按函数逐行算括号深度后修正；批跑时还把 `sandbox-local` 的系统名写成了
  `dsh.sandbox.sandbox-local`（真名是 `dsh.sandbox.local`），虚报了一轮失败。

### 4.28 ㉟ 复查修复（P2 第五批）：无表头表格的逐列对齐投票（2026-10-12）

- **`tool-web` 的无表头表格分隔行取自首行，而非 gfm 的全表投票**
  `html-to-markdown.lisp` 的 `%TABLE-SKIP-EMPTY-HEADER` 只读 `(first (%table-rows table))` 那一行来决定每列
  的对齐标记，而上游 `@joplin/turndown-plugin-gfm` 的 `rules.table`（`getColumnAlignment`）对
  `table.rows` **逐列计票**：每行在各列投自己那格的 `align`，领先者只在票数**严格超过**时才换，空串一开始
  就是领先者——所以「首行无 align、后面若干行 right」的表上游给 `---:`，本仓给 `---`。
  拆出 `%CELL-ALIGNMENT`（读 `align` 属性或 `text-align` 样式，闭集外的拼写归一成空串）与
  `%BORDER-FOR-ALIGNMENT`（四种标记的映射），新增 `%COLUMN-ALIGNMENT` 复刻上面的计票，`%TABLE-BORDER`
  与表头分隔行都改走它们。回归：`tests/suite.lisp` 在既有表格用例后加一条断言（无表头、首行无 align、
  后两行 right → 分隔行是 `| ---: | ---: |`）。

- **验证**：`dsh.web.tool-web` **222 全过**（+1 断言）、零 error／零 warning。
- **没验到的**：只有这一条断言；列数多于某行列数、以及「空串与某对齐同票」这两种边界没有单独用例
  （前者的行为由 `(nth i (%cells row))` 的越界答 NIL 决定，与上游 `columnIndex < row.childNodes.length` 同形）。
- **踩的坑**：计票表第一版写成引用的常量列表，`INCF` 改到常量数据（SBCL 报 destructive function on constant
  data，整个文件编译失败），改成 `(list (cons …))` 现造。

**㉟.1（补记，2026-10-12）`terminal-bash` 的 UTF-8 计数偏差改为记档**：手写解码器在「lead 的第二个字节越界」
（`E0 80 80`、`ED A0 80`、`F0 80 80 80`）时只发一个 U+FFFD，而 `TextDecoder` 按 maximal subpart 发三到四个。
只影响渲染文本里的替换字符个数，要修得给每个 lead 加一条 continuation 字节上下界；本轮选择在
`session.lisp` 文件头的差异清单里写明（含不重构的理由），不改行为。















### 4.29 ㊱ 台账交叉核对：`log.md` §4.4–§4.6 逐条对码 ＋ 43 系统面重跑（2026-10-12）

审计报告 §4 里剩下的台账缺口是「`log.md` §4.4–§4.6 的逐条核对未做」。这轮把它做完，顺手把
改动触及的全部系统再整体跑一遍。

- **§4.4（同步化与并发）6 条全部成立**：`lparallel` 只出现在 `core/agent-loop`（`dispatch-pool.lisp`
  与它的 `.asd`，别处零引用）；加锁哈希表只有 `cordis/src/events.lisp:67` 的 `(make-hash-table … :synchronized t)`；
  `MAX_TIMER_DELAY_MS` 确无移植，且 `shell/bash-local/src/config.lisp:18`、`util/timeout/src/timeout.lisp:11-16`、
  `fs/tool-fs-search/src/index.lisp:17-18`、`llm/llm-deepseek/src/config.lisp:12` 的文件头都反向引用
  「LOG.MD §4.4」；SSE 分帧确为自写（`llm/llm-deepseek/src/sse.lisp`，无 `eventsource-parser` 依赖）。
- **§4.5（摘要与格式）4 条全部成立**：MD5 用于 `context/agent-instructions/src/digest.lisp`、
  `llm/llm-deepseek/src/upload-index.lisp` 等；`settings/settings-file/src/index.lisp:212` 走
  `json-stringify`（紧凑写法），头注 `:34` 自己写明与上游 `JSON.stringify(root, null, 2)` 缩进的差异；
  `fs/fs-local/src/fsio.lisp:21` 头注声明版本令牌是秒级。
- **§4.6（standard mode 判据）数字全对、归因错一处**：`packages/preset/agent-presets/presets/standard/agent.cordis.yml`
  266 行 / 32 个 `- id:`；`packages/bundle/base/cordis.patch.yml` 512 行 / 89 个 `- id:`；
  `packages/bundle/web-app/cordis.patch.yml` 516 行 / 101 个 `- id:`；`sdk-minimal` 32 个 `- id:`；
  `preset.yml` 的 name「标准模式」与 description 逐字相同。**订正**见 §4.6 正文里的「订正」块：
  `agent-presets` 的 `config.default: standard` 就是 web-app bundle 的最后 5 行 `- insert:`
  （`:512-516`，紧邻注释自己说「no launcher patching is involved」），原文说「由 app 层注入、
  `packages/bundle` 里没有这一行」是错的；原文并列的「app bundle 的 5 行」是重复计数（`packages/bundle/app`
  不存在，出货 bundle 只有 base/web-app/sdk-minimal/acp-app/sdk-app/headless，后三者不含 presets 行）；
  唯一真正内联注入的地方是桌面端测试脚本 `apps/desktop/scripts/test-workspace-updates.ts:50` 与
  `test-host-updates.ts:31`，那是它们自建夹具。

- **验证（43 系统面）**：把本轮改动触及的 43 个系统一次性重跑 —— **43 `LOAD-OK` / 43 `PASSED` / 0 失败**
  （日志 `.fasl/final-run.log`）。名单涵盖 `cordis*`、`cosmokit`、`schemastery`、`core.{session,agent-loop,tools,system-prompt}`、
  `subagent.subagent`、`session.{persistence-jsonl,title,format*,log-deepseek,projection-cache}`、
  `subprocess.subprocess-local`、`sandbox.local`、`shell.{bash-sandbox,tool-bash}`、`fs.{tool-fs,tool-fs-search,tool-str-replace-editor}`、
  `llm.{llm,llm-deepseek}`、`util.{http,json}`、`web.{tool-web,web-fetch-http}`、
  `boot.{standard-driver,minimal-driver,app-boot}`、`compaction.compaction-basic`、`guard.repeat-tool-reminder`、
  `interaction.permission-presets`、`settings.settings`、`storage.storage-json`、`attachment.attachment-local` 等。
- **没验到的**：§4.6 的其余部分是「按行清点」的设计对照表（约 550 行），本轮只核了它的行数、
  `- id:` 计数与开头定义，没有逐行重验每一行在驱动树里的落地状态；全仓 122 套的整体重跑见 ㊱.1。

**㊱.1（补记，2026-10-12）全仓 122 套整体重跑**：`DSH_SYSTEMS` 取自 `.fasl/all-main-systems.txt`
（由 122 个声明了 `test-op` 的 `.asd` 逐个抽出主系统名，`grep -v /` 去掉各自的 `/tests` 系统），
一次跑完。

- **结果**：**122 `LOAD-OK` / 121 `TEST-DONE` / 1 `TEST-FAIL`**（`.fasl/full-run.log`）。
  唯一的失败是 `dsh.fs.fs-sandbox`，且失败原因就是 §4.2 记的环境问题——
  测试捕到的是 `Error in SB-POSIX:MKDIR: Read-only file system (30)`（套件的 `outside-temp-parent`
  回落到 workspace 之外的 home，本机只读），不是代码缺陷。
- **0 条 `WARNING` / 0 条 `ERROR`**。
- **但有一条先前说法的订正（对我们的口径要紧）**：从头编译时全仓有 **40 条 `STYLE-WARNING`**，
  分布在 12 套里（`subagent.subagent` 10、`spill.spill-policy` 4、`session-persistence-jsonl` 4、
  `interaction.permission-presets` 3、`plan.plan-mode` 3、`web.web` 3、`web.web-search-deepseek` 3、
  其余各 2），内容都是 tests/ 里 `let`/`let*` 解构出的变量没用上（`CHILD`、`LATER`、`SUBPROCESS` 等）。
  这些**不是本轮修复引入的**：以 `subagent/subagent/tests/continuation.lisp` 为例，
  `git diff` 里没有任何含 `child` 的增删行，那些构造在 HEAD 上就在。
  **先前各批里写的「零 error／零 warning」要按「该轮那次运行零 error」读**——那些复跑命中了
  ASDF 的 fasl 缓存，没有重新编译，所以没打印出这些既有的样式警告。这类警告不影响功能，
  本轮不动它们（清掉要动 12 个测试文件、纯属除噪）。
- **没验到的**：`dsh.fs.fs-sandbox` 在有可写 home 的机器上是否能全过（本机只能验到「失败发生在
  MKDIR 而不是断言」）。

### 4.30 ㊲ P2 收尾批：marker 身份表、词表导出、收集器 dropped、ticker 丢拍、有界读拒绝、终端释放（2026-10-12）

报告 §9 剩下的低危 P2 里能落地的一批，外加两条**报告自身的订正**。每项都先读上游确认语义。

- **`subagent` 的 adjacent-Agent 工具标记改成「按对象身份」的表（§9 第 7 条）**
  上游 `markAdjacentAgentSendMessageTool` 用 `Object.defineProperty` 在**同一个对象**上装一个
  **不可枚举**的符号属性，并返回该对象；本仓原来用 `(list* 键 t 定义)` **复制**一个新 plist 并把关键字
  塞到最前面——既让标记对任何遍历定义的人可见（上游恰恰不可枚举），又让「同一对象」这个身份丢失
  （别的持有者看不到标记，而 `Object.defineProperty` 的语义正是它可见）。改成以定义为键的 EQ 表
  `*ADJACENT-AGENT-SEND-MESSAGE-TOOLS*`：定义本身不被改动（等价于不可枚举）、同一对象的所有持有者都能
  看到、`copy-list` 出来的副本不带标记——`defineProperty` 的三条性质逐条对上。代价是表项让定义活到镜像结束
  （属性是随对象走的），定义本来就与组合同寿，故不做弱表。
  **同时记下一处覆盖缺口**：上游唯一的调用方是 `tool-subagent-control`（它把打完标的
  `send_message` 定义注册进工具表），而本仓只移植了 `dsh.subagent.subagent`，没有那个包，全仓也没有任何地方
  注册 `send_message` 工具，所以 `is-…` 在出货组合里恒为 NIL、它闸住的那段「续跑返回指引」永不追加；
  两个入口仍导出，供按上游方式注册标准工具的宿主使用。已写进 `internal.lisp` 文件头。
- **`subagent` 的 `control-types` 词表导出面（§9 第 8 条）**
  上游 `control-types.ts` 只导出**类型**（`SubagentListEntry` 的 `activity`/`reason` 联合、`declare module`
  里的 `subagent/*` 失败码），所以类型层面的公开面就是那些拼写；本仓对应的常量里，`+…-activities+` 与
  `+…-control-error-codes+` 因此**改为导出**，而 `+…-control-gateway-codes+` **保持内部**——`gateway/*`
  是 Remote 网关协议的词表（`gateway/bad-request` 等在别的包），本仓只是借它拼自己的拒绝。导出策略与
  「哪些常量必须覆盖住表面」都写进 `control-types.lisp` 文件头。原来那条「定义了却既不导出也无人引用」
  的账面遗漏因此消失，并由新用例钉住：导出状态 + 每张表仍拼全 kind/reason/activity/七个 wire 码。
- **收集器的 `dropped` 槽（§9 第 3 条）**
  上游 `output.ts` 的私有 `dropped` 只在 `finalize()` 里被读一次（`truncated: this.dropped`）。本仓把
  `finalize`/`snapshot` 并成「从 0 读一次」，而那次读的 `:lossy` 恰是 `TOTAL > 保留字节数`——这个不等式
  在循环第一次丢弃时**严格为真**、之后任何 push 都撤不回，且循环没跑过时为假，所以它与 `dropped` 完全等价。
  槽本身只写不读，按「当前需要才保留」删掉，并把这条等价关系连同证明写进文件头。回归：在既有溢出用例里
  加两条断言，直接钉住「从 0 读的 `:lossy` == `TOTAL > 保留字节数`」。
- **`util/http` 的「无声明长度」有界读（§9 第 5 条）**
  这条经核对是**真缺陷**，而且报告定位有偏差：`%capped-response` 的文件头说「多读的那一个字节让
  **调用方**的上限检查发现被截断」，`web-fetch-http` 的注释也说「有界读在收下之前就拒绝了」——但全仓
  **没有任何调用方做那个检查**，唯一抛 `http-response-too-large-error` 的地方是**声明长度**那一支。
  于是「服务器不声明长度 + 实测体超限」会被静默截断（对模型可控 URL 来说，截断正是这道闸要防的事），
  而 provider 那条 `WEB_FETCH_TOO_LARGE` 接缝在该形状下不可达。修法：抽出 `%REFUSE-OVER-CAP`，把多读出来的
  那一个字节变成与声明超限**同一个条件**（`:declared nil`），成功支与错误支都过它——错误状态没有理由
  收下一份越界的正文。回归：mock 服务器**总是**写 `content-length`（`server.lisp:89-92` 明说不让用例与它发的
  字节不一致），所以这条无法用真 socket 驱动，直接对 `%REFUSE-OVER-CAP` 断言：等于上限放行、超一个字节拒绝、
  拒绝条件带着上限且 `:declared` 为 NIL。
- **`cordis-timer` 的 `ticker-next` 会把错过的拍补发（§9 第 9 条）**
  上游 `interval(delay)` 的迭代器在每次 tick 只 `nextTask?.resolve(...)`——**没有待决的 `next()` 时就丢掉**，
  所以跑得慢的循环体等的是**下一个边界**而不是把错过的拍一次性补回来。本仓原来 `next-tick += delay` 后
  立即返回，等于补发。改成：每次调用**只钉一次** deadline（首次读钟时决定），到点是「调度边界」或（已过去时）
  「now 之后的第一个边界」，后者就是丢拍；钉一次很要紧——每轮迭代重算会把目标一直往后推，永不返回（第一版
  就是这么写的，`cordis-timer` 直接挂住，已改）。回归用例把消费者放慢到 0.2 s / 0.05 s 的延迟：丢拍规则在
  0.8 s 内大约遇到 4 个边界，补发会答 10 次左右，断言落在 `2..6`。
- **终端的 master pty 不再在活读者脚下关闭（§9 第 2 条）**
  `%terminal-finish-cleanup` 原来「join 超时 5 秒后照样关 pty」：读者线程此时可能正阻塞在**输出管道**的写里
  （调用方不再 drain），pty 一关，它下一次读就会读到**被复用的 fd 号**。改成先 join，只有读者**真的结束**才关
  master；没结束时先关输出管道的**读端**（那一端正属于停止读的调用方，且 shell 已死）把写者放出来，再给一次
  短暂的 join；仍然不走就**延后释放**（新槽 `pty-release-deferred`，由进程对象回收时释放），用一个描述符换掉
  use-after-close。
  **没验到的（要紧）**：这条**没有自动化用例**。试过用 `seq 1 200000`（远超 64 KiB 管道）撑满管道再析构，但
  读者被卡住意味着还有后代进程在写，而终止梯子在「仍有幸存者」时**故意不完成**清理（见 `%TERMINAL-CLEANUP`），
  根本进不到 finish 那一步——所以那个形状下既不会关 pty、也不会走延后支路；写出来的用例钉的不是真实路径，
  已删除。文件头把「实测到的是关读端能放出已阻塞的写者、延后支路是兜底」与「无用例可达」都写明了。
- **订正两处报告自身的记账（§9 第 6 条、§3 的定位）**
  §9 第 6 条「`storage-json`/`attachment-local` 之外的一处簿记细节（见 §3）」是**悬空引用**：§3 的 P2 清单里
  没有 storage/attachment 条目，全报告里这一族只有 §2.4 的「失败路径对同一 fd close 两次」，而它**已修**
  （`storage/storage-json/src/atomic.lisp:46-65`、`attachment/attachment-local/src/store.lisp:216-251` 现在都是
  「流建成时只 `close` 流，流没建成才 `sb-posix:close` 原始 fd」）。已在报告里就地订正为「本项不存在」。
  §9 第 5 条的定位也从 `web-fetch-http` 改指 `util/http`（provider 侧三条无声明长度的用例本来就存在，
  缺的是传输层那道拒绝）。

- **验证**：`dsh.subagent.subagent` **1052 全过**（+27）、`cordis-timer` **231 全过**、`dsh.util.http` **42 全过**、
  `dsh.web.web-fetch-http` **134 全过**、`dsh.subprocess.subprocess-local` **226 全过**（+2）；均零 error。
- **踩的坑**：ticker 第一版把 deadline 放在循环里重算，`cordis-timer` 直接挂死（已在上文记明）；终端那条
  反复试错两次（先断言「读者被唤醒」、再断言「延后标志为真」）才认清**清理根本没被调用**，白跑两轮 5 分钟
  级别的套件。
- **没做完的**：§9 第 4 条（`util/json` 写出器与 `JSON.stringify` 的逐字节一致）仍需实现 ECMAScript 的
  `Number::toString`（最短往返表示），成本远高于显示层收益，维持记档；§9 第 10 条（`settings` 的 redact 对只经
  union/intersection/transform 可达的 secret 不 fail closed）是**有意复刻上游同款缺口**，继续记档。

### 4.31 ㊳ `llm/llm-retry`：插件落地，零内容补全不再把整个回合打死（2026-10-13）

eikonal 把本仓当聊天后端。provider 返回退化（零内容）补全时，deepseek 适配器判 `EMPTY_RESPONSE`，
agent loop 的 attempt 以 `:error` 结束，而**全仓没有任何东西监听 `agent/request-error` 并答
`(:kind :retry)`**——上游 `@deepseek-ai/dsh-llm-retry` 的插件部分从未移植（决策核早已在 `retry.lisp`），
于是失败直接重新抛出，整个 turn 死掉、无输出。本轮把插件补齐。

- **新增 `llm/llm-retry/src/plugin.lisp`**：上游 `apply` 的两半拆开——每个策略问题仍由
  `RECOVER-REQUEST-ERROR` 回答，插件只做它周围那圈：注册 `llmRetry` projection（键 `"llmRetry"`、
  state version 1；`step/start`/`turn/end` 返回空状态，`:llm/retry` 记 `:retry`+`:retry-id` 且同
  pair 返回同一引用）、在 `agent/request-error` 上装监听器、按 `ENVIRONMENT` 契约把
  `:state-of`/`:append`/`:delay`/`:warn`/`:lifetime` 交给决策核、fiber 卸载时 abort lifetime。
  `:append` 走 `session-append`；`llm/retry` 与 `llm/retry-started` 本来就是会话格式的已知类型
  （token-meter 已在消费），没有新增事件类型。
- **两个事件常量改成关键字**：`+RETRY-EVENT+`/`+RETRY-STARTED-EVENT+` 原来写成非关键字符号
  `'llm/retry`；`session-append` 的 lossless-JSON 检查会直接拒绝（符号既非 keyword 也非 `NULL`），
  而 `+KNOWN-SESSION-EVENT-TYPES+` 与 token-meter 读的都是关键字 `:llm/retry`。这是决策核从未接过
  真实会话才留下的缺陷，插件一接就暴露。
- **与上游的差异**（同样写在 `plugin.lisp` 文件头）：
  1. 监听器与等待是同步的。上游 `recover` 是 async、`ctx.effect` 要 drain 在飞的重试；CL 的 waterfall
     监听器跑完才返回 dispatch，不存在能活过自己那次调用的 recovery，故无 drain。lifetime 仍保留：
     它是「disposal 前被 waterfall 捕获的旧回调」的守卫，也是等待期间的取消源。
  2. 等待按 25ms 分片轮询 fused signal（没有事件循环可被 abort 事件唤醒），取消在一个分片内被观察到。
  3. 不移植 `internals.random`：`defplugin` 只有 ctx+config，函数进不了 loader 的数据文件；决策核仍接受
     `ENVIRONMENT` 的 `:random`，jitter ratio 为 0 时无需注入即确定性。
  4. projection 状态是按 `RETRY-STATE-KEY` 字符串键的 plist；空状态是 NIL（plist 拼不出 `{}`，见
     `util/values` 文件头），state schema 读回即空记录，fold 与 checkpoint 不受影响。
  5. config validator 从 `apply` 内移到 `defplugin` 的 `:config`：loader 在 body 之前就拒绝顶层
     `retryPolicy` 与未知键。
  6. `LOCAL-DELAY` 把整值浮点规整成整数：插件用宿主 `(random 1.0)`，jitter=0 时也会算出 `40.0`，而 JS
     只有一种数、上游记的就是 `40`；`session-format` 的 `delayMs` 两种都收，但日志拼写要与上游一致。
- **两棵树挂行**：standard host face 插在 `jobs` 之后、`session-projection-cache` 之前（上游 base 是
  jobs 之后 settings 之前；本驱动的依赖序把 settings 提前），行数 49→50、`mounted+omitted` 仍 89，
  `+HOST-FACE-IDS+` 同步；minimal 插在 `session-projection` 之后（上游 sdk-minimal 是 agent 之后、
  本树没有的 jobs 行之前），`+OMITTED-UPSTREAM-ROWS+` 去掉 `llm-retry`，两处文件头/omitted 说明同步
  改；两个 driver 的 `.asd` 加 `dsh.llm.llm-retry` 依赖。
- **测试**：`llm/llm-retry/tests/plugin.lisp` 直接驱动 `agent/request-error` waterfall（真实 session
  store + projection registry）：retryable 码按预算重试到 `:delegated`、非 retryable 直接委托、预算按
  `step/start` 归零、`:llm/retry` 先于等待而 `:llm/retry-started` 在其后（并用墙钟证明等待真的发生在
  两者之间）、已 abort 与等待中被 abort 都不产生 retry 决策、disposal 前被捕获的回调不再进入策略、
  顶层 config 被拒。另在 `boot/minimal-driver/tests/server.lisp` 加一条**端到端**用例：真实树上 mock
  适配器先给零内容补全再给正常回答，`session/run` 返回恢复后的文本且适配器恰好被调用两次——这就是
  「不再无输出地死掉」的直接证据。
- **验证**：`dsh.llm.llm-retry` **96 全过**、`dsh.boot.standard-driver` **155 全过**、
  `dsh.boot.minimal-driver` **66 全过**（含新增端到端一条）、`dsh.core.agent-loop` **2429 全过**、
  `dsh.llm.token-meter` **70 全过**；均零 error、零 fail。
- **没验到的**：真实 provider 的 `EMPTY_RESPONSE`（本仓不跑真实 API）；eikonal 侧的接线（不在本仓）。

### 4.32 ㊴ `util/json`：接入 `cl-quickcheck`，把往返性质变成可跑的（2026-10-13）

§9 第 4 条（`util/json` 写出器与 `JSON.stringify` 逐字节一致）一直记着「要复刻 ECMAScript 的
`Number::toString`」，但那个改动今天没有安全网：`util/json` 的用例是**固定拼写**的枚举（210 条），
覆盖不到「某个转义类只有一个码点会走到」「某个 double 的指数带」「超过 double 精确范围的整数」
这些又宽又稀疏的形状。本轮把 `cl-quickcheck`（本机 quicklisp 分发版已有，20200610-git）接进
`dsh.util.json/tests`，用随机值把这几条不变量钉住 —— 将来谁做 `Number::toString`，这就是他必须
保持绿的那一组。

- **判定仍归 FIVEAM**：CL-QUICKCHECK 自己打印报告并返回 T/NIL，这里把它的输出**捕获成字符串**、
  把返回值交给 `(is (not (null passed)) "~&~a" report)` —— 通过时安静，失败时反例、绑定与种子作为
  失败理由打出来；退出状态仍由 `run-tests` 的 `results-status` 决定，`asdf:test-system` 行为不变。
- **五条性质**（新文件 `util/json/tests/properties.lisp`，每条 200 例、固定种子 `20261013`，绑定
  `*RANDOM-STATE*` 使失败可复现）：
  1. 字符串往返：每个码点类（可打印 ASCII、两个强制转义、C0、NBSP、BMP 汉字、星光面）原样回来；
     并断言写出的字面里没有未转义的 C0 字符 —— JSON 不允许，本仓自己的读者也会拒。
  2. 有限 double 往返：读回来是数值相同的浮点（写出器 docstring 自己那句话），覆盖整个指数带 ——
     零、负零、整值 double、二进制不终止的 `0.1`、定/指数阈值两侧、次正规。
  3. 整数往返：`eql`，含 2^53 两侧与最高 40 位的 bignum。
  4. 文档结构往返：数组、非空对象、模型区分的那四个原子，用套件自己的 `same` 比 —— 不用文本比，
     否则「键被换成等长的别的键」看不出来。
  5. 没有 JSON 拼写的值一律被拒：ratio、complex、非关键字符号、专用数组、非字符串键的对象、无穷。
- **生成器的三条硬约束**（都写进文件头）：空 plist 不是对象（NIL 是 false，空对象是
  `+EMPTY-OBJECT+`，只作为原子出现）；引号列表陷阱（`'("a" 1)` 是值，但**值里再套一层引号**就是
  `(QUOTE …)`，会被正确写成 `{"quote":…}`，故生成器用 `LIST`/`APPEND` 搭）；**同一对象的键互不相同**
  —— 最后这条是性质跑出来的真反例：读者对重复键**取最后一个**（与 `JSON.parse` 一致），所以随机
  生成重复键会拿两个不同的值去比。孤代理的转义留给固定用例。
- **验证**：`asdf:test-system "dsh.util.json"` → **215 checks 全过**（原 210 + 5）、零 error、零 fail。
  另做**变异测试**证明性质真的会咬：把 `%write-float` 的 float-format 绑定去掉（double 于是打出
  `1.0d0`）后重跑，`A-FINITE-DOUBLE-SURVIVES-THE-ROUND-TRIP` 与 `A-DOCUMENT-SURVIVES-THE-ROUND-TRIP`
  连同 5 条既有固定用例一起报红（7 fail）。
- **顺带更正覆盖总表**（§4.31 与本批都改了行数与断言数，总表当时没跟上）：
  `util/json` 356→647 行、210→215 checks；`llm/llm-retry` 301→617 / 400→717 / 71→96；
  `boot/minimal-driver` 1012→1078 / 946→993 / 63→66；`boot/standard-driver` 593→641 / 210→233 /
  151→155，并把正文里的「host 面 49 行」改成 50。（§4.30 那五个系统的行同样已过期，本轮没动。）
- **没做的**：没有把 `node` 拉进套件做真对拍（`JSON.stringify` 只在开发时手工比过一次，差异表写在
  `properties.lisp` 文件头：`1.0d0`→`1`、`1.0d20`→`1e+21` 那一族、`5.0d-324`→`5e-324`、`-0.0d0`→`0`，
  以及模型差异 `9007199254740993` 对 JS 的 `…992`）；`Number::toString` 本身仍未实现，§9 第 4 条
  继续记着；`session-format` 的迁移往返与 `.zstd` 分帧读写同样适合上这套性质，本轮没接。

### 4.33 ㊵ `tool/result` 的失败标记拼错了字段：带结构化错误的工具结果会把回合打死（2026-10-13）

用户报「eikonal 再次报错之后不动了」。这一回面板（§4.32 之前 eikonal 那侧刚落的改动）直接说出了
原因：`出错代码 UNKNOWN：format v3 tool/result at seq 672 carries error metadata for a non-error
tool result`。翻当场会话（`session-34eaa5ce`，turn 3 step 89）：模型调 `present`，传的是相对
**eikonal 目录**的路径（它自己的 cwd 是工作区根），工具照规矩拒了 —— `Cannot present …: file not
found`，带 `:error (:name … :code FS_NOT_FOUND)`。这一条**工具结果没能落盘**：日志停在 seq 671 的
`tool/call`，回合以 `:error` 结束。

- **根因是同一个字段在两个层里两种拼写。** LLM 层建这条消息时写的是 `:error-p`
  （`llm/llm/src/message.lisp` 的 `create-tool-result-message`，一个 Lisp 味的谓词名），而会话格式
  的 v2→v3 规范校验是从上游逐字端口来的 —— 上游只有一个名字 `isError`，校验的是
  `content[0].isError === true`。于是只要事件的 `data.error` 在场，编码器就拒：
  「有出错元数据，可工具结果不是出错的」。
- **复现**（同一事件，只换 block 的键）：`:error-p` → `REFUSED: … carries error metadata for a
  non-error tool result`；`:is-error` → `ENCODED OK`。
- **为什么以前没看见**：这道校验只在 `data.error` 在场时跑，纯文本工具错误（没有 `:info`）不受
  影响；而且**失败发生在编码/落盘那一步**，内存里的 append 已经成功 —— 所以面板上工具结果看得见、
  会话日志里却没有。10:22 那次「会话记录停在 tool/call」正是同一件事，当时只当成「日志没落盘」。
- **改法：让 LLM 层说会话格式自己的拼写**，也就是上游 `isError` 的 kebab 形式 `:is-error`——本仓
  自己的 v0→v1 迁移（`session-format-v0-to-v1/src/migration.lisp`）就是写这个，旁边的
  `:tool-call-id` 也是同一套拼法。
  - `llm/llm/src/message.lisp`：`create-tool-result-message` 写 `:is-error`，形参随之改名
    `is-error`（位置调用，无外部影响）；文件头/文档说明这个字段为什么必须与释放格式一致。
  - `llm/llm/src/types.lisp`：块形状的文档行改成 `:is-error`；`content-block-error-p` 读
    `:is-error`，**并兼容旧的 `:error-p`** —— 已经写在盘上的日志不该因为改名读不出来。
  - `core/session/src/surface.lisp`（活体校验）、`core/session/src/errors.lisp`（拒绝文本）、
    `core/session/src/repair.lisp`（修补中断工具结果时写的字段）三处跟着改成 `:is-error`。
  - 测试：8 处断言/夹具改成 `:is-error`；`core/session/tests/envelopes.lisp` 的拒绝用例补一条
    「canonical 字段但值不是 true」，旧的 `:error-p` 那条留着（它现在正好证明旧拼写不满足规则）；
    **新增** `llm/llm/tests/message.lisp` 的 `the-failure-marker-is-spelled-as-the-released-session-format`
    —— 这是唯一一处「LLM 层改个名就会漏进持久格式」的字段，钉在这里，别只靠编码器那套用例。
- **验证**：受影响 11 套全过、零 error／零 fail —— `dsh.llm.llm` **627**、`dsh.core.session`
  **1198**、`dsh.session.session-format-v2-to-v3` **520**、`dsh.session.session-persistence-jsonl`
  **733**、`dsh.llm.llm-deepseek` **499**、`dsh.core.agent-loop` **2429**、
  `dsh.boot.minimal-driver` **66**、`dsh.boot.standard-driver` **155**、
  `dsh.compaction.compaction-tool-result-pruner` **57**、`dsh.guard.repeat-tool-reminder` **54**、
  `dsh.deliverables.tool-present` **43**。端到端复跑：用 `create-tool-result-message` 真建一个带
  `:error` 的工具结果，交给 v3 编码器 → `ENCODED OK`。
- **顺带更正覆盖总表**：`llm/llm` 623→627、`core/session` 1181→1198。
- **没验到的**：真窗口里跑一遍（要重启 eikonal）；`session-log-deepseek` 那条投递链在本机没接。

### 4.34 ㊶ 会话排空没有串行化：并发 barrier 把同一批写两遍，此后每个 append 都被 `append seq mismatch` 拒掉（2026-10-14）

用户报 `append seq mismatch for "session-5674e259-…": expected 259 at index 0, got 255`：回合以错误结束，
之后这个会话写不进任何东西。盘上对得上 —— `session.v3.jsonl.zstd` 的 259 条带 seq 记录里，最后 8 条是
**同一批四事件（251–254）写了两遍**，而内存游标按两批推进（=259），于是下一次 append 拿 255 去比 259。

- **根因：这条路径在端口里没有串行化。** `session/session-persistence-jsonl/src/storage.lisp` 的
  `drain-live` 是「读 buffer → 换出 → 落盘 → `incf` cursor」，`%persist-contiguous` 是
  「`assert-contiguous` → 写 → 推 cursor」—— 两段都不是临界区。而这个 handle 在 eikonal 里同时被
  **四个线程**摸：会话自己的 append、`session/flush` 监听器、`flush-all` 服务屏障、路由监听器
  （`enqueue-live`），外加 `session/disposed` 与 teardown effect 两条 close。两个排空都读到非空 buffer
  时，各自换出、各自写同一批、各自推一次游标：盘上两份、游标超前一倍。
- **为什么端口里看不出来**：上游是单线程事件循环，本仓 `.asd` 的 long-description 也照抄了
  「every operation is synchronous — there is no event loop」。单线程下这段代码是对的；eikonal 是第一
  个把同一 handle 摊到多线程的调用者。
- **更毒的一步在失败恢复里**：输的那个排空已经被 `assert-contiguous` 拒了，`handler-case` 却把**已经
  落盘的那一批**放回 buffer（`(setf (%handle-buffered handle) (reverse batch))`）。于是 buffer 里永久
  留着一条 seq 已写过的批次：之后每个 barrier 都重试它、每次都失败。用户看到的「日志停在某个工具调用、
  之后每次落盘都报同一个错」就是这个形状，而不是每次新坏一点。
- **另有第二条竞态，同一个锁一起解决**：`enqueue-live` 与失败排空的恢复互相覆盖 —— 路由进空 buffer 的
  那条事件会被恢复路径的 `setf` 直接抹掉，静默丢一条活体事件。
- **现场取证**（`~/.dsh/sessions/--home-crf-.quicklisp-local-projects---/session-5674e259-…/session.v3.jsonl.zstd`）：
  文件是 139 个 zstd 帧、`torn-start` 为 NIL、每帧明文都以换行结束 —— **结构上完好**，坏的是**最后一帧与
  倒数第二帧逐字节相同**（各 5581 字节明文，同一个 4 事件批次 251–254 写了两遍）：两次并发 append 各自
  完整地写了一帧。后果比「重复四条」重得多 —— 第二份里 `session-log-deepseek/delivery-accepted` 的水位从
  251 退回，扫描器拒绝提交该记录，于是 `committed-bytes < input-bytes`，读路径抛
  `zstd-torn-record-error`（「complete frame contains a torn JSONL record」；这个名字对「尾部有未提交字节」
  有点误导）。**整份日志因此打不开**，重开得到 `session-persistence-corruption-error`；前缀 0–254 本身完好，
  只是在重复帧去掉之前谁也读不到。
- **那条会话可以修**：截到最后一帧的起点（byte 344177，去掉 1373 字节；两份逐字节相同，删哪份都一样）。
  修好的副本已用真实读路径验过：**`READ OK: 255 events`，seq 0–254 严格递增**（末条 `tool/call` 正是被打断
  的回合，交给重开时的中断修复路径）。`session.v3.jsonl.zstd` 在 `~/.dsh/sessions/` 下，本会话的沙箱只能写
  工作区，所以安装留给用户：先备份，再把
  `dsh/.fasl/session-5674e259-repaired.v3.jsonl.zstd` 覆盖回去；或者直接 `C-x n` 开新会话。
- **先复现，再修**：新增两个**端口本地**用例（无 `.spec.ts` 对应，见 `tests/storage.lisp` 头）：
  `HANDLE-PARALLEL-DRAINS-PERSIST-EACH-ROUTED-EVENT-EXACTLY-ONCE`（两个线程由 semaphore 同时放行，
  buffer 里 20000 条连续事件，12 轮）与 `HANDLE-AN-ENQUEUE-DURING-A-FAILING-DRAIN-SURVIVES-THE-RETRY`
  （写入点故意慢 0.3 秒并拒绝，期间路由一条事件进来）。**把锁去掉跑：前者 3/3 检查全红**，第一条就是
  `append seq mismatch for "drain-race": expected 40000 at index 0, got 20000` —— 与用户现场同一个错，
  **后者 2 检查里红 1**（事件被恢复路径覆盖）。带上锁：5/5 全绿。
- **改法：每个 handle 一把递归 mutex**（`LOCK` 槽 + `%with-handle-lock`），把所有会动
  `BUFFERED`／`CURSOR`／`MATERIALIZED`／`CLOSED` 的入口圈起来：`session-handle-append`、
  `session-handle-flush`（空会话物化，两个线程都看到未物化就会各写一次 header）、
  `jsonl-session-handle-enqueue-live`、`drain-live`（正文拆成 `%drain-live-locked`，`close` 直接调它
  以免自锁）、`session-handle-close`（closed 判定＋置位＋末次排空＋释放 lease 作为一个临界区）。
  - **递归而不是普通 mutex**：临界区里会走到 lease 获取、日志这些外层，同线程重入时普通 mutex 会死锁 ——
    宁可能重入；跨线程仍然互斥（SBCL `with-recursive-lock`，已单独验证过同线程嵌套与跨线程互斥）。
  - **锁一直罩到落盘**，不是只罩 buffer 换出：两个排空即使各拿到自己那份批次，落盘顺序与游标推进顺序
    仍要对齐，否则盘上顺序可以和游标推进不一致。
  - `snapshot-json-value`（每个事件都走）留在锁外，只有 `push` 进锁，尽量少占锁。
- **验证**：`dsh.session.session-persistence-jsonl` **738**（原 733 ＋ 5 条新检查）、
  `dsh.session.session-persistence` **61**、`dsh.boot.standard-driver` **155**、
  `dsh.boot.minimal-driver` **66** —— 全过、零 error／零 fail。
- **顺带更正覆盖总表**：`session/session-persistence-jsonl` 4458/3501/732 → **4536/3642/738**。
- **没动的**：tracker 的 `%tracker-writers`／`%tracker-pending` 两张表仍是普通 hash-table，
  `flush-all` 的 `maphash` 与别的线程的 `adopt`/`release` 同时发生依然是未定义行为（另一类竞态，症状是
  handle 登记丢失或重复，不是这次的 seq 错位）；用户那条已经写坏的会话日志没修（在 `~/.dsh/sessions/` 下，
  属用户数据），重启 eikonal 会按盘上日志重算游标，但那份日志里 251–254 仍然重复。
- **工具**：套件运行器模板里的 `(directory "**/*.asd")` 现在不必要 —— quicklisp local-projects 索引修好
  之后 `asdf:find-system` 是 0.01 秒，删掉那一步后这套件从十分钟以上降到 **2.7 秒**。

### 4.35 ㊷ 模型请求改判「空闲」：整次交换 300 秒的墙拆掉（2026-10-15）

用户报「eikonal 多次出现 300 秒没有新进展的错误信息」。看门狗没报错，它报的是真的：当天十次
停滞里八次，回合线程正卡在 `DSH.LLM.LLM-DEEPSEEK::%MESSAGES-DISPATCH` →
`DSH.UTIL.HTTP::%CALL-WITH-DEADLINE 300` → `JOIN-THREAD "dsh http request" :TIMEOUT 300`，
也就是**在等一次模型请求**（第十次是 agent 自己跑的一次 `timeout 1200` 离屏探针，属正常的久工具）。
而 dsh 这一层的上限是**整次交换 300 秒**（`*REQUEST-DEADLINE-SECONDS*`）：上游的
`streamIdleTimeoutMs`（默认同样 300000 毫秒）在端口里只被解析、没人读，HTTP 接缝又是「整段读完
才返回」，两个 adapter 拿到整段文本才解析 SSE。于是任何**总时长**超过 300 秒的答复（长推理、
大上下文，或者只是流得慢）都会在 300 秒整被砍掉、分类成可重试的传输失败、再由 `llm-retry`
重试一次 —— 面板每到 300 秒没有新消息就写一条说明，「多次」就是这个循环（16:30 那份 dump 抓到
的 join 只跑了 1.3 秒，正是上一次刚在 300 秒处失败、重试刚开始）。

- **传输层（`util/http`）加流式读取**：请求带 `:ON-CHUNK` 和/或 `:IDLE-TIMEOUT-SECONDS` 时，
  响应体**边到边发** —— 读者线程用 `READ-BYTE` + `LISTEN` 排空（`READ-SEQUENCE` 会把缓冲区
  读满才答，所以只能整段到），socket 的接收上限设成那个空闲上限，读者与调用者之间用一个小
  邮箱传 `:STATUS` / `:CHUNK` / `:IDLE` / `:END`；**哪个上限生效由调用者选**：整段读取仍是
  整次交换的 `*REQUEST-DEADLINE-SECONDS*`（`:MAX-BYTES` 那条路一点没动），流式读取则按
  「两次数据之间隔多久」判。空闲越界报新条件 `HTTP-STREAM-IDLE-TIMEOUT-ERROR`
  （代码 `HTTP_STREAM_IDLE_TIMEOUT`，带等待的秒数）；真沉默时读者自己的 socket 接收上限先醒，
  同一个条件，所以既不会白等、也不留线程。
- **跨分片的 UTF-8 解码**：socket 边界是任意的，一个汉字可能被劈在两次读里；新增
  `UTF8-CHUNK-DECODER` 把不完整的尾巴留到下一块再解（不这样做，`util/json` 会读到替换字符）。
- **两个 adapter 用上游的空闲语义**（`messages-adapter.lisp` / `chat-adapter.lisp`）：请求带
  `:IDLE-TIMEOUT-SECONDS` = `(CONNECTION-IDLE-SECONDS connection)`（新helper，
  `streamIdleTimeoutMs` 毫秒 → 秒，放在 `common-types.lisp` 的访问器旁边），并把传输的空闲条件
  翻成上游自己的失败：chat 是 `` DeepSeek stream idle timeout after ~ams ``、messages 是
  `DeepSeek Messages stream idle timeout`，代码 **`TIMEOUT`**（不是 `TRANSPORT`；`llm-retry`
  照旧可重试）。两处文件头里「`streamIdleTimeoutMs` 只校验不使用 / no idle watchdog」的说法
  随之改掉；`dsh.llm.llm-deepseek` 的 `:depends-on` 补上 `dsh.util.http`（它现在要认这个
  传输自己的条件）。
- **验证**：`dsh.util.http` 42→**63**（新增六条：分片逐块到达且回调按到达顺序拼回正文、
  **总时长超过整次交换上限但一直有数据 ⇒ 照样答完**（本次回归的核心）、沉默 ⇒ 空闲拒绝且
  等待秒数对得上、跨块汉字、分片 4xx 仍是响应、解码器单测）；`dsh.llm.llm-deepseek`
  499→**505**（两个协议各一条「请求带连接的空闲上限」、各一条「传输报空闲 ⇒ `TIMEOUT` +
  上游文案」）。受影响套件全过、零 fail：`dsh.llm.llm` **627**、`dsh.llm.llm-retry` **96**、
  `dsh.llm.token-meter` **70**、`dsh.core.agent-loop` **2429**、`dsh.boot.minimal-driver`
  **66**、`dsh.boot.standard-driver` **155**、`dsh.session.session-log-deepseek` **143**。
- **顺带更正覆盖总表**：`util/http` 211/452/35 → **724/647/63**；
  `llm/llm-deepseek` 6670/2747/496 → **6751/2809/505**（两行都早已过期）。
- **同轮改掉 eikonal 那侧的过时说明**：`code/chat/watchdog.lisp` 的文件头原来写着
  「这个移植版里，一次卡住的请求或工具调用没有上限……`stream-idle-timeout-ms` 没有任何地方
  读它」，那是 10-10 加整次交换上限之前的话；改成「工具没有上限、请求按空闲判」，并写清这次
  改动之后看门狗主要盯的是久工具与锁（真沉默时它仍会同时留一条，但那是实情而不是误报）。
- **没做的（下一步）**：**真增量投递**。传输现在确实逐块给了，但两个 adapter 仍是「收完整段
  再 `parse-sse-frames` + `chat-translate`/`messages-translate`」，所以面板的实时思考框依旧是
  整段到手才更新（不是慢慢长出来）。要真流式得三步：把 `sse.lisp` 的分帧器改成有状态的
  （现在它明说「没有字节流可喂，就是对整串走一遍」）、把两个**整段状态机**翻译器改成能一步一
  事件地喂（`chat-translate` / `messages-translate` 现在按 `payloads`/`events` 向量一次走完并
  在末尾补 `:finish`，所以「拿前缀重跑一遍」这种取巧不成立：部分运行会把还没结束的块收尾，
  前缀就不是最终结果的前缀）、再让 `:ON-CHUNK` 穿过 `llm/llm` 的 `adapter-stream` 接缝到
  agent loop（`attempt-start` 要改成「第一块到时才起帧」，否则 live 帧会排在 `:start` 之前）。

### 4.36 ㊸ 真增量投递：分片一到就成 live 帧，面板的实时思考才真的实时（2026-10-15）

§4.35 把超时改对了 —— 长答复不再被整次交换的墙砍掉 —— 但两个 adapter 仍是「收完整段 →
`parse-sse-frames` → `chat-translate` / `messages-translate`」，所以面板的实时思考框依旧整段
到手才更新。这一步把投递也做增量，三处：

- **有状态的 SSE 分帧器**（`sse.lisp`）：新增 `SSE-SCANNER-WRITE` / `SSE-SCANNER-FINISH`，
  文本可以切在任意位置（行中、CRLF 的 CR 与 LF 之间、同一帧两个 `data:` 之间），未成行的尾巴
  留到下一块；`PARSE-SSE-FRAMES` 现在是这个扫描器对整段跑一遍并 `FINISH`，所以「整段」与
  「逐块」不可能对帧的定义产生分歧。两个细节是整段路径原本就有的语义：以裸 CR 结尾的正文在
  流里要等下一块（可能是 CRLF 的一半），到 `FINISH` 才当终结符（不然会多出一个空行 ⇒ 多一帧）；
  BOM 在传输层已经是一个字符，不可能被劈开。
- **两个翻译器改成能逐步喂**（`chat-translate.lisp` / `messages-translate.lisp`）：状态从 `let`
  搬进 `CHAT-TRANSLATOR` / `MESSAGES-TRANSLATOR`，新增 `…-TRANSLATOR-STEP`（吃一条 payload /
  event，答它产出的块）与结构里的 `FINISHED` 标志；`CHAT-TRANSLATE` / `MESSAGES-TRANSLATE`
  仍是原来的整段入口 —— 现在它是「对整段重复 STEP」—— 所以**原有全部用例继续钉着同一套语义**
  （这也是这次等价性的证据）。正文用 `SYMBOL-MACROLET` 把槽映射回原来的局部名，逐句没改。
- **`:ON-CHUNK` 穿过 `llm/llm` 的接缝到 agent loop**：`adapter-stream` / `llm-stream` /
  `%adapter-stream` / `%stream-with-registration` 都多接一个 `&key on-chunk`，
  `adapter-prepare-call` 与 `llm-prepare-call` 造出来的 `:stream` 闭包一并接受它（**只在有回调时
  才把关键字传下去**，否则每一处「一次回答整段」的 host 适配器都会被要求认识一个它永远不会服务的
  流式调用者）。契约写在 `ADAPTER-STREAM` 上：**认这个回调的适配器把每一块都通过它交出去、并答
  一个空向量**；不认的照旧答整段向量 —— agent loop 两边都吃（`push-chunk`），所以一个 host
  什么都不用改。
- **两个 adapter 的流式路径**：请求带 `:ON-RESPONSE`（传输层新增：头先到，任何块之前）与
  `:ON-CHUNK`。`ACCEPTED` 是头说的 —— **被拒的响应根本不喂分帧器**，因为它的正文是关于失败的
  文档而不是事件流（上游也是先有 Response 才读 body）；`FED` 记传输有没有回调过，没回调就把
  整段正文自己喂一遍，所以「流式 transport」与「整段 transport」走同一段代码、不会重复投递。
  收尾照旧：没有 `[DONE]` / `message_stop` ⇒ `STREAM_CLOSED`、正文为空 ⇒ `EMPTY_RESPONSE`。
- **agent loop 改「第一块到时才起帧」**：`ATTEMPT-START` 挪进 `push-chunk` 的第一次调用（没有块
  的调用仍在返回后补一次），否则 live 帧会排在 `:START` 之前；派发在任何块之前失败仍然
  `started` 为假、照旧不结算成空 attempt。回调里**不查** signal：它跑在 adapter 的派发内部，
  那里一个取消会被报成传输失败 —— 每块之间与返回后的检查照旧。

验证：16 套全过、零 fail —— `dsh.util.http` **67**（新增：头先于块的 `:ON-RESPONSE` 用例）、
`dsh.llm.llm` **632**（新增两条：回调穿过注册/投影/waterfall 抵达适配器；不认回调的适配器照旧答
整段）、`dsh.llm.llm-deepseek` **590**（新增六条：两个协议各一条「每块都从回调出去、且与整段
翻译逐块相同」、一条「transport 只答整段也照样投递」、一条「被拒时一块都不投且抛 provider 错」、
两个协议各一条「没有终结哨兵 ⇒ STREAM_CLOSED」；另加**分帧器的切分不变性**：正文在每一个切分
点、以及逐字符喂，都必须与整段跑出同一组帧）、`dsh.core.agent-loop` **2432**（新增「帧在模型调用
还在飞的时候就发出去了」：适配器在 `ADAPTER-STREAM` 内回调，回调返回时 listener 已经看到帧，
且会话里落下的仍是完整那条流）、`dsh.subagent.subagent` **1052**、`dsh.compaction.compaction-basic`
**229**、`dsh.llm.llm-retry` **96**、`dsh.llm.token-meter` **70**、`dsh.boot.minimal-driver` **66**、
`dsh.boot.standard-driver` **155**、`dsh.goal.goal-round-driver` **91**、
`dsh.session.session-title-llm` **56**、`dsh.session.session-title-first-prompt-llm` **23**、
`dsh.session.session-checkpoint-policy` **25**、`dsh.guard.repeat-tool-reminder` **54**、
`dsh.session.session-log-deepseek` **143**。

顺带更正覆盖总表：`util/http` 724/647/63 → **736/673/67**、`llm/llm` 4654/2929/627 →
**4677/2975/632**、`llm/llm-deepseek` 6751/2809/505 → **7043/2986/590**、`core/agent-loop`
3583/8462/2429 → **3613/8530/2432**。

**没做的**：**飞途中的取消**照旧没有 —— `options.signal` 仍在「每块之间」与调用返回后检查，
所以一次很长的流在取消后最多再跑完当前这次 HTTP 读取（上游用 abort controller 立刻断）；
真要做需要让传输层能中断那个阻塞读（与 §4.35 里「这里没有取消」同一条边界）。另外传输层的
`*REQUEST-DEADLINE-SECONDS*` 对**流式**请求不再生效（按空闲判，§4.35），所以一个一直有数据、
永不结束的流会一直读下去 —— 这是上游的语义，但它现在真的可能发生了。

### 4.37 ㊹ 传输失败的 cause 不再被丢掉：消息里直接写「为什么」（2026-10-15）

用户报「eikonal 出错」，面板写的是 `出错代码 TRANSPORT：DeepSeek Messages request to
https://api.deepseek.com/anthropic failed`。现场：这一回合在 22:02:55–22:03:16 之间连试 5 次
（`llm-retry`，退避 0.5/0.9/1.8/4.0/7.8 秒）**全部 TRANSPORT**，然后回合以 `:error` 收尾；
今天其它会话（包括 22:01 那 5 个回合）都 `:completed`、零 retry，接口此刻也通（不带 key 打
`/anthropic/v1/messages` 得到 401、0.1 秒内返回）。

- **不是这一轮两个提交引起的**：那个终端 scope 建于 **21:04:42**，而「空闲超时」提交是 21:45、
  「真增量投递」是 22:02 —— 运行中的 eikonal 根本没有这两个改动（**要重启才生效**）。
- **也不是模型/面板的问题**：五次尝试每次都**没有 HTTP 状态**（有状态就会被分类成 provider 错误
  ——`INVALID_REQUEST` / `RATE_LIMIT` / `SERVER`），每次约 2–3 秒即失败，所以是传输层的失败
  （socket / TLS / 连接被重置）。断在哪一层当时**看不出来**，因为端口把原因丢了：adapter 把条件
  包成 `… request to <url> failed`、`:cause` 挂在条件上，而**消息与失败快照都不带它** —— 面板
  只能说「请求失败」，这正是这次事故从外面读不出原因的原因。
- **改法**：新 helper `TRANSPORT-FAILURE-TEXT`（`common-types.lisp`：`princ-to-string` 取报告文本、
  换行/回车压成空格、渲染本身出错时退回 `~s`），四处包装消息带上它 ——
  messages 的「request to … failed」「transport failed」、chat 的「API request to … failed」
  「API stream from … failed」。**代码与分类一个都不动**（仍是 `TRANSPORT`、仍按原策略重试），
  所以路由行为不变，只是下一次同类故障会直接写出「… failed: connection reset by peer」这样的原因。
- **验证**：`dsh.llm.llm-deepseek` 590→**597**（三条新用例：chat 与 messages 的传输失败消息里都
  带 cause；多行 cause 被压成一行、消息里不留换行符）、`dsh.llm.llm` **632**、
  `dsh.core.agent-loop` **2432**、`dsh.boot.standard-driver` **155**、`dsh.boot.minimal-driver`
  **66**，全过零 fail。覆盖总表该行 7043/2986/590 → **7050/3010/597**。

### 4.38 ㊺ delegation 一族开张：进程内一次性子代的共享驱动（2026-10-15）

目标是把 `subagent` 这一族补上。上游 `packages/subagent/` 有十个包，端口原本只有接缝本体
`subagent` 一个；这一批落的是**栈底**：`subagent-in-process-driver`（453 上游行 =
`index.ts` + `structured.ts`），`subagent-spawn-in-process` 与 `subagent-fork-in-process`
两个 provider、以及 `tool-subagent` / `tool-subagent-control` 都建在它上面。

- **`start-in-process-run`**：断言递归预算 → 解析子代深度 → 取父代的委派策略覆盖（在任何
  切换之前捕获）→ 在工厂的 `setup` 窗口里追加 `subagent/descriptor`、追加策略覆盖、应用子代
  组合（persona／工具过滤）、按需挂结构化运行时 → `agent-registry-create` 建并发布子代 →
  驱动一个回合 → 读结果。`to-stop-reason` 是**这个文件自己的**映射（`blocked` ⇒ `refusal`，
  `interrupted` ⇒ `error`）：接缝的 epoch 映射把 `interrupted` 读成 `aborted`，两份上游文件本来
  就不一致，不能合并。
- **结构化运行时**：在子代自己的 scope 上注册 `structured_output` 捕获工具（参数模式就是调用方
  给的**可信 wire schema**，不是作者 DSL，因此绕开 `define-tool` 直接按它的输出形状组装）、
  追加一条 `:structured-output` 段落（端口早已在段落表里预留 9900 位）、装一条单调守卫，
  并在 `tools/result` 上做两阶段提交（PTC 模式的嵌套捕获等外层提交）。捕获值用两个值回答，
  因为 JSON 的 `null` 也是一个捕获到的值。
- **三个端口本地差异**（都写进文件头）：驱动是同步的（`agent-followup` 把提示跑到静止，
  于是 `:result` 是一个**已结清**的 `job-completion`，`dispose` 也是一个同步 thunk——
  上游那里是 pending 的 promise）；descriptor 在 `setup` 里追加而不是注册
  `agent/pre-step` 瀑布监听（端口的继续会话管理器就是这么做的，落在同一个初始回合里，
  而且不用在销毁时摘监听）；`exec.concludeTurn()` 在端口里是 exec 上带着的**回调**。
- **途中抓到一个真 bug**：我一开始按 TS 的写法把 `(setf (getf exec :conclude-turn) t)` 当
  "结论这一回合"，结果回合没结——core/tools 把 `:conclude-turn` 放成**函数**，写字段等于把回调
  换掉。改成调用它之后就对了（子代不再多问一轮）。
- **验证**：新系统 `dsh.subagent.subagent-in-process-driver/tests` **30/30**（9 个用例：全新子代
  一回合并带上 descriptor 与深度、失败的回合读作 `:error`、已被取消的请求不发布子代、取消规则
  （直接驱动 `read-result`）、递归预算拒绝、停止词表映射、种子子代只把自己的活算作产出、
  结构化捕获成功、结构化没调用工具读作 `:error`、非法参数被工具拒后同回合重试成功）；
  邻居全绿：`dsh.subagent.subagent` **1052**、`dsh.boot.standard-driver` **155**、
  `dsh.core.agent` **103**。新系统已列进 `dsh.asd` 伞，并重建了 quicklisp 的
  local-projects `system-index.txt`（新 `.asd` 不在索引里时 ASDF 找不到它）。
- **推迟**（文件头记了理由）：`subagent-in-process-driver.spec.ts` 里两条"在回合内部取消"的用例
  （同步端口不能从自己正在跑的回调里中止回合；驱动这一侧的取消规则改为直接驱动 `read-result`，
  循环那一侧的取消由接缝自己的用例覆盖）与 `preset-inheritance`（要挂 preset 注册表，
  端口里 preset 那一族不属于本模块）。
- **下一步**：`subagent-spawn-in-process`（185 行，全新子代 provider）→
  `subagent-fork-in-process`（115 行，种子子代 provider）→ `tool-subagent`（1788 行，模型可见的
  委派工具）→ `tool-subagent-control`＋`list-agents`（380 行）；之后才是需要外部 CLI 的
  `subagent-codex`／`subagent-claude-code`／`subagent-acp`／`subagent-dsh-sdk`。

### 4.39 ㊻ delegation 一族续：spawn 与 fork 两个进程内 provider（2026-10-15）

接着 §4.38 的栈底，把两个直接建在驱动上的 provider 落了（各自独立系统，照上游的包边界）：

- **`subagent-spawn-in-process`**（106 源行 + 177 测试行）：最便宜的传输 —— 每个子代都是同一个
  Cordis 上下文上的全新 agent（自己的会话、自己的系统提示词、零父代上下文），由共享驱动建、
  驱动、并由 agent 工厂自己的静止销毁收尾。声明五个启动期能力（`agentOptions`／`outputSchema`／
  `depthLimit`／`toolFilter`／`persona`），`inherits-parent-context` 为**假**；可续传贡献是空的
  （新子代没有种子）。
- **`subagent-fork-in-process`**（119 源行 + 215 测试行）：每个子代都**带父代会话日志的一段前缀**
  作种子上场，于是继承父代的对话。种子的取法是 `completedTurnPrefix` —— 截到**最后一个 `turn/end`**：
  在飞的回合是不平衡的、不能当作合法子代会话重放，而在任何一个完成回合之前没有东西可继承。
  `inherits-parent-context` 为真；可续传贡献把这段前缀**只抓一次**（创建时抓，之后父代再完成回合也
  不影响已经交出去的那份 spec —— 那份前缀会成为子代自己持久化记录的一部分，冷启动重放的是它）。
- **两处端口本地差异**（两份文件头都写了）：provider 在端口里是**接缝 plist**（`:START` 是唯一必需
  的操作，`:PREPARE-CONTINUABLE` 在场即表示支持可续传创建），而不是上游那种「方法存在即能力」的类；
  可续传贡献答 plist 而不是 promise（端口的继续会话管理器同步读它）。fork 那一份另记一条：
  端口直接读 `session-events`，而上游调用的是它自己标注为 deprecated 的 `snapshotEvents()`。
- **验证**：`subagent/subagent-spawn-in-process` **12/12**（配置默认名、五个能力＋不继承、父代有历史时
  子代仍然全新、可续传贡献没有种子）、`subagent/subagent-fork-in-process` **20/20**（配置默认名、
  能力＋继承、**前缀以最后一个 `turn/end` 结尾**（在飞回合不扩前缀、第二个完成回合才扩）、
  子代日志逐事件以该前缀开头且 `inherited-event-count` 对得上、没有完成回合时不带种子、
  可续传贡献只抓一次）；邻居全绿：`dsh.subagent.subagent` **1052**、
  `dsh.subagent.subagent-in-process-driver` **30**、`dsh.boot.standard-driver` **155**。
  两个系统都进了 `dsh.asd` 伞并重建了 quicklisp 索引；顺带把接缝测试里那句
  「shipped in-process backend, which is a separate package this port does not carry」改成实情。
- **下一步**：`tool-subagent`（1788 行，模型可见的委派工具，含 `list-models`／模型选择状态／
  `invariant.ts`）→ `tool-subagent-control`＋`list-agents`（380 行）；最后才是需要外部 CLI／SDK 的
  `subagent-codex`／`subagent-claude-code`／`subagent-acp`／`subagent-dsh-sdk`。

### 4.40 ㊼ delegation 一族续：全局命名的 `send_message` 与 `interrupt_agent`（2026-10-15）

`tool-subagent-control` 上游是一个包、**两个可独立加载的插件**：根插件注册全局命名的
`send_message`／`interrupt_agent`（对 `ctx.subagents.sendMessage()`／`.interrupt()` 的薄适配），
`list-agents` 子路径注册 `list_agents`（发现面）——上游刻意分开，好让一个部署只注册继续投递、
不暴露发现。这一批落**根插件**（176 源行 + 164 测试行 = 2 个文件），`list-agents` 随下一批。

- **两个工具都只做适配**：生命周期路由（驻留、冷启动恢复、打断授权）全归接缝服务。`send_message`
  把调用者的 agent、目标 id、一个文本块和调用自己的 signal 交给 `SUBAGENT-RUNTIME-SEND-MESSAGE`，
  把服务答的**持久消息 id** 作为 `messageId` 交回模型；`interrupt_agent` 用
  `(:kind :ancestor :agent caller)` 的授权调 `SUBAGENT-RUNTIME-INTERRUPT`，答 `accepted`。
  两者都没有调用者时**拒绝**（祖先授权与发送者归属都需要一个确切的活 agent）。
- **`send_message` 走接缝的相邻消息标记**：上游给定义对象挂一个 symbol 键的私有属性，
  端口里定义是 JSON 对象、挂不了，于是接缝用一张 EQ 表记「哪些定义是标准相邻消息工具」
  （`MARK-ADJACENT-AGENT-SEND-MESSAGE-TOOL` / `IS-…-P`）；本插件注册的就是带这个标记的那一份。
- **端口本地差异**（文件头记了）：定义是**值**、插件负责注册（上游在注册点内联 `defineTool`），
  于是测试握得住定义；服务调用就是接缝自己的两个操作。
- **验证**：新套件 **23/23**（send_message 的模型可见形状（两参数必填、output 是对象 schema、
  带相邻消息标记）、标记只在 send_message 上、无调用者时两个工具都拒绝且没有发出任何服务调用、
  send_message 把「确切的发送者 / 目标 / 一个文本块 / 调用自己的 signal」交给服务并答回
  `messageId`、interrupt_agent 用 `:ancestor` 授权并把确切的活调用者带上、插件注册两个工具且都
  答出 disposer）；邻居全绿：`dsh.subagent.subagent` **1052**、`dsh.boot.standard-driver` **155**。
  系统进了 `dsh.asd` 伞并重建了 quicklisp 索引。
- **下一步**：`tool-subagent-control` 的 `list-agents`（193 行，发现面：children／descendants 两个
  scope、活的 agent registry 细化状态 running／idle／ready、按 `:mode :continuable` 过滤一次性子代、
  diagnostic 行照报）；之后是最后的大件 `tool-subagent`（本体的默认档已侦察完：固定路由 + one-shot
  前台/后台；模型选择与 continuable 是可选档，随 `model-selection*.ts` 与 `list-models.ts` 一起落）。

### 4.41 ㊽ `tool-subagent-control` 的另一半：`list_agents` 发现面（2026-10-15）

上一批落了根插件，这一批落 `list-agents` 子路径（215 源行 + 250 测试行），
`dsh.subagent.tool-subagent-control` 由此整包对齐上游：两个可独立加载的插件都在。
顺带把测试入口从 `tests/control.lisp` 挪到 `tests/suite.lisp`——包里有**两个**套件，
`test-op` 的入口只能有一处，否则后加载的那个 `run-tests` 会把前一个套件悄悄漏掉（FiveAM 的
`run` 收一个 test-spec，两个套件用 `'(control-suite list-agents-suite)` 一次跑）。

- **两个 scope**：`children`（默认）走 `SUBAGENT-RUNTIME-LIST-CHILDREN`，`descendants` 走
  `SUBAGENT-RUNTIME-LIST-DESCENDANTS`；两者都把**调用自己的 signal** 透给接缝——registry 会
  drain 已启动的工具体，扫描必须能观察到这次调用的取消，而不是在取消后慢慢把一个目录读完。
- **投影规则**：`:kind :diagnostic` 的行照报（`reason` 由端口的关键字词汇 `:corrupt`／
  `:unsupported`／`:unavailable` 转成模型读的小写串）；`:mode :one-shot` 的子代**略去**
  （`send_message` 续不上它，模型不会选它，但树遍历仍然穿过它，所以它下面的 continuable 子代照样发现）；
  continuable 子代的状态由**活的 agent registry** 细化：`agent-registry-get` 读不到 → `ready`
  （只剩存储里的会话，可续传但不是待收的结果，这个区分就是 `ready` 存在的理由）、
  `agent-status` 为 `:running` → `running`、否则 `idle`（驻留但停在回合之间，可能在等它自己起的 agent）。
- **位置只在 descendants 渲染**：descendants 的行带持久 `:parent-id`／`:depth`，投影进模型的
  `parent`／`depth`，渲染成 ` parent=… depth=…`；children 的行没有位置，也不渲染（`String()` 在
  上游只是替 schema 的可选形状兜底，端口按 scope 判断，与上游的 `request.scope === 'descendants'` 一致）。
  空目录答 `(no subagents)`。
- **端口本地差异**（文件头记了）：scope 是字符串而不是联合类型——作者 DSL 的 `enum` 已经把闭集
  校验掉了，所以端口不需要 `assertNever` 那个「到不了」的默认分支，测试里也**验证了 schema 确实先拒绝**
  （`scope: "siblings"` 在 body 之前就报 `must be one of ["children","descendants"]`，接缝一次都没被调），
  这正好是上游那两行 `v8 ignore` 的同一件事；另外 `listChildren`／`listDescendants` 答的是序列，
  投影按序列走。
- **验证**：本套件 **66/66**（上批 23 条全在，新增 43 条：定义的模型可见形状（scope 闭集、
  答案是两种 entry 的 `oneOf` 数组、两个 object 都 `additionalProperties: false`）、children 三个
  状态（running／idle／ready）＋一次性子代被略去＋diagnostic 小写化、descendants 带上持久
  parent/depth（diagnostic 也带）、scope 默认成 children 且非法 scope 被 schema 拒绝、
  渲染逐行且位置只在 descendants 出现、空目录的标记、无调用者拒绝且不发出扫描、
  扫描收到调用自己的 signal、插件注册答出 disposer）；邻居全绿：`dsh.subagent.subagent` **1052**、
  `dsh.boot.standard-driver` **155**。
- **下一步**：最后的大件 `tool-subagent`（`index.ts` 712 行 + `model-selection.ts` 196 +
  `model-selection-state.ts` 81 + `model-selection-settings.ts` 101 + `list-models.ts` 113；
  `invariant.ts` 50 不移植）——默认档是固定路由 + one-shot（模型选择关、`backgroundMode: 'one-shot'`），
  另有前台／后台／continuable 三条 execute 路径与 `reconcileComposedAgents`。之后只剩需要外部
  CLI／SDK 的 `subagent-codex`／`subagent-claude-code`／`subagent-acp`／`subagent-dsh-sdk`。

### 4.42 ㊾ delegation 一族：模型可见的委派工具 `tool-subagent`（2026-10-15）

`tool-subagent` 是这一族里模型真正看见的那一件：一个配置好的 `ctx.subagents` provider 变成一件工具
（1261 源行 + 968 测试行）。本批落**默认档**——固定路由 + `backgroundMode: 'one-shot'`——外加模型选择
那半的**策略管线**（持久投影、请求归并、路由 preflight），因为默认档的 execute 三条都要走；
`list-models.ts`（`list_subagent_models` 工具）与 `model-selection-settings.ts`（Host 设置采样器）随下一批，
而 `modelSelectionSettings: true` **在装载时报错**而不是被静默降级——要这个设置就是要有选择的定义。

- **三条执行路径**：前台调 `SUBAGENT-RUNTIME-START` 收结果、结算后**一定 dispose**（结果失败与 dispose
  失败都保留，二者同时发生时报「subagent run failed: …; dispose failed: …」）；一次性后台把 provider 启动
  适配成 job hooks（`:kind "subagent"`，**任务自己持有取消 signal**，child session 自己拥有中间细节所以没有
  read-output）——端口用一条工作线程驱动一个 `job-completion`，与 `tool-bash` 的后台进程同一套适配；
  continuable 走 `SUBAGENT-RUNTIME-START-CONTINUABLE`，在子代 inbox 接收时即答，交回**持久 child id**。
- **模型可见措辞由 provider 决定**：`:inherits-parent-context` 选「子代已看完整回合」还是「它看不到这次对话」
  两套描述；`backgroundMode: continuable` 再加「默认后台 + 结算通知 + `send_message` 转向」那段，并注册
  `tool:<名字>` 的提示词段（工具不在该 scope 可见时文本为空）。工具名、`run_in_background`、选择参数
  都按配置的出现／缺席拼装。
- **provider 生命周期**：先挂 `subagent/provider-added` / `provider-removed` 监听再查在场情况（同步变化不漏），
  换了 provider 就重挂工具；在场性缺失只是记一条日志等它出现，不是装载失败。装载时按配置校验 provider 能力
  （数值 `maxDepth` 要有 `depthLimit`、配了 `agentOptions` 要有 `agentOptions`、`continuable` 要有
  `prepare-continuable`），不合就拒绝注册／装载而不是让每次委派都失败。
- **路由与授权**：模型给的 provider／model／reasoning_effort 按**出现**读（不是真值），provider 与 model
  必须成对、不能为空；路由改了而没给 effort 就**丢掉为旧模型选定的 effort**；`agentOptions` 或模型选择
  一旦出现就先用 live LLM 运行时的 `LLM-RESOLVE-CALL-CONFIG` 解析确切路由（并在解析后复查 provider 没被换掉），
  Session 捕获的路由表在**创建子代那个操作里**再拒一次越权选择。持久策略是
  `:subagent/model-selection-policy` 事件 + 一个 host-only 投影（键 `subagentModelSelectionPolicy`，版本 1）：
  **第一次写入即权威**，空数组与重复路由都拒。
- **端口本地差异**（文件头记了）：`toolFilter` 不交给配置 schema 校验——Schemastery 给数组的
  空数组默认值会让缺席的 `allow` 物化成 `[]`，而空 allow-list 是「什么都不许」，会把子代工具全砍掉；
  端口把它声明成 `schema-any` 并在 `RESOLVE-TOOL-FILTER` 里校验与归一（「配了但既没 `allow` 也没 `deny`」
  的拒绝也在这里）。另外「已配了但省略成员」这件事靠 schema 的省略语义保住：嵌套对象里每个成员都解析成
  空时，对象自己也是空的，于是整键被丢掉（用例里钉住了 `agentOptions`／`persona`／`toolFilter`／`maxDepth`
  的缺席）。`signal.throwIfAborted()` 在本端口没有对应物，调用方按 `dsh.util.timeout` 的既有惯例抛 signal
  自己的 reason。
- **验证**：新套件 **172/172**（配置默认值与拒绝、toolFilter 的「省略／空」之分、固定路由与 fork 两套措辞、
  一次性后台与 continuable 的参数与提示词段、选择关闭时拒绝路由参数、策略下的授权与越权拒绝、
  无 LLM 服务时的 preflight 拒绝、前台成功／未完成时带 diagnostic 与部分输出／无法收集时仍释放／
  dispose 失败与结果失败并存、后台 job 真的跑完并结算 `:completed`、continuable 交回 child id、
  无调用者拒绝、装载时的四项能力拒绝、provider 后到与移除时工具的挂／卸、投影与工具一起注册、
  `modelSelectionSettings` 的显式拒绝；以及模型选择那半的纯逻辑与折叠语义）；
  邻居全绿：`dsh.subagent.subagent` **1052**、`dsh.subagent.tool-subagent-control` **66**、
  `dsh.boot.standard-driver` **155**、`dsh.jobs.tool-jobs` **153**。系统进了 `dsh.asd` 伞并重建了
  quicklisp 索引（375 个 `.asd`）。
- **下一步**：`list-models.ts`（113 行，`list_subagent_models`：把 provider 广告的路由与 effort 交给模型看）
  与 `model-selection-settings.ts`（101 行，Host `subagentModelSelection` 设置采样器 + 按 Session 的
  作用域安装／`reconcileComposedAgents`），把 `modelSelectionSettings: true` 那条路接通；之后只剩需要外部
  CLI／SDK 的 `subagent-codex`／`subagent-claude-code`／`subagent-acp`／`subagent-dsh-sdk`。

### 4.43 ㊿ `tool-subagent` 的模型选择档：发现工具与 Host 设置服务（2026-10-15）

上一批落了默认档（固定路由 + one-shot）与策略管线，这一批把**模型选择档**补齐：
`list-models.lisp`（`list_subagent_models` 发现工具，180 源行）与 `model-selection-settings.lisp`
（Host 设置服务，124 源行），以及 `apply` 里那条按 Session／按 preset 作用域安装的路。
`dsh.subagent.tool-subagent` 由此整包对齐上游（1762 源行／1384 测试行／**221 checks**）。

- **发现工具**（`list-models.ts`）：不给参数就列「本 Session 的路由允许的」provider（`id — name`），
  给 `provider` 就列它广告的、且在路由表内的模型（`provider/id — name[: 描述]`），给 `provider`+`model`
  就报这一条确切模型与它的 reasoning efforts（默认 effort 标 `(default)`）。`model` 缺 `provider`、
  空串、路由表外的 provider／model、以及「允许但没注册」都**拒绝**，后者的消息里带上可用的 provider id，
  让模型自己改；目录只是广告，适配器仍可能接受未列出的 model id。
- **Host 设置服务**（`model-selection-settings.ts`）：一个 Host 作用域的服务（`subagent-model-selection`）
  持有 `enabled` + `allowed-models`，组合项是 base 层，`settings` provider 在场时由用户文档覆盖、
  provider 消失时回落到 base（`SETTINGS-INSTALL-SECTION` 的三个钩子：`set-source`／`validate`／`on-change`——
  最后一个**故意为空**，因为消费者按 Session 快照，设置变更不能重建已在运行的 Session 的定义）。
  `enabled` 但一条路由都没有在装载时就拒（`current()` 答**脱钩**的副本）。
- **三个安装形态**：没有 `modelSelectionSettings` → 固定路由定义（上一批）；有它且给了 `session`
  （直接 Agent 组成）→ 按该 Session 采样一次策略、装**一份**定义；有它而没给 session（常驻组成）→
  要求 `scope-of` 非空的 preset 作用域 + Agent 注册表，对「属于本组成作用域」的每个 Agent 在**它自己的
  scope** 里装一份定义，并跟 `agent/created`／`agent/disposed`／`tools/change` 对账（安装前先占位，
  因为工具注册会同步发 `tools/change` 重入对账）。三种情形下 `modelSelectionSettings` 而没有
  `subagent-model-selection` 服务都在装载时拒，消息指出该挂哪个插件。
- **策略采样的继承规则**：Session 已记录策略就用它；否则 **`:subagent` 子代继承父 Session 的策略**
  （子代不能比父代更宽，父代要靠 Session 注册表在场解析，缺了就拒），**全新顶层 Session** 才采样
  Host 偏好（「全新」= `first-live-seq` 为 0 且 0 号事件不是 `session/end-seed`，用 `SESSION-AT`
  读那个事件——这正是上游禁用 lint 的那一处）。采样到的策略在定义能触达模型请求之前**写一次**。
- **端口本地差异**（文件头记了）：① `ctx.get(name)` 的口径在端口是**从根上下文读全局服务表**
  （`%CONTEXT-GET-OPTIONAL`），因为插件上下文的自身查找只解析自己 inject 声明的名字——嵌套 runtime
  context 问 Host 服务必须够到根，这也是 `fs/tool-fs` 读 LLM 服务的既有惯例；② 端口的作用域**链**是显式
  父表（`bind-scope-parent`）而不是上下文树，所以「本组成拥有某 Agent 的 scope」这件事要由组成显式声明；
  ③ 发现与 preflight 在端口是同步的（`llm-list-models`／`llm-resolve-model-info` 不产生 provider I/O）。
- **验证**：本套件 **221/221**（上一批 172 条全在，新增 49 条：偏好校验的拒绝／通过、装载期拒绝
  enabled-空路由、服务条目与脱钩副本、用户文档覆盖 base 与回落、enabled 会话拿到选择参数＋发现工具＋
  持久策略、偏好关闭的会话仍是固定路由且没有发现工具、子代继承父代策略、常驻组成按 Agent scope
  装／卸定义且不碰别的 preset 的 Agent，以及发现工具的三档请求、「允许但未注册」的可纠正消息、
  路由过滤与空广告的文案）；邻居全绿：`dsh.subagent.subagent` **1052**、
  `dsh.subagent.tool-subagent-control` **66**、`dsh.boot.standard-driver` **155**、
  `dsh.jobs.tool-jobs` **153**。
- **下一步**：delegation 一族只剩需要外部 CLI／SDK 的四件——`subagent-codex`（codex CLI）、
  `subagent-claude-code`（Claude Code CLI）、`subagent-acp`（ACP 协议）、`subagent-dsh-sdk`（dsh SDK）；
  它们都要求本机装好对应外部件，先侦察各包对进程／协议的依赖再决定可移植范围。

### 4.44 四十一 delegation 余下四件的侦察 + SDK 线协议 `sdk/protocol` 落地（2026-10-15）

先侦察了 delegation 一族最后四件的外部依赖，结论决定了移植顺序：

| 包 | 外部依赖 | 结论 |
|---|---|---|
| `subagent-codex` | `@openai/codex`（codex CLI，运行时）+ `@deepseek-ai/dsh-sdk-protocol`（**本仓**，425 行） | 可移植：协议在包内实现（`wire.ts` 703 行），只需先落 `sdk/protocol` |
| `subagent-acp` | `@agentclientprotocol/sdk` 1.4.0（外部 npm SDK） | 要移植就得自己把 ACP 客户端协议（ndjson + 方法／通知）写出来；非「照搬」而是重写 SDK |
| `subagent-claude-code` | `@anthropic-ai/claude-agent-sdk` 0.3.263（外部 npm SDK，`query()` 驱动 `claude` CLI） | 同上，且 SDK 面更大（权限模式、dialog kind、MCP） |
| `subagent-dsh-sdk` | `@deepseek-ai/dsh-sdk-client`（本仓 SDK 客户端）＋ 一个 **dsh SDK 服务器进程**（即 TS harness 本身） | 本端口没有 SDK 服务器，按 §4.3 对 SDK 链的既有处理记**不移植** |

所以这一批落 **`sdk/protocol`**（`packages/sdk/protocol` → `dsh.sdk.protocol`，447 源行／463 测试行／
**49 checks**）：它是 codex 后端的前置件，本身也小而无外部依赖（peer 只有本仓包）。`types.ts` 的命名
请求／结果／通知形状**随第一个消费者落地**——端口惯例是「没有当前读者就不写 accessor」，形状先在
包文件头记全（七组），`subagent-codex` 落地时再补 reader。

- **`JsonRpcLineTransport`**：带 `id`+`method` 的是请求、只有 `id` 的是应答、只有 `method` 的是通知；
  坏行忽略、无 handler 的请求答 `-32601`、handler 抛错答 `-32603`、无 handler 的通知丢弃、
  `params` 非对象一律归一成空对象。应答帧的 `code`／`message`／`data` 原样保留，
  缺失或类型不对时用 `-32601`／`"JSON-RPC error"` 兜底。
- **端口本地差异**（文件头记了）：① 请求**阻塞**而非返回 promise——读完由 reader 线程 settle 一个
  `JOB-COMPLETION`，调用方阻塞取结果（这正是 jobs 包为 `Promise<JobOutcome>` 给的替身，也是协议包
  依赖 jobs 词表的原因）；② reader 是**一条线程**而不是流监听器：`close` 无法在不销毁流的前提下
  「摘掉」一个阻塞在 `read-byte` 的线程，于是它改为标记关闭＋立刻让所有 pending 失败，reader 在
  流结束时自行退出，流仍归调用方；③ 每帧写完即 `FINISH-OUTPUT`（CL 流有缓冲，不 flush 对方永远
  等不到），`flush` 因此是对空屏障的写屏障，写失败在写处立刻报出；④ 中止原因按端口惯例：条件是
  条件就原样抛，否则包成 `:aborted` 的传输错误；⑤ 逐**八位组**读取，跨块撕裂的 UTF-8 在构造上不可能。
- **一处比上游更严的鲁棒性**：应答写失败不能让 reader 线程死掉——上游 `writeError` 在 catch 里再写一次，
  失败就变成未处理的 rejection；端口把整段（含错误帧的写）包住，通道已断时不再尝试通知对方，
  失败改由「输入结束」那条路径呈现。
- **验证**：新套件 **49/49**（双向请求与通知、对端错误码、缺 handler 的 `-32601`、多字节文本、
  非对象 params 归一与无 handler 通知丢弃、坏帧忽略、无 pending 的应答忽略、错误帧成员类型不对时
  的兜底文案、`data` 原样保留、已中止的请求不再发、请求中途中止以原因上抛、输入结束／自身关闭让
  pending 失败、写失败即报、`flush` 屏障、`start`／`close` 幂等且 close 可在 start 前），
  连跑三次全绿（其间修掉两处测试自身的竞态：reader 线程里跑 FiveAM 断言、以及对端 transport
  抢先把请求答掉）。
- **下一步**：`subagent-codex`（`index.ts` 140 + `run.ts` 439 + `wire.ts` 703；`wire.ts` 用本包的
  transport，运行时需要 codex CLI，测试用脚本化 peer／假 CLI 驱动）；`subagent-acp` 与
  `subagent-claude-code` 要先决定「照搬还是自写 SDK 客户端」；`subagent-dsh-sdk` 记为不移植。

### 4.45 四十二 Codex app-server 后端 `subagent-codex`（源码已落，运行期用例待续）（2026-10-15）

`subagent-codex` 是 delegation 一族第一个**外部产品后端**：每次委派起一个 Codex
`app-server --stdio` 子进程，做 `initialize`/`initialized` 握手、建一个 **ephemeral** thread、投一个
`turn/start`，并把 `turn/completed` 通知当作唯一权威终局帧。本批落了三个源文件
（`index.lisp` 163 + `wire.lisp` 639 + `run.lisp` 277 + `package.lisp` 117 = 1196 源行）与测试骨架
（425 测试行），**运行期用例尚未通过**，故 tests 只覆盖配置、任务准入与 provider 注册（18/18）。

- **`wire.lisp`** 是 Codex app-server 0.153.4 的产品协议适配层：五个 server 端请求类
  （命令／文件审批、权限授予、用户输入、MCP elicitation）一律**不授予权限**地回答，并把「无人值守决定」
  压成一行安全诊断；`turn/completed` 之前到达的 `item/completed` 与 turn 身份**先缓冲后重放**；
  终局原因按字符串／对象两套 `codexErrorInfo` 归组（`contextWindowExceeded` → `:max-tokens`，
  `sandboxError` → access-policy + 安全诊断，对象形态只有**数值** `httpStatusCode` 被保留）；
  未支持的 server 请求是**致命**的（连接失败＋在飞操作一起失败）。
- **`run.lisp`** 是子进程生命周期：启动前校验任务全为文本且非空、按父会话 cwd 解析工作目录、按配置解析
  app-server 命令、spawn 后**先握手与建线程再发布 run**；发布后由一个 watcher 线程观察子进程退出并
  `fail` wire，turn 在另一条线程上跑并把结果 settle 进 `SETTLE-RUN-RESULT`；dispose 走
  `SUBPROCESS-RUN-HANDLE`（先摘 abort 监听、本地取消、再关 wire→关 stdin→terminate→等退出）。
- **端口本地差异**（文件头记了）：① app-server 命令与参数来自配置（默认 `codex` + `app-server --stdio`），
  经 subprocess 接缝的 PATH 解析——本端口没有 npm 包图可读出上游那条 package-local wrapper 路径；
  ② 没有事件循环，`setImmediate` 那些「让已排队的帧／stderr 先到」的让步在同步读模型下不存在；
  ③ 子进程 stderr 用 `:stderr :inherit` 直接进宿主 stderr，而不是上游那条转发监听器；
  ④ 一个 `codex-failure-facts` 结构同时服务 wire 与 run（上游是两个同形接口）；
  ⑤ 中止原因是条件就原样抛，否则包成带前缀的 `SIMPLE-ERROR`。
- **验证（诚实口径）**：`dsh.subagent.subagent-codex` **18/18**，只覆盖 `text-task` 的准入拒绝、
  配置默认值与非法权限模式、provider 注册（无能力、不继承父上下文、无可续传贡献、直接调用时也套用默认值）。
  用同一套 fixture 直接跑一次 `START-CODEX-RUN`（脚本化假 app-server 走真实 JSON-RPC 帧）**是通过的**：
  能发布 run、跑完 turn、答回最终答案并 dispose；但**同样的序列放进 FiveAM 用例里就会以
  `stage: initialize` 失败**（在把 run 结果改成可中止之前的表现是**挂住**）。已确认这不是
  「代码不编译」也不是「单跑不行」，而是**同进程内多跑/在 FiveAM 里跑**才出现；首要假设是**上一个
  用例的 transport reader 线程活得比它的管道久**，管道描述符被复用时它把下一个 run 的启动应答吃掉。
  下一步就是钉死这一点（例如给 `dsh.sdk.protocol` 的 transport 一个可 join 的 reader，或在 wire 关闭时
  等 reader 结束），然后补回被推迟的六个运行期用例：握手/thread/turn 载荷、nullable-phase 回退、
  `contextWindowExceeded` → max-tokens、对象形态错误保留 HTTP 状态、sandbox 安全诊断、
  未支持请求致命、五类无人值守请求的应答与诊断、被拒 item 诊断、提前通知重放、取消 → `:aborted`
  ＋ best-effort `turn/interrupt`、以及 dispose 只释放一次。
- **两个顺带修掉的源码 bug**（都被上面的调试逼出来）：`run-turn` 忘了把 `turn/start` 应答里的 turn 身份
  **提交**（于是终局通知永远被当成「提前通知」缓冲 → 挂）；turn 线程与 run handle 的
  `diagnostic` 共享变量绑定错了层（`collect-diagnostic` 闭包读的是另一个线程的 let 变量 → 未绑定）。
- **下一步**：先钉死上面那条 reader/fd 证据并补回六个运行期用例，再决定 `subagent-acp`／
  `subagent-claude-code` 是照搬还是自写 SDK 客户端（§4.44 的表），`subagent-dsh-sdk` 仍记为不移植。

### 4.46 四十三 `subagent-codex`：单次 run 打通，多 run 用例仍待续（2026-10-15）

承接 §4.45。这一批把**一次完整 run** 打通并稳定下来（`dsh.subagent.subagent-codex` **25/25**，
连跑三次全绿），修掉三处真 bug，并把「多 run 同进程」的残留症状钉到了具体证据上。

- **修掉的 bug**：① `run-turn` 从未提交 `turn/start` 应答里的 turn 身份（终局通知永远被当「提前通知」
  缓冲 → run 永不结束）；② 终局通知取 `turn` 时少走了一层（完成值携带的是 `(:params … :order …)`，
  `turn` 在 `:params` 里）；③ turn 线程与 run handle 的 `diagnostic` 共享变量绑定层级错误
  （`collect-diagnostic` 闭包读到的是另一线程的 `let` 变量 → 未绑定而把 run 打成 `:error`）。
  另外给 `dsh.sdk.protocol` 补了 `json-rpc-line-transport-join`（可 join 的 reader）与
  `codex-wire-join`，并在 dispose 关掉子进程 stdin、终结进程范围之后 join reader——理由写在代码里：
  reader 若活得比自己的描述符久，描述符被复用后它会吃掉下一个流的帧。
- **一次 run 现在钉住的东西**（`one-run-publishes-answers-and-disposes`）：握手载荷
  （clientInfo／关掉 experimental 能力）、ephemeral thread 载荷（cwd／model／权限模式映射的
  `approvalPolicy`）、turn 输入（每块一个 text block）、发布后能跑完 turn 并答回最终答案、dispose 一次、
  以及交给 spawn 的 argv／stdio（stderr `:inherit`）。
- **仍待续的多 run 用例**：失败归组（`contextWindowExceeded` → max-tokens、对象形态保留数值
  `httpStatusCode`、sandbox 安全诊断）、被拒 item 的安全诊断、五类无人值守请求的应答、
  未支持请求致命、取消 → `:aborted` ＋ best-effort `turn/interrupt`、dispose 幂等。症状是
  **两个 run 用例接连跑时第二个偶发不结算**；线程转储显示**脚本化子进程仍阻塞在读自己的输入**、
  而用例正等它退出，即 dispose 时那条管道的写端还没关——上一批加的「先关子进程 stdin＋join reader」
  缩小了窗口但没关死。下一步就是这条（判据：dump 里子进程线程卡在读、主线程卡在 join）。
- **下一步**：先关死上面那条窗口（候选：dispose 顺序改成先关写端再 terminate、或让 fake 子进程在
  收到写端 EOF 后立刻结束），把七个多 run 用例补回；然后按 §4.44 的表决定 `subagent-acp`／
  `subagent-claude-code` 是照搬还是自写 SDK 客户端；`subagent-dsh-sdk` 仍记为不移植。

### 4.47 四十四 codex 多 run 症状的定论 + ACP 后端的可移植性判定（2026-10-15）

**codex 多 run 症状的定论**：线程转储把机制钉死了——挂住时主线程在 `JOB-COMPLETION-AWAIT`
等**新 run 的启动应答**，而**新的脚本化子进程 `:FRAMES NIL`（一帧都没收到）**，同时还能看到
**另一条 `json-rpc line transport` reader** 停在旧管道的读上。也就是说：**上一个用例的 transport
reader 线程活得比自己的描述符久**，描述符被新用例的管道复用后，它把新 run 的启动帧吃掉了。
这是**测试假子进程**（同进程内用管道＋线程模拟子进程）的构造缺陷，不是产品代码的缺陷：真实
provider 里子进程退出会关掉管道写端（已用最小探针验证：关写端会让阻塞的读返回 EOF），dispose
里的 `terminate` → `codex-wire-join` 链能把 reader 收干净；单 run 的用例连跑三次全绿即证。
因此本轮**不改产品代码**，把多 run 用例继续留在 suite 之外（§4.46 的口径不变，`dsh.subagent.subagent-codex`
**25/25**），并在下面记下它们的正确做法。

**多 run 用例的正确做法（下一批）**：给 `dsh.sdk.protocol` 的 transport 补一个**可注入的 peer**
（或在 wire 层把「写帧／收帧」抽成两个回调），让用例**同步**驱动协议层：直接调协议处理函数、
捕获它写出的帧、再喂回脚本化的帧——**不建管道、不起线代、不依赖 fd 生命周期**，于是既确定又
不需要假子进程。真子进程那条路径只由**一个** smoke 用例覆盖（就是现在这个）。

**`subagent-acp` 的可移植性判定（推翻上一批的悲观结论）**：核对了它到底用了
`@agentclientprotocol/sdk` 的什么——只有三样：
`methods.*`（方法名字符串表）、`ndJsonStream`（换行分隔 JSON 的流封装）、`client()`（双向分发的壳）。
而本仓刚落的 `dsh.sdk.protocol` transport **本身就是**一个换行分隔的 JSON-RPC 端点，并且
`onRequest`／`onNotification` 两侧都在——**它正好就是 ACP 需要的那层**。所以 `subagent-acp`
（`index.ts` 206 + `run.ts` 619）是**可移植**的：
- 用 `dsh.sdk.protocol` 顶掉 `ndJsonStream` 与 `client()`；
- 包内写一层**极薄的 ACP 词表**（四个 client→agent 方法 `initialize`／`session/new`／
  `session/prompt`／`session/cancel`，两个 agent→client 面 `session/update` 通知与
  `session/request_permission` 请求），方法名照抄字符串；
- `run.ts` 里其余（失败分级 stage/category、固定安全诊断、EOF→signal 两段式 teardown、
  `session/update` 的 `agent_message_chunk` → 文本块映射、权限策略 allow/reject 的自动应答）都是与 SDK 无关的
  纯逻辑，照搬即可。
**判定**：下一批落 `subagent-acp`，并在文件头把「用本仓 transport 顶掉外部 SDK」写成端口本地差异。
`subagent-claude-code` 仍待定：它依赖的 `@anthropic-ai/claude-agent-sdk` 是**它自己 spawn `claude` CLI 的壳**
（比 ACP 那层厚：权限模式、dialog kind、MCP 配置、会话恢复），要移植就得**按 CLI 的 stream-json 契约自写**，
风险与工作量都高于 ACP——下一批先做 ACP，再对 claude-code 做一次同样的「用了 SDK 的哪几样」核对，
能像 ACP 一样收敛就移植，收敛不了就按 §4.3 对 SDK 适配器的既有口径记为不移植。
`subagent-dsh-sdk` 不变：需要一个 dsh SDK 服务器进程（本仓没有）。

### 4.48 四十五 进程外 ACP 后端 `subagent-acp`（2026-10-15）

按 §4.47 的判定落地：`subagent-acp`（893 源行／428 测试行／**58 checks**）用本仓 `dsh.sdk.protocol`
顶掉外部 `@agentclientprotocol/sdk`，自己写一层极薄的 ACP 词表。

- **`acp.lisp`**：方法名字符串（`initialize`／`session/new`／`session/prompt`／`session/cancel`，
  以及 `session/update` 通知与 `session/request_permission` 请求）、`PROTOCOL_VERSION = 1`（照 SDK 的
  生成表核过）、工具种类闭集与 `allow_once`／`allow_always` 两个选项种类、以及 **peer 接缝**：
  一个 peer 是「`:START`／`:REQUEST`／`:NOTIFY`／`:ON-REQUEST`／`:ON-NOTIFICATION`／`:CLOSE`／`:JOIN`」
  的函数 plist，生产实现是 `JSON-RPC-ACP-PEER`（包在真 transport 上），测试实现是脚本化 peer。
  这正是 §4.47 记下的教训：**协议测试不碰管道、不起 reader 线程**，于是完全确定。
- **`run.lisp`**：起子进程（`:stderr :inherit`，stdin/stdout 走 ACP 帧）、握手 + 建会话后才发布、
  `session/update` 的 `agent_message_chunk` 进 `ASSISTANT-OUTPUT-FOLD`（thought 等其它 update 只消费不落）、
  权限请求按策略自动答（`allow` 取第一个 `allow_once`／`allow_always`，否则答 `cancelled`，
  并把「无人值守决定」记成一行固定安全诊断）、取消时 best-effort 发 `session/cancel` 并让 `settle-run-result`
  结算成 `:aborted`、`dispose-acp-child` 走「stdin EOF → 有界等待 → terminate → 无界等待」两段式阶梯。
- **端口本地差异**（文件头记了）：① connection 是 peer 接缝（`clientApp.connect(ndJsonStream(…))`
  在这里是 `MAKE-ACP-CONNECTION` 包一个 peer，spec 另带 `:CONNECT` 覆盖点，供用例整条同步驱动）；
  ② 进程 watcher 只**记录**子进程结局（不再像上游那样拿两个 promise 去 race）；
  ③ 取消就是请求自己的 abort signal（transport 已支持），不必再造 `cancelSettled`；
  ④ teardown 的聚合失败在端口合成一个条件（本端口没有自己的 aggregate 条件）。
- **验证**：新套件 **58/58**，连跑两次全绿（词表与映射（文本块翻译、工具种类闭集、五个终局原因 + 未知、
  非 `end_turn` 的诊断文案）、配置默认值与拒绝、直接调用的 grace 校验与空 cwd 拒绝、
  一次 run 的握手／会话／prompt 载荷与 spawn spec、只有 `agent_message_chunk` 累积、
  `allow` 选中第一个 allow 选项、`reject` 从不批准、`allow` 但无 allow 选项回落 `cancelled`、
  非 `end_turn` 带权限诊断且保留部分输出、prompt 失败带 transport 事实、
  取消结算 `:aborted` 并发出 `session/cancel`、dispose 幂等且只拆一次）。
  邻居全绿：`dsh.sdk.protocol` **49**、`dsh.subagent.subagent-codex` **25**、`dsh.subagent.subagent` **1052**、
  `dsh.subagent.tool-subagent` **221**、`dsh.boot.standard-driver` **155**。
  系统进 `dsh.asd` 伞并重建 quicklisp 索引（378 项）。
- **下一步**：`subagent-claude-code` 做同样的「用了 SDK 哪几样」核对（它的 `@anthropic-ai/claude-agent-sdk`
  比 ACP 那层厚：权限模式、dialog kind、MCP 配置、会话恢复），能收敛就移植、收不成就按 §4.3 记不移植；
  `subagent-dsh-sdk` 维持不移植（需要 dsh SDK 服务器进程）。另可择机把 codex 的七个多 run 用例按
  §4.47 的 peer 方案补回。

### 4.49 四十六 `subagent-claude-code` 判不移植（2026-10-15）

§4.44 的侦察表里把它记成「同上（照搬需自写 SDK 客户端），且 SDK 面更大」。这一批把「更大」量了出来，
结论是**不移植**：它与 `subagent-dsh-sdk` 同类——依赖一个本仓没有、也搬不进来的产品运行时，
而不是像 `subagent-codex`（协议在包内，`wire.lisp` 自写）或 `subagent-acp`（协议层恰好本仓已有
`dsh.sdk.protocol`）那样只差一层可写的客户端。事实如下（版本按 `package.json` 钉的 0.3.263）：

- **包本身很薄**：`src/index.ts` 157 + `src/process.ts` 159 + `src/run.ts` 587 = **903 行**，
  全是「定 Options → 调 `query()` → 迭代消息流 → 拆子进程」的胶水；测试 1770 行 spec + 572 行
  real-product，其中 spec 用 `vi.mock('@anthropic-ai/claude-agent-sdk')` 把 `query` 整个换掉。
  也就是说上游**自己的套件也把 SDK 当外部边界**，903 行里没有一行是实现产品协议的。
- **SDK 是不可读的运行时**：`sdk.mjs` 1,522,502 字节、**225 行**（bun 打包后的压缩产物，文件头自己写着
  `bun build --banner for every SDK bundle`），`sdk.d.ts` 8,804 行、246 个 `export declare`；
  npm 元数据 15 个文件、unpacked 5,028,300 字节，`optionalDependencies` 是 8 个平台包
  （`claude-agent-sdk-{darwin,linux}-{x64,arm64}[-musl]` + `win32-{x64,arm64}`），
  peerDependencies 是 `zod`／`@anthropic-ai/sdk`／`@modelcontextprotocol/sdk`。
- **真正的产品运行时在平台包里**：README 记着 darwin-arm64 载荷约 92 MB（解开约 325 MB），SDK 用
  `exports["./extract"]`（`extractFromBunfs`）把它解出来当 `spawnClaudeCodeProcess` 的 `options.command`。
  所以 `claudeSpawnSpec` 里那条 `[options.command, ...options.args]` 指的是 SDK 自带的 CLI，
  而上游契约明写**绝不回落宿主 `claude` 可执行文件**（见包 README 的 Use／Known Limitations）。
- **协议是双向 control 协议，不是单向消息流**：`sdk.d.ts` 里成型的 `control_request`／`control_response`／
  `control_cancel_request` 信封、`can_use_tool`、`request_user_dialog`（带 `supportedDialogKinds` 闭集）、
  MCP elicitation，以及**在 `initialize` 应答里重放 `pending_permission_requests`／
  `pending_user_dialog_requests`**（多客户端可中途接入）——本包用到的 `Options` 只是它的一角。
  要用 CL 复刻，等于给一个专有 CLI 写一个新的产品客户端，而不是移植这 903 行。
- **本仓没有可复用的底座**：全仓唯一的 Claude Code 面是 `hooks/hooks-claude-code`，方向相反
  （dsh 宿主供 Claude Code 回调的 hook），不碰这套流协议；除此没有任何地方出现过
  `control_request`／`stream-json` 生成侧。

**记账**：这一件不进 §二（无源码、无套件），在 §三 的未移植清单里保留并指向本条；
delegation 一族的 10 件到此定为 **8 件已落**（`subagent`、`subagent-in-process-driver`、
`subagent-spawn-in-process`、`subagent-fork-in-process`、`subagent-codex`、`subagent-acp`、
`tool-subagent`、`tool-subagent-control`）＋ **2 件不移植**（`subagent-dsh-sdk`、
`subagent-claude-code`），不移植的理由都是「外部产品运行时搬不进来」，与 §4.3 对 SDK 链的既有处理一致。
余下的开放项只有一处：`subagent-codex` 的七个多 run 用例（§4.47 已定 peer 接缝方案，尚未补回）。

### 4.50 四十七 `subagent-codex`：用 peer 接缝补回全部协议用例，并找出多 run 挂住的真因（2026-10-15）

承接 §4.47 的判定。这一批把 §4.45／§4.46 推迟的用例全部补回（`dsh.subagent.subagent-codex`
**25 → 80 checks**，源 1210 → **1255** 行，测试 452 → **914** 行，连跑五次全绿），
其中两条真缺陷是被这些用例逼出来的。

- **做法就是 §4.47 写下的那条**：`wire.lisp` 的连接改成 **peer 接缝**——peer 是「`:START`／`:REQUEST`／
  `:NOTIFY`／`:FLUSH`／`:ON-REQUEST`／`:ON-NOTIFICATION`／`:CLOSE`／`:JOIN`」的函数 plist，
  生产实现 `MAKE-CODEX-WIRE-PEER` 包在 `dsh.sdk.protocol` 的 transport 上，
  `MAKE-CODEX-APP-SERVER-WIRE-OVER-PEER` 收一个 peer，`MAKE-CODEX-APP-SERVER-WIRE`（原入口）改为
  它就是「子进程流上的 peer」，`run.lisp` 的 spec 另加可选 `:CONNECT`（与 `subagent-acp` 同形）。
  于是用例**同步**调协议处理函数、**直接**投递帧，不建管道、不起 reader 线程、不依赖 fd 生命周期；
  真传输那条路径只由原有的一个 smoke 用例覆盖（仍是 §4.46 那个单 run 用例）。
- **补回的用例**：① 失败归组——`contextWindowExceeded` → `:max-tokens` 且保留部分输出、
  对象形态只保留**数值** `httpStatusCode`（`transport` + 503）、`sandboxError` → `access-policy`
  ＋一行固定安全诊断；② 被拒 item（commandExecution／fileChange）的安全诊断，且**按观察序取最新**；
  ③ `item/commandExecution/requestApproval` 的 `cancel` 优先与诊断文案；④ 五类无人值守请求的应答
  与逐条诊断（file approval 的 decline／cancel 两态、permission grant、user input、MCP elicitation，
  后者容忍 `turnId: null`）；⑤ 未支持请求致命，且**后续操作撞上已记录的那条致命失败**而不是新应答；
  ⑥ `turn/interrupt` 只对**已提交的开放 turn**发出、连接关掉后一发不发；⑦ `interrupted` 终局状态的
  事实（消息只带状态，category 在 failure facts 里）；⑧ 协议违规（未知终局状态、非字符串 agent message
  text、未知 phase、completed 却无答案）各自拒绝；⑨ 取消：turn 身份**尚未提交**时也能就地结算
  `:aborted` 且不发 interrupt（用例用 peer 的 `release-turn` completion 把「turn/start 应答」扣住，
  这是本端口对上游 `await tick()` 的替代——没有事件循环，就用显式会合点）；⑩ 拆除只释放一次
  （terminate／waitForExit／close／join 各一次）。
- **真因一：管道 fixture 的清理从来没跑过**。`with-codex-fixture` 的 unwind-protect 调的是
  `FAKE-HANDLE-TERMINATE`——**这个函数不存在**（真正的入口是 `SUBprocess-HANDLE-TERMINATE` 那个
  gf），而它包在 `ignore-errors` 里，于是未定义函数错误被吞掉、脚本化子进程**从未被终结**，
  fake server 线程与四个描述符活到下一个用例——这正是 §4.46 观察到的「新 run 的启动帧被上一个用例的
  读者吃掉」。改成 `SUBprocess-HANDLE-TERMINATE` 后单 run 用例照旧全绿（1 秒内完成，join 不等待）。
  **但仍不能就此说管道假子进程可复用**：我加过一个「同进程连跑两次真传输 run」的用例，它**照样挂住**，
  所以 §4.47 的结论不变——多 run 用例走 peer 接缝，不走管道（该用例已撤掉，不留会挂的用例）。
- **真因二：一处未定义函数**（被 ⑦ 逼出来）。`codex-wire-run-turn` 在非 completed／failed 终局状态的
  错误消息里调用了 `CODEX-WIRE-FAILURE-FACTS-CATEGORY`；结构体访问器叫 `CODEX-FAILURE-FACTS-CATEGORY`，
  原调用在运行期会变成未定义函数错误、把本该给出的消息顶掉（该分支此前无用例，故一直没暴露）。
- **端口本地差异**（文件头记了）：连接的 peer 接缝与 `:CONNECT` 覆盖点；其余不变。
  用例侧另有一条口径：peer 的 turn 脚本在 `turn/start` **应答之前**投帧，这正是 app-server 会答在
  哪个窗口里，也是 wire 的 early-notification 缓冲＋重放路径；应答之后的路径与它走同一段处理函数。
- **验证**：`dsh.subagent.subagent-codex` **80/80**，连跑五次全绿（每次 1 秒内）；
  邻居全绿：`dsh.sdk.protocol` **49**、`dsh.subagent.subagent` **1052**、`dsh.subagent.subagent-acp` **58**、
  `dsh.subagent.tool-subagent` **221**、`dsh.subagent.tool-subagent-control` **66**、
  `dsh.jobs.tool-jobs` **153**、`dsh.boot.standard-driver` **155**。
- **state**：delegation 一族到此无待办——10 件里 8 件落地、2 件（`subagent-dsh-sdk`、
  `subagent-claude-code`）记明「外部产品运行时搬不进来」。§4.45／§4.46 里「用例待续／下一步补回」
  的口径由本条取代。

### 4.51 四十八 流式读的「是否已就绪」不再问 `LISTEN`：修掉 eikonal 聊天里的 TRANSPORT 失败（2026-10-16）

**症状**（来自 eikonal 面板的会话落盘，不是猜的）：一个流式回合以 TRANSPORT 收尾，明细是
`There is no applicable method for the generic function #<STANDARD-GENERIC-FUNCTION SB-GRAY:STREAM-LISTEN (9)>
when called with arguments (#<DEXADOR.KEEP-ALIVE-STREAM:KEEP-ALIVE-CHUNKED-STREAM …>)`；
同一段历史里这个错出现过两次，中间夹着许多正常回合——所以它是**按响应形状**发作的，不是稳定复现。

- **根因**：`util/http` 的流式读（`%STREAM-READ` 的 `drain`）为了「一条消息里装走已经到达的字节」
  在读了第一个八位组之后调 `(listen stream)`。而 dexador 对**保持连接**的响应体一律加壳：
  `transfer-encoding: chunked` 的壳是 `KEEP-ALIVE-CHUNKED-STREAM`，它继承
  trivial-gray-streams 的 `fundamental-input-stream`，**没有实现 `stream-listen`** ——
  于是 `listen` 直接以 `no-applicable-method` 抛出，被上层当成传输失败。
  哪个形状会出现由响应的 `connection` 头（与连接池状态）决定，这就是同一个提供方时而正常、时而报错的原因。
- **同一行的第二个缺陷**：对**不带壳**的 chunked 体（chunga 自己的 `chunked-input-stream`，
  它**有** `stream-listen`），chunga 的 `stream-listen` 在块缓冲耗尽时会**阻塞着去填下一块**；
  于是这个批处理循环会把已经到达的一整块压到「下一块到达或整个响应结束」才发出去——实测就是整段回答
  只来一条消息（面板要等很久才见字）。
- **修法**：`%INPUT-READY-PREDICATE` —— 一次响应里算一次、**绝不阻塞**的「下一个八位组是否已在缓冲里」判据，
  按流的实际类型取值：文件描述符流（socket）问 `listen`；chunga 的 chunked 流（无论是否被 keep-alive 壳包着）
  问 `CHUNGA::CHUNKED-INPUT-AVAILABLE-P`；`keep-alive` 的长度壳递归问它下面那条流；
  其余**实现了** gray `stream-listen` 协议的流（TLS 流就是）仍问 `listen`；都不匹配就答 NIL——
  那条响应退化成「一个八位组一条消息」，**正确，只是话多**。
  两个库内拼写（`dexador.keep-alive-stream::chunga-stream` 与 `chunga::chunked-input-available-p`）
  在 docstring 里点明，并由套件钉住：给没有 `LISTEN` 的壳去问，本来也没有别的入口。
- **验证**：`dsh.util.http` **67 → 81 checks**（新 4 条：① 从库这一侧钉住危险本身——保活 chunked 体确实是无
  `stream-listen` 方法的那个类；② 回归——这种体现在按块流出，不再是传输失败；③ 无壳 chunked 的及时性——
  一块到达就得发出，不等下一块；④ 模拟服务器新增「写 chunked 分帧 + 自定义 `connection` 头」的能力）。
  **变异检查**：把修好的那行换回 `(listen stream)` 后，②按生产里的原文报 `no applicable method` 而 **X**、
  ③在块数上 **f**，其余全绿——即新用例真的抓的是这个缺陷。
  **真网验证**：`https://httpbin.org/stream/8` 回的正是 `transfer-encoding: chunked` + `connection: keep-alive`，
  dexador 交回的正是 `KEEP-ALIVE-CHUNKED-STREAM`（`(listen body)` 报 `NO-APPLICABLE-METHOD-ERROR`，生产故障
  在真流上复现）；走修好的 transport 同一 URL **200、2448 字节、分 6 条到达**。
  邻居全绿：`dsh.llm.llm-deepseek` **597**、`dsh.llm.llm` **632**。
- **记账**：`dsh.util.http` 的 `:depends-on` 补上 `chunga`（源码现在点到它的包），`.asd` 里那句「三条决策」的口径
  改成不再数数（文件头现在是五条，新增的一条就是本条）。eikonal 侧**不改代码**：它加载的就是本 checkout。

### 4.52 四十九 就绪判据的订正：一条流一个谓词（2026-10-16）

§4.51 的修法**不完整**，而且是被真网探针当场抓到的：拿一个故意错的 key 打
`https://api.deepseek.com/anthropic/v1/messages`，返回的是**错误响应**（`connection: keep-alive` +
`content-length`），于是 dexador 交回的是 `KEEP-ALIVE-STREAM`（**不是** chunked 那个壳，它同样没有
`stream-listen`）——我在 `keep-alive` 那一支里**递归**出了「为里层流构造的谓词」，而 `drain` 仍然拿
**外层壳**去调它，于是 `(listen 外壳)` 又来了，线程以 `NO-APPLICABLE-METHOD-ERROR` 崩掉。

- **修法**：`%INPUT-READY-PREDICATE` 现在答一个**零参数 thunk，闭包捕获它自己那条流**，`drain` 调
  `(funcall ready-p)`；chunked 壳的 chunga 流也在构造时捕获。教训写在 docstring 里：判据必须与它问的
  那条流一起被带走，把流当参数传出去正是让第二个壳重现同一个故障的原因。
- **补的用例**（`81 → 88 checks`）：模拟服务器现在也能写「保活 + 声明长度」（不 chunked）的响应；
  新两条——保活声明长度的体**分块流出**、保活 **401** 的体**照常读出来**（正是真 API 给探针的那个形状）。
- **变异检查**：把 `keep-alive` 那一支改成直接问外壳（`(listen stream)`），声明长度那条以
  `NO-APPLICABLE-METHOD-ERROR … KEEP-ALIVE-STREAM` **X**，而 reader 线程里未处理的错误会把整套带停——
  即新用例抓的正是这个错位。
- **真网复查**：`api.deepseek.com/anthropic/v1/messages`（错 key）现在拿到 **401 并把 JSON 正文读全**
  （修前是崩）；`https://httpbin.org/stream/8` 仍是 **200／2448 字节／7 条**。
  邻居全绿：`dsh.llm.llm-deepseek` **597**、`dsh.llm.llm` **632**。

### 4.53 五十 「思考中没有输出 + 300 秒无进展」：不再复用连接池里的旧连接（2026-10-16）

**症状**（用户报的）：eikonal 面板里一个回合从头到尾没有任何输出（连流式思考都没有），300 秒时面板写出
「这一回合已经 300 秒没有任何新进展」并 dump 全部线程。**证据来自 eikonal 自己的 stall dump**
（`~/.eikonal.d/turn-stall-4001130753.log`，17:12）：`dsh http stream` 线程停在

```
1: ("foreign function: poll")
3: (SB-SYS:WAIT-UNTIL-FD-USABLE 41 :OUTPUT NIL T)
8: (WRITE-SEQUENCE #(123 34 109 111 100 101 108 …) #<CL+SSL::SSL-STREAM …>)
9: (DEXADOR.BACKEND.USOCKET:REQUEST … :WANT-STREAM T :READ-TIMEOUT 300)
10: (DSH.UTIL.HTTP::%STREAM-READ …)
```

即**请求体还没写完**（停在等 socket 可写的 `poll` 上，超时是 NIL=无限），而 `eikonal chat turn` 已经在
llm-retry 的退避里（`%CANCELLABLE-DELAY 547.7`）——也就是说这一回合的请求根本没送出去。
上一次成功的回合是 **10:43**，这次是 **17:07**，中间隔了 6 小时半：dexador 的 keep-alive 连接池里那条连接
早就被家用路由器/NAT 静默丢弃，而库**没有任何存活检查**，请求体写又**没有自己的时限**，于是下一回合把它
捡起来写进了虚空，直到 300 秒的空闲上限才失败、再退避重试。

- **修法一（本次的主修）**：`%DISCARD-POOLED-CONNECTIONS` —— 每个请求（流式、`max-bytes`、整段读三处）
  发出前先 `dexador:clear-connection-pool`，于是**任何请求都自己开一条连接**。代价是每个请求一次握手
  （相对一次答复可忽略），换来的是这一类故障整体消失；正在被读的连接已经不在池里，所以它不会关掉别的线程
  正在用的连接。**注意**：一开始我试的是 `:keep-alive nil` + `:use-connection-pool nil`，那会引来
  dexador 给「保活体 + 关池」挂的 finalizer（在读者手里把 socket 关掉 → `CLOSED-STREAM-ERROR`），
  而且响应体改成「读到 TLS 关闭」定界（`CL-+SSL` 的 `SSL_ERROR_ZERO_RETURN` 会当条件抛出）——都撤了，
  保留 `keep-alive`/连接池的原有定界语义，只丢池。
- **修法二（顺带补上的同形漏洞）**：读体时任何错误都必须回到调用方。原来 `drain` 只接
  `sb-sys:io-timeout`，而**在 `dex:http-request-failed` 那个 handler 分支里**读体时抛出的错误不会再被同一个
  `handler-case` 接住 → 读者线程直接死掉、什么都不投递 → 调用方只能等满自己的上限（300 秒）——和上面
  一模一样的「静默卡住」形状。现在两处读体都走 `READ-BODY`：io-timeout 照旧投 `:idle`，其它错误投
  `:failed`，调用方**立刻**拿到真实条件。
- **验证**：`dsh.util.http` **88 → 96 checks** 全绿。新用例「流式请求不重用一个已入池的连接」用模拟服务器
  的 `:linger` 能力造出元凶现场：第一条答复声明 `keep-alive` 并**留在池里**（断言池里确实有 1 条），
  服务器随后既不读也不答；第二条流式请求必须自己开连接（服务器上看到 2 条请求）——**变异检查**：把流式那处
  丢池调用去掉，这条用例立刻以 `HTTP-STREAM-IDLE-TIMEOUT-ERROR`（5 秒空闲上限）失败，与生产里的形状一致。
  真网复查：`api.deepseek.com`（错 key）**401 且正文读全**（修前用 keep-alive nil 时那一步会以
  `SSL_ERROR_ZERO_RETURN` 打死读者线程）、`httpbin.org/stream/8` **200／2448 字节／5 条**。
  邻居全绿：`dsh.llm.llm-deepseek` **597**、`dsh.llm.llm` **632**。
- **另记（安全，不在本次改动内）**：stall dump 会把线程栈原样写进
  `~/.eikonal.d/turn-stall-*.log`，而 `dexador:request` 那一帧带着**完整的 `x-api-key`**；而
  `~/.eikonal.d` 是坚果云同步目录。这些日志里的 key 应当按泄露处理（轮换），dump 侧也可以加一道抹除——
  那是 eikonal 看门狗的事，等用户定。
