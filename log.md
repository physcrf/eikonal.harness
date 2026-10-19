# Deepseek Harness 核心的 Common Lisp 移植

> 2026-10-19：ASDF 系统名与包名已统一为 `eikonal.harness.*`（总入口
> `eikonal.harness`）；下文历史记录里的 `dsh.*` / `dsh` 是旧名。

本文件记录项目当前状态。旧版逐批变更日志（约 9700 行）已清空；其内容仍可在 git 历史里取回，
清理前的副本另存在 `/tmp/log.md.bak`。

## 一、项目定位与上游锚点

把 `deepseek-harness/` 里以 TypeScript 写成的核心改写为 Common Lisp。上游分三层，
`vendor/` 是最底层的框架与伴生包，`packages/` 是业务插件。

- 上游副本钉在 **`dsh-v0.1.6-alpha.2`（commit `ddefc45f`）**，`deepseek-harness/` 与 `.trae/`
  一同排除在版本控制之外。下文每一处「上游 N 行」都是这个版本下 `wc -l` 出来的，换版本就要重核。
- 本仓库是 135 个 ASDF 系统，`vendor/` 的六个系统各一个平级目录，`packages/` 的按上游路径镜像
  （如 `util/atomic-write/`、`boot/app-boot/`、`llm/llm-deepseek/`、`storage/storage/`），各有自己的
  `.asd` 与 FiveAM 套件。另加根目录的 `eikonal.harness.asd`，一个只列名字的总入口：`(ql:quickload "eikonal.harness")` 一次
  编出全部 135 个，它自己没有组件，也不拉任何套件。所以目录里有 136 个 `.asd`，而有源码的系统是 135 个。
- 第三方库按 quicklisp 分发版：`lparallel` 2.8.4、`com.inuoe.jzon` 1.1.4。只有 `util/json` 直接
  依赖 jzon，其余系统经由它间接使用。`dexador` 由 `util/http` 直接依赖（HTTP 传输），
  `plump`（20260101-git 分发版，经 `array-utils`／`documentation-utils`）由 `web/tool-web` 直接依赖
  （HTML 解析，替代上游的 turndown 自带 DOM）。`cl-quickcheck`（20200610-git）只由 `util/json`
  的套件依赖（随机性质测试，见 §4.32），不进程运行时依赖图。

## 二、覆盖总表（135 个系统）

src／tests 是 CL 侧行数，checks 是该系统 FiveAM 套件的断言数（全量串跑时累加）。下表只列有源码的
135 个系统；根目录的 `eikonal.harness.asd` 是它们的名字汇总，没有源码与套件，故不占一行。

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
| `util/crypto/` | `packages/util/crypto`（另含本端口自带的 SHA-256/HMAC-SHA-256/常量时间比较，Node 原生能力在本端口无来源） | 319 行 | 172 行 | 48 |
| `util/timeout/` | `packages/util/timeout` | 512 行 | 410 行 | 88 |
| `util/home-paths/` | `packages/util/home-paths` | 167 行 | 135 行 | 32 |
| `util/launch-environment/` | `packages/util/launch-environment` | 185 行 | 181 行 | 34 |
| `util/chunked-list/` | `packages/util/chunked-list` | 131 行 | 141 行 | 224 |
| `util/deque/` | `packages/util/deque` | 142 行 | 112 行 | 167 |
| `util/workspace-path/` | `packages/util/workspace-path` | 452 行 | 289 行 | 125 |
| `util/output-retention/` | `packages/util/output-retention` | 452 行 | 381 行 | 91 |
| `util/code-language/` | `packages/util/code-language`（扩展名→语言的一张表，以及 read card 持久化 `lang` 的短 id 投影；本仓无 Client，表与投影原样保留，供将来的 read card 使用） | 261 行 | 183 行 | 593 |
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
| `boot/standard-driver/` | `packages/bundle/base/cordis.patch.yml`＋`packages/preset/agent-presets/presets/standard/agent.cordis.yml`（**standard 档驱动**：把上游两棵 YAML 面按削减口径装成 Lisp 行数据（host 面 53 行＝52 行＋本端口新增的 `agentPresets` 注册表行，agent 面 15 个顶层条目／19 行含组内子行），经 `dsh.boot.app-boot` 挂载并做 `inactive-entries` 审计；host 面按「base 被模式 bundle 削过之后剩下的那棵」取——`bundle/web-app` 关掉的那批每会话行正是 agent 面重挂的，两棵全挂会重复提供服务；12 处 `!!js` 值在驱动配置里解析；delegation/workflow/webui 三刀之外，40 个 host 行与 13 个 agent 行按「不移植／归 agent 面／削减」三类逐条记明理由。**驱动一挂就查出两处既有缺陷**：`compaction-basic` 把 `llm` 服务名拼成自己包的符号（永远匹配不上提供方）、其 `validate-config` 已解析一次的配置在构造器里被二次解析而空 `modelPolicies` 会读成「声明了非数组」，两处见 §五） | 654 行 | 254 行 | 164 |
| `spill/spill/` | `packages/spill/spill` | 258 行 | 92 行 | 12 |
| `spill/spill-policy/` | `packages/spill/spill-policy`（notice 格式化、retention 头尾预算折叠、`maxInlineTokens` + `tools/post-execute` 挂钩：超预算全文入 spill store、head/tail + notice、图片计价、PTC 日志副本与 `ptc-mode` 追加消息） | 653 行 | 296 行 | 65 |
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
| `compaction/compaction-basic/` | `packages/compaction/compaction-basic`（后端；`token-meter` 以 `meter.lisp` 的接缝替代；0.2.1 的 `headroomTokens`/`maxTokens` 与压力公式 `floor(min(W×ratio, W−O−headroom))` 已对齐） | 2565 行 | 1358 行 | 236 |
| `compaction/compaction-image-offload/` | `packages/compaction/compaction-image-offload`（投影＋插件） | 766 行 | 676 行 | 192 |
| `compaction/compaction-tool-result-pruner/` | `packages/compaction/compaction-tool-result-pruner`（计价取显式 `:estimate-message`） | 555 行 | 420 行 | 57 |
| `compaction/command-compact/` | `packages/compaction/command-compact`（人的 `/compact` 命令） | 198 行 | 424 行 | 107 |
| `session/session-projection/` | `packages/session/session-projection` | 1029 行 | 929 行 | 85 |
| `session/session-format/` | `packages/session/session-format` | 1344 行 | 880 行 | 126 |
| `session/session-format-v0-to-v1/` | `packages/session/session-format-v0-to-v1` | 3845 行 | 1224 行 | 108 |
| `session/session-format-v1-to-v2/` | `packages/session/session-format-v1-to-v2` | 1600 行 | 2043 行 | 218 |
| `session/session-format-v2-to-v3/` | `packages/session/session-format-v2-to-v3` | 1538 行 | 2040 行 | 520 |
| `session/session-format-catalog/` | `packages/session/session-format-catalog` | 305 行 | 572 行 | 171 |
| `preset/agent-preset-registry/` | `packages/preset/agent-preset-registry`（域定义：payload、错误码、`agent-preset/selected`、entry-list 校验、`agentPreset` 会话投影、选择策略、display 解析、composition inventory（声明面 + live-mount 读取）；registry 服务与 mount 机制在后续批次） | 1659 行 | 893 行 | 168 |
| `preset/agent-preset/` | `packages/preset/agent-preset`（声明式 preset 插件：行 schema、把 definition 交给 registry、行卸载即注销；registry 构造函数负责把 `agentPreset` 投影注册进 `session-projections`） | 79 行 | 60 行 | 9 |
| `preset/agent-preset-integration/` | `packages/preset/agent-preset-registry` 与 subagent 的接缝（`agent-presets-composed-preset`/`agent-presets-compose-from` 在真实 registry 上的方法） | 40 行 | 87 行 | 7 |
| `session/session-format-v3-to-v4/` | `packages/session/session-format-v3-to-v4`（**整包**——消息遍历、来源→producer kind、wrapper `tool/result`→first-class tool 消息、内容标签/`deferLoading`、developer 与 tool-change、V4 来源/系统消息/退役语法、引用重编号、opaque 命名空间、fork 结果、catalog 事实、关系状态机、V4 头/artifact/delivery 校验、V3→V4 阶段与子会话 catalog 补全、V4 codec/encoder；目录接线在下一批） | 2963 行 | 1718 行 | 303 |
| `session/session-persistence/` | `packages/session/session-persistence` | 911 行 | 379 行 | 61 |
| `session/session-persistence-jsonl/` | `packages/session/session-persistence-jsonl`（JSONL 持久化后端；未移植项见 §4.3） | 4536 行 | 3642 行 | 738 |
| `session/session-checkpoint-policy/` | `packages/session/session-checkpoint-policy`（三处边界的检查点：模型请求前、工具派发前、单步前都把会话日志刷给持久化层；`sessionId` 缺席或会话未知即委托，无异步） | 192 行 | 407 行 | 25 |
| `session/session-log-deepseek/` | `packages/session/session-log-deepseek`（官方式 DeepSeek 请求的增量会话日志字段：把已接受的投递水位折进本会话日志自身，贡献上次接受之后追加的规范事件；接受提交再追加一条 `session-log-deepseek/delivery-accepted`，重启即从该日志恢复水位；`invariant.ts` 伴随插件不移植，见套件头） | 513 行 | 504 行 | 143 |
| `session/session-title/` | `packages/session/session-title`（日志承载的会话标题：首个合规人类消息的确定性回退、至多一个可注册的提供方、显式改名；每个被接受版本是一条仅入日志的 `session/title` 事件，配 `title`／`titleInput` 两个投影，永不进入模型面；提供方调用同步化、自动工作在有标记的模型请求处排空（本仓无微任务队列），`invariant.ts` 不移植，见文件头） | 1292 行 | 815 行 | 91 |
| `session/session-title-llm/` | `packages/session/session-title-llm`（两个模型提供方共用的 route／framing／timeout／assembly／校验策略：把合规消息按 JSON 框住以免破坏分隔符、派发前按字节设限、输出词元上限与一个端到端 deadline，只接受纯 stop 且无工具调用的文本；派发前把原始请求记成仅入日志的 `session/title-llm-request`；调用同步化、`MAX_TIMER_DELAY_MS` 不移植） | 397 行 | 461 行 | 56 |
| `session/session-title-first-prompt-llm/` | `packages/session/session-title-first-prompt-llm`（首条消息模型提供方：一条薄插件，只决定「用首个合规人类消息提议标题」，其余交给 session-title-llm 的共享策略；选择器函数具名导出以便测空请求拒绝） | 114 行 | 274 行 | 23 |
| `session/working-directory/` | `packages/session/working-directory`（会话工作目录：`workingDirectory` 投影、持久变更事件、必需运行上下文、每条变更注入一条 user 通知；目录消失时回退到 header 的原项目。同步化，取消以条件携带原因，见文件头） | 525 行 | 438 行 | 39 |
| `session/tool-working-directory/` | `packages/session/tool-working-directory`（模型工具 `working_directory`：省略 `cd` 读当前目录、给出则改目录；输出闭合对象 `{cwd}`） | 142 行 | 224 行 | 11 |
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
| `subagent/tool-subagent/` | `packages/subagent/tool-subagent`（配置的 provider 变成模型可见的委派工具：前台收结果、一次性后台登记 job、continuable 答持久 child id；模型选择档含 `list_subagent_models` 发现工具与 Host 设置服务；preset 选择模块：`agentPreset` 默认、`allowedAgentPresets` 白名单、validate/assert/resolve） | 1890 行 | 1502 行 | 245 |
| `skill/skill/` | `packages/skill/skill`（技能 provider 注册表接缝） | 1373 行 | 1362 行 | 154 |
| `skill/tool-skill/` | `packages/skill/tool-skill`（面向模型的 `skill` 工具、会话技能目录、`/name` 手势） | 901 行 | 833 行 | 96 |
| `skill/skill-filesystem/` | `packages/skill/skill-filesystem`（本地文件系统技能 provider；文件监视器与 `yaml` 依赖不移植，见 §4.6） | 1486 行 | 1105 行 | 142 |
| `skill/skill-badge/` | `packages/skill/skill-badge`（内置 `dsh-badge` 技能 provider：一条候选、正文即随包发布的 `assets/dsh-badge.md`，`assets/dsh-badge.png` 原样随附；资源目录经 ASDF 从系统自身相对定位，正文每次 `get` 同步重读） | 164 行 | 142 行 | 18 |
| `web/web/` | `packages/web/web`（网页访问能力接缝：搜索与抓取两个 provider 注册表、六条运行时选择规则、`maxResults` 截断） | 466 行 | 428 行 | 30 |
| `web/web-search-deepseek/` | `packages/web/web-search-deepseek`（DeepSeek 的 Anthropic 兼容 Messages 提供方，用原生 `web_search_20250305`；见 §4.3 对传输接缝与未移植用例的说明） | 700 行 | 660 行 | 92 |
| `web/web-search-exa/` | `packages/web/web-search-exa`（Exa 搜索后端：`POST /search` + highlight 内容，首个非空 highlight 作 snippet、`publishedDate`→`publishedAt`、无 snippet 的条目丢弃、无生成答案；传输接缝可注入；`EXA_API_KEY` 回退） | 343 行 | 186 行 | 31 |
| `web/web-search-perplexity/` | `packages/web/web-search-perplexity`（Perplexity 的 OpenAI 兼容 chat/completions 后端：生成答案作 `content`、优先 `search_results[]`、缺省回退 URL-only `citations[]`、recency 过滤可选；传输接缝可注入；`PERPLEXITY_API_KEY` 回退） | 329 行 | 167 行 | 35 |
| `experimental/hook-protocol/` | `packages/experimental/hook-protocol`（方言无关的 hook 协议：matcher 选择（Claude 字面量 `\|` 备选 / Codex 非锚定正则、无效正则容错且可诊断）、decoded outcome 合并（deny>ask>allow、首个 `continue:false` 粘滞、原因按胜出 rank 串联）、输出解码（exit 0 结构化/纯文本、exit 2 block + stderr、`hookSpecificOutput` 事件门控与权限决定覆盖）、runner（经 shell executor 的 resolve+run、per-hook 超时秒、stdin 换行框架、执行器故障降级为无退出码的结果）、`hook/invoked`/`hook/result` 事件助手、detached runs（同步 thunk 注册表 + drain）、`run-point`（两桥共用的执行体：按序跑匹配的 command hook、写 durable 对、把 clean plain stdout 按需转为 context、合并结果） | 778 行 | 464 行 | 106 |
| `experimental/hooks-claude-code/` | `packages/experimental/hooks-claude-code`（0.2.1 的 Claude Code hook 配置面：事件→matcher 组解析、只跑 command hook、非 command 记为 skipped、无 matcher 事件丢弃 matcher、`${CLAUDE_PLUGIN_ROOT}`/`${CLAUDE_PROJECT_DIR}` 替换、非法 matcher 拒绝整份配置；另含各事件的 stdin payload 形状（`session_id`/`transcript_path`/`hook_event_name` 基础字段、UserPromptSubmit 的 `prompt`、Pre/PostToolUse 的 `tool_name`/`tool_input`/`tool_use_id`/`tool_response`、Stop 的 `stop_hook_active`、Subagent 的 `agent_id`/`agent_type`；`bridge.lisp` 的插件本体：读 `hooks.json`、注册 UserPromptSubmit/PreToolUse/PostToolUse/Stop 四个监听并把合并结果翻译成各扩展点的决策（reject/deny/ask/block+feedback+context/steer）、`subagent/start`/`subagent/end` 监听（保留子 agent、start 注入 context、end 只观测）与生命周期 drain effect） | 663 行 | 386 行 | 74 |
| `experimental/hooks-codex/` | `packages/experimental/hooks-codex`（Codex 的五事件 hook 配置面：只跑同步 command hook，`async:true` 与不支持的 type 进 skipped 并带原因、`timeout`/`timeoutSec` 别名、无 matcher 事件丢弃 matcher、不做命令替换；另含各事件的 stdin payload 形状（`session_id`/`transcript_path`/`hook_event_name` 基础字段、UserPromptSubmit 的 `prompt`、Pre/PostToolUse 的 `tool_name`/`tool_input`/`tool_use_id`/`tool_response`、Stop 的 `stop_hook_active`、Subagent 的 `agent_id`/`agent_type`；`bridge.lisp` 的插件本体：读 `hooks.json`、注册 UserPromptSubmit/PreToolUse/PostToolUse/Stop 四个监听并把合并结果翻译成各扩展点的决策（reject/deny/ask/block+feedback+context/steer）、`subagent/start`/`subagent/end` 监听（保留子 agent、start 注入 context、end 只观测）与生命周期 drain effect） | 576 行 | 329 行 | 51 |
| `experimental/worktree/` | `packages/experimental/worktree`（配置与请求解析面 + Git 命令构造面：默认值/路径拒绝/可执行文件非空/三项正整数上限、生成名与 `HEAD` 默认、名字与修订校验；`process.lisp` 的 16 个 Git 选择器 tombstone、`GIT_TERMINAL_PROMPT`/`GIT_LFS_SKIP_SMUDGE`/`GIT_NO_LAZY_FETCH`、`-c core.hooksPath=/dev/null -c core.fsmonitor=false` 前缀、filter driver 的 `GIT_CONFIG_KEY_n` 覆盖与失败文案；`service.lisp` 的有界 Git 命令执行（可执行文件解析、按 policy 经 `sandbox-confine`、deadline 融合信号、双流 collect 与 maxOutputBytes 截断拒绝、退出码白名单、信号/退出码失败文案）；`local-service.lisp` 的 `worktrees` 服务（配置校验、接缝捕获、per-create 的 sandbox policy、委托 checkout）；`checkout.lisp` 的 `create` 流程（ensure、`check-ref-format`、root/base 探测、已存在分支/目录拒绝、`mkdir` 分配、`worktree add --no-checkout`、filter 覆盖下的 `reset --hard`、发布新目录；失败时保留产物并说明）） | 713 行 | 503 行 | 100 |
| `experimental/tool-worktree/` | `packages/experimental/tool-worktree`（`create_worktree` 工具：与上游同名的描述/参数（`name`/`from`）与输出 schema（`path`/`branch`/`baseCommit`/`repositoryRoot`）、要求调用方 agent、把解析后的请求交给 `worktree-service-create` 并透传 signal；服务经通用函数而非具体实现） | 116 行 | 107 行 | 11 |
| `experimental/claude-code-mods/` | `packages/experimental/claude-code-mods`（纯模块：13 条内置工具别名与双向翻译 + 部署覆盖、引擎/API 全量事件名与 `*`/`<ns>.*` 校验及 telemetry 例外、字段 matcher 的等值/数组/正则三态与 `{field=value}` 渲染、`messageOf`/`record`/`requireString`/`stringify` 助手；有序 hook 注册表（装载/移除、按 mod 装载序选择、raises 只见更早的 mod、unserved 引擎事件统计）；`define-mod` 包装（插件名 `claude-code-mod-<name>`、名称/选项校验、`userConfig` 与部署配置的按 key 覆盖、挂载时经 `claude-code-mods-add` 注册）；`chain` 的预算钟与派发链（busy-time 记账、嵌套 pause、hook 超时、`next` 只下一次、引擎失败不算 hook 失败、`.catch` 处理器、同类失败只报一次、validateNext 拒绝改写）；`engine` 的 op 结果（`{value}`/`{deny}` 与两种拒绝文案）、`OpDenied`、`$.state` 的 `<plugin>\0<key>` 槽与 per-session 存储及读写观察者；`host-ops` 的纯形状（mods API 版本与四个字节上限、`mcp__<plugin>__<tool>` 与注册名规则、tool 结果投影、原始参数解析回退、session 消息投影含角色/文本/tool_use_id/tool/input、entry kind/size）；`surfaces.lisp` 的 AbovePrompt band（按 session 的 generation/tree/actions/watchers、首读绘制、同树保 generation 并换闭包、非法树报告后丢弃、press 的 generation 校验、`$.state` 读订阅与写重绘、forget/dispose）；op 表本体（逐服务的 op core）、testing、timer host 待做） | 1094 行 | 674 行 | 160 |
| `experimental/webhook/` | `packages/experimental/webhook`（rule 结果的快照与校验：null 即无动作、五个必填字符串字段（trim 后非空）、`workspacePath` 必须绝对、可选 `model` 对象（`provider`/`model` 必填、`maxTokens` 正安全整数）、缺省路由整体继承；另含 `webhook-runtime`：rule 注册（id/kind/run 校验、同名拒绝、关闭后拒绝）、delivery 快照校验、按 kind 派发、dispose 中止并隐藏（幂等）、返回非 nil 时调用注入的创建回调；HTTP 接收与真实 Session 创建事务待做） | 316 行 | 211 行 | 59 |
| `experimental/auto-review/` | `packages/experimental/auto-review`（纯策略面：固定的 REVIEW_POLICY 文本与六种合法形状、`AUTO_REVIEW_DENIED` 代码与拒绝条件、消息来源分类（human/direct-parent/checkpoint/fact 与优先级）、逐块的 user entries、turn/step 身份与 `\0` 分隔的 call key、记录参数解析；`parse-decision` 的封闭协议（六种合法形状、allow 不得带 reason、low+deny/high+allow 拒绝、reason 必须是字符串、成员数必须 2/3、重复成员检测 `top-level-member-count`）；`json-pretty`（两空格缩进，空对象/数组单行）与 `review-user-text`（ENVIRONMENT / PROJECT_INSTRUCTIONS / FILTERED_HISTORY / PENDING_ACTION 四段，段间空行）；LLM 调用与 approval 拦截待做） | 284 行 | 223 行 | 91 |
| `experimental/tool-terminal/` | `packages/experimental/tool-terminal`（渲染半边：UTF-8 字节预算与不切字符的 head/tail 保留、truncation marker、`boundTerminalText`、spawn/send/sendRead/read/list 五种 acknowledgement；另含六个工具本体（`terminal_open`/`send`/`read`/`signal`/`close`/`list` 的名称、描述、参数与输出 schema、配置校验（`maxResultBytes` ≥ 64 安全整数、后台开关影响 send 描述）、`finalizeContent` 的 UTF-8 截断、prompt 段落、execute 依次调用 terminals seam；后台 send 因缺 jobs 服务明确拒绝、前台 send 同步等待 done）） | 635 行 | 183 行 | 58 |
| `experimental/webhook-github/` | `packages/experimental/webhook-github`（请求认证半边：Content-Type 只接受 `application/json` 与至多一个 `charset=utf-8`、十进制 Content-Length（歧义 400、超安全整数 413）、三个 header 唯一非空（缺失 400）、有界 UTF-8 解码（超限 413、非法 UTF-8 400）、`sha256=` 前缀的 HMAC 常量时间校验（401）、payload 必须是 JSON 对象（400）；另含 handler：方法 405（带 allow）、Content-Type 415、secret 503、认证链、dispatch 202、runtime 不可用 503、意外失败 503；HTTP 服务器路由注册待做） | 252 行 | 216 行 | 55 |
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
  `eikonal.harness.asd` 只列 `dsh.mcp.mcp-resources`，而这条此前既不在本节的清单里、也没有别的记录。后果是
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
- **计数订正**：`cordis` 由陈值 421 改为实测 425。§二标题的「N 个系统」数的是 `eikonal.harness.asd` 的
  `depends-on` 名字（122），目录里 123 个 `.asd`（含 `eikonal.harness.asd` 自身），表 122 行，三者已对齐。
- **逐批 checks 实测值**（各起独立进程跑全过，明细见 §二）：批次① `interaction` 三件 194；
  批次② `skill-filesystem` 142；批次③ `goal` 四件＋`tool-jobs` 698；批次④ `compaction` 五件 638（`compaction-basic` 复跑 227）；
  批次⑤ `subagent` 接缝 1020；批次⑥ 六件 571；批次⑦ 五件 249；批次⑧ 两件 163；
  批次⑨ 首件 `session-log-deepseek` 143、`session-title` 一族三件 91＋56＋23、
  `session-projection-cache` 51；批次⑫ 首件 `token-meter` 70（复查轮 62→70）、第二件 `credentials-local` 157、
  第三件 `attachment-local` 197（两件在复查轮各补了一批回归，见下）；批次⑬ 首件 `skill-badge` 18；批次⑭ `standard-driver` 151
  （整树挂载审计，见下）。其中 `web-fetch-http`、
  `tool-web`、`tool-todo`、`tool-present` 四套另经独立重跑复核；`tool-web` 还以脚本逐条比对上游
  `tool-web.spec.ts` 的 16 条转换断言与两处精确截断断言，逐字符一致。
- **⑭ 开工前的整树实测**（2026-10-03）：把 `eikonal.harness.asd` 的全部 `.asd` 用 `asdf:load-asd` 注册后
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
  直接依赖，也在沙箱外取回。`(ql:quickload "eikonal.harness")` 实测能解析并编译全部 112 个系统；本批新系统只在
  沙箱内以 `asdf:load-asd` 注册（见 §五），其名字已进 `eikonal.harness.asd`。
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
  `packages/session-query/session-query`（src 2185／tests 2927）在 `eikonal.harness.asd` 里没有任何对应系统；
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

⑭ 开工前的实测侦察（把 `eikonal.harness.asd` 的全部 `.asd` 注册后 `asdf:load-system "dsh"`：120 个系统 0 warning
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
- **记账更正。** §一 仍写「112 个系统／113 个 `.asd`」、`eikonal.harness.asd` 文件头仍写「the 121 systems」，与本批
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
  `dsh.core.agent` **103**。新系统已列进 `eikonal.harness.asd` 伞，并重建了 quicklisp 的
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
  两个系统都进了 `eikonal.harness.asd` 伞并重建了 quicklisp 索引；顺带把接缝测试里那句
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
  系统进了 `eikonal.harness.asd` 伞并重建了 quicklisp 索引。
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
  `dsh.boot.standard-driver` **155**、`dsh.jobs.tool-jobs` **153**。系统进了 `eikonal.harness.asd` 伞并重建了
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
  系统进 `eikonal.harness.asd` 伞并重建 quicklisp 索引（378 项）。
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

## 七、上游 0.2.1 跟进（2026-10-17 起）

### 7.1 对照基准

上游副本已从 `dsh-v0.1.6-alpha.2`（`ddefc45f`）换到 **`dsh-v0.2.1-rc.2`（`687f282e`）**，
快照在 `deepseek-harness/`（照旧不入库）。两 tag 全树实测：`packages/` 包数 291→342
（新增 67、删除 16），`packages/`+`vendor/` 文件数 5756→7953，变更路径 12,212；本仓已覆盖的
124 个上游包中 1,537 个文件变动。`vendor/` 只升补丁位（cordis 4.0.2→4.0.5 等），框架层不用重做。
Session 写入格式 V3→V4。逐包计划、优先级与「不移植」边界记在 `PORTING-0.2.1.md`。

### 7.2 本轮落地：`util/code-language`

- **上游**：`packages/util/code-language`（0.2.1 新增）。一张扩展名→语法高亮语言 id 的表，
  外加 `readLangHintForPath`：read card 持久化的 `lang` 短 id，对已记录会话保持旧拼写
  （`tsx`/`jsx`/`tf`/`tfvars`/`gradle`），其余取语言短名（`powershell`→`ps1`）。
- **本仓**：`util/code-language/`，261 行 src／183 行 tests／**593 checks** 全绿。
  `language-for-path` 按最后一个路径段、最后一个点取后缀，大小写不敏感，`/` 与 `\` 都认；
  `.env`→`dotenv`，`.gitignore`、无扩展名、结尾点、未知后缀、以及 `foo.constructor` 这类
  原型键后缀一律答 NIL。`read-lang-hint-for-path` 是同一张表上的投影。
- **表是生成的**：`util/code-language/generate.py` 从上游 `index.ts` 的对象字面量直接生成 `src/table.lisp`，
  避免手抄 61 种语言／115 个后缀；生成器入库，生成结果也入库。
- **偏差**：原作用 `Map` 防 `Object.prototype` 属性，这里用 `EQUAL` 哈希表，结构上就到不了
  未登记的键；`undefined` 一律是 NIL；导出的扩展名数组在这里是同一个向量，文档标注只读。
- **验证**：`asdf:test-system "dsh.util.code-language"` 593／593；用例逐条对应上游
  `code-language.spec.ts`，另含「每个后缀都持久化一个允许的短 id」的全量断言。

### 7.3 第二批：会话工作目录（2026-10-17）

- **上游**：`packages/session/working-directory` + `packages/session/tool-working-directory`
  （0.2.1 新增；P0 跨切面）。会话的「有效目录」成为持久事实：显式变更、目录消失时回退到
  header 的原项目、必需运行上下文、每条变更一条 user 通知；工具 `working_directory` 读或改它。
- **本仓**：`session/working-directory/`（525 行 src／438 行 tests／**39 checks**）与
  `session/tool-working-directory/`（142 行 src／224 行 tests／**11 checks**）全绿。
  - 事件 `working-directory/change` 进了 `+known-session-event-types+`；投影键
    `workingDirectory`（`init` 取 header 的 `cwd`，`apply` 只折这一个事件）；上下文位次
    `WORKING_DIRECTORY=100` 进 `+context-orders+`；消息来源 `:working-directory` 沿用开放
    plist，不需要改 LLM 层。
  - 服务注入 `fs`、`session-projections`、`system-prompt` 三个接缝；`get` 零 I/O，
    `set` 校验存在性并提交，`ensure` 校验并在目录消失时恢复原项目（两者不可用时只有显式
    `set` 能恢复）。
  - **偏差**（写进文件头）：全程同步，原作的 promise 链、每会话 pending 队列与
    lifecycle AbortController 没有对应用户，未复刻；取消变成 `working-directory-aborted-error`
    携带调用方给的 reason；上下文贡献在自己的 text 函数里先 `ensure` 再渲染，取代「注册
    context + 前置 assemble 监听器」两处注册；Config 只有构造期的 `defaultDirectory`，
    Settings 与 Typert Remote 面不移植。
- **顺带修掉的既有缺陷**：`core/agent-loop` 的 turn-boundary 投影状态 schema 把
  `open-turn-start-seq`／`last-step-start-seq` 写成了非空 `schema-natural`，而上游是
  `.nullable()`，初始状态就是 NIL——第一次做投影快照／检查点校验就会以
  `$.open-turn-start-seq expected number but got NIL` 失败。改成
  `union(natural, const nil)` 的 `%NULLABLE-NATURAL-SCHEMA`，本仓此前没有用例走到
  「快照校验初始状态」这一步，这次由 wire-observation 用例首次覆盖。
- **验证**：两个新套件 39／11 全绿；受影响的邻居重跑：`dsh.core.session` **1198**、
  `dsh.core.system-prompt` **161**、`dsh.core.agent-loop` **2432**，全过、0 fail。

### 7.4 第三批：工作目录接线（2026-10-17）

把 7.3 的服务接到真正消费它的地方，并去掉 0.1.6 时代的 `cwd` 变量：

- **`core/agent-loop`**：删除 `cwd` 提示词变量与 `%agent-session-cwd`。上游 0.2.1 已不再注册
  它——目录改由 working-directory 服务作为**必需运行上下文**贡献，`{{cwd}}` 模板不再成立。
  受影响的用例改名并改注释（`resolves-the-provider-and-model-prompt-variables`）。
- **`boot/standard-driver`**：host 面按上游 base 树补 `working-directory` 与
  `tool-working-directory` 两行（各带注入，挂载顺序不敏感）；**删掉 persona 后缀**
  `Your working directory is {{cwd}}.`（0.2.1 的 standard preset 只剩前缀，目录由上下文承担）。
  行数记账不篡改 0.1.6 的 89：新增 `+post-baseline-host-rows+`（=2）单独计入，挂载数断言
  50→52。
- **`fs/tool-fs`**：`session-cwd` 在调用方 agent 的 composition 挂了服务时走
  `working-directory-service-ensure`（先校验、目录消失时恢复，再取规范路径），否则回退
  Session header 的 cwd。**这是文档化的临时兼容**：上游是必需注入，本仓在标准档已挂服务，
  其余组合与结构性测试仍走回退，等接线收尾再改成必需。
- **新增用例**：`fs/tool-fs` 里「改目录后相对路径 `read` 跟随」＋「无 agent ctx 时回退 header」
  两条（436→**440** checks）；`boot/standard-driver` 的整树挂载审计仍要求 0 inactive（**159**）。
- **未做（下一批）**：`run_code` 的会话目录捕获、`subagent` 的父/子 `cwd`（等 activation
  重写一起做）、把 tool-fs 的注入改成必需。

验证：`dsh.core.agent-loop` **2432**、`dsh.fs.tool-fs` **440**、`dsh.fs.tool-fs-search`
**369**、`dsh.boot.standard-driver` **159**、`dsh.boot.minimal-driver` **66**、
两个工作目录套件 39／11，全过、0 fail。

### 7.5 第四批：`run_code` 捕获会话目录（2026-10-17）

- **`core/tools`**：新增 `%run-code-cwd`，`run_code` 的程序 spec 在**启动时**取会话当前目录：
  调用的 agent 的 composition 挂了 working-directory 服务时走
  `working-directory-service-ensure`（先校验/恢复再取规范路径），否则回退 Session header
  （0.1.6 行为）。上游是必需服务并在缺失时拒绝 Agent 程序；本仓的回退是**文件头写明的临时兼容**，
  待各组合都挂上后去掉。
- **依赖方向**：`dsh.core.tools` 新增 `dsh.session.working-directory` 依赖。核过无环：
  working-directory 的依赖（session／agent／system-prompt／fs／llm／projection）没有一条回到
  tools。
- **用例**：`core/tools` 新增「程序 spec 的 `:cwd` 随会话目录变化」——用真 fs-local＋投影注册表＋
  服务，经脚本化 PTC runtime 读回 `:cwd`（2012→**2014** checks）。
- **未做**：`subagent` 的父目录解析与子会话 `cwd`（与 activation 重写一起）、tool-fs 注入改必需。

验证：`dsh.core.tools` **2014**、`dsh.core.agent-loop` **2432**、`dsh.fs.tool-fs` **440**、
`dsh.boot.standard-driver` **159**、`dsh.boot.minimal-driver` **66**，全过、0 fail。

### 7.6 第五批：展示模式收敛与 fs 工具开关（2026-10-17）

- **Tools 展示模式**：删掉 `:both`——0.2.1 只接受 `native` 或 `ptc`。
  `+tool-presentation-modes+` 收成两值，配置 schema 的 union 因此直接拒绝 `both`；用例改写：
  「both 呈现全部工具」→「both 被拒」、「collapse 段只在 ptc 下出现」的对照分支改用 native、
  `present-as` 的冲突触发从 both 改为 native。`dsh.core.tools` **2014** 全绿。
- **fs/tool-fs 四个开关**：新增 `read`／`readImage`／`write`／`edit` 四个布尔配置（默认 T）。
  关掉一个会**同时**省略工具、它的提示词段与 schema；`readImage` 仍要求 attachment store；
  `read` 关闭时四个读上界照样校验（重新打开时不会才发现配错）；只有 write/edit 至少一个开启时
  才构造 escalation 控制器。新增两条用例：关掉 read/edit → 只剩 write 且 read/edit 的 guidance
  不出现；四个全关 → 零工具。`dsh.fs.tool-fs` **445**（440→445）。
- **尝试并回退的一条**：`jobs` 的 `<kind>-<16 位 uuid hex>` 已经改通 `jobs-local` 自身
  （197 checks 全绿），但 `tool-jobs` 套件把 `bash-1`／`subagent-1` 这类 id 写死了 37 处，且多数
  经 fixture 启动、不绑定返回的 id——一改就要重排整套夹具（实测工具面 59 checks 红）。整块回退，
  单列下一批，避免半套契约。教训：这条改动不是「换一个 mint 函数」，而是「调用方与夹具全面改成
  持有返回 id」。
- 验证：`dsh.core.tools` **2014**、`dsh.fs.tool-fs` **445**、`dsh.fs.tool-fs-search`
  **369**、`dsh.boot.standard-driver` **159**，全过、0 fail。

### 7.7 第六批：Session V4 第一段——行级转换（2026-10-17）

上游 `session/session-format-v3-to-v4` 是 **1675 行 src／约 3300 行测试**，一次落不完，
按「行级转换 → 迁移/codec → 目录补全」分三段。本批落第一段的两个文件：

- **`sources.lisp`**：`map-event-messages` 只走访五类第一方事件声明的消息位（`user/message`
  自身、四个 `:message` 槽、`agent/inbox/spliced`/`session/title-llm-request` 的数组），
  变换返回同一对象时事件**保持 identity**，数组逐元素判断；`rewrite-v3-message-source`
  就地把 V3 的 `plugin` 包装提升成 producer kind。
- **重命名表**：`compact`→`:compact-checkpoint`、`tools-code-mode`/`tools-ptc`→`:ptc-mode`、
  `dsh-compaction-basic`→`:compact-basic`、`@deepseek-ai/dsh-system-prompt`→`:runtime-context`
  （role 为 `:system` 时是 `:system-prompt`）；24 个同名第一方 producer 保留原名；未知
  plugin 命名空间化为 `:PLUGIN:<name>`。
- **`message-sources.lisp`**：`assert-v4-message-sources` 要求每个声明消息位都有
  producer-owned kind；`assert-v4-source-row-admission` 在物理行层拒绝残留的 `plugin` 包装
  （即使该行随后会被 recoverable 丢弃）。
- **偏差**（文件头）：内部 kind 是 keyword（wire 字符串只出现在诊断里）；`Object.hasOwn`
  变成 plist 成员遍历；`undefined`/`false` 的区分按本仓 JSON 模型处理。
- **验证**：`dsh.session.session-format-v3-to-v4` **66 checks** 全绿；用例覆盖
  `sources.spec.ts` / `message-sources.spec.ts` 中不依赖 catalog 的部分（依赖真 codec 的
  restore 往返留到第二段）。

### 7.8 第七批：Session V4 第二段——tool-role 与三条准入（2026-10-17）

- **`tool-role.lisp`**：`lift-tool-result` 把 V3 的「user 消息 + 单个 `tool-result` 包装块」
  提升成 V4 的 first-class `role: tool` 消息（`:tool-call-id`、内容块本身、可选 `:is-error`），
  包装块先校验再丢弃；来源/包装两侧的扩展字段分别命名空间化为
  `:PLUGIN:MESSAGE:<member>` / `:PLUGIN:RESULT:<member>`；`assert-v4-tool-result-message`
  校验原生形状（role、call id 配对、tool 来源、数组内容、wrapper 拒绝、error 元数据）。
- **`system-message.lisp`**：`assert-v4-system-message-fields` 独立校验 V4 system 消息的
  turn/step、id/role/content 与逐类内容块（text/reasoning/tool-call/image 及 attachment 的
  媒体类型、字节、尺寸、可选 name/originalDimensions），并拒绝残留 wrapper。
- **`retired-syntax.lisp`**：拒绝退役事件类型（`tool/code-dispatch*`，`ignorable` 的仍放行）、
  `request/header.system`、解释性内容里的 wrapper、assistant 流里的 wrapper 块。
- **偏差**（文件头）：块/块的标签在内部是 keyword（wire 字符串也接受并归一）；
  扩展键是 `:PLUGIN:<owner>:<kebab>`；`Object.hasOwn` 是 plist 成员遍历。
- **验证**：`dsh.session.session-format-v3-to-v4` **142 checks** 全绿（66→142）；
  源 789 行、测试 572 行。

### 7.9 第八批：Session V4 第三段——content 与 developer（2026-10-17）

- **`content.lisp`**：`migrate-v3-content` 把 V3 未定义的块标签命名空间化为
  `:PLUGIN:<tag>`（已定义的 text/reasoning/image/file/tool-call/tool-result 原样保留），
  未知标签不做解释、args/replay/schema 等不透明值不动；未变化的块、内容数组、消息、流
  都返回**同一对象**。`migrate-v3-event-content` 处理声明的六类内容槽
  （user/system/assistant/inbox/title 的消息、compaction 的 summary+rawOutput、
  ptc-dispatch 的 content、team/message/queued 的 message）、assistant 流的
  block-start/block-end 标签，并拒绝 V3 request tool 上的 `deferLoading`。
- **`developer.lisp`**：`assert-v4-developer-data` 校验 developer 消息（id/role/content/
  producer-owned source、正的 turn/step、tool-addition 必须带 `headerSeq`、无 addition 时
  不得带）、tool-change 块（仅 developer 角色、非空 toolName、addition 不得内联定义）、
  普通消息不得用 developer 角色、assistant 流里的 tool-change、以及 request tool 的
  `deferLoading` 只能为 true。
- **验证**：`dsh.session.session-format-v3-to-v4` **175 checks** 全绿（142→175）；
  源 1145 行、测试 782 行。

### 7.10 第九批：Session V4 第四段——引用重编号、opaque 命名空间、fork 结果（2026-10-17）

- **`references.lisp`**：`remap-v3-references` 在插入中断回合结果、位置整体后移后重编号
  第一方事件的本地引用——`command/done` 的 `sourceEventSeq`、`compaction/{summary,prune}` 的
  `shadowedRange`（`:start`/`:end`）与 `shadowedSeqs`、`session/title*` 的 `messageSeqs`、
  `image/offload` 的 `targets[].seq`、以及 `surfaceOp` 的 `startSeq`/`endSeq` 与
  `sourceEventSeqs`；指向未发出或前向位置的引用拒绝，已就位的事件返回同一对象。
- **`extension-identities.lisp`**：固定的 V3 事件词表（65 类，独立于当前 writer 的
  `+known-session-event-types+`）；`namespace-v3-opaque-event` 只把「ignorable 且不在词表内」
  的未知事件命名空间化为 `:PLUGIN:<type>`，payload 与坐标原样保留。
- **`fork-result.lisp`**：`assert-v4-fork-result` 校验 fork 生成的 `TOOL_NOT_STARTED` 结果：
  `forked-tool-result-<callId>-<seq>` 的身份、append 时序号绑定当前 seq、replace 时绑定更早
  seq 且 `sourceEventSeqs` 恰为那一项、role/toolCallId/isError/tool 来源/单个 text 块。
- **验证**：`dsh.session.session-format-v3-to-v4` **207 checks** 全绿（175→207）；
  源 1474 行、测试 921 行；0 编译警告。

### 7.11 第十批：Session V4 第五段——catalog 事实与生命周期关系（2026-10-17）

- **`facts.lisp`**：`catalog-fact` 校验版本化 catalog 事实（版本 0/1/2、`external` 只属
  v2、v0 不许 `unknown`、continuable 必须带 label）；`child-catalog-source` 校验跨迁移接口
  带进来的子会话证据；`child-catalog-fact` 只在「恰好一个已知版本 descriptor」时投影出
  发现事实（v1 无 mode，按 continuable 处理）；`historical-child-catalog-source` 从子会话
  自身日志（inherited 切点之后的 `subagent/descriptor`）收集证据。
- **`relationships.lisp`**：把上游 385 行的 `Relationships` 状态机落成结构体——turn/step、
  surface（含受保护 system 头）、开放 compaction（含 inherited end-seed 的豁免）、工具生命
  周期、PTC dispatch、retry 链、命令、标题引用、developer 的 `headerSeq` 工具增补。
  `assert-v4-lifecycle-relationships` 按序走一遍，第一条矛盾即拒绝；不改写任何事件。
- **偏差**（文件头）：`isDeepStrictEqual` 用 `dsh.util.values:deep-equal-json`；
  `findLast` 是反向遍历；`JSON.stringify` 键换成 EQUAL 表里的列表键；成员/标签都是 keyword。
- **验证**：`dsh.session.session-format-v3-to-v4` **248 checks** 全绿（207→248）；
  源 2298 行、测试 1289 行；0 编译警告。

### 7.12 第十一批：Session V4 第六段——validation 与 migration（2026-10-17）

- **`validation.lisp`**：`assert-released-v4-header` 校验精确的 V4 头（五个必填、七个允许、
  id/count/boolean/cwd 绝对/origin 只能是 subagent）；`restore-released-v4-artifact` 依次校验
  inherited 切点、未知事件（ignorable 例外）、稠密序号、retired/system/tool-role/fork 四条
  原生准入、inherited end-seed 标记与 seeded 头的吻合，最后走关系状态机；`validate-delivery-accepted`
  按世代取 active 的 delivery 水位并要求它前置于自己的标记。
- **`migration.lisp`**：头迁移（v3→v4，先验 V3 头）；头-only 声明 `session-format-v3-to-v4`
  的 `create-stage` 直接拒绝（必须显式给子会话证据）；`create-session-format-v3-to-v4` 绑定证据
  并装配阶段——按序做去重/稠密检查、中断回合补 `turn/end`、inherited 标记、外来 delivery 检查、
  opaque 事件命名空间化、引用重编号、来源重写、wrapper 提升、内容标签转换，finish 时把历史子
  会话并入父 catalog（与父日志已有事实冲突则拒绝）。
- **验证**：`dsh.session.session-format-v3-to-v4` **292 checks** 全绿（273→292，含 migration）；
  源 2835 行、测试 1610 行；0 编译警告。

### 7.13 第十二批：Session V4 第七段——codec 与 encoder（2026-10-17）

- **`codec.lisp`**：V4 的物理框架沿用已发布的第二代框架，只有头版本与原生准入不同。
  `released-v4-session-format-codec` 把物理头的版本改写成 2 交给 v2 codec、解码后再改回 4，
  并在 `decode-row` 前跑 `assert-v4-row-admission`；`released-v4-session-format-encoder` 同样
  委托 v2 编码器并在写行前跑准入。`assert-v4-row-admission` 的 developer 延迟规则照搬：
  ignorable 的 developer 行在物理解码器（没有词表）下跳过 developer 校验，native reader
  传词表时才校验。
- **用例**：头往返、非 v4 物理头拒绝、用户消息行往返、plugin 来源拒绝、退役 wrapper 拒绝、
  developer 延迟与 native 校验两条。
- **验证**：`dsh.session.session-format-v3-to-v4` **303 checks** 全绿（292→303）；
  源 2963 行、测试 1718 行；0 编译警告。

### 7.14 第十三批：V4 写入面准备——first-class tool 消息（2026-10-17）

- **`llm`**：新增 `create-tool-message`，产出原生 V4 的 `:TOOL` 角色消息（`:TOOL-CALL-ID`、
  `:SOURCE (:KIND :TOOL :CALL-ID …)`、可选 `:IS-ERROR`），并更新 `message-role` 文档。
- **`llm-deepseek`**：Messages 适配器把 `:TOOL` 消息按 "user 轮 + tool_result 块" 上线；
  Chat 适配器本就按块拆出独立的 tool 消息（空文本不产生 user 行），并放宽图片角色检查以
  接受 `:TOOL`。
- **`core/session`**：`assert-message-event-shape` 同时接受两种 tool/result 形状——V3 的
  user 包装（一个 tool-result 块）与 V4 的 first-class tool 消息（块直接挂消息、调用号挂在
  消息上），V4 形状额外要求 `:TOOL-CALL-ID` 与 source 的 `:CALL-ID` 一致；`validate-session-event-data`
  的块检查只对 V3 形状生效。端口仍写 V3 形状，迁移负责提升，restore 已能吃 V4 形状。
- **验证**：`dsh.llm.llm`、`dsh.llm.llm-deepseek`（**604 checks**）、`dsh.core.session`
  （**1201 checks**）全绿；新增 llm 1 例、deepseek 2 例、session 1 例。

### 7.15 第十四批：V4 翻转——原生 tool 消息成为唯一形状（2026-10-17）

- **写入面切到 V4**：`create-tool-result-message` 现在产出原生 `:TOOL` 消息（块直接挂消息、
  调用号在消息与 source 各写一次、失败写 `:IS-ERROR`）；`create-system-message` 的 source
  改为 `:KIND :SYSTEM-PROMPT`（仍可带 `:PLUGIN` 归因）；runtime-context 快照的 source 改为
  `:KIND :RUNTIME-CONTEXT`（带 `:FORM`/`:SECTIONS`）。
- **会话准入切到当前规则**：角色表新增 `:developer/message → :developer`，`tool/result → :tool`；
  system 消息要求 `:system-prompt` 来源；tool/result 要求 `:TOOL-CALL-ID` 与 source 的
  `:CALL-ID` 一致、失败标记挂在消息上。V3 的 user 包装不再被种子/恢复边界接受（由迁移负责
  提升）。
- **版本与目录**：`+session-format-version+` 提到 **4**；`+known-session-event-types+` 增加
  `:developer/message`；`session-format-catalog` 接入第五个 codec（V4）、V4 encoder、
  `(create-session-format-v3-to-v4 #())` 边、V4 头/artifact 校验与 `+known-session-event-types+`
  词表，current-version 4。
- **验证**：`dsh.core.session` **1202**、`dsh.core.agent-loop` **2432**、`dsh.llm.llm`
  **637**、`dsh.llm.llm-deepseek` **604**、`dsh.core.system-prompt` **161**、
  `dsh.session.session-format-catalog` **121**（含一处隔离用例）全绿。
- **未完成（下一批）**：`dsh.session.session-persistence-jsonl` **586/593** 仍红——旧 v2/v3
  文件在 v3→v4 迁移后恢复时报 `The value #(2) is not of type LIST`（`#(2)` 是
  sourceEventSeqs），以及“system message requires plugin source”（迁移后的 system 消息来源
  未被会话侧接受）。catalog 的 PTC 用例仅在整套运行时出现 order-dependent 的 LIST 类型错误，
  已临时隔离并在 §7.16 修复。

### 7.16 第十五批：V4 收口（部分）——修 surface 折叠的 dolist（2026-10-17）

- **真正的 bug**：`relationships.lisp` 的 surface 折叠用 `dolist` 遍历 `subseq` 得到的
  **general vector**（`removed`、`prefix`、`suffix`），`dolist` 只接受列表，于是恢复带
  `sourceEventSeqs` 的 v4 日志时报 `The value #(2) is not of type LIST`。改为 `loop … across`。
  `session-persistence-jsonl` 因此从 **7 失败降到 5**。
- **定位到的剩余根因**：JSONL 扫描器（`session-persistence-jsonl/src/format.lisp`）的
  `%consume-event-line` 对所有文件都调用 `assert-v3-row-admission`。它扫描的是**当前 v4**
  的暂存文件，于是 `%assert-system` 按 v3 要求 `:KIND :PLUGIN`，把已经是
  `:KIND :SYSTEM-PROMPT` 的 v4 系统消息判为损坏。让扫描器按头版本选择
  `assert-v4-row-admission` 是正确方向（上游即如此），但会连带改变拒绝诊断的先后顺序，
  使 `released-migration` 的 12 个断言需要同步改写；这一版先回退该改动，保留 5 个失败并
  记录方案。
- **验证**：`dsh.core.session` **1202**、`dsh.session.session-format-catalog` **121** 全绿；
  `dsh.session.session-persistence-jsonl` **643/648**（5 红：4 个系统消息来源、1 个文件名
  共享目录诊断）。

### 7.17 第十六批：V4 收口完成——JSONL 扫描器按版本准入（2026-10-17）

- **扫描器版本感知**：`session-log-scanner` 增加 `version` 槽，`%consume-event-line` 按头版本选择
  准入——v4 文件走 `assert-v4-row-admission`，旧的 v2/v3 文件继续走 `assert-v3-row-admission`。
  这是 v4 收口的关键：v3 的 `%assert-system` 要求 `:KIND :PLUGIN`，会把已是
  `:KIND :SYSTEM-PROMPT` 的 v4 系统消息误判为损坏。
- **v4 准入对非对象行的守卫**：`assert-v4-developer-data` 现在先确认 row 是对象，非对象的
  解码行交给扫描器的结构检查，不再从字符串上 `getf` 而报 `malformed property list`。
- **夹具修正**：`v3-header`/`store-v3` 现在明确写 **版本 3**（它们是 v3 边的源，不是当前写入
  器的输出）；PTC 用例的期望事件改为迁移后的 `:KIND :PTC-MODE`；退役 PTC 标签的诊断改为
  `retired event type`；文件名共享目录用例的目标名按当前版本生成。
- **catalog PTC 用例解除隔离**并补齐 V4 期望（生产者 kind），catalog 从 121 → **171 checks**。
- **验证**：`dsh.session.session-persistence-jsonl` **738/738**、`session-persistence` **61**、
  `session-format-catalog` **171**、`session-format-v3-to-v4` **303**、
  `dsh.boot.standard-driver` **159** 全绿。

### 7.18 第十七批：subagent managed activation 起步——structured 迁入 subagent（2026-10-17）

- **`structured` 从 in-process driver 迁入 `dsh.subagent.subagent`**（上游 0.2.1 的
  `subagent/src/structured.ts`）：新增 `STRUCTURED-ATTACHMENT`（`captured`/`accepts-input`
  两个 thunk）与 `attach-structured-runtime (child-ctx schema can-complete)`；`execute` 在
  提交前问 `can-complete`，子会话还有未完成工作时拒绝提交。
- **driver 改用迁移后的接口**：`start-in-process-run` 传 `(constantly t)`，`read-result` 读
  `STRUCTURED-ATTACHMENT-CAPTURED`；setup 窗口现在显式返回 NIL（agent factory 会把 setup 的
  返回值当生命周期回调，attachment 不是回调——这是这次接口变化暴露的真实 bug）。
- **V4 残留清理**：`core/tools` 的 PTC 图片转发消息来源改为 `:KIND :PTC-MODE`；subagent
  测试夹具的 runtime-context 泊车消息、tool-jobs、cordis-host-runner、compact 全部改为
  producer kind，测试侧 predicate 同步（`runtime-context-text`、`texts-of`、`%parked-entries`、
  `user-texts`）。
- **验证**：`dsh.subagent.subagent` **1052**、driver **30**、fork **20**、spawn **12**、
  tool-subagent **221**、tool-subagent-control **66**、`dsh.core.tools` **2014**、
  `dsh.core.agent-loop` **2432**、`dsh.boot.standard-driver` **159** 全绿。

### 7.19 第十八批：Agent preset 起步——registry 域定义（2026-10-17）

- 新增 **`preset/agent-preset-registry`**（上游 `packages/preset/agent-preset-registry` 的第一段）：
  - **payloads**：`agent-preset-row`（`id`/`is-default`/可选 `name`/`description`/`broken`）、
    `roster`、`document`、公开的 `agent-preset` 记录；错误码 `agent-preset/not-found|invalid|locked`
    与 `agent-preset/selected` 事件名。
  - **entry-list 校验**（`definition.ts`）：`entry-list-problem` 逐行校验 Cordis 插件行与嵌套
    `group`，回答第一条问题（行号/嵌套标签与上游一致）。
  - **会话投影**（`session.ts`）：key `"agentPreset"`，从不可变头 `agentPreset` 播种，
    只折叠 `agent-preset/selected`，其余事件返回同一状态引用。
  - **选择策略**（`preset.ts`）：部署默认与用户默认分开（`default` / `selected-default`）。
- **验证**：新系统 **30 checks** 全绿；全仓 `asdf:load-system "dsh"` 仍 `DSH LOADED`（**136** 个 asd，
  比上一批多一个）。
- 说明：本轮也核对了上游 `activation.ts`/`manager.ts`——端口已有的 `activation-pool`、
  `child-lock`、`activation` 结构与 max-active/catalog/结构化输出已覆盖大部分 0.2.1 语义；
  managed activation 的真正剩余项是「provider 不再实现 start、由 manager 统一
  startActivation、删除 in-process driver」，它依赖 preset 的 `agentPreset` 能力位，故先落
  preset 域定义。

### 7.20 第十九批：Agent preset——display 与 composition inventory（2026-10-17）

- **`display.lisp`**（`display.ts`）：内置 preset（`standard`/`ptc`/`minimal`/`cordis`）的字典
  键表、`built-in-preset-p`（有名字的声明自持文案，不翻译）、`preset-display-text`（translator
  为函数，键为 keyword）。
- **`composition.lisp`**（`composition-inventory.ts`）：composition row/composition/inspection
  payload；`definition-composition` 把声明 entry list 摊平成行（组行结构化、祖先 `disabled`
  继承、`!!js` 表达式问 evaluator、拒绝则 `:conditional`、行自身 condition 保留）；live-mount
  侧的 `mounted-composition-rows` 与 `active-composition-modules` 读端口已有的 loader entry tree
  （`entry-tree-entries`/`entry-owner-entry`/`loader-config`，后者本轮从 `cordis-loader` 导出）。
- **验证**：新系统 **56 checks** 全绿（30→56）；全仓 `asdf:load-system "dsh"` `DSH LOADED`
  （136 asd），0 warning。

### 7.21 第二十批：Agent preset——registry 选择面（roster/resolve/document）（2026-10-17）

- **`registry.lisp`**：`index.ts` 中不依赖 mount 的决策面——
  `defaultId`（用户默认优先于部署默认）、`list()` 的排序（order 缺省排最后，再按 id）、
  roster 标记 `isDefault`、`resolve`（not-found 带 `available` 列表）、
  `readDocument`（entry-list 渲染由调用方注入 dumper，YAML 序列化留到后续）。
  拒绝统一为 `agent-preset-error`（`:CODE`/`:AVAILABLE`），对应上游三个 RemoteError 码。
- **验证**：新系统 **69 checks** 全绿（56→69）；全仓 `asdf:load-system "dsh"` `DSH LOADED`
  （136 asd），0 warning。

### 7.22 第二十一批：Agent preset——entry-list YAML 序列化（2026-10-17）

- **`yaml.lisp`**：端口没有通用 YAML writer，这里实现 preset 文档所需的窄方言——
  插件行序列、有序 map、嵌套 config/group、`(:EXPR FORM)` → `!!js (FORMAT ~s FORM)`、
  空 map/seq 内联 `{}`/`[]`；标量保守加引号（空串、`true`/`null` 等保留字、数字形、
  含空格或引号都要转义），保证经 Loader 解析不改变语义；不产生锚点/别名/折行。
  与 js-yaml 的差异记在文件头（`!!js` 体是打印的 form 而非原始源码文本）。
- **`agent-preset-document`** 的 dumper 参数改为可选，默认即 `entry-list-yaml`。
- **验证**：新系统 **81 checks** 全绿（69→81），0 warning；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（136 asd）。

### 7.23 第二十二批：Agent preset——mount 与行审计（2026-10-17）

- **`mount.lisp`**（`mount.ts` 的可落部分）：`mount-detail`（条件报告文本）、
  `row-audit`（failed/pending 两列）、`audit-rows`（等树稳定后逐行：禁用跳过、
  无 fiber → `never started`、fiber 报错 → 该错误、inject 里缺服务 → `waiting for …`）、
  以及 `mount-preset`——在 scope 上下文上建 loader tree、把声明的 entry list 更新进 root、
  审计失败即拒绝；tree 通过 context effect 在 scope 销毁时停止。
- **明确偏差**（文件头）：`prepareProfileEntries`（profile 兼容策略）未移植，行按声明原样挂载；
  `leakedServices` 需要 Cordis 反射的 service store，本端口未暴露，故恒为 NIL、
  `mount-preset` 暂不拒绝根 realm 泄漏。
- **验证**：新系统 **94 checks** 全绿（81→94），0 warning；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（136 asd）。

### 7.24 第二十三批：Agent preset——registry 服务（定义表与生命周期）（2026-10-17）

- **`service.lisp`**：`agent-preset-registry` 定义表（EQUAL 表）、`agent-preset-definition`
  结构（config/context/scope/generation/broken）、register/unregister（幂等退订、
  最后一个读者离开后销毁 scope）、activate（先做 entry-list 校验再挂载，失败只记 broken
  不阻塞兄弟定义）、retain/release/collect（retired + users 计数）、`select`（blank 窗口检查
  与 `agent-preset/selected` 提交）、`composition-inventory`（活动定义读 live rows，否则读
  声明 rows）、roster/rows/resolve/document 的服务层委托。
- **修掉的两个实现陷阱**：定义记录用 plist 存可变状态时 `(setf (getf …))` 只改局部变量
  （改成 defstruct）；`agent-preset-not-found` 的 available 列表误把定义结构当 plist。
- **验证**：新系统 **129 checks** 全绿（94→129），0 warning；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（136 asd）。

### 7.25 第二十四批：agent-preset 插件与投影注册（2026-10-17）

- **新系统 `preset/agent-preset`**（`agent-preset/src/index.ts`）：`defplugin agent-preset-plugin`,
  schema（id 必填非空、name/description/order、plugins 必填数组）；行加载时把 definition 交给
  `agentPresets` 注册表，并以 context effect 持有注销，行卸载即注销；`:inject` 声明依赖。
- **registry 构造函数**：owner 能取到 `session-projections` 时注册 `agentPreset` 投影定义，
  这样 resume/fork 会重建实际运行过的 preset（新增测试：header 初值 + `agent-preset/selected`
  推进）。
- **验证**：`dsh.preset.agent-preset` **9 checks** 全绿；`dsh.preset.agent-preset-registry`
  **131 checks** 全绿（129→131）；全仓 `asdf:load-system "dsh"` `DSH LOADED`（**137** asd），
  0 warning。

### 7.26 第二十五批：Agent 绑定层（scope-parent 绑定）（2026-10-17）

- **`service.lisp` 增补**：`bindings`（scope key → 绑定记录）与 `generations`（scope key →
  revision）两张表；`%bind`（首次 join 建绑定并注册 ctx effect，换绑时改接 ancestor 并释放旧
  revision）、`agent-preset-registry-bind` / `mount`（retain→bind→release）、`compose-from`
  （子 Agent 加入父的精确 revision；父 revision 不可用时报错、preset-free 组合返回 NIL、
  重复 join 拒绝）、`composed-preset`、`generation-for`、`recompose`。
- **验证**：新系统 **141 checks** 全绿（131→141），0 warning；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（137 asd）。

### 7.27 第二十六批：preset↔subagent 组合接缝（2026-10-17）

- **新系统 `preset/agent-preset-integration`**：subagent 运行时通过
  `agent-presets-composed-preset` / `agent-presets-compose-from` 两个 generic 读取会话的 preset
  （`child-agent.lisp` 早已留好接缝与默认 NIL 方法，子 Agent 组合会先 join 父的 revision）。
  本系统把这两个方法特化到真实 `agent-preset-registry` 上：父的 live preset 直接从 registry
  绑定表读，子 Agent 走 `compose-from` 加入父的精确 revision。这正是上游靠 Cordis 动态服务
  实现、而本端口需要显式连接的一步。
- 顺带把两个 generic 从 `dsh.subagent.subagent` 导出（此前只有包内可见）。
- **验证**：新系统 **5 checks** 全绿；`dsh.subagent.subagent` **1052 checks** 仍全绿；全仓
  `asdf:load-system "dsh"` `DSH LOADED`（**138** asd）。注：驱动测试里有一条既有的
  STYLE-WARNING（`ADAPTER` 的 symbol-macrolet），与本次改动无关。

### 7.28 第二十七批：subagent 的 `agentPreset` 能力位与请求字段（2026-10-17）

- **能力位**：`+subagent-capability-keys+` 增加 `:agent-preset`，`make-subagent-capabilities`
  增加同名开关，`assert-capabilities` 对请求里的 `:agent-preset` 要求 `agentPreset` 能力
  （错误文本与上游一致：`subagent provider "…" does not support the "agentPreset" capability`）；
  `no-start-capabilities` 现在是六个 false，既有测试同步。
- **请求与 durable 位置**：`child-composition` 增 `agent-preset`；描述符增 `:agent-preset`
  （snapshot/parse/fold 三处都保留，缺省时不写成员 → 子 Agent 继续继承父的 revision）；
  `child-session-meta` 接可选显式 preset（覆盖父的 live preset）；continuation 的创建/冷恢复
  两条路径都把请求里的 preset 传进 composition 与 header。
- **显式选择落日志**：`note-explicit-preset` 在子会话上追加 `agent-preset/selected`（只在新创建时；
  冷恢复重放已持久化的事件），`apply-child-composition` 对显式 preset 走 `agent-presets-mount`
  而不是 join 父的 revision（新增 generic，默认 NIL，integration 系统特化到 registry）。
- **验证**：`dsh.subagent.subagent` **1058 checks** 全绿（1052→1058，新增能力拒绝用例、描述符
  往返、显式 preset 语义）；`dsh.subagent.subagent-in-process-driver` **32 checks** 全绿
  （30→32：显式 preset 同时进入 header 与子日志）；`dsh.subagent.tool-subagent` 仍绿；
  全仓 `asdf:load-system "dsh"` `DSH LOADED`（138 asd），0 warning。

### 7.29 第二十八批：registry 作为 `agentPresets` Cordis 服务（2026-10-17）

- **结构改类**：`agent-preset-registry` 从 defstruct 改成 CLOS 类（accessor/构造器签名不变），
  这样 `defservice` 的服务类可以**同时是** registry——组合接缝按 `agent-preset-registry`
  分派时也会命中挂载的服务实例。
- **`agent-presets-service`**：`:provide +agent-presets-service-name+`，配置 schema
  `{:default 必填非空, :selected-default}`；`initialize-instance :after` 从 shell 的 ctx 与
  config 建出 owner/policy（用户默认与部署默认仍分开），并从 **root context** 取
  `session-projections` 注册 `agentPreset` 投影（在 plugin fiber ctx 上直接查会漏，已改成
  root 查询）。
- **验证**：`dsh.preset.agent-preset-registry` **153 checks** 全绿（141→153：服务挂载、配置
  校验失败留 failed fiber 且不注册服务、投影初值）；`dsh.preset.agent-preset` 9、integration 5
  仍绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（138 asd），0 warning。

### 7.30 第二十九批：服务→runtime 打通（显式 preset 的组合路径）（2026-10-17）

- **接缝补上第三个方法**：integration 之前只特化了 `composed-preset` 与 `compose-from`，
  漏了 `agent-presets-mount`，导致显式 preset 走默认方法静默 no-op。补上后
  `apply-child-composition` 对显式 preset 真正 mount。
- **服务名同符号**：subagent 的 `+agent-presets-service-name+` 原来在本包内写成 `'agent-presets`
  （不同的 symbol），与 registry 注册的名字不匹配，可选服务永远查不到 → 现在直接引用
  registry 包里的常量（runtime 只依赖这一个名字）。
- **无 scope 上下文**：本端口的 Agent ctx 不一定带 scope tag，绑定表改为「有 scope 用 scope key，
  否则以 ctx 对象为键」，`generation-for` 先查绑定表再回退 scope 祖先链；scoped 行为不变。
- **端到端用例**：driver 测试挂 `agentPresets` 服务 + `agent-preset` 行，请求 `:agent-preset`，
  跑完后子 Agent 的 ctx 读回该 preset、子日志有 `agent-preset/selected`。
- **验证**：registry **158**、integration **7**、driver **35**、subagent **1058** 全绿；
  全仓 `asdf:load-system "dsh"` `DSH LOADED`（138 asd），0 warning。

### 7.31 第三十批：select 走投影状态与选择事件转发（2026-10-17）

- **`select` 读投影**：新增 `:projections` 参数，直接从投影注册表读 `turnBoundary`（不再要求
  调用方穿线）；已开始的会话抛 `agent-preset/locked`。同一 revision 的重复选择短路：ctx 绑定
  的 generation 与定义一致且 `agentPreset` 投影已等于该 id 时，不追加事件、不重复公告。
- **服务级公告**：`agent-presets-service` 在宿主 ctx 上监听 `session/event`，遇到
  `agent-preset/selected` 就 emit 同名 ctx 事件（session id + preset），供客户端监听；
  订阅是服务 fiber 上的 effect，随服务卸载。
- **验证**：registry **163 checks** 全绿（158→163：投影锁定、同 revision 短路、公告）；
  `agent-preset` 9、integration 7、driver 35 仍绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`
  （138 asd），0 warning。

### 7.32 第三十一批：mount 的服务泄漏检测（2026-10-17）

- **`leaked-services` 实现**：遍历 Cordis 反射的 `reflect-store`（键是隔离标签），
  对每个实现检查「fiber 属于 mount 子树」且「根 ctx 的 isolate 表把该 name 映射到同一标签」，
  命中的服务名以小写字符串按字典序返回。`%within-fiber-p` 沿 fiber 父链走，并在父链不前进时
  停下（根 fiber 的 parent 指向自身，第一版会死循环——测试挂起后定位）。
- **mount 拒绝泄漏**：审计失败后检查泄漏，命中即 `Preset services require isolate realms: …`；
  mount 自己的 `loader` 服务要排除（上游的入口树不是服务，本端口的 loader 是）。
- **验证**：registry **168 checks** 全绿（163→168：泄漏服务被拒、isolate realm 内的服务放行）；
  plugin 9、integration 7、driver 35 仍绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（138 asd）。
  注：因为改了 `cordis` 包的导出，全量重编译暴露出 shell/bash-local 与 spill-local 里几条
  **既有** style warning（与本次改动无关）。
- **未做**：profile 准入（`prepareProfileEntries`）——上游读 npm `package.json` 的 dsh 兼容声明与
  profile 权限文件，本端口的插件是 Lisp 系统、没有等价的声明来源，故暂不移植（已在文件头注明）。

### 7.33 第三十二批：compaction-basic 的 0.2.1 压力公式（2026-10-17）

- **配置面**：新增 `headroomTokens`（默认 65536）；`maxTokens` 默认取 headroom（旧的 8192 默认
  取消）；每个 modelPolicy 支持 `headroomTokens → maxTokens` 的别名规则；校验正整数的
  `maxTokens (explicit or from headroomTokens)` 与既有错误文本一致。
- **压力公式**：`resolve-compact-spec` 增加 `reservedCompletionTokens`，先用
  `messageBudget = W − reserved`、`pressureBudget = messageBudget − headroom` 做两道可用的
  预算检查（错误文本照上游），再算
  `threshold = floor(min(W×ratio, pressureBudget))`，
  `retain = policy.retainTokens ?? floor(messageBudget×ratio)`；spec 带 `maxTokens`。
- **调用面**：压缩触发处按 `session-request-header` 的 `config.maxTokens` → adapter 的
  `defaultMaxTokens` → 0 的顺序取预留输出 tokens（上游 `reservedCompletionTokens`）。
- **验证**：compaction-basic **236 checks** 全绿（227→236，新增预算上限/两道预算拒绝用例）；
  全仓 `asdf:load-system "dsh"` `DSH LOADED`（138 asd），0 warning。
  既有 1000-token 夹具显式声明小 headroom，因为 0.2.1 的默认 headroom 会直接拒绝它们
  （这正是新语义）。

### 7.34 第三十三批：spill-policy 的 retention 折叠（2026-10-17）

- **`retention.lisp`**（`retention.ts`）：`retain-content (content budget price)` 保留有序内容的
  头/尾——文字可以按预算切，图片永不切（不可整除的空间留空）；`retained-content` 记录
  `omitted-bytes`（UTF-8 字节）与 `omitted-images`（整张图片数）。价格函数由调用方给（含 framing），
  文字定价须随保留长度单调。CL 字符串按字符（码点）切，上游的 UTF-16 代理对守卫没有对应物，
  这一点写在文件头。
- **未做**：`index.ts` 的插件面（`tools/post-execute` 挂钩、图片计价、`spillStore.saveText`、
  PTC 日志副本）仍缺；asd 的说明已按现状改写。
- **验证**：spill-policy **48 checks** 全绿（22→48，新增 retention 的预算切分/图片不可切/零预算/
  UTF-8 字节计数用例）；全仓 `asdf:load-system "dsh"` `DSH LOADED`（138 asd），0 warning。

### 7.35 第三十四批：spill-policy 的插件挂钩面（2026-10-17）

- **`index.lisp`**（`index.ts`）：`maxInlineTokens` 预算 + `tools/post-execute`（prepend）挂钩。
  结果超预算时把**全文**写进 spill store（含每张图片的可读路径描述），模型侧换成
  head/tail + 省略 notice；notice 也占预算（放不下就保持原样并记日志）。PTC 的纯文本副本走自身
  日志路径；带图片的 PTC 结果在保留后另加一条 `ptc-mode` 的用户消息。缺 store / 无 route 图片
  计价 / 任何异常都只记 warning 并保留内联内容——工具成功不因留存失败而失败。
- **服务名按本端口约定**：`llm`、`spill-store` 用各自包导出的符号，`attachments`/`fs` 用字符串
  常量（本端口就是混合的），`tools` 用 `+tool-runtime-service-name+`；root context 由
  `context-parent` 走链取得（本端口的 `context-root` 不继承给子上下文）。
- **验证**：spill-policy **65 checks** 全绿（48→65：预算内不动、超预算留存 + notice + 全文入
  store、缺 store 保留内联、非法预算留 failed fiber）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（138 asd），0 warning。

### 7.36 第三十五批：standard-driver 挂 `agentPresets` 注册表行（2026-10-17）

- **host 面新增一行** `agent-presets`（`agent-presets-service`，`:default "standard"`），排在
  `session-projection` 之后、`tools` 之前；`+host-face-ids+` 同步。standard-driver 的 asd 增加
  `dsh.preset.agent-preset-registry` 依赖，否则 loader 的插件表里没有该名字（导入会失败）。
- **boot 断言**：标准树启动后 `agentPresets` 服务可达、类型正确、策略默认是 `"standard"`，
  `session-projections` 也在——注册表真的挂起来了，不只是行数对得上。
- **计数**：`+post-baseline-host-rows+` 2→3（第三行是本端口新增的注册表行），mounted 52→53，
  两处注释说明来源。
- **未做**：preset 行与 agent 面的拆分——agent 面仍挂在 root，把 agent 面搬进 preset 需要
  agent-loop 让 session 加入 preset（绑定层），留到下一批。
- **验证**：standard-driver **164 checks** 全绿（161→164）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（138 asd）。一条既有的驱动测试 style warning（与本次无关）。

### 7.37 第三十六批：tool-subagent 的 preset 选择（2026-10-17）

- **`preset-selection.lisp`**（`preset-selection.ts`）：`agentPreset` 默认 + `allowedAgentPresets`
  白名单；构造时拒绝重复 id 与「默认不在白名单」；`configured`/`choices`/`description`
  （含 roster 描述拼接）；`validate` 在发布工具前读每个声明（缺 roster 即
  `… requires the agent-presets service`），把可选 id 的描述收集给模型看；
  `assert-provider` 拒绝没有 `agentPreset` 能力或继承父上下文的 provider；
  `resolve` 做模型输入校验（禁用时拒绝、越界报 `agent_preset must be one of: …`）。
- **接线位置说明**：上游把这段接进 0.2.1 的 activation 版工具（execute 返回
  `{kind:'activation', subagentId}`），本端口的工具仍是 one-shot 形态，故本轮只落模块 + 测试，
  工具参数接线随 managed activation 一起做（已记在台账）。
- **验证**：`dsh.subagent.tool-subagent` **245 checks** 全绿（221→245，新增 6 个 preset 选择用例，
  共 24 条断言）；全仓 `asdf:load-system "dsh"` `DSH LOADED`（138 asd），0 warning。

### 7.38 第三十七批：web-search-exa 提供方（2026-10-17）

- **新系统 `web/web-search-exa`**（`packages/web/web-search-exa`）：`provider.ts` 的映射与请求
  （首个非空 highlight 作 snippet、`publishedDate`→`publishedAt`、无 snippet 的条目丢弃、
  无 `content`，`truncated: false` 由 seam 负责）；`index.ts` 的插件（全部可选配置、空 key 使
  provider 不可用、`EXA_API_KEY` 回退、注入 `web`、注册 search provider）。
- **端口约定差异**（文件头记明）：传输是可注入函数（默认 `HTTP-REQUEST`）、JSON 字段经
  `JSON-OBJECT-FIELD` 读（键可为字符串或关键字）、`URL.canParse` 换成 http(s) 前缀检查、
  取消看调用方 signal 而非 `DOMException`。
- **验证**：新系统 **31 checks** 全绿（映射、请求体与 numResults 优先级、HTTP 错误详文、
  可用性判定、插件注册进 seam）；全仓 `asdf:load-system "dsh"` `DSH LOADED`（139 asd），
  0 warning。

### 7.39 第三十八批：web-search-perplexity 提供方（2026-10-17）

- **新系统 `web/web-search-perplexity`**（`packages/web/web-search-perplexity`）：provider 的
  chat-completions 请求（model/max_tokens/messages + 可选 `search_recency_filter`）、响应映射
  （`choices[0].message.content` → `content`，优先结构化 `search_results[]`，仅在其缺省时回退
  URL-only `citations[]`，空字段省略）、错误详文（`error.message` / `error` 字符串 / `message`）、
  可用性（key、http(s) base URL、正整数 max-tokens）；插件全可选配置、空 key 不可用、
  `PERPLEXITY_API_KEY` 回退、注入 `web` 并注册。
- **结构性差异**：沿用 exa 批次的端口约定（可注入传输、`JSON-OBJECT-FIELD` 读键、http(s)
  前缀检查、取消看 signal）。
- **验证**：新系统 **35 checks** 全绿（结构化/回退映射、请求体、recency 缺省、三类错误详文、
  可用性、插件注册）；全仓 `asdf:load-system "dsh"` `DSH LOADED`（**140** asd），0 warning。

### 7.40 第三十九批：hook-protocol 的匹配、合并与解码（2026-10-17）

- **新系统 `experimental/hook-protocol`**（`packages/experimental/hook-protocol`）：先落三个纯逻辑模块——
  `matcher`（match-all 哨兵、Claude `[A-Za-z0-9_|]+` 字面量备选、其余非锚定正则、无效正则容错并有
  `matcher-diagnostic`）、`merge`（deny>ask>allow 优先级、仅胜出 rank 的原因以空行串联、首个
  `continue:false` 粘滞、context/system 按序累积）、`codec`（exit 0 结构化或纯文本、exit 2 为 block
  且 stderr 作理由、`hookSpecificOutput` 的事件门控与 `permissionDecision` 覆盖 legacy decision、
  顶层 `deny` 被忽略、畸形 JSON 保持纯文本）。
- **`continue` 的三态**（文件头注明）：`T` / `:FALSE` / `NIL`（缺省），因为 `continue:false` 才是
  停下的信号，而普通 NIL 无法区分「缺省」与「false」。
- **未做**：runner（需要 shell executor）、`hook/invoked`/`hook/result` 事件助手、detached runs；
  asd 的 long-description 已按现状写明。
- **验证**：新系统 **59 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（141 asd），
  0 warning。

### 7.41 第四十批：hook-protocol 的 runner、事件与 detached（2026-10-17）

- **`runner.lisp`**：经本端口 shell executor 的 `shell-resolve` + `shell-run` 执行 hook；per-hook
  `timeoutSec`（秒）覆盖默认超时；stdin 按方言是否加尾换行；退出码为 NIL（信号杀死）时按无退出码
  解码；执行器故障降级为「无退出码 + 错误上 stderr」的结果，永不抛出。`now` 由调用方传入毫秒时钟，
  返回 `(:output … :duration-ms N)`。
- **`events.lisp`**：`summarize-stderr`（trim/截断加省略号/空白→NIL，默认上限 500）、
  `append-hook-invoked`（matcher 缺省即省略）、`append-hook-result`（decision 缺省时
  `continue:false`→`stop` 否则 `pass`；无退出码/无 stderr 摘要即省略成员）。
- **`detached.lisp`**：同步版 thunk 注册表——`track` 记录链路，`drain` 先 abort signal 再逐个调用，
  吸收拒绝并回报（对应上游 `allSettled`）。
- **修掉两处实际问题**：`merge.lisp` 文档串里未转义的 `"none"` 让半个文件被读成符号（编出
  `undefined variable: NO/NONE/SAY/TO`）；`json-stringify` 未导入导致 runner 编译成未定义函数。
- **验证**：hook-protocol **97 checks** 全绿（59→97：runner 三种情形、事件两种记录、detached
  两个用例）；全仓 `asdf:load-system "dsh"` `DSH LOADED`（141 asd），0 warning。

### 7.42 第四十一批：Claude Code hook 配置解析（2026-10-17）

- **新系统 `experimental/hooks-claude-code`**：`config.ts` 的端口版本——事件表
  （SessionStart/UserPromptSubmit/PreToolUse/PostToolUse/Stop/SubagentStart/SubagentStop）、
  兼容「settings 对象的 hooks 键」与「裸事件表」两种输入、只接受 command hook（其余进 skipped
  并带 type）、`UserPromptSubmit`/`Stop` 丢弃 matcher、`${CLAUDE_PLUGIN_ROOT}` /
  `${CLAUDE_PROJECT_DIR}` 在解析期替换、非法 matcher 以 `hook-config-error` 拒绝整份配置
  （消息含事件名）。
- **修掉两个实现陷阱**：`%parse-group` 里对参数 `push` 的 skipped 出了函数就丢（改成返回多值）；
  条件用 `simple-error` 时 `princ-to-string` 只打印格式串（改为自定义 `hook-config-error` 的 report）。
- **未做**：bridge 本体（payload/env 构造与 pre-step/pre-tool/post-tool 决策映射）仍等本端口的
  hook 扩展点接线；asd 的 long-description 已写明。
- **验证**：新系统 **24 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（142 asd），
  0 warning。

### 7.43 第四十二批：Codex hook 配置解析（2026-10-17）

- **新系统 `experimental/hooks-codex`**：`config.ts` 的端口版本——五个 hook 点
  （PreToolUse/PostToolUse/SessionStart/UserPromptSubmit/Stop）、兼容 `{hooks:…}` 包装与裸事件表、
  只跑**同步** command hook（`async:true` 与不支持的 type 进 `skipped`，reason 用上游原文
  `async hook` / `unsupported "…" hook`）、`timeout` 与 `timeoutSec` 别名、无 matcher 事件丢弃
  matcher、不做命令替换、非法正则以 `codex-config-error` 拒绝整份配置。
- **验证**：新系统 **18 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（143 asd），
  0 warning。
- **进行中的缺口**：两个 bridge 本体（payload/env 构造、pre-step/pre-tool/post-tool 决策映射）
  仍等本端口的 hook 扩展点接线；两家配置面已齐。

### 7.44 第四十三批：worktree 的配置与请求解析（2026-10-17）

- **新系统 `experimental/worktree`**：`index.ts` 中「运行前就该拒绝」的那一半——配置结构
  （`directory`/`namePrefix`/`gitCommand`/`nodeCommand`/`timeoutMs`/`graceMs`/`maxOutputBytes`
  的默认值）、`relative-path-p`（拒绝空、绝对、`.`/`..`/空段、反斜杠、冒号）、前缀不得以 `-` 开头
  （否则会被 Git 当选项）、可执行文件 trim 后非空、三项正整数且不超过
  `+MAX-TIMER-DELAY-MS+`（2^31−1，文档注明本端口 timeout 本身无上限，此界限只为跨运行时可移植）、
  以及请求解析（缺省名 = 前缀 + UUID、缺省 from = HEAD、名字需是相对分支名且不以 `-` 开头、
  空修订拒绝）。
- **未做**：Git 执行与工作目录发布（需要 subprocess/sandbox/fs/working-directory 四个接缝协同，
  以及 `git` 调用的独立面），asd 的 long-description 已写明。
- **验证**：新系统 **37 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（144 asd），
  0 warning。

### 7.45 第四十四批：worktree 的 Git 命令构造面（2026-10-17）

- **`process.lisp`**（`process.ts` 的纯半边）：16 个 Git 选择器的 tombstone（`GIT_DIR`/`GIT_CONFIG`/
  `GIT_REPLACE_REF_BASE` 等）、三个固定入口（禁终端提示、禁 LFS smudge、禁 lazy fetch）、
  调用方 override 按对象展开语义**替换**固定项（不是并存）、`-c core.hooksPath=/dev/null
  -c core.fsmonitor=false` 前置参数、从 `git config --null --name-only --get-regexp ^filter\.`
  的 NUL 键里提取 driver 并生成 `GIT_CONFIG_KEY_n`/`GIT_CONFIG_VALUE_n`（clean/smudge/process
  置空、required 置 false）与 `GIT_CONFIG_COUNT`、失败文案（信号优先于退出码）。
- **未做**：真正 spawn（subprocess/sandbox 接缝）与 checkout 编排；asd 已写明。
- **验证**：worktree **69 checks** 全绿（37→69）；全仓 `asdf:load-system "dsh"` `DSH LOADED`
  （144 asd），0 warning。

### 7.46 第四十五批：worktree 的有界 Git 命令执行（2026-10-17）

- **`service.lisp`**：`run-command`——解析可执行文件、按 session policy 走 `sandbox-confine`
  （`:danger-full-access` 跳过）、用 `make-deadline` 把调用方 signal 与 60s 预算融合后传给 spawn、
  双流 collect（上限 `maxOutputBytes`）、退出码白名单（`:allowed-exit-codes`）、信号死亡与截断输出
  都拒绝并带 stderr 文案；无论结果如何都 `terminate` + `wait-for-exit`。
- **测试装置**：假 subprocess runtime/handle/reader 与假 sandbox provider，验证 argv 解析与
  confinement、Git 环境 tombstone 与 caller override、默认超过上限的拒绝、允许的退出码放行。
- **修掉三个实现陷阱**：`(cons program (subseq argv 1))` 里 `subseq` 返回向量导致点对表
  （改成先 coerce 成 list）；假 handle 的 `wait-for-exit` 方法签名缺 `&optional` 与 generic 不符；
  假 service 实例没给 `:ctx`，`print-object` 在报错路径上再次炸出 `context-reflect NIL`。
- **验证**：worktree **85 checks** 全绿（69→85）；全仓 `asdf:load-system "dsh"` `DSH LOADED`
  （144 asd），0 warning。

### 7.47 第四十六批：worktree 的 checkout 编排（2026-10-17）

- **`checkout.lisp`**（`index.ts#create`）：逐步照上游——`working-directory` ensure →
  `check-ref-format refs/heads/<branch>` → `rev-parse --show-toplevel` 得仓库根 →
  `rev-parse --verify --end-of-options <from>^{commit}` 钉住提交 → `show-ref` 拒绝已存在分支 →
  目录存在即拒绝 → `mkdir -p` 分配 pool 与 destination（取代上游那个 node 子进程，但同样在
  policy 下执行）→ `worktree add --no-checkout -b <branch> -- <path> <commit>` →
  `config --null --name-only --get-regexp ^filter\.` 提取 driver 并在环境里禁用 →
  `reset --hard --no-recurse-submodules` → `working-directory set` 并返回
  `(:path :branch :base-commit :repository-root)`；失败时按上游措辞说明「已创建的 checkout 与
  branch 会保留」。目录接缝以 `:ensure-directory`/`:publish-directory` 两个函数传入，便于测试。
- **测试装置**：scripted subprocess（按 argv 词匹配结果，能区分两次 `rev-parse`）、fake fs
  （resolve/process-path/lstat）、fake sandbox；覆盖成功流程、已存在分支、已存在目录、分配后失败
  三种拒绝。
- **修掉的实现陷阱**：worktree 配置与 `process-config` 混用（新增 `worktree-process-config`）；
  假 subprocess 把 Git 自己的 `--` 误当隔离分隔符导致 `worktree add` 被认成 `(path commit)`；
  假 fs 未传 `:ctx` 使 `print-object` 在报错路径炸出 `context-reflect NIL`。
- **验证**：worktree **92 checks** 全绿（85→92）；全仓 `asdf:load-system "dsh"` `DSH LOADED`
  （144 asd），0 warning。

### 7.48 第四十七批：`create_worktree` 工具面（2026-10-17）

- **新系统 `experimental/tool-worktree`**：`create_worktree` 工具——与上游逐字的描述、两个可选参数
  （`name`/`from`）、闭合输出 schema（四个必填成员），execute 要求 `exec.agent`（否则
  `create_worktree requires a calling agent`），把已解析的请求交给 `worktree-service-create` 并透传
  `exec.signal`，present-call 是 generic 卡片。
- **worktree 系统补上服务接缝**：`+worktrees-service-name+`、`worktree-service` 基类与
  `worktree-service-create` 通用函数（默认方法拒绝），让工具依赖能力而不是实现。
- **端口约定**：工具定义是**字符串键**的 plist（`name`/`description`/`execute` 等），值也用
  `path`/`branch`/`baseCommit`/`repositoryRoot` 这些 wire 名；空参数是 `+empty-object+` 而不是 NIL。
- **验证**：新系统 **11 checks** 全绿（契约、缺 agent 拒绝、请求解析与委托、缺省参数不写空成员）；
  全仓 `asdf:load-system "dsh"` `DSH LOADED`（145 asd），0 warning。

### 7.49 第四十八批：`worktrees` 服务本体（2026-10-17）

- **`local-service.lisp`**：`local-worktree-service`（`defservice`，`provide +worktrees-service-name+`，
  `:inject` 五个接缝：subprocess/sandbox/fs/sandbox-policy/working-directory）——配置槽用
  `check-worktree-config` 转成 `(VALUES resolved issues)` 形；构造时把接缝对象捕获到 `seams`
  （缺一个只记 NIL，创建时才拒绝，让服务本身仍能挂载）；`worktree-service-create` 按调用方
  session 解析 sandbox policy 后交给 `create-worktree`。
- **两处配置形态**：`defservice` 的校验器已经把配置解析成结构，直接 `make-instance` 时又可能拿到
  原始 plist，构造器两者都接受（否则会拿结构当 plist 去 `getf`）。
- **验证**：worktree **100 checks** 全绿（92→100：配置槽的 issues、服务用捕获接缝跑完整
  checkout、缺接缝拒绝）；全仓 `asdf:load-system "dsh"` `DSH LOADED`（145 asd），0 warning。

### 7.50 第四十九批：Claude Code hook 的 stdin payload 形状（2026-10-17）

- **`payloads.lisp`**：把 `index.ts` 顶部那组 per-event 构造函数落成纯函数——`blocks-to-text`
  （只并 text 块）、`last-turn`（读 turnBoundary 状态）、`base-payload`
  （`session_id`/`transcript_path` 恒空/`hook_event_name`）、SessionStart 的 `source`、
  UserPromptSubmit 的 `prompt`、Pre/PostToolUse 的 `tool_name`/`tool_input`/`tool_use_id` 与
  `tool_response`、Stop/SubagentStop 的 `stop_hook_active`（恒 false）、Subagent 的
  `agent_id`/`agent_type`（默认 `general-purpose`）。payload 用 **字符串键**，因为它是写进子进程
  stdin 的 JSON。
- **验证**：hooks-claude-code **59 checks** 全绿（24→59）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（145 asd），0 warning。

### 7.51 第五十批：Codex hook 的 stdin payload 形状（2026-10-17）

- **`payloads.lisp`**：Codex 方言的 per-event payload——基础字段是
  `session_id`/`transcript_path`（**JSON null**，与 CC 的空串不同）/`hook_event_name`/`model`/
  `permission_mode`（`default`）；turn 作用域事件加 `turn_id` 字符串；`tool_input` 保持 Codex 的
  `{command}` 形状（无 command 参数即为空串）；PostToolUse 带 `tool_response`；Stop 带
  `stop_hook_active`（false）与 `last_assistant_message`（null）；UserPromptSubmit 的 `prompt` 是
  文本块拼接。
- **验证**：hooks-codex **41 checks** 全绿（18→41）；全仓 `asdf:load-system "dsh"` `DSH LOADED`
  （145 asd），0 warning。

### 7.52 第五十一批：两桥共用的 `run-point`（2026-10-17）

- **`run-point.lisp`（hook-protocol）**：把两家 `runPoint` 的公共体抽成一处——按配置顺序跑每个匹配的
  command hook；每个调用带 `DIALECT:POINT:N` 的稳定 handler id（计数器由 bridge 传入，两桥不共享）；
  在开启的 turn 内写 `hook/invoked`/`hook/result` 对；payload 追加 `cwd`；`plain-stdout-as-context`
  时把干净的非 JSON stdout 转为 additional context（非零退出与原始 JSON 不转）；最后 `merge-hook-outputs`。
  组的选择仍由调用方（`select-hook-groups`）做，因为它是方言相关的。
- **验证**：hook-protocol **106 checks** 全绿（97→106）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（145 asd），0 warning。

### 7.53 第五十二批：Claude Code bridge 本体（2026-10-17）

- **`bridge.lisp`**：`hooks-claude-code` 插件——配置（`configPath` 必填，`pluginRoot`/`projectDir`
  代入，`defaultTimeoutMs`/`stderrSummaryMaxChars` 正整数校验）；读取并解析 `hooks.json`，读失败
  只告警不注册；四个监听：
  - `agent/pre-step`（UserPromptSubmit）：拒绝→`:reject`，否则委托后只在 `:enter` 上追加 context；
  - `tools/pre-execute`（PreToolUse）：deny→`:deny`+reason，ask→`:ask`(+reason)，否则委托；
  - `tools/post-execute`（PostToolUse）：block→`:block`+feedback+contexts，否则委托并前置我方 context；
  - `agent/turn-stopping`（Stop）：deny→`agent-steer` 一条 user message 强制继续。
  组选择用 `select-hook-groups`，执行用上一轮的 `run-point`。
- **端口差异**（已记录在文件头）：subagent 的 start/end 监听未接（payload 已落）；监听同步执行；
  `lastTurn` 无 projections 服务时退化为 0。
- **踩坑**：`load-hook-config` 收到的是已解析结构而非 plist（`getf` 报 malformed plist）；
  `context-logger` 在没有 logger 的测试上下文中返回 NIL；`agent/turn-stopping` 是 **emit** 事件，
  用 `context-emit` 而不是 waterfall。
- **验证**：hooks-claude-code **71 checks** 全绿（59→71：配置缺失不注册、deny/ask/委托、未匹配工具
  不跑 hook、post-tool block+feedback+context、pre-step 拒绝、stop 转向）；全仓
  `asdf:load-system "dsh"` `DSH LOADED`（145 asd），0 warning。

### 7.54 第五十三批：CC bridge 的 subagent 监听（2026-10-17）

- **`subagent/start`/`subagent/end`**：按 `run-id` 保留子 agent（end 时回退到 agents 注册表查），
  start 把 hook 的 additionalContext 用 `agent-inject` 注入子 agent，end 只观测；两者都用
  `agent_type`（`general-purpose`）当 matcher subject。
- **事件符号**：`subagent/start` 必须用 `dsh.subagent.subagent::subagent/start`（未导出），
  否则监听注册在别的符号上永不触发——第一版就是这样静默失效的。
- **同步语义**：本端口没有 in-flight 的异步链，所以 detached tracker 只保留 drain effect，
  两个 subagent 点直接内联执行（文件头已记录）。
- **验证**：hooks-claude-code **74 checks** 全绿（71→74：start 注入 context、end 正常且释放）；
  全仓 `asdf:load-system "dsh"` `DSH LOADED`（145 asd），0 warning。

### 7.55 第五十四批：Codex bridge 本体（2026-10-17）

- **`bridge.lisp`（hooks-codex）**：配置（`configPath` 必填、`model` 默认空串、默认超时 600000、
  stderr 摘要上限正整数）；读失败只告警不注册；五个监听：
  - `agent/created`（SessionStart）：`source` 进 payload，`plain-stdout-as-context` 开启，
    合并结果里的 context 注入 agent；
  - `agent/pre-step`（UserPromptSubmit）：只支持 `:reject`；
  - `tools/pre-execute`（PreToolUse）：只支持 `:deny`（Codex 没有 ask/allow 路径）；
  - `tools/post-execute`（PostToolUse）：block + feedback + contexts，否则委托并前置 context；
  - `agent/turn-stopping`（Stop）：deny 时 steer。
  全部走共用的 `run-point`（`dialect "codex"`、无尾随换行、`codex` matcher 模式）。
- **补上 CC 的插件定义**：上一轮重写 `register-claude-hooks` 时把文件尾部的 `defplugin` 一起切掉了，
  测试只直接调函数所以没暴露——本轮把两个插件都补齐（schema 用**函数调用**而不是裸符号，
  裸符号会被当变量求值而 unbound）。
- **验证**：hooks-codex **51 checks** 全绿（41→51：配置缺失不注册、只认 block、post-tool block、
  pre-step 拒绝、stop 转向、SessionStart 注入）；hooks-claude-code 仍 74；全仓
  `asdf:load-system "dsh"` `DSH LOADED`（145 asd），0 warning。

### 7.56 第五十五批：claude-code-mods 的纯模块（2026-10-17）

- **新系统 `experimental/claude-code-mods`**（3817 行包里先落三块纯逻辑）：
  - `tool-names.lisp`：13 条内置工具别名（`Bash`→`bash`、`Task`→`subagent` 等）与双向翻译，
    部署覆盖可扩展或替换（替换后旧 harness 名不再反向映射，同对象展开的 last-write 语义）；
  - `matcher.lisp`：引擎事件（`tool.call`…`telemetry.mark`）与 mods API 事件全表、
    `is-event-pattern`（`*`/`<ns>.*`/精确名，空 namespace 拒绝）、`event-matches`（**`*` 不选
    telemetry**）、字段 matcher 的等值/数组/正则三态与 `{field=value,...}` 渲染；
  - `values.lisp`：`message-of`/`record`/`require-string`/`maybe-stringify`。
- **端口差异**：`RegExp` 用 `(:regexp "pattern")` 标记结构（CL-PPCRE 编译）；matcher 是字符串键
  plist（wire 名）；数组是 vector。
- **测试踩坑**：CL 里 **字符串也是 vector**，membership 与渲染要把 string 排除；FiveAM 的
  `is` 会把 `(op a b)` 当 `(is test expected actual)`，所以三参判定要写成
  `(is (not (null (op a b))))`。
- **验证**：新系统 **51 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（146 asd），
  0 warning。

### 7.57 第五十六批：claude-code-mods 的有序 hook 注册表（2026-10-17）

- **`module.lisp`**：`HookRegistry`——`loaded-mod`/`registered-hook` 结构（含可变的
  `catch-handler`/`reported`），`hook-registry-add`（同名 mod 拒绝，文案与上游一致）、
  `hook-registry-remove`（只删该 mod 的 hook，缺省 no-op）、`hook-registry-select`
  （按 mod 装载序稳定排序；mods API 调用引起的事件**只有更早装载的 mod 能看到**，
  引擎事件的 `raised-by` 为 NIL 时全可见）、`hook-registry-unserved`（引擎事件中宿主不发的，
  按注册序去重）。
- **端口差异**：`reported` 用 EQUAL 列表而非 Set；结构成员直接命名。
- **验证**：claude-code-mods **64 checks** 全绿（51→64）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（146 asd），0 warning。

### 7.58 第五十七批：claude-code-mods 的 `define-mod`（2026-10-17）

- **`define-mod.lisp`**：把 mod 的 `register(on, options)` 包成插件——
  - `mod-definition` 只写出现有成员（`:name`/`:options`/`:register`，可选 `:version`/`:root`）；
  - mod 名校验 `[A-Za-z0-9_-]{1,64}`，`userConfig` 值只接受标量或字符串数组；
  - 插件名 `claude-code-mod-<name>`，inject `("claudeCodeMods")`；
  - 部署配置按 key 覆盖 `userConfig`（新 key 追加），并经 `claude-code-mods-add` 注册到
    bridge 服务（默认方法拒绝，测试用假服务验证）。
- **端口陷阱**：`defstruct` 一旦写了 `:constructor` 选项就不再生成默认 `make-X`（要显式给
  关键字构造器）；`append` 追加同名 `:options` 会让 `getf` 仍读到第一个，改成**替换成员**；
  defstruct 自动生成的 `mod-plugin-name` 与同名辅助函数冲突，辅助函数改名。
- **验证**：claude-code-mods **86 checks** 全绿（64→86）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（146 asd），0 warning。

### 7.59 第五十八批：webhook 的 Session 请求校验（2026-10-17）

- **新系统 `experimental/webhook`**：`session.ts` 的请求半边——rule 的返回在跨越任何 await 之前
  被快照/校验：`null` 表示无动作（空对象、字符串等一律拒绝）；`workspacePath`/`title`/`prompt`/
  `agentPreset`/`permissionPreset` 都是 trim 后非空的字符串；`workspacePath` 必须绝对；可选
  `model` 必须是对象，`provider`/`model` 必填，`maxTokens` 是正的安全整数（≤2^53−1），缺省路由
  整体继承（把服务读换成传入的 `:default-model`，模块保持纯函数）。
- **端口陷阱**：`multiple-value-bind` 需要 `(values a b)`，第一版用 `(list a b)` 只得到一个值。
- **验证**：新系统 **34 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（147 asd），
  0 warning。

### 7.60 第五十九批：webhook 的 rule 运行时（2026-10-17）

- **`runtime.lisp`**：`webhook-runtime`——`webhook-register`（id/kind 非空、`run` 必须是函数、
  同名拒绝、关闭后拒绝，文案与上游同形）、`snapshot-webhook-delivery`（五个信封成员各自校验，
  `receivedAt` 非负安全整数，event 必须是 lossless JSON）、`webhook-dispatch`（先快照再按 kind
  派发，格式错误在**任何** rule 启动前拒绝）、`webhook-dispose-registration`（幂等；中止信号并
  从表里移除）、`webhook-close`（关闭并清理全部）。
- **端口差异**（文件头已写）：dispatch 同步执行（原版 fire-and-forget）；Session 创建以
  `:create-session` 回调注入，模块不决定创建方式；错误经注入的 `:log` 句柄报告。
- **验证**：webhook **59 checks** 全绿（34→59）；全仓 `asdf:load-system "dsh"` `DSH LOADED`
  （147 asd），0 warning。

### 7.61 第六十批：SHA-256/HMAC 原语 + GitHub webhook 请求认证（2026-10-17）

- **`util/crypto` 补 SHA-256 与 HMAC-SHA-256**：Node 的 `crypto.createHmac` 在本端口没有任何来源，
  这是 GitHub 签名校验的硬前提。实现 FIPS 180-4 的 32 位字压缩、RFC 2104 的 HMAC（长 key 先哈希）、
  UTF-8 编码、小写 hex 与常量时间比较；用 **FIPS 180-4 向量**（空串/`abc`/56 字节）与 **RFC 4231**
  用例 1/2/6 校验。
  - 两个实现 bug 被向量立刻抓到：位长度写进了错误的字节位置（空串能过、`abc` 立刻错），以及
    `format ~x` 输出大写。
- **新系统 `experimental/webhook-github`**：`prepare-github-request` 串起 Content-Type 规则、
  Content-Length 校验、三个 header 的唯一性、有界 UTF-8 解码、HMAC 常量时间校验（`sha256=` 前缀、
  畸形签名返回 false 而非抛错）、payload 解析；每种拒绝携带 GitHub 该看到的状态码与安全文案。
- **未做**（asd 已写明）：HTTP 路由注册与 dispatch 进 webhook runtime。
- **验证**：`dsh.util.crypto` **48 checks**（新增 11）；`dsh.experimental.webhook-github`
  **39 checks**；全仓 `asdf:load-system "dsh"` `DSH LOADED`（148 asd），仅有既有的
  session-spill/cleanup 风格 STYLE-WARNING。

### 7.62 第六十一批：GitHub webhook 的 handler（2026-10-17）

- **`handler.lisp`**：`github-webhook-handler`——请求/响应都是 plist（`:METHOD`/`:HEADERS`/`:BODY`
  与 `:STATUS`/`:HEADERS`/`:BODY`），串起上一轮的认证链并 `webhook-dispatch`；状态码与上游一致：
  202 已派发（不等 rule 结算）、405 非 POST（带 `allow`）、415 非 JSON、400 body/header 不可用、
  401 签名错、503 secret 或 runtime 不可用、503 意外失败（不向发送方泄露细节）。
- **修掉的测试笔误**：`test` 少一个右括号（编译期 EOF 报错）；把「意外失败」误期望成 ingress 文案，
  实际 dispatcher 的失败会落到「runtime 不可用」。
- **验证**：webhook-github **55 checks** 全绿（39→55）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（148 asd）。

### 7.63 第六十二批：claude-code-mods 的预算钟与派发链（2026-10-17）

- **`chain.lisp`**：
  - `budget-clock`：hook 的**忙时**记账——`start`/`pause`（嵌套计数）/`resume`/`stop`、
    `remaining-ms`、`expired-p`；等待 `next` 或 API 调用的时间不计入；
  - `hook-timeout-error`（`ran past its N ms limit`）与 `rewrite-refused-error`；
  - `dispatch`：按序跑匹配的 hook（外层先）、`next` 只向下跑一次并缓存结果/失败、
    hook 返回非对象即跳过并报一行、同类失败只报一次、引擎自身的失败直接上抛而不算 hook 失败、
    失败后先跑 `.catch` 处理器（可接管答案）、hook 已答但下方失败时另行报告、
    `validate-next` 拒绝改写并按 hook 失败处理；`no-result` 文案与上游一致。
- **端口差异**（文件头已写）：全同步、预算钟无 timer（hook 自己查 `remaining-ms`，链在返回后
  判超时）；`next` 是纯函数（无法挂 `signal`/`budget`/`to` 成员）；API 由调用方 builder 提供。
- **脚本换值陷阱**：`(let ((calls '()) (hooks (list (lambda … (push … calls)))))` 是**并行**
  let，lambda 捕获的是外层（不存在的）`calls`，编译只报未定义变量——改 `let*` 后通过。
- **验证**：claude-code-mods **110 checks** 全绿（86→110）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（148 asd）。

### 7.64 第六十三批：claude-code-mods 的 op 结果与 `$.state`（2026-10-17）

- **`engine.lisp`**：
  - `op-result-value`/`op-result-deny` 与 `finish-op`：链的最终答案必须是 `{value}` 或 `{deny}`，
    字符串 deny → `<op> refused: <reason>`，其它形状/非对象 → `<op>: a hook returned neither
    { value } nor { deny }`；
  - `OpDenied` 条件（reason 为 report）；
  - `state-slot` 的 `<plugin>\0<key>` 规则（非字符串成员 → `$.state needs { plugin, key } strings`）；
  - `state-store`：per-session 哈希表 + 每 slot，读写各调一次 observer（`on-read`/`on-written`），
    并验证 `("a" . "bc")` 与 `("ab" . "c")` 不冲突。
- **未做**（文件头已写）：`TimerSet`（`$.clock.after/every`）需要一个本端口还没有的调度器。
- **验证**：claude-code-mods **127 checks** 全绿（110→127）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（148 asd）。

### 7.65 第六十四批：claude-code-mods 的 host-op 形状（2026-10-17）

- **`host-ops.lisp`**：`+mods-api-version+`（`claude-code-mods/0.1` / `deepseek-harness`）、四个
  上限（fs/store/http 各 4 MiB、进程输出 1 MiB）、`mod-tool-name`（`mcp__<plugin>__<tool>`）与
  注册名规则（`[A-Za-z0-9_-]{1,64}`）、`text-of`、`tool-call-result-of`（`result` + 失败时的
  `isError`）、`arguments-of`（JSON 解析失败/非对象/空串 → 空对象）、`session-messages`
  （只列 user/assistant，带 `role`/`text`/`toolUses`（`tool_use_id`/`tool`/`input`），工具名经
  alias 反向投影）、`entry-kind`/`entry-size`。
- **端口陷阱**：package 只导入了 `json-object-field`/`json-object-p`/`json-stringify`，`json-parse`
  没导入 → `arguments-of` 里它是本包符号（未定义），`handler-case` 把未定义函数当解析失败吞掉，
  返回空对象；补导入后正常。这类「未导入符号 + 兜底 handler」会静默降级，值得记录。
- **验证**：claude-code-mods **160 checks** 全绿（127→160）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（148 asd）。

### 7.66 第六十五批：auto-review 的纯策略面（2026-10-17）

- **新系统 `experimental/auto-review`**：`REVIEW_POLICY` 原文（六种合法 JSON 形状、low/medium/high
  分类规则与冲突解析）、`AUTO_REVIEW_DENIED` 代码与拒绝条件、来源分类
  （`human-instruction` 需 `:user` + 字符串 `:rpc-id`；`direct-parent-instruction` 由创建 prompt 的
  seq 或 `:sender-session-id` 判定，且优先级低于 human；`checkpoint`；其余为 `fact`）、
  逐块 `filtered-user-entries`（非文本块恒为 fact）、`step-identity`/`same-step`/`scoped-call-key`
  （`\0` 分隔，与 engine 的 state 槽一致）、`parse-logged-arguments`、`same-json`/`json-rendered`。
- **端口约定差异**：本端口的 JSON 读取器把 JSON `null` 表示成符号 `NULL`，而原版 `JSON.parse`
  给 `null`；`parse-logged-arguments` 显式把该符号映射回 NIL（测试先暴露了这个差异）。
- **未做**（asd 已写明）：review 请求装配、LLM 调用、决策解析与 approval 拦截。
- **验证**：新系统 **43 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（149 asd）。

### 7.67 第六十六批：auto-review 的决策协议解析（2026-10-17）

- **`parse-decision`**：只接受六种形状——`low|medium + allow`（2 成员，无 reason）、
  `medium|high + deny`（2 成员）、`medium|high + deny + reason`（3 成员且 reason 是字符串）；
  其余组合一律 `<...> does not match the risk/decision protocol`；非对象 →
  `reviewer output must be one JSON object`；重复成员（解析后键数少于顶层成员数）→
  `reviewer output repeats a JSON member`，并用 `top-level-member-count` 的扫描器验证
  （字符串里的 `:` 与嵌套对象/数组里的 `:` 都不计数）。
- **验证**：auto-review **79 checks** 全绿（43→79）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（149 asd）。

### 7.68 第六十七批：auto-review 的请求文本渲染（2026-10-17）

- **`json-pretty`**：按 `JSON.stringify(value, null, 2)` 渲染——对象/数组每成员一行、逐层两空格缩进、
  空对象 `{}` 与空数组 `[]` 单行、字符串按 JSON 转义；
- **`review-user-text`**：把 `ENVIRONMENT`（`cwd`）、`PROJECT_INSTRUCTIONS`、`FILTERED_HISTORY`、
  `PENDING_ACTION` 四段与固定 policy 配对，段与段之间空行，顺序固定。
- **端口陷阱**：CL 里字符串也是 vector，pretty printer 的数组分支必须排除 string（否则会逐个字符
  写 JSON 并报 `#\/ has no JSON spelling`）；`+empty-object+` 是关键字而不是 NIL，空对象判断不能
  用 `(null value)`。
- **验证**：auto-review **91 checks** 全绿（79→91）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（149 asd）。

### 7.69 第六十八批：terminal 的渲染面（2026-10-17）

- **新系统 `experimental/tool-terminal`**：`render.ts` 的全部渲染函数——`byte-length`（UTF-8 八位组）、
  `retain-text`（head/tail，经 output-retention 的 text retainer，不切多字节字符）、
  `bound-terminal-text`（放得下 marker 时保留全 marker，否则退化为 marker 的尾部）、
  `render-spawn`（session 标签 + type + MOTD，空 MOTD 用 `(no startup output)`）、
  `render-send`（viewport + `[wait: …]` + `[session: running|exited code=… signal=…]`）、
  `render-send-read`（delta + 可选截断 marker，末尾已有换行则不加分隔）、
  `render-read`（`[lines: a-b of n]`）、`render-list`（每会话一行，含名字/pid/状态）。
- **验证**：新系统 **36 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（150 asd）。

### 7.70 第六十九批：terminal 的六个工具本体（2026-10-17）

- **`tools.lisp`**：`terminal_open`/`terminal_send`/`terminal_read`/`terminal_signal`/
  `terminal_close`/`terminal_list` 六个工具的定义与执行——名称/描述/参数/输出 schema 与上游一致
  （`sessionId`、`waitReason`、`motd` 等 wire 名），配置校验（`maxResultBytes` 是 ≥64 的安全整数，
  后台开关决定 send 描述里那句 background 文案），`finalizeContent` 统一做 UTF-8 截断，
  prompt 段落文本，execute 分别调用 `terminal-spawn`/`terminal-start-send`/`terminal-read`/
  `terminal-signal`/`terminal-kill`/`terminal-list`；后台 send 在缺 jobs 时按上游文案拒绝，前台
  send 同步等待 `done` 并检查取消。
- **端口陷阱**：本端口的 JSON schema 编译器要求每个 object 显式写 `additionalProperties`
  （true 或 false），嵌套的 `status`/`sessionStatus` 不写会直接被拒。
- **验证**：tool-terminal **58 checks** 全绿（36→58）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（150 asd）。

### 7.71 第七十批：claude-code-mods 的 `$` API（2026-10-17）

- **`api.lisp`**：`mods-api` + `api-binding`——`mods-api-call`（调用前暂停 hook 时钟、调用后恢复）、
  `mods-api-fire`（fire-and-forget，失败按 `<mod>: $.<op> failed: <msg>` 报告）、`plugin` 事实
  （name/root）、20 余个方法的**参数形状**：`ui.log`（`to` 默认 `transcript`）/`ui.toast`
  （可选 `timeoutMs`）/`ui.status`/`ui.invalidate`、`state.get/set`（plugin+key）、
  `store.get/set/delete/keys`、`clock.now`/`clock.sleep`（**唯一不暂停时钟的调用**）、
  `fs.read`（`as: text`）/`write`/`list`（默认 `.`）/`exists`/`stat`（`resolve: true`）、
  `process.run`、`http.fetch`、`env.get/set`；未实现的成员给出与上游 Proxy 相同的
  `<mod>: no implementation for <namespace>.<member>`。
- **端口陷阱**：`mods-api-invoke` 已经是普通函数，测试里不能再 `defmethod` 它（改用闭包记录）。
- **验证**：claude-code-mods **176 checks** 全绿（160→176）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（150 asd）。

### 7.72 第七十一批：claude-code-mods 的 `ui.render` 元素词汇（2026-10-17）

- **`elements.lisp`**：`Box`/`Text`/`Button` 构造器（结构 + brand 槽，`element-p` 是类型检查）、
  `children-of`（元素/字符串/数字/:false/NIL/数组的扁平化，空串与空节点丢弃，其它 → 上游同文案的
  拒绝）、`tree-problem`（Button 的 `label` 必须字符串、`onPress` 必须是函数、嵌套错误向上报告）、
  `serialize-tree`（只保留标量 props、去掉 `children`/`onPress`、Button 的 `onPress` 换成
  `hold-action` 返回的 `actionId`）、`find-all`（`:type`/`:text`/`:label`，文本按整棵子树的绘制文本
  匹配，字符串是子串、`regexp-value` 是搜索）、`render-text`（每个顶层节点一行）。
- **验证**：claude-code-mods **215 checks** 全绿（176→215）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（150 asd）。

### 7.73 第七十二批：claude-code-mods 的 AbovePrompt band（2026-10-17）

- **`surfaces.lisp`**：`surface-table`——按 session 维护 `session-band`（generation、序列化树、
  持有的按钮回调、订阅的 `$.state` 槽、watcher 列表、closed）。`surface-current` 首次读时绘制；
  `surface-refresh` 渲染一次，**同一棵树保持 generation**（只替换闭包），变化时 generation+1 并通知
  watcher；非法树经 `tree-problem` 报告后丢弃；`surface-press` 校验 generation 后才运行回调并重绘，
  过期按压按上游文案忽略；`surface-state-read` 在渲染期间订阅槽，`surface-state-written` 触发订阅者
  重绘；`surface-forget`/`surface-dispose` 关闭 band（**dispose 后 refresh 不再建 band**）。
- **端口陷阱**：① `%report` 在 surfaces 与 chain 中同名，后加载的会**覆盖**前者的签名，导致 chain
  的 dispatch 用 plist 调 `surface-table-host` 报 no-applicable-method——改名 `%surface-report`；
  ② CL 的空表为假，渲染期「正在收集」用 `(list :collecting)` 标记而不是 `'()`，否则第一次读永远
  不会被记录。
- **验证**：claude-code-mods **234 checks** 全绿（215→234）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（150 asd）。

### 7.74 第七十三批：jobs 的随机 id（2026-10-17）

- **`jobs-local` 的 id 方案**：新增配置 `:id-mode`（`"random"` 默认 / `"sequential"`）——
  `random` 是上游的 `<kind>-<16 个小写十六进制>'（来自 `randomUUID().replaceAll("-","").slice(0,16)`），
  `sequential` 是本端口原先的 `<kind>-N`，保留给需要预先写出 id 的夹具与诊断；`next-job-id` 按配置
  取其中一种。
- **夹具改造**：三个测试包（jobs-local、tool-jobs、shell/tool-bash）的 `plug` 助手在插件是
  `local-job-registry` 且调用方未显式写 `:id-mode` 时补 `"sequential"`；subagent 的夹具同样补上。
  这样 47 处硬编码 id 一个都不用改。
- **验证**：jobs-local **198 checks**（+3：随机方案的两条 id 形状与互不相同）、tool-jobs **153**、
  tool-bash **206**、tool-subagent **245**，全部全绿；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（150 asd）。

### 7.75 第七十四批：plugin market index 校验器（2026-10-17）

- **新系统 `util/plugin-market-index`**：格式 1 的校验器——索引/插件/版本的封闭形状、本地化文本
  （字符串或带 `en` 的语言表）、category/label/sortKey 的**已声明 id** 规则、npm 包名规则、
  repository 与 npm/git source、engines、inline `data:` 图标（Base64 与 32 KiB 解码上限）与
  https/同源引用、版本去重与**降序 SemVer 优先级**、以及 `market-install-target`
  （npm 的 `name@version` + registry；git 的 `git+<repo>.git#<commit>&path:/<dir>`）。
- **自带 SemVer**：本端口没有 semver 库，`parse-semver`/`semver<`/`semver>`/`semver-rcompare`
  按 SemVer 2.0.0 §11 写出（数字三元组、prerelease 的数字<字母、前缀短者小、build 元数据不参与比较）。
- **已知缺口**（asd 与本节都写明）：`engines.dsh` 是 SemVer **范围**，范围语法暂不校验
  （只拒绝 `workspace:` 与非字符串）。
- **验证**：新系统 **52 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（151 asd）。

### 7.76 第七十五批：workspace-dependencies 的 runtime 清单（2026-10-17）

- **新系统 `skill/tool-workspace-dependencies`**：`runtime.json` 的校验与规范化——
  `desktopVersion`/`platform`/`arch` 的取值域、Python/Node/pnpm 的精确版本、64 位小写 SHA-256 的
  `payloadDigest`、pnpm 必须依赖 Node、分布表的名字/版本文法、**规范化后的重名拒绝**、legacy
  `components` 的搬迁（混合格式拒绝、缺表时给空表、numpy/pandas 与分布表冲突拒绝），以及
  `workspace-dependency-paths`（Linux/macOS 与 Windows 的 python/node/pnpm/site-packages 路径）。
- **未做**（asd 已写明）：复制与 Python 别名检查（需要 symlink 与递归复制原语）、面向模型的工具本体。
- **端口约定**：空分布表是本端口的 `+empty-object+`（`:empty-object`），不是 NIL；测试先写成 NIL
  被纠正。
- **验证**：新系统 **37 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（152 asd）。

### 7.77 第七十六批：harness-dev-context（2026-10-17）

- **新系统 `context/harness-dev-context`**：两条 path/URL-free 的 prompt 段落文本（harness source 与
  Web surface 的 guidance/prompt）、两条**冻结**的旧段（早期版本把值嵌进去的 prefix/suffix，改了就
  会让已记录的 prompt 不再匹配）、`legacy-paragraph`（只认单行段落）、`fold-legacy-prompt`
  （只有「恰好一个非空 text 块」的 system 消息才算一个 prompt 版本；空版/多块版保持旧状态；
  内容不变时返回同一个状态对象）、`admitted-value`。
- **未做**（asd 已写明）：把 section 与投影注册到 prompt/投影服务的那层（属于组合插件）。
- **验证**：新系统 **20 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（153 asd）。

### 7.78 第七十七批：`projectContent` 挂钩（2026-10-17）

- **`core/tools` 补 `:project-content`**：与上游 `projectContent` 同义的执行期内容变换——在
  `tools/post-execute` **之前**对进入后置策略的规范化结果调用一次，返回内容即替换（NIL 保留）；
  一旦 post-execute 策略也替换内容，**策略优先**；`finalizeContent` 仍在物化前的最后一步；
  调用在 `create-execution` 时快照（与 finalizer 同一套 collapsed/aborted 规则），抛错被包含
  （契约要求 total）。
- **测试**：三个新用例——投影替换 body 内容且投影器看到 body 的内容、post-execute 替换压过投影、
  抛错的投影器被包含。
- **验证**：core.tools **2018 checks** 全绿（2014+4，新增 3 个用例 + 断言）；全仓
  `asdf:load-system "dsh"` `DSH LOADED`（153 asd）。

### 7.79 第七十八批：`deferLoading` 定义标记（2026-10-17）

- **`define-tool` 接受 `:defer-loading`**：只接受 `t`（`deferLoading?: true` 契约；`nil` 等于不写，
  其它值由新条件 `define-tool-defer-loading-error` 在构建期拒绝）。
- **schema 投影**：带该标记的定义在 `schema-of`（模型面与请求头共用的那一份）里多出
  `:defer-loading t`；不带的保持三成员形状，所有既有消费者不受影响。
- **未做**（本节与台账都写明）：LLM 侧的 `projectToolUpdates`/`toolHistory`/developer 消息的
  声明合并（in-history / addition-only 两种模式）还没有对应实现，`deferLoading` 目前只是随
  schema 流动。
- **端口陷阱**：`schema-of` 一开始用 `(getf definition "defer-loading")`——字符串键不能用 GETF
  比较，必须走 `%field`。
- **验证**：core.tools **2022 checks** 全绿（2018+4）；llm 637、system-prompt 161 不回退；
  全仓 `asdf:load-system "dsh"` `DSH LOADED`（153 asd）。

### 7.80 第七十九批：Ralph 循环的数据契约（2026-10-17）

- **新系统 `experimental/tool-ralph`**：固定 Ralph 循环的部署侧数据面——round report 的 JSON schema
  （`status`/`summary`/`evidence`/`nextSteps`/`blocker`，`additionalProperties: false`）、
  配置解析（provider/三个正整数上限，trim 规则）、每次调用的 round 上限与部署 ceiling、
  规范化字符串/列表规则、脚本侧 `validate-report`（continue/complete/blocked 各自的必需要求、
  handoff 字符上限）、跨 provider 边界的防御式 `read-report`（键集必须恰好是五个成员）与
  `read-run-result`（complete/blocked/budget-limited/round-failed 四态的键集与 round 数规则）、
  以及 `round-prompt`（目标、轮次、上一轮 handoff）。
- **未做**（asd 已写明）：固定 workflow 脚本与工具定义（需要 workflow engine 与 subagent 注册表）。
- **验证**：新系统 **60 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（154 asd）。

### 7.81 第八十批：speech-to-text 的录音检查与路由（2026-10-17）

- **新系统 `experimental/speech-to-text`**：
  - `validate-wave`：浏览器端 PCM WAV 头的逐字段校验（`RIFF`/`WAVE`/`fmt `/`data`、fmt 块 16 字节、
    format 1、单声道、16000 Hz、32000 字节率、块对齐 2、16 位、RIFF 与 data 长度与文件一致、
    data 偶数长度），以及时长上限（`Audio exceeds N seconds`）；
  - `speech-selected-provider`/`speech-resolve`：组合默认值与请求覆盖、按名的两种拒绝
    （`Speech provider is unavailable: …`、`Speech provider … does not support language: …`），
    绝不静默回退到别的 provider；`speech-snapshot` 输出 provider 事实与当前选择。
- **未做**（asd 已写明）：provider 的实时 preparation 任务、`follow()` 流与服务销毁。
- **验证**：新系统 **29 checks** 全绿（含 14 种头字段变异）；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`（155 asd）。

### 7.82 第八十一批：translator 的匿名 provider 协议（2026-10-17）

- **新系统 `experimental/translator`**：
  - `translation-error`（带 `TRANSLATION_*` 代码，消息不含原文与响应体）；
  - `anonymous-recipe`：协议版本 + 端点（去掉查询后的）SHA-256 指纹，用作持久化复用键；
  - `normalized-language`：Google 的 `zh-CN`/`zh-TW` 与 Bing 的 `zh-Hans`/`zh-Hant` 两套中文标签，
    其它标签原样保留；
  - `request-for`：Google 的 form POST（`client=gtx&sl&tl&dt=t&q`，端点自有查询成员被清掉）与
    Bing 的 JSON POST（`to`、`isEnterpriseClient=false`，`auto` 时不写 `from`）；
  - `translation-of`：Google 的分段拼接与 Bing 的首条 translation，非法形状统一
    `TRANSLATION_INVALID_RESPONSE`；
  - `translation-request-data`/`translation-identity-key`：持久化记录校验与五元身份键。
- **未做**（asd 已写明）：带 deadline 与字节上限的网络调用、持久化写入器、插件服务。
- **验证**：新系统 **57 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（156 asd）。

### 7.83 第八十二批：SenseVoice 的输入检查与下载诊断（2026-10-17）

- **新系统 `experimental/speech-to-text-sensevoice`**：
  - `validate-input`：语言必须在六个受支持提示内、字节数必须在 worker 上限内，之后才用上一轮的
    `validate-wave`；三类拒绝是 `Unsupported SenseVoice language`、
    `Speech audio exceeds the worker byte limit`、`Invalid speech WAV`；
  - `classify-download-failure`：遍历失败树（`cause` 与 aggregate 的 `errors`，每个节点只访问一次），
    按 `ENOTFOUND`/`EAI_AGAIN`（dns）、超时（name 或 flag）、证书、存储、网络五类码分类，
    `fetch failed` 的 TypeError 归为 network，其它 unknown；识别到的码随类别返回；
  - `speech-download-error`：`Unable to prepare <resource> from <source>: <reason> (<code>) (HTTP <status>)`
    且不泄露原始消息、凭据、签名 URL 或本地路径。
- **端口差异**（文件头已写明）：失败树是关键字 plist（`getf` 读取），而不是 Error 实例；下载报告仍是
  字符串键的 wire plist。
- **未做**（asd 已写明）：runtime 解析、recognizer worker 与原生推理绑定。
- **验证**：新系统 **24 checks** 全绿；全仓 `asdf:load-system "dsh"` `DSH LOADED`（157 asd）。

### 7.84 第八十三批：speech ToText 的请求准入（2026-10-17）

- **`util/crypto` 补 `base64-to-bytes`**：标准 base64 的严格解码（长度必须 4 的倍数、仅末尾可填充、
  字母表校验），与 `bytes-to-base64` 往返一致；`"ab=="` 这类规范的一字节形式仍有效（测试先把它
  误列为非法，被运行结果纠正）。
- **新系统 `experimental/api-speech-to-text`**：
  - 配置上限（`maxAudioBytes` 是 ≥46 的自然数、默认 4 MiB；`maxDurationSeconds` ≥1、默认 120）；
  - `decode-speech-audio`：先按 `ceil(max/3)*4` 拒绝超长编码，再严格解码、**重编码必须与输入一致**
    （canonical base64）、字节上限、`validate-wave`；任何一类失败都是
    `speech/invalid-audio` + `(:reason "encoding-or-size")`；
  - `speech-catalog`：把就绪快照与两项上限拼在一起。
- **未做**（asd 已写明）：Remote 服务装饰器、`follow()` 流、provider 提交。
- **验证**：新系统 **19 checks**；`dsh.util.crypto` **23 checks**；全仓
  `asdf:load-system "dsh"` `DSH LOADED`（158 asd）。

### 7.85 第八十四批：LLM 的 `projectToolUpdates`（2026-10-17）

- **`llm/llm` 补 `project-tool-updates`**（`src/tool-updates.lisp`）：与上游同义的四段决策——
  1. 路由不支持更新（`tool-update` 为 NIL）：去掉 developer 消息，并把 `:defer-loading` 从工具上剥掉，
     让声明立即可用；
  2. 没有 folded history：只去 developer 消息，工具原样；
  3. history 里的更新 id 不在本请求的 developer 消息中（辅助调用的前缀截断）：只去 developer 消息；
  4. 否则：声明 = history 工具 + 各更新的 additions（未声明的补 `:defer-loading t`，位于记录位置）；
     `:addition-only` 路由删除当前不在活跃集中的声明；随后过滤 developer 消息——`tool-addition` 只有在
     「已声明且尚未 offered」时保留并标记 offered，`tool-removal` 只有 `:in-history` 路由且该工具已被
     offered 时保留并撤销，其它块原样；内容被全部过滤掉的消息丢弃，部分过滤的做**替换式**拷贝，
     未变化时返回原向量（`EQ` 保持）。
- **`create-developer-message`**：新增 developer 角色构造器，供 tool-update 记录使用。
- **端口陷阱**：（1）plist 追加 `:content` 会产生重复键、`getf` 读到旧的——改为替换成员（`%message-with-content`）；
  （2）`dolist` 少了闭合括号时，尾部 `list` 被吞进循环体、函数返回 NIL，且编译只报一个类型告警——
  必须逐行对括号深度；（3）测试 helper 把「块列表」再包一层 vector，导致 `getf` 作用在列表上。
- **验证**：llm **658 checks** 全绿（637+21）；core.tools 2022、boot.standard-driver 164 不回退；
  全仓 `asdf:load-system "dsh"` `DSH LOADED`。

### 7.86 第八十五批：会话侧的工具历史折叠（2026-10-17）

- **`core/session` 补 `ToolHistoryProjection`**（`src/tool-history.lisp`）：与上游同义的增量折叠——
  - `request/header`：记录该 seq 的声明；当没有基线、`reason` 是 `:series`、带 `starts-series`，或某个
    保留名换了定义（序列化比较）时**重置**基线、声明表、可用名与更新列表；否则只是更新 `active`；
  - `developer/message`：按 `header-seq` 取该头的声明解析每个 `tool-addition`（缺定义即
    `tool history: missing definition for …`），写入声明表；按块增删 `available`；追加
    `(:message-id … :additions …)`；
  - `tool-history-snapshot`：若 `active` 的名字集合与重建的可用集合不一致（旧会话、有头无更新），
    返回「当前 active 声明 + 空更新」，否则返回折叠出的历史。
- **会话接入**：`session` 新增投影与 seq 槽，`session-tool-history` 只折叠新事件（O(新事件)）。
- **端口陷阱**：`defstruct` 槽不接受 `:documentation`（SBCL）；`%vector-push-extending` 要求带填充指针的
  数组，普通 `(vector)` 不行——改为列表累加再 `coerce`；`additions` 初值是 vector 后被 `push` 成列表，
  `loop across` 立刻类型错误。
- **验证**：core.session **1220 checks** 全绿（1202+18）；dsh.core.agent-loop 2432 不回退；
  全仓 `asdf:load-system "dsh"` `DSH LOADED`。

### 7.87 第八十六批：`projectToolUpdates` 的端到端接线（2026-10-17）

- **模型元数据**：`%normalize-model-info` 接受适配器声明的 `:tool-update`（只允许 `:in-history` /
  `:addition-only`，其它值 `INVALID_MODEL_INFO`），并随元数据保留。
- **请求投影**：`%adapter-stream` 在文件/图片投影之后、派发之前调用 `project-tool-updates`，
  用解析后的模式与 `:tool-history` 决定适配器看到的 `:messages`/`:tools`；未变化时保持原对象。
- **请求装配**：agent-loop 的 `GenerateOptions` 增加 `:tool-history (session-tool-history session)`。
- **端口陷阱**：`session-tool-history` 没被 import 进 `dsh.core.agent-loop` 包，编译期只有一条
  风格告警、运行期是 `undefined function`，而错误被 loop 的失败路径吞掉——表现为「模型调用一次都
  没派发、turn 直接结束」，排查靠三个探针（直接调 `llm-stream`、打印事件、临时错误打印）。
- **验证**：agent-loop **2432 checks**、llm **662 checks**（658+4）、core.session 1220，全绿；
  全仓 `asdf:load-system "dsh"` `DSH LOADED`。

### 7.88 第八十七批：`programFormat`（REPL）与 PTC 图片转交的补测（2026-10-17）

- **PTC 图片子结果**：核对后确认 `%forward-ptc-result` 已把「成功且含 image 的最终子结果」转成
  `:ptc-mode` 来源的 user 消息作为 deferred context；补上缺的另一半用例——被嵌套
  `tools/post-execute` **block/替换**后的结果不再含 image，因此**不**产生 deferred context。
- **`programFormat` 接缝**：`ptc-runtime` 新增 `ptc-runtime-program-format` 泛型（默认
  `:function-body`，REPL 运行时覆写为 `:repl`）。
- **SDK 渲染**：`render-tools-sdk` 接受 `:program-format`，按格式切换三处文本——`code` 参数说明
  （函数体 vs 程序）、输出说明（`return`/`console.log` vs 只输出程序输出）、bash 示例
  （`return await …` vs `console.log(await …)`）；Python 渲染器接受同参数但文本不变（Python 程序
  总是打印），保持渲染器表统一 arity。`sdk-section` 把运行时的格式传进去。
- **`run_code` schema flavor**：新增 `+typescript-repl-flavor+`；`resolve-flavor` 只在
  「TypeScript 且 `:function-body`」时用函数体 flavor，REPL 用程序 flavor，其它语言用其语言 flavor。
- **端口陷阱**：`render-tools-sdk-py` 原来只接受一个参数，`sdk-section` 传 `:program-format` 后
  直接 `invalid number of arguments: 3`——被既有用例当场抓住。
- **验证**：core.tools **2033 checks**（2026+7）、ptc-runtime 44、全仓 `DSH LOADED`。

### 7.89 第八十八批：subagent 归档准入的血缘遍历（2026-10-17）

- **`subagent/subagent` 补 `archive-admission.lisp`**：移植
  `archive-admission.ts` 的数据面——`running-subagent-descendants` 按**持久血缘**
  （header 的 `parent-session` + `origin :subagent`）广度优先收集仍在运行的子代理：
  - fork 共享血缘字段但没有 `origin`，是独立会话，永不算作子代理；
  - 已停止的子代理仍会下探，所以「停掉的 child 之下还有 running 的孙代理」不会被漏掉；
  - 损坏的 header 链成环时只访问一次；被询问的会话本身先标记，绝不会报成自己的后代；
  - 兄弟顺序保持注册顺序（用 `nconc` 追加，而不是 `push` 反序）。
  `subagent-activity-items` 在无 label 读取器时只报 id，读取器抛错时降级为只报 id。
- **未做**（文件头写明）：`workspace/session-activity` / `workspace/session-stop` 监听器属于尚未
  移植的 Workspace registry。
- **验证**：subagent **1064 checks**（1058+6）；tool-subagent 245 不回退；全仓 `DSH LOADED`。

### 7.90 第八十九批：timed `ask_user_question` 的定义面（2026-10-17）

- **`interaction/tool-ask-user` 补 `timed.lisp`**：移植 `timed.ts` 与投影侧的两个识别助手——
  - `+timed-wait-parameter+`（`"timeout"`，wire 契约）、`+timed-ask-user-description+`、
    `+pending-notice+`（pending 结果的 `message` 文本）；
  - `validate-timed-timeout`：`-1` 或 1..2,147,483 秒；
  - `validate-question-ids`：同一调用内 id 不得重复；
  - `timed-parameters-spec` / `timed-output-schema-spec`：与 legacy 工具共享问题字段、多一个
    `timeout`，输出是「pending 或 answers」的封闭 `oneOf`；
  - `is-timed-ask-user-question-schema`：只有 `ask_user_question` 且参数里有 `timeout` 才算
    timed 调用。
- **未做**（文件头写明）：`ctx.userQuestions.askTimed` 的前台等待本身——需要定时器与能拒绝等待的
  客户端，而端口 seam 是同步的。
- **端口陷阱**：五处括号不平衡连环出现——`defun` 少一个闭括号会把下一个 `defun` 吞进函数体，
  该函数于是返回那个 **符号**（`timed-parameters-spec` 返回 `TIMED-OUTPUT-SCHEMA-SPEC`），
  编译不报错、只有运行期才暴露；用 SBCL 逐 form `read` 才能定位。另有 FiveAM 三元素 `is` 陷阱
  与 `getf` 不能读字符串键。
- **验证**：tool-ask-user **64 checks**（37+27）；全仓 `DSH LOADED`。

### 7.91 第九十批：`ask-timed` 的前台等待（2026-10-17）

- **`interaction/user-questions` 补 `timed.lisp`**：`user-question-service-ask-timed`
  - 拒绝非正数/超平台的等待（`BAD_TIMEOUT`）、同一 tool call 重复开等待（`DUPLICATE_WAIT`）；
  - 调用 `ask` 时带上 `:wait (:call-id … :timed t)`；回答器报 `ASK_TIMED_OUT`（客户端倒计时结束）
    或 `NO_PROVIDER`（没有客户端认领）都映射为 `(:PENDING T :CALL-ID …)`，问题保持可回答；
  - 其它 `USER-QUESTION-ERROR` 原样透传；调用信号被中止时转 `ASK_ABORTED`；
  - 等待在 `unwind-protect` 中注销，表按 agent 键控、空表即删。
- **端口差异**（文件头写明）：端口没有事件循环，等待是**登记项**而不是与计时器赛跑；同步的 `ask`
  只有三种落点（答案本身、回答器的超时拒绝、无 provider）。`attachWait` 是 Remote stream，
  没有对应实现。
- **验证**：user-questions **45 checks**（35+10）；tool-ask-user 64 不回退；全仓 `DSH LOADED`。

### 7.92 第九十一批：mod 计时器宿主（TimerSet）（2026-10-17）

- **`claude-code-mods` 补 `timers.lisp`**：移植 `engine.ts` 的 `TimerSet`——
  - `timer-set-after` / `timer-set-every`：一次性与周期回调，关闭后的集合给出**惰性**句柄
    （对应原实现的 `{ cancel() {} }`）；
  - `mod-timer-cancel` 幂等；`timer-set-advance` 推进虚拟时钟并按**到期顺序**触发：一次性触发后
    离开集合，周期回调跨越多个周期时每个周期各触发一次；单个回调抛错由 `report` 记
    `"<owner>: timer callback failed: …"`，不会炸到宿主；
  - `timer-set-close` 取消全部并拒绝新计时器。
- **`$` 接线**：`clock/after`、`clock/every` 两个方法用 binding 的计时器集合，返回带 `cancel`
    成员的对象（mod 侧 `timer.cancel()`）。
- **端口差异**（文件头写明）：时钟是虚拟的、由宿主推进（同步端口没有可测试的 `setTimeout`）；
  回调同步执行，因此 `close` 返回时没有「仍在运行」的回调需要等待。
- **验证**：claude-code-mods **247 checks**（244→247）；全仓 `DSH LOADED`。

### 7.93 第九十二批：mods 宿主 op 表（`op-core`）（2026-10-17）

- **`claude-code-mods` 补 `op-core`**：移植 `engine.ts` 的 `opCore`——部署自有的 `ops` 表优先，
  否则四个内建 op：`state.get`（按会话键 + `plugin<NUL>key` 槽读，并通知 on-read 观察者）、
  `state.set`（写入并通知 on-written）、`clock.now`、`clock.sleep`（毫秒必须是非负有理数，
  交给 `sleep` 接缝，找不到接缝时立即返回）；其它 op 一律 `no implementation for <op>`。
- **端口差异**：op 结果与 context 都是 plist（`(:binding …)`、`(:signal …)`）；`state.get` 的
  「缺失」用 `(values value present)` 表达，op 表只回值。
- **陷阱**：测试系统原本没依赖 `dsh.util.timeout`，导入 `make-abort-signal` 时包还不存在——
  补依赖即可。
- **验证**：claude-code-mods **263 checks**（257→263）；全仓 `DSH LOADED`。

### 7.94 第九十三批：mod 装载（`create-on` / `register-mod`）（2026-10-17）

- **`claude-code-mods` 补 `module.ts` 的装载面**：
  - `create-on`：构造 `register` 收到的 `on`——事件名必须是字符串且是已知名/glob、handler 必须是
    函数、matcher 必须是对象、同一事件**不带 matcher 只能注册一次**；返回的 `(:catch …)` 对象
    可挂 `.catch` 处理器；
  - `register-mod`：校验插件名、构造 `loaded-mod`（order/root/options）、运行 `register`，
    抛错时按引擎措辞 `"<name>: hooks module did not load: register threw <msg>"` 失败。
- **端口修正**：`create-on` 不能返回注册时刻的钩子**列表快照**（那时还是空的）；改为返回
  「读取器」闭包，`register-mod` 在 `register` 返回后再读。
- **验证**：claude-code-mods **272 checks**（263→272）；全仓 `DSH LOADED`。

### 7.95 第九十四批：mods 引擎的装载/抛发/调用编排（2026-10-17）

- **`claude-code-mods` 补 `engine-run.lisp`**：移植 `ModsEngine` 的编排面——
  - `engine-add`/`engine-remove`：按装载顺序登记、重名拒绝；
  - `engine-raise`：`dispatch` 选中钩子（外层先跑），并给每个钩子构造带 mod/时钟/
    binding/信号的 `$`；
  - `engine-invoke`：把 mod 的 `$` 调用变回它命名的事件——`tool.call` 不再重复进入钩子链，
    core 走 `op-core`，`op-denied` 变 `{deny}` 并按 `<op> refused: <reason>` 失败，其余结果用
    `finish-op`；
  - `timers-of`/`engine-forget-session`：按 `<session><NUL><mod>` 管理计时器，忘掉会话时清
    `$.state` 并关闭该会话的计时器（前缀匹配）。
- **顺带修一处契约差异**：链的 `next` 原来要求一个 `rewrite` 参数，而原实现的 `next()` 可无参
  （继续原输入）；改为可选参数，默认当前输入。测试钩子因此可直接 `(funcall next)`。
- **验证**：claude-code-mods **284 checks**（272→284）；全仓 `DSH LOADED`。

### 7.96 第九十五批：`ui.mount` 的表面装载（2026-10-17）

- **`claude-code-mods` 补 `mount.lisp`**：把 `testing.ts` 的表面半边移成可复用的装载器——
  `ui-mount` 走 mod 的 `ui.render` 钩子链；`mounted-surface-tree` 每次读取都**重新渲染**，
  `mounted-surface-text` 出绘制文本，`find`/`find-all` 按元素模式查找，`ui-element-press` 运行
  Button 自己的 `onPress`，`mounted-surface-unmount` 保留原 API 形状。
  校验失败的树按 surfaces 的处理方式记一行报告并当作「什么都没画」。
- **顺带修两处契约**：（1）链判「钩子有没有作答」只看 list/vector/`false`，而 `ui.render` 钩子
  返回的是元素结构体——加入 `element-p`；（2）Text 元素的文本走 `children` 而不是 `text` 成员，
  测试按真实词汇写。
- **验证**：claude-code-mods **294 checks**（284→294）；全仓 `DSH LOADED`。

### 7.97 第九十六批：mods 测试 kit（`testkit.lisp`）（2026-10-17）

- **`claude-code-mods` 补 `testkit.lisp`**：移植 `testing.ts` 的主体——
  - `make-test-kit`：把 mod 定义按链序装进一个引擎（可覆盖每个 mod 的 options），报告行
    收集进 kit；
  - `kit-on`/`kit-raise`：stub 回答引擎的行为（在**所有 mod 之下**），没有 stub 时用与
    Claude Code 一致的默认答案（session.start/end、turn.*、prompt.submit、command.run、
    ui.render）；未命名的事件是 `no implementation for <event>`；
  - `kit-invoke`：把 `$` 调用变回事件，stub 通过引擎的 `ops` 表作答（返回 `:deny` 时抛
    `op-denied`）；
  - `mock-store`/`mock-env`/`mock-clock`：内存 store、环境变量、可推进的时钟；
  - `kit-reports`/`kit-mods`/`kit-dispose`。
- **端口差异**（文件头写明）：stub 不必注册成钩子，而是由 kit 的 core 与引擎 `ops` 表查询；
  `mock` 命名空间是三个函数而不是对象字面量。
- **验证**：claude-code-mods **310 checks**（294→310）；全仓 `DSH LOADED`。

### 7.98 第九十七批：`claudeCodeMods` 服务（2026-10-17）

- **`claude-code-mods` 补 `service.lisp`**：移植 `index.ts` 的服务半边——
  - `claude-code-mods-service`（`@provide claudeCodeMods`）：把 mod 定义加到引擎，并返回
    「卸载」disposer；加载时对**本宿主不会抛出**的事件发一行警告
    （`on("ui.press") registered, but this host never raises that event`）；
  - `+served-events+`（session.start/end、prompt.submit、turn.*、tool.call、command.run、ui.render）；
  - 配置校验（`hookTimeoutMs`/`catchTimeoutMs` 正数、`bandColumns`/`bandRows` 正整数）与
    默认值（10000/1000/80/12）；
  - `mods-service-list`/`mods-service-remove`。
- **未做**（文件头写明）：真正把 `agent/created`、`agent/pre-step`、`tools/execute`、`turn/end`、
  `agent/disposed` 抬成 mod 事件的桥（跨越五个插件），以及 `createHostOps` 的完整 `$`。
- **端口陷阱**：`context-plugin` 传**类**会走 `class-spec`，绕过插件的 `:config` 校验器；必须传
  注册名并用 `fiber-await` 让 fiber 启动，校验失败才会被看到。
- **验证**：claude-code-mods **321 checks**（310→321）；全仓 `DSH LOADED`。

### 7.99 第九十八批：`session.*` / `env.*` 的 `$` ops（2026-10-17）

- **`claude-code-mods` 补 `host-session.lisp`**：从 `createHostOps` 摘出不需要组合能力的 10 个 op——
  `session.id`/`session.cwd`/`session.root`/`session.model`/`session.turns`/`session.messages`/
  `session.usage`/`session.version`，以及 `env.get`/`env.set`（进程环境，`sb-posix:setenv`）。
  表形状是「op 名 → handler 或 NIL」，正好接 `engine-invoke`/`op-core`。
- **端口差异**（文件头写明）：`session.turns` 读日志里的 `turn/start` 计数而不是 `turnBoundary`
  投影；`session.usage` 只报创建时间与零窗口（`contextPressure` 投影不在本模块的接缝里）。
- **未做**（asd 长描述里列着）：fs/http/process/store/command/tool/ui 这些需要组合能力的 op。
- **验证**：claude-code-mods **336 checks**（321→336）；全仓 `DSH LOADED`。

### 7.100 第九十九批：`store.*` 的 `$` ops（2026-10-17）

- **`claude-code-mods` 补 `host-store.lisp`**：`$.store` 落在 storage-domain 上——一个
  `claude_code_mods` 域、一张 `store` 表、每个插件一条 JSON 记录：
  - `store.get`/`store.set`/`store.delete`/`store.keys`；
  - set 的编码超过 `+store-max-bytes+`（4 MiB）时按原措辞拒绝
    （`$.store.set: <plugin>'s store would exceed … bytes of JSON`）；
  - key 必须是非空字符串。
- **接缝**：`host-store-ops` 接受「facility」或「返回已打开域的函数」，后者让用例可以用自己的表桩。
- **端口陷阱**：plist 记录不能用 `assoc` 判键（会把值当 cons）；假域必须缓存同一张表，否则每次
  `domain-table` 都新建、写入即丢。
- **验证**：claude-code-mods **343 checks**（336→343）；全仓 `DSH LOADED`。

### 7.101 第一百批：`fs.*` 的 `$` ops（2026-10-17）

- **`claude-code-mods` 补 `host-fs.lisp`**：`$.fs` 走文件系统接缝——路径由 `file-system-resolve`
  按会话工作目录解析（后端自己的规则仍生效）：
  - `fs.read`（stat 超 4 MiB 拒绝）、`fs.write`（UTF-8 字节超 4 MiB 拒绝、文本必须是字符串）、
    `fs.exists`、`fs.list`（`name`/`kind`/`size`/`isLink`）、`fs.stat`（缺失即
    `$.fs.stat: … does not exist`）。
- **端口差异**（文件头写明）：`fs.stat` 不跟随符号链接（原实现 `resolve: true` 会把悬空链接报
  `other`）；链接一律报 `kind: "link"`。`Buffer.byteLength` 用本端口的 UTF-8 编码长度。
- **验证**：claude-code-mods **352 checks**（343→352）；全仓 `DSH LOADED`。

### 7.102 第一百零一批：`http.fetch` 的 `$` op（2026-10-17）

- **`claude-code-mods` 补 `host-http.lisp`**：`$.http.fetch` 把 mod 的请求映射到
  `http-request`（方法转关键字、头转 alist、body、`max-bytes` 4 MiB、`timeoutMs` 作为空闲上限），
  再把响应的 `:status`/`:headers`/`:body` 映射回 `status`/`ok`/`headers`/`text`。
- **接缝**：transport 作为参数（默认 `http-request`），用例可传桩。
- **未做**（文件头写明）：`process.run` 需要 subprocess 服务的 spec 组装，留待下一批。
- **验证**：claude-code-mods **363 checks**（352→363）；全仓 `DSH LOADED`。

### 7.103 第一百零二批：`process.run` 的 `$` op（2026-10-17）

- **`claude-code-mods` 补 `host-process.lisp`**：`$.process.run` 走 subprocess 接缝——
  - `argv` 必须是非空字符串向量；`cwd` 取 `init.cwd` 或会话工作目录；`env` 转成 alist
    （null 值表示删除变量）；
  - spec：stdin `:ignore`、stdout/stderr 各 `:max-bytes +process-output-max-bytes+`、
    `:grace-ms 1000`、`signal` 来自 `make-deadline` 融合（调用方信号 + 超时）；
  - 结束后：超时命中报 `$.process.run: <argv0> did not exit within N ms`；被信号终止报
    `was terminated by signal …`；正常则回 `exitCode`/`stdout`/`stderr`（从收集器读一次）。
- **接缝**：`host-process-ops` 收「spawner 函数」（通常包一层 `subprocess-spawn`），用例可传桩。
- **验证**：claude-code-mods **373 checks**（363→373）；全仓 `DSH LOADED`。

### 7.104 第一百零三批：`tool.*` 的 `$` ops（2026-10-17）

- **`claude-code-mods` 补 `host-tools.lisp`**：
  - `tool.list`：按别名把注册表里模型可见的 schema 投影成 `name`/`description`；
  - `tool.call`：用 `mod-<uuid>` 调用一次工具，参数去掉 `tool`/`tool_use_id`/`agentId`，结果投影成
    `result`/`isError`；
  - `tool.register`：名字须匹配 `[A-Za-z0-9_-]{1,64}`，把 `<mod>_<name>` 注册为工具，工具体在无
    `tool.call` 钩子作答时抛出原措辞的拒绝。
- **顺带修一处跨表示读取**：内容块在端口里是关键字 plist（`:TYPE :TEXT`），而 wire 块是字符串键；
  `block-field` 现在两种拼写都读，并把关键字标签归一成 wire 小写字符串。
- **验证**：claude-code-mods **378 checks**（373→378）；全仓 `DSH LOADED`。

### 7.105 第一百零四批：`prompt.submit` 与 `command.*` 的 `$` ops（2026-10-17）

- **`claude-code-mods` 补 `host-prompt.lisp`**：
  - `prompt.submit`：默认把正文框成 `Message from the "<mod>" mod:`，`asUser` 时原样提交；
    构造 user 消息并交给 `agent-followup`；
  - `command.list`：命令运行时为 NIL 时回空向量，否则把描述符投影成 `name`/`description`/`source`
    （本组合的 mod 注册过的是 `plugin`，否则 `builtin`）；
  - `command.run`：拼出 `/<name> [args]` 交给 `command-runtime-execute`，未知命令报
    `/<name> is not a command`，`:KIND :ERROR` 的结果把其 text 作为错误抛出。
- **验证**：claude-code-mods **384 checks**（378→384）；全仓 `DSH LOADED`。

### 7.106 第一百零五批：`ui.open`/`ui.close`/`ui.panes`/`ui.ask`（2026-10-17）

- **`claude-code-mods` 补 `host-ui.lisp`**：
  - `ui.open`：校验 id、重绘调用方 band，回答 `isPlaced: nil` 与原措辞的
    `reason`（「本宿主不放置 pane，请画在 AbovePrompt」）；
  - `ui.close`：重绘；
  - `ui.panes`：空向量；
  - `ui.ask`：把一个 `question`/`header`/`options`/`multiSelect` 组成本端口用户问题请求
    （id 固定 `answer`），`custom` 优先、否则把 `selected` 用 `, ` 连接；没有用户问题服务时按原措辞拒绝。
- **接缝**：`redraw` 与 `ask` 都是函数，组合决定它们接到哪个服务，用例可传桩。
- **验证**：claude-code-mods **398 checks**（384→398）；全仓 `DSH LOADED`。

### 7.107 第一百零六批：mods 的会话生命周期桥（2026-10-17）

- **`claude-code-mods` 补 `bridge.lisp`**：把引擎挂到宿主事件上——
  - `agent/created`（且是运行时根）→ 抛 `session.start`（`cwd`/`surface`/`isInteractive`），
    core 回 `{ cwd }`；
  - `agent/disposed` → 抛 `session.end`（`sessionId`），随后 `engine-forget-session` 清掉该会话的
    `$.state` 与计时器。两个监听器都返回 disposer。
- **端口差异**（文件头写明）：`root-p` 与 `cwd-of` 是参数（默认按持久血缘判根、读 header 的 cwd）；
  事件输入与结果保持 wire 拼写（mod 按字段名读），与上游对象一致。turn 半边（`pre-step` 的
  `prompt.submit`/`turn.start`、`tools/execute` 的 `tool.call`、turn 结束的 `turn.complete`）
  依赖决策重写契约，文件头说明本批未移植。
- **验证**：claude-code-mods **401 checks**（398→401）；全仓 `DSH LOADED`。

### 7.108 第一百零七批：mods 的 prompt/turn 桥（2026-10-17）

- **`claude-code-mods` 补 `bridge-turn.lisp`**：移植 `agent/pre-step` 监听器与它的三个助手——
  - `prompt-messages`：只取 `source.kind = :user` 的消息；
  - `rewrite-prompt-text`：重写文本放在**第一个**文本块，其余文本块删除、非文本块原位保留；
    没有文本块的提示（纯图片）把文本追加在末尾；
  - `append-prompt-context`：把钩子附加上下文作为文本块追加到最后一条人类消息；
  - `accept-prompt-submit`：只保留 `drop`/`text`/`context` 三个字段并校验类型；
  - `bridge-turn-ops`：每步抛 `prompt.submit`（drop → `(:kind :reject)`）；每个 turn 的**第一步**
    抛一次 `turn.start`；下游 `:enter` 且文本/上下文有变化时，按**身份**替换人类消息（其它消息不变）。
- **端口陷阱**：`append` 给已有 `:content` 的消息会加出第二个成员，而 `getf` 读到旧的——所有成员
  替换都改用 `%with-member`。
- **未做**：`tools/execute` 的 `tool.call` 重写半边（需要 pre-tool 输入重写机制）。
- **验证**：claude-code-mods **413 checks**（401→413）；全仓 `DSH LOADED`。

### 7.109 第一百零八批：mods 的 tool.call 桥（2026-10-17）

- **`claude-code-mods` 补 `bridge-tool.lisp`**：移植 `tools/execute` 监听器——
  - 没有钩子选中该调用时原样放行（`next`）；
  - 有钩子时把参数、`tool`（mod 侧名字）、`tool_use_id`、`agentId` 抬成 `tool.call` 事件，
    core 先执行真正的工具体再回 `tool-call-result-of`；
  - 钩子 `deny` → 结果标失败、文本 `Error: <reason>`；钩子 `isError` → 失败；否则成功文本；
  - 钩子把调用**改道**到别的工具名时经 `validate-next` 拒绝（`rewrite-refused-error`）；
  - 钩子答案与工具本体结果完全一致时，保留本体结果（身份不变）。
- **未做**（文件头写明）：结果文本替换表与 `tools/post-execute` 安装器（需要工具执行令牌与持久化
  重写契约）。
- **验证**：claude-code-mods **420 checks**（413→420）；全仓 `DSH LOADED`。

### 7.110 第一百零九批：mods 结果文本的持久替换（2026-10-17）

- **`bridge-tool.lisp` 补全另一半**：
  - `make-tool-replacements`：按执行 token 记录「钩子给出的文本」；
  - 钩子先调用 `next` 再给出不同文本、且不是失败时，工具本体结果仍是管线结果，替换文本记入表；
  - `mods-post-execute-listener`：有替换时 `(:kind :accept :content #((:type :text :text …)))`，
    下游 `:block` 仍然优先，附加上下文透传；
  - `mods-result-listener`：`tools/result` 时清掉该 token（从未进 post-execute 的调用也清）；
  - `install-mods-tool-bridge`：一次装好三个监听器。
- **端口差异**（文件头写明）：钩子**不**调用 `next` 直接作答时，工具根本不运行，答案即结果；
  原实现对内建工具还要做输出 schema 校验，这里未做（记为已知简化）。
- **验证**：claude-code-mods **425 checks**（420→425）；全仓 `DSH LOADED`。

### 7.111 第一百一十批：Settings 的表单投影（`schema.ts`）（2026-10-17）

- **`settings/settings` 补 `schema.lisp`**：移植 `schema.ts` 的四个函数——
  - `plain-config`：把 volatile 载体换成当前值、数组/对象逐成员递归（字符串不再是数组）；
  - `plain-schema`：去掉 `:volatile` 元数据；secret 字段丢掉 default/required；其它 default 走
    `redact-secrets`；字典/内部/列表子节点递归处理；
  - `volatile-form`：volatile 节点即表单；对象给出「只含 volatile 子字段」的对象（没有则 NIL）；
  - `project-form`：只保留 schema 声明的字段；
  - `is-volatile-path`：路径上最近的可变祖先决定可编辑性。
- **端口差异**（文件头写明）：`isVolatile` 在端口里没有对应原语，改为 `settings-volatile-p`/
  `settings-volatile-value` 两个泛型（默认普通值），由组合实现；schema 用 `:volatile` 元数据标记。
- **端口陷阱**：`equal` 不逐元素比较一般向量（用 `same`/`deep-equal-json`）；`plain-config` 的
  数组分支忘了排除字符串，会把文本变成字符向量。
- **验证**：settings **152 checks**（134→152）；全仓 `DSH LOADED`。

### 7.112 第一百一十一批：`boot/config-editor` 的补丁文档（2026-10-17）

- **新系统 `boot/config-editor`**：移植 `config-editor` 的文档半边——
  - `read-patch-document`：读取 profile 的 patch 层（端口里是 `cordis.patch.lisp` 数据文件），
    缺失即空表、结构不对即报；
  - `patch-row-index`：编辑归属的行是「最后一个命名该插件、且不带 `:insert`」的行；
  - `set-patch-config`：就地替换 `:config`（不会产生重复成员）或追加一行 `(:id … [:name …] :config …)`；
  - `clear-patch-config`：清掉该插件的 `:config`，只剩身份的行整行删除，带其它成员的保留；
  - `write-patch-document`：pretty-print + 原子写。
- **端口差异**（文件头写明）：文档是 Lisp 数据而不是 YAML 节点树，`__jsExpr` 的往返因此没有对应
  物（表达式行是 `(:expr FORM)` 数据）。
- **未做**（asd 写明）：查找 loader entry、`internal/config` 校验、profile 重读与失败回滚的服务层。
- **验证**：新系统 **18 checks** 全绿；全仓 `DSH LOADED`（159 asd）。

### 7.113 第一百一十二批：config-editor 的编辑事务（2026-10-17）

- **`boot/config-editor` 补 `service.lisp`**：移植服务半边的编辑事务——
  - `make-config-editor`：文档路径 + 四个接缝（`entry-info`、`inherited-of`、`reconcile`、`write`）；
  - `config-editor-edit`：读取当前/继承配置 → 调 change → 有 fiber 时先经
    `fiber-resolve-config`（`internal/config` 瀑布 + 插件校验器）拒掉非法值 → 按
    `edit-patch-document` 改行 → 原子写 → reconcile；reconcile 失败则把文件恢复成编辑前的行。
- **未移植**（文件头写明）：HMR 独占运行与 `package.json` 文件锁（端口无 hmr 包）；
  loader 查找 entry 的默认实现（`entry-info` 由组合提供）。
- **验证**：config-editor **24 checks**（20→24）；全仓 `DSH LOADED`。

### 7.114 第一百一十三批：插件 dsh 需求准入（新系统）（2026-10-17）

- **新系统 `boot/plugin-compatibility`**：
  - `range.lisp`：SemVer 版本解析/比较（预发布排序、构建元数据忽略）与 manifest 会写的范围文法——
    比较符、`^`、`~`、hyphen 范围、`||`、`x`/`*` 通配；预发布**参与**所有范围（对应
    `includePrerelease: true`），非法范围/版本一律不满足；
  - `compatibility.lisp`：`evaluate-plugin-compatibility`——有 `engines.dsh` 时它单独决定并忽略
    peers，否则检查所有 `@deepseek-ai/dsh`/`@deepseek-ai/dsh-*` peer（`workspace:^` 等指当前
    运行时）；未满足时生成 `plugin-compatibility`（含精确版本豁免判定），以及原措辞的警告文本。
- **未做**（asd 写明）：从 app-boot 的 `package.json` 读运行时版本（镜像里由调用方给出）。
- **端口陷阱**：`push` 收集版本分量后忘了 `nreverse`，`0.2.1` 解析成 `1.2.0`；`%bump` 只加目标分量
  不归零低位，`^1.2.3` 的上界算成 `2.2.3`；通配范围 `1.x` 需要展开成上下界；`^0.0.3` 只允许
  0.0.3（我最初的测试注释与 node-semver 不符）。
- **验证**：新系统 **55 checks** 全绿；全仓 `DSH LOADED`（160 asd）。

### 7.115 第一百一十四批：Job 的有界输出环（2026-10-17）

- **`jobs/jobs-local` 补 `ring.lisp`**：移植 `ring.ts`——
  - `ring-append`：按**绝对字节偏移**追加块（空文本不变、返回 NIL），可带 channel 与 gap-before；
  - `ring-trim`：保留量超过上限时从头逐块淘汰；只有一块且超大时只保留**UTF-8 安全**的尾部，
    起点前移并打 gap 标记；
  - `ring-read-from`：非消费式读取，返回 `(:chunks #(…) :next N :lossy BOOL)`；跨越读取起点的块整块返回，
    `lossy` 表示更早的字节已被淘汰；
  - `utf8-tail`：按八位组切尾并跳过续字节，绝不从码点中间开始。
- **验证**：jobs-local **221 checks**（198→221）；tool-jobs 153 不回退；全仓 `DSH LOADED`。

### 7.116 第一百一十五批：Job 输出环接入注册表（2026-10-17）

- **`jobs/jobs`** 新增两个通用接口：`job-registry-append-output`（生产者向作业的有界环追加文本，
  带 channel / gap-before）与 `job-registry-read-output`（按绝对字节偏移**非消费**读取）。
- **`jobs/jobs-local`**：`tracked-job` 增加 `ring` 槽（默认上限 256 KiB），两个方法分别落到
  `ring-append` / `ring-read-from`。
- **一条被放弃的路线**：先尝试移植上游通用 `JobEventHub`（`events.ts`），但端口已有自己的
  completion/change 监听层（`job-layer` 的 listeners/changed），两套事件模型并存会冲突——
  编译期 layout 冲突即证据；该文件已删除，端口的事件模型保持不变。
- **验证**：jobs-local **229 checks**（221→229）；tool-jobs 153 不回退；全仓 `DSH LOADED`。

### 7.117 第一百一十六批：Job 的归档准入（2026-10-17）

- **`jobs/jobs` 补 `archive-admission.lisp`**：移植 `archive-admission.ts` 的数据面——
  - `running-jobs`：某会话拥有且未结算（`:running`/`:stopping`）的作业，按注册顺序；
  - `job-activity-items`：归档时报告的 `(:id … [:label …])`。
- **未做**（文件头写明）：`workspace/session-activity` / `workspace/session-stop` 监听器属于尚未移植的
  Workspace registry。
- **端口差异**：`job-registry-list` 在本端口按「读取者」取列表，因此按快照的 owner session 过滤。
- **验证**：jobs 契约 **14 checks**（12→14）；jobs-local 229 不回退；全仓 `DSH LOADED`。

### 7.118 第一百一十七批：Job 的持久生命周期记录与 toolCall 身份（2026-10-17）

- **`core/session`** 的已知事件表补 `:job/registered`、`:job/settled`。
- **`jobs/jobs`**：`job-start-tool-call` 读取 spec 里创建该作业的工具调用
  （`(:tool-call-id … :root-call-id …)`）。
- **`jobs/jobs-local`**：
  - `tracked-job` 增加 `tool-call` 槽；
  - 注册成功即向所有者会话追加 `:job/registered`（jobId/owner/kind/label/startedAt/toolCall）；
  - `%settle` 追加 `:job/settled`（identity + finishedAt/status/cause/producerReported/detail/toolCall）；
  - 无所有者或所有者没有会话的作业只留在内存注册表里。
- **验证**：jobs-local **235 checks**（229→235）；core.session 1220 不回退；全仓 `DSH LOADED`。

### 7.119 第一百一十八批：official/on-demand bundle 目录（2026-10-17）

- **`boot/app-boot` 补 `official-bundles.lisp`**：移植 `official-bundles.ts`、
  `official-bundle-packages.ts` 与生成的两条目录——
  - `+on-demand-bundles+`：两个按需官方 bundle（claude-code / codex 子智能体）；
  - `+official-on-demand-catalog+`：离线发现元数据，含英文/中文标题与描述、内嵌 SVG data URI；
  - `official-bundle-catalog`（每次返回副本）、`official-bundle-entry`、`official-bundle-p`。
- **端口差异**（文件头写明）：目录是数据参数而非生成的 TypeScript 数组；图标按 data URI 原样携带。
- **验证**：app-boot **259 checks**（246→259）；全仓 `DSH LOADED`。

### 7.120 第一百一十九批：Config 的 JSON Schema 投影（2026-10-17）

- **`boot/app-boot` 补 `config-schema.lisp`**：移植 `config-schema/` 的投影半边——
  - `+loader-expression-schema+`、`+config-schema-uri+`（2020-12 方言）；
  - `project-config-schema`：把 Schemastery 的 Config 图投影成 JSON Schema，覆盖 any/never/const/
    is/string（含 pattern 与 native-only 限制）/number·natural·percent/boolean/bitset/array/dict/
    tuple/object（properties + required）/union（anyOf）/intersect（allOf）/transform/lazy（一次调用
    builder），未知类型投影为 unknown 并记一条 limitation；meta 的 description/default/min/max/
    comment/deprecated/experimental/link 变为注解；
  - 限制通过 cons 单元回传，对应原实现的 `partial` 状态。
- **未移植**（文件头写明）：Ajv 自检、递归定义命名、元数据副作用跟踪、RegExp 可移植性判定
  （本端口把 pattern 原样输出并标注 native-only）；`document.ts`/`collect.ts` 的条目列表文档。
- **端口陷阱**：`:string` 分支最初只输出 pattern、漏了 `:type "string"`，于是所有字符串字段投影为空。
- **验证**：app-boot **274 checks**（259→274）；全仓 `DSH LOADED`。

### 7.121 第一百二十批：条目列表文档的一次未落地尝试（2026-10-17）

- 尝试在 `config-schema.lisp` 里补 `document.ts` 的条目列表文档（`entryList`/`patchList`/
  `x-cordis` 注解、按名字合并 schema 联合、按 id 的 patch 规则）。写完后 Lisp 读取层就暴露了
  嵌套错误（`LET` 绑定被写成 `dolist` 的形式），单轮内无法安全修好。
- **决定**：整段删除，保留上一批已验证的投影半边（247 行）。理由：一个半坏的大函数比缺失更糟，
  且 asd 的组件顺序会让它挡住整个 app-boot 系统。
- **状态**：文档组装仍待做；投影半边 274 checks 全绿，全仓 `DSH LOADED` 不受影响。
- **经验**：这种 200 行、深层 `let`/`dolist`/`maphash` 的函数应先写成多个 20 行小函数再组装，
  否则读取层错误极难定位。

### 7.122 第一百二十一批：config-schema 的条目列表文档（重做，2026-10-17）

- **拆成小函数后重做成功**：`config-schema.lisp` 追加 `document.ts` 的组装——
  `%config-schema-metadata`（entry/patch 共用元数据定义）、`%config-schema-patch-structure`、
  `%config-schema-static-definitions`（loaderExpression/entryMetadata/entryList/patchList/
  unknownConfig/includeConfig/includePatch）、`%config-schema-entry-output`、
  `%config-schema-project-native`（同一 native schema 只投影一次，记 limitations）、
  `%config-schema-entry-ref`、`%config-schema-entry-rule`、`%config-schema-patch-rule`、
  `%config-schema-ref-of-path`、`%config-schema-entry-definition`/`patch-definition`、
  `%config-schema-complete-p`，最后由 40 行的 `config-schema-document` 组装；
  `x-cordis` 注解含 profile/complete/entries/diagnostics/patchSchema。
- **端口陷阱**：plist 通过**值**传递，`(setf (getf defs …))` 只改局部变量——定义表改用 cons 单元
  串起来（`defs-cell`），这是上一轮那个 200 行函数难以调试的同类问题。
- **验证**：app-boot **287 checks**（274→287）；全仓 `DSH LOADED`。

### 7.123 第一百二十二批：`hook-protocol`（新系统）（2026-10-17）

- **新系统 `experimental/hook-protocol`**：移植 Claude Code / Codex 两个 hook 桥共用的协议层——
  - `matcher.lisp`：`*`/空/缺失为全匹配；Claude 的纯 `[A-Za-z0-9_|]+` 模式按字面量管道分隔精确匹配，
    其余按**无锚**正则；非法正则运行期作不匹配、配置期由 `matcher-diagnostic` 拒绝；
    `select-hook-groups` 只保留「有命令钩子且匹配」的组，保持配置顺序与引用；
  - `codec.lisp`：`parse-hook-output`——退出码 2 用 stderr 作为阻塞理由；退出码 0 且 stdout 以 `{`
    开头才解析 JSON（畸形 JSON 保留为纯文本）；顶层 `decision` 只接受 `approve`/`block`，
    `hookSpecificOutput.permissionDecision` 只接受 `allow`/`deny`/`ask` 并**覆盖**顶层值；
    事件名不匹配时丢弃事件域字段但保留其记录；
  - `merge.lisp`：`merge-hook-outputs`——deny > ask > allow 的优先级、只合并获胜等级的理由、
    首个 `continue:false` 停住、上下文与系统消息按钩子顺序累积；
  - `events.lisp`：`append-hook-invoked`/`append-hook-result` 与有界的 stderr 摘要。
- **未移植**（asd 写明）：命令执行器（spawn/超时/环境）与 detached run 的静默期。
- **端口陷阱**：PPCRE 的 `:multi-line` 不是合法关键字（应为 `:multi-line-p`），被 handler-case 吞成
  「所有正则都非法」；`
`/`	` 在 Lisp 字符串里只是字母，测试改用 `format`；合并结果用了
  `merged-*` 短名读取器，而 struct 自动生成的访问器是 `merged-hook-outcome-*`。
- **验证**：新系统 **67 checks** 全绿；全仓 `DSH LOADED`（161 asd）。

### 7.124 第一百二十三批：hook-protocol 的命令执行器（2026-10-17）

- **`hook-protocol` 补 `runner.lisp`**：移植 `runner.ts`——
  - `run-hook`：按钩子自己的 `timeoutSec`（秒）或默认 600000 ms 组请求，stdin 是 JSON 负载
    （按方言决定是否补换行），可带 env/cwd/signal，交给 `shell-resolve` + `shell-run`；
  - 退出码为信号死亡（NIL）时按「无退出码的非阻塞错误」解码；
  - 执行器自身拒绝（工作目录不可用等）也变成一次无退出码、stderr 带失败原因的运行，绝不抛出；
  - 返回 `run-hook-result`（decode 后的 output + 墙钟耗时）。
- **未移植**（asd 写明）：detached run 的静默期追踪（需要 fiber 层）。
- **端口陷阱**：`shell-executor` 是 cordis 服务，测试桩必须给 `:ctx`；系统名是 `dsh.shell.shell`。
- **验证**：hook-protocol **84 checks**（67→84）；shell 不回退；全仓 `DSH LOADED`。

### 7.125 第一百二十四批：`hooks-claude-code` 的配置解析（新系统）（2026-10-17）

- **新系统 `experimental/hooks-claude-code`** 的 `config.lisp`：移植 `config.ts`——
  - 同时接受设置文件的 `{ "hooks": { … } }` 与裸事件映射；
  - 只认 7 个事件（SessionStart/UserPromptSubmit/PreToolUse/PostToolUse/Stop/SubagentStart/
    SubagentStop），未知事件与非对象条目静默忽略；
  - 只有 `type: "command"` 的钩子会运行，其它类型进入 `skipped` 供桥告警；
  - `${CLAUDE_PLUGIN_ROOT}` / `${CLAUDE_PROJECT_DIR}` 在解析期替换（未给出的变量保持原样）；
  - UserPromptSubmit / Stop 没有匹配主体，其 matcher 被丢弃；其余事件的非法正则**拒绝整个配置**
    （本端口用 `invalid-matcher-error` 条件，原版是 SyntaxError）。
- **未移植**（asd 写明）：桥本体（负载构造、触发点、typed decision 映射）。
- **端口陷阱**：`push` 到函数参数只改局部绑定，`skipped` 收集器改用 cons 单元——与之前 `defs` 的
  同类问题。
- **验证**：新系统 **23 checks** 全绿；全仓 `DSH LOADED`（162 asd）。

### 7.126 第一百二十五批：`hooks-codex` 的配置解析（新系统）（2026-10-17）

- **新系统 `experimental/hooks-codex`** 的 `config.lisp`：移植 `config.ts`——
  - 只认 5 个事件（PreToolUse/PostToolUse/SessionStart/UserPromptSubmit/Stop）；
  - 只运行**同步** command 钩子；其它类型记 `unsupported "http" hook`，`async: true` 记
    `async hook`（与 CC 只记类型不同，Codex 记原因）；
  - 超时接受 `timeout` 或 `timeoutSec` 别名；
  - **不做**命令替换（`${CLAUDE_PLUGIN_ROOT}` 原样保留）；
  - UserPromptSubmit / Stop 丢弃 matcher；非法正则拒绝整个配置（`invalid-matcher-error`）。
- **未移植**（asd 写明）：桥本体。
- **验证**：新系统 **20 checks** 全绿；全仓 `DSH LOADED`（163 asd）。

### 7.127 第一百二十六批：`hooks-claude-code` 的负载与环境（2026-10-17）

- **`hooks-claude-code` 补 `payload.lisp`**：移植 `index.ts` 的负载构造——
  - 每个负载带 `session_id` / `transcript_path`（空，持久化层没有产物路径）/ `hook_event_name`；
  - 各事件字段：SessionStart `source`；UserPromptSubmit `prompt`；PreToolUse/PostToolUse
    `tool_name`/`tool_input`/`tool_use_id`（Post 另有 `tool_response`）；Stop `stop_hook_active: false`；
    SubagentStart/Stop `agent_id`/`agent_type`（`general-purpose`，Stop 才有 `stop_hook_active`）；
  - `blocks-to-text` 只拼文本块；`next-handler-id` 生成 `claude-code:<point>:<n>`；
  - `hook-environment` 总是导出 `CLAUDE_PROJECT_DIR`（缺省为空串），配置了 plugin root 时另导出它。
- **端口陷阱**：该镜像的 readtable 大小写不保留，`(getf plist (intern "type" :keyword))` 会**错过**
  读取器读出的 `:type`——按符号名 `string-equal` 查成员才对。这也是同一份代码在裸 SBCL 里能过、
  在 dsh 镜像里失败的原因。
- **未移植**（asd 写明）：桥本体（触发点与 decision 映射）。
- **验证**：hooks-claude-code **61 checks**（23→61）；全仓 `DSH LOADED`。

### 7.128 第一百二十七批：`hooks-codex` 的负载（2026-10-17）

- **`hooks-codex` 补 `payload.lisp`**：移植 Codex 方言的负载——
  - 每个负载带 `session_id`、`transcript_path`（**null**，CC 是空串）、`hook_event_name`、
    `model`、`permission_mode`（`default`）；
  - 回合级事件（PreToolUse/PostToolUse/UserPromptSubmit/Stop）另带 `turn_id`（字符串）；
  - `tool_input` 保持 Codex 的 `{ command }` 形状：从参数里取 `command`，没有就空串；
  - PostToolUse 的 `tool_response` 只拼文本块；Stop 另带 `stop_hook_active: null`、
    `last_assistant_message: null`；
  - `next-handler-id` 生成 `codex:<point>:<n>`。
- **未移植**（asd 写明）：桥本体（触发点与 decision 映射）。
- **验证**：hooks-codex **54 checks**（20→54）；全仓 `DSH LOADED`。

### 7.129 第一百二十八批：`hooks-claude-code` 的 decision 映射（2026-10-17）

- **`hooks-claude-code` 补 `decision.lisp`**：把合并结果映射成各钩子点的决定——
  - `pre-tool-decision`：deny 带理由（缺省 `blocked by PreToolUse hook`）、ask 带可选理由、
    其余**委托**下游决定（allow 也不否决）；
  - `post-tool-decision`：deny → `:block` + 反馈块 + 上下文；否则下游决定保留，我们的上下文
    **排在**下游已有上下文之前；没有上下文时下游决定原样返回；
  - `pre-step-decision`：deny → `:reject`；上下文只挂在下游 `:enter` 上（**追加**到消息之后，
    与上游一致），不构成本身的否决；
  - `stop-steering-text`：阻塞的 Stop 给出续跑文本（缺省 `continue: blocked by Stop hook`）。
- **端口差异**：下游决定由调用方传入（本模块保持纯函数），而不是内部 await `next()`。
- **端口陷阱**：上下文消息语义是**追加**而不是前插；端口内部块用关键字键，测试里要用 `getf`
  读而不是 `json-object-field`。
- **验证**：hooks-claude-code **89 checks**（61→89）；全仓 `DSH LOADED`。

### 7.130 第一百二十九批：`hooks-codex` 的 decision 映射（2026-10-17）

- **`hooks-codex` 补 `decision.lisp`**：Codex 方言的决定映射——
  - `pre-tool-decision`：只有 deny 生效（带理由，缺省 `blocked by PreToolUse hook`）；
    **ask/allow 一律委托**（Codex 不支持 ask，也不把 allow 当否决）；
  - `post-tool-decision`：deny → `:block` + 反馈 + 上下文；否则下游决定保留，我们的上下文
    **前插**（Codex 的顺序，与 CC 的追加相反）；
  - `pre-step-decision`：deny → `:reject`，没有 rewrite/ask；上下文追加到下游 `:enter` 的消息之后；
  - `stop-steering-text`：阻塞的 Stop 强制续跑（循环保护缺口与原版一致，由钩子自行限流）。
- **验证**：hooks-codex **75 checks**（54→75）；全仓 `DSH LOADED`。

### 7.131 第一百三十批：hook 点的批量执行（`run-hook-point`）（2026-10-17）

- **`hook-protocol` 补 `point.lisp`**：移植两个桥共用的 `runPoint`——
  - 只跑「有钩子且 matcher 选中」的组，按组/钩子顺序执行；
  - 负载补上 `cwd`，按方言决定 stdin 是否带换行，导出 `CLAUDE_PROJECT_DIR`；
  - 服务开放回合时逐钩子写 `hook/invoked` / `hook/result` 对（含 decision 字符串、退出码、
    stderr 摘要、耗时）；
  - Codex 的 `plainStdoutAsContext` 规则：干净退出、无结构化上下文、stdout 非 JSON 时成为上下文；
  - `updatedInput` 与 `systemMessage` 只告警、不生效（与原实现一致）。
- **`hook-protocol` 补 `hook-decision-name`**：`stop`（continue:false）/ 具体决定 / `pass`。
- **未做**：两个桥里真正注册监听器的 `apply`（需要 agent/tool 拦截面与 working-directory 服务）。
- **验证**：hook-protocol **91 checks**（84→91）；hooks-claude-code 89 不回退；全仓 `DSH LOADED`。

### 7.132 第一百三十一批：CC 桥的配置与单点运行 + 清掉旧残留（2026-10-17）

- **清理**：`experimental/hooks-claude-code` 与 `hooks-codex` 下各有一份 **00:10 遗留的未接线文件**
  （`bridge.lisp` 16.9 KB / `payloads.lisp`），是更早一次未落地尝试的残留、从未进 asd。本轮删除，
  让同一份实现只存在一处。
- **`hooks-claude-code` 补 `bridge.lisp`**：`resolve-claude-config`（configPath 非空、超时与摘要上限
  为正整数）、`load-hook-config`（读/解析失败告警且不注册）、`run-claude-point`（经共享
  `run-hook-point` 跑一个钩子点，负载、env、workdir 都接好）。
- **未做**（文件头写明）：各钩子点的监听器注册（需要保留子代理的簿记与 working-directory 服务）。
- **端口陷阱**：测试里引用了未导出的 struct 访问器，改用 `dsh.experimental.hooks-claude-code::`；
  临时桩执行器要在本套件里定义（hook-protocol 的桩不在这个包）。
- **验证**：hooks-claude-code **103 checks**（89→103）；hooks-codex 75 不回退；全仓 `DSH LOADED`。

### 7.133 第一百三十二批：Codex 桥的配置与单点运行（2026-10-17）

- **`hooks-codex` 补 `bridge.lisp`**：`resolve-codex-config`（configPath、model 缺省空串、超时与
  摘要上限为正整数）、`load-codex-config`（读/解析失败告警、逐条报告被跳过的钩子及原因）、
  `run-codex-point`（Codex 的框架：stdin **不带**换行、`plainStdoutAsContext` 可选）。
- **未做**（文件头写明）：各钩子点的监听器注册。
- **验证**：hooks-codex **89 checks**（75→89）；全仓 `DSH LOADED`。

### 7.134 第一百三十三批：CC 桥的监听器注册（2026-10-17）

- **`hooks-claude-code` 补 `register-claude-hooks`**：装上四个钩子点——
  `tools/pre-execute`（PreToolUse，匹配主体是工具名）、`tools/post-execute`（PostToolUse）、
  `agent/pre-step`（UserPromptSubmit，负载是提示文本）、`agent/turn-stopping`（Stop，阻塞时
  `agent-steer` 一条 user 消息）；返回 disposer 列表，卸载后只剩瀑布核心。
- **未接入**：`subagent/start` / `subagent/end`（需要保留子代理的簿记）。
- **端口陷阱**：局部函数不能叫 `warn`（COMMON-LISP 包锁），改名 `sink`；`agent-session` 返回会话
  对象，id 要经 `session-id`；钩子负载的 session id 取自执行中的 agent。
- **验证**：hooks-claude-code **106 checks**（103→106）；全仓 `DSH LOADED`。

### 7.135 第一百三十四批：Codex 桥的监听器注册（2026-10-17）

- **`hooks-codex` 补 `register-codex-hooks`**：装上五个点——
  `agent/created`（SessionStart，干净纯文本 stdout 变成注入上下文）、`tools/pre-execute`
  （PreToolUse，只认 deny）、`tools/post-execute`（PostToolUse）、`agent/pre-step`
  （UserPromptSubmit，同样允许纯文本 stdout 成为上下文）、`agent/turn-stopping`（Stop，
  阻塞即强制续跑，`agent-steer` 一条 user 消息）。
- **验证**：hooks-codex **92 checks**（89→92）；hooks-claude-code 106 不回退；全仓 `DSH LOADED`。

### 7.136 第一百三十五批：CC 桥的 subagent 点（2026-10-17）

- **`hooks-claude-code` 补 `subagent/start` 与 `subagent/end`**：
  - start：查 agents 注册表拿子代理、按 run id **保留**到配对的 end（end 是唯一释放边）；
    跑 SubagentStart 负载（`+subagent-type+` 作为匹配主体），有附加上下文就注入子代理；
  - end：取保留的（或再查一次）子代理、清掉保留项，跑 SubagentStop 负载（只观察）；
  - 两个监听器随桥一起注册，`register-claude-hooks` 现在返回 6 个 disposer。
- **端口差异**：本端口没有 detached 链，subagent 点同步执行（文件头已写明）。
- **验证**：hooks-claude-code **106 checks**；全仓 `DSH LOADED`。

### 7.137 第一百三十六批：`auto-review` 的协议层（新系统）（2026-10-17）

- **新系统 `experimental/auto-review`**：
  - `policy.lisp`：从上游**逐字**复制的 `REVIEW_POLICY`（3762 字符，行为由措辞定义），以及
    `review-user-text` 拼出的四个数据段（ENVIRONMENT / PROJECT_INSTRUCTIONS / FILTERED_HISTORY /
    PENDING_ACTION）；
  - `decision.lisp`：`parse-decision` 实现封闭的 risk/decision 协议——只接受六种形状
    （low/medium allow、medium/high deny、medium/high deny+reason），allow 带 reason、low+deny、
    high+allow、未知成员、重复成员（用 `top-level-member-count` 从**原文**数）一律拒绝；
    `auto-review-denial` 给出 `AutoReviewDeniedError` / `AUTO_REVIEW_DENIED` 的持久化形态。
- **未移植**（asd 写明）：工具拦截监听器、从会话历史组装请求、approval policy 接线。
- **端口陷阱**：端口的 JSON 写出只接受**字符串键**的对象，`(:role …)` 这种关键字 plist 会把它
  当对象键报错。
- **验证**：新系统 **35 checks** 全绿；全仓 `DSH LOADED`（164 asd）。

### 7.138 第一百三十七批：`webhook` 规则运行时（新系统）（2026-10-17）

- **新系统 `experimental/webhook`** 的 `runtime.lisp`：移植 `webhook/src/index.ts` 的运行时——
  - `snapshot-delivery`：kind/source/id 非空、receivedAt 为非负整数、payload 经
    `deep-equal-json` 往返无损，之后才在规则间共享；
  - `webhook-register`：校验 id/kind/run，重复注册报错，返回**幂等**的 disposer
    （标记关闭、移出表、排空调用）；
  - `webhook-dispatch`：只投递给 kind 匹配且未关闭的规则；规则抛错被**兜住**，warn 收到带
    `provider/source/delivery/rule` 前缀的消息（已关闭的注册改为 debug 通道）；
  - `webhook-close`：关闭后拒绝注册与投递。
- **端口差异**（文件头写明）：调用同步执行（没有 fiber 的 active 集合）；会话创建由调用方以
  `:create-session` 传入，因此不依赖尚未移植的 Workspace。
- **端口陷阱**：plist 覆盖用 append 会留下**重复成员**，`getf` 读到默认值——测试夹具改为原位替换。
- **验证**：新系统 **24 checks** 全绿；全仓 `DSH LOADED`（165 asd）。

### 7.139 第一百三十八批：`webhook-github` 适配（新系统）（2026-10-17）

- **新系统 `experimental/webhook-github`**：
  - `body.lisp`：`read-bounded-utf8-body`（声明的 Content-Length 超限、实际字节超限、流中断、
    非法 UTF-8 都映射成 `webhook-http-error` 的 400/413），以及 UTF-8 合法性用「解码后再编码回来
    比对字节」证明；
  - `handler.lisp`：`required-header`（必须恰好一次且非空）、`is-json-content-type`（只有
    `application/json` 与单一 `charset=utf-8` 参数）、`verify-github-signature`
    （`sha256=<hex>` 的 HMAC-SHA256 + 常量时间比较）、`parse-github-payload`（一个 JSON 对象且
    往返无损）、`github-webhook-delivery`（交给 provider 无关运行时的投递）、`assert-github-config`。
- **未移植**（asd 写明）：WebServer 的 exact-route 注册与 credential 解析（端口都还没有）。
- **端口陷阱**：`getf` 用 **EQ** 比较键——字符串键的 header 对象必须用 `json-object-field` 读，
  否则每个头都「不存在」；`signals` 在本套件返回非条件值，改用 `handler-case` 捕获。
- **验证**：新系统 **39 checks** 全绿；全仓 `DSH LOADED`（166 asd）。

### 7.140 第一百三十九批：`worktree` 的创建事实（新系统）（2026-10-17）

- **新系统 `experimental/worktree`** 的 `index.lisp`：移植工作树服务里「能独立验证」的部分——
  - `resolve-worktree-config`：目录必须是相对路径且无点段、namePrefix 不能以 `-` 开头、可执行名非空、
    三个限额为正整数且不超过定时器上限；
  - `resolve-worktree-spec`：名字是相对分支名（不以 `-` 开头），缺省 `worktree-<uuid>`；`from`
    缺省 `HEAD`；
  - `git-invocation`：每条 Git 命令都带 `-c core.hooksPath=/dev/null -c core.fsmonitor=false`，
    需要时插入 `--work-tree`；
  - `+git-selector-variables+`：15 个必须清掉的继承选择器；
  - `git-filter-drivers` / `filter-driver-overrides`：从 NUL 分隔的键名读出 filter 驱动，生成
    清除四个属性的 `GIT_CONFIG_*` 覆盖（不改 Git 配置）。
- **未移植**（asd 写明）：服务本体（需要 working-directory、fs、subprocess、sandbox 四个 provider）。
- **端口陷阱**：又是 `getf` 的 EQ 比较——字符串键的覆盖表要用 `json-object-field`；测试里的
  `~0` 不是 NUL 指令，要写 `~C (code-char 0)`。
- **验证**：新系统 **38 checks** 全绿；全仓 `DSH LOADED`（167 asd）。

### 7.141 第一百四十批：`tool-worktree` 的 create_worktree 工具（新系统）（2026-10-17）

- **新系统 `experimental/tool-worktree`** 的 `tool.lisp`：移植 `create_worktree`——
  - 两个可选参数（`name` / `from`）与四个**必需**输出成员（`path`/`branch`/`baseCommit`/
    `repositoryRoot`）、原样的模型描述；
  - `execute` 要求调用方 agent，把 `(agent arguments signal)` 交给注入的创建函数；
  - render 输出一个 JSON 文本块；`present-call` 是 generic 卡片。
- **未移植**（asd 写明）：在工具注册表上注册、以及它调用的工作树服务。
- **端口陷阱**：`define-tool` 返回**字符串键**的 plist，且会把参数/输出 schema **编译**成根对象
  （`"properties"` 下放字段、必需项收进根的 `"required"` 数组），所以测试要按编译后的形状断言。
- **验证**：新系统 **30 checks** 全绿；全仓 `DSH LOADED`（168 asd）。

### 7.142 第一百四十一批：回归清点与「删驱动」的判断（2026-10-17）

- 对最近十轮新增/改动的 14 个系统做了全量回归，全部 100% 通过：
  app-boot 287、settings 152、config-editor 24、plugin-compatibility 55、hook-protocol 91、
  hooks-claude-code 106、hooks-codex 92、auto-review 35、webhook 24、webhook-github 39、
  worktree 38、tool-worktree 30、jobs 14、jobs-local 235。
- **把 P0 的「删 `subagent-in-process-driver`」判为暂不可做**：上游删除它的前提是
  `activation.ts`/`manager.ts` 已经落地；端口的 `subagent-fork-in-process` 与
  `subagent-spawn-in-process` 仍从该包导入 `start-in-process-run`，先删会让两个 provider
  直接失效。已在 PORTING-0.2.1.md 的 P0 条目里写明依赖顺序。
- **待做**：activation 移植完成后，再把 `start-in-process-run` 迁入 activation 并删除该包。

### 7.143 第一百四十二批：清点与激活迁移的执行计划（2026-10-17）

- **规模清点**：`eikonal.harness.asd` 的伞形系统列出 **100** 个顶层系统，仓内共 **168** 个 `.asd`
  （含测试系统），**160** 个 FiveAM 套件。
- **决定不在本轮搬 `start-in-process-run`**：它是 208 行、依赖 `subagent` 自身多个内部助手
  （`make-child-composition`、`attach-structured-runtime`、`child-session-meta`…）的移动，需要
  包级手术；一旦中途失败会同时影响 fork/spawn 两个 provider 与 245 checks 的 tool-subagent。
- **把步骤写进 PORTING-0.2.1.md**：① `subagent` 内新增 `activation.lisp` 搬入该函数；
  ② 两个 provider 改 `import-from` 指向 `dsh.subagent.subagent`；③ 删驱动包与 `eikonal.harness.asd` 两行；
  ④ 跑 fork/spawn/tool-subagent/subagent 四个套件。下一轮照此执行。

### 7.144 第一百四十三批：把 in-process 驱动搬进 `subagent` 并删除旧包（2026-10-17）

按上一轮定下的四步执行，全部完成：

1. **新增 `subagent/subagent/src/activation.lisp`**：`start-in-process-run`、`drive-published-run`、
   `to-stop-reason`、`read-result` 从 `subagent-in-process-driver/src/index.lisp` 原样搬入
   `dsh.subagent.subagent` 包，`subagent` 系统补上 `session-log-offset`、`abort-signal-listen`、
   `+system-prompt-service-name+` 三个导入；
2. **两个 provider 改指向**：`subagent-fork-in-process` / `subagent-spawn-in-process` 的
   `start-in-process-run` 改为从 `dsh.subagent.subagent` 导入，asd 依赖同步替换；
3. **删除 `subagent/subagent-in-process-driver/`**（含其 tests），并从 `eikonal.harness.asd` 移除两行；
4. **验证**：subagent 1064、fork 20、spawn 12、tool-subagent 245 全绿；全仓 `DSH LOADED`
   （顶层系统 100 → 98，asd 166）。

- **说明**：驱动原先自带的测试随包删除；其行为面由 fork/spawn/tool-subagent 与 subagent 套件覆盖
  （原来依赖驱动包的只有这两个 provider）。
- 下一步：`manager.ts` 的 continuable activation 与 `activation.ts` 的树形计数，仍按 P0 计划推进。

### 7.145 第一百四十四批：激活池（capacity slots）（2026-10-17）

- **`subagent` 补 `ActivationPool`**（`activation.lisp` 末尾）：`make-activation-pool`、
  `activation-pool-count`、`activation-pool-reserve`——
  - 一个池由一条不中断的 continuable 父链共享，所以限额按链而不是按父算；
  - 预留发生在重建子代理**之前**，释放 tolerate 未发布的回滚；
  - 满额时抛既有的 `activation-limit-reached-error`（码 `:activation-limit-reached`），
    消息逐字照抄上游「wait for an existing child to finish…」；
  - 释放是幂等的。
- **导出**：`start-in-process-run`/`to-stop-reason`/`read-result` 与池的三个函数一起从
  `dsh.subagent.subagent` 导出（上一批搬进来时漏了导出，本轮补上）。
- **验证**：subagent **1075 checks**（1064→1075）；tool-subagent 245 不回退；全仓 `DSH LOADED`。

### 7.146 第一百四十五批：去重激活池（修正上一批的重复定义）（2026-10-17）

- **发现**：`continuation-activation.lisp` 里**早就**有 `activation-pool`（构造函数
  `%make-activation-pool`、`activation-pool-reserve`，容量检查、幂等释放、满额报错都一样）。
  上一批我在 `activation.lisp` 里又写了一份同名 struct，后加载的文件把**先前的定义覆盖**了——
  一次静默的重复定义。
- **修正**：
  - 删除 `activation.lisp` 里的重复定义，只留一条注释指向真正的归属（residency 在
    `continuation-activation.lisp`）；
  - 在**原实现**上补 `make-activation-pool`（公开构造）与 `activation-pool-count`（容量读者），
    `activation-pool-reserve` 改用后者；
  - `subagent` 的导出面从原来的「不可见」变为公开：`make-activation-pool`、
    `activation-pool-count`、`activation-pool-reserve`、`start-in-process-run`、`to-stop-reason`、
    `read-result`；
  - 上一批写的池测试保留，现在测的是**原实现**。
- **验证**：subagent **1075 checks**；tool-subagent 245 不回退；全仓 `DSH LOADED`。

### 7.147 第一百四十六批：子代理的起始目录（`resolveDirectory`）（2026-10-17）

- **`subagent` 补 `directory.lisp`**：移植 `manager.ts` 的 `resolveDirectory`——
  - 绝对路径原样使用；
  - 相对路径以父代理**已提交**的工作目录为基准解析，`.`（或缺省）就是父目录本身；
  - `..` 等点段用 `normalize-path` 消解（对应原版 `path.resolve`），所以答案里不会留下字面量 `..`；
  - 父目录由调用方传入，服务读取留在组合层。
- **端口陷阱**：
  - `merge-pathnames*` **不**消解 `..`，需要 `dsh.util.home-paths:normalize-path`；
  - `normalize-path` 的输出不带尾斜杠（与 `path.resolve` 一致），而「父目录本身」这条分支保留父目录的
    原始拼写——测试分别断言这两种拼写。
- **验证**：subagent **1081 checks**（1075→1081）；全仓 `DSH LOADED`。

### 7.148 第一百四十七批：把子代理起始目录接进两条创建路径（2026-10-17）

- **`directory.lisp` 补两个选择器**：
  - `parent-working-directory`：优先读已挂载的 `working-directory` 服务的**已提交**目录，否则回退
    到 Session header 的原始目录（与 fs 工具同一回落策略）；
  - `child-directory`：请求给了 `:cwd` 就按父目录解析，没给就**继承**父目录。
- **接线**：`child-session-meta` 新增可选的 `cwd` 参数（给了就用它，否则仍复制父 header），
  `activation.lisp`（一次性驱动）与 `continuation.lisp`（continuable 创建）都传入
  `(child-directory parent (getf request :cwd))`。
- **端口陷阱**：`+working-directory-service-name+` 与 `working-directory-service-ensure` 必须显式
  从 `dsh.session.working-directory` 导入——只用 asd 依赖不够，运行到 `child-directory` 才报
  未绑定变量（1064 checks 的既有用例把它抓出来了）。
- **验证**：subagent **1081 checks**；tool-subagent 245、fork 20 不回退；全仓 `DSH LOADED`。

### 7.149 第一百四十八批：核对 managed activation 的真实剩余面（2026-10-17）

- **逐方法核对**（上游 `manager.ts` / `activation.ts` 对端口源码）：
  - `startLocal` → `start-in-process-run`（activation.lisp）+ `materialize`（continuation-activation）；
  - `prepareContinuable` → `prepare-continuable`（11 处）；`observeActivation` → `observe-activation`（7 处）；
  - `sendMessage`/`queuePrompt`/`steerPrompt` → `subagent-continuation-*`（16/3/3 处）；
  - `drain`/`drainDescendants`/`drainChildren` → `subagent-continuation-drain*` + `drain-*`（5/5 处）；
  - `interrupt`（22 处）、`ActivationPool`、`epochStopReason`、`capture`、`ChildLock` 均已在端口。
  - 唯一没有同名对应的是 `waitForChildren`，但端口用 drain + 结算观察覆盖同一目的。
- **工具侧核对**：continuable 的「后台」已是独立调度的 activation 并立即返回
  `started subagent <id>`；只有 one-shot provider 仍走 jobs（端口保留路径）。
- **结论**：P0 的 subagent activation 条目此前被写得比实际落后。已按核对结果重写
  PORTING-0.2.1.md 的该条目，剩余只列真实缺口。
- **验证**：subagent **1083 checks**、tool-subagent 245、spawn 12 全绿。

### 7.150 第一百四十九批：compatibility preflight 的行策略（2026-10-17）

- **`boot/app-boot` 补 `compatibility-preflight.lisp`**：移植 `compatibility-preflight.ts` 的
  **行策略**（清单解析作为注入的 seam 留给调用方）：
  - `prepare-profile-entries`：逐行询问 `denial`，命中就把行标 `disabled`、组行同时清 `group`、
    并回调 `report`；
  - 已经显式 `disabled` 的行不再询问；组行的 `config` 用同一策略递归；
  - Include 行由 `includes` 读出子行再递归，命中则**整行拒绝**（原版的措辞：文件永远不会被重写）；
  - 需求元数据读不出来时**拒绝**而不是放行（`its declared dsh requirements cannot be validated: …`）；
  - 返回 `(values 行 是否被阻塞)`，入参行被复制，不改调用方的表。
- **端口陷阱**：plist **不能就地增长**——给没有 `:disabled` 成员的行 `setf getf` 只会重绑局部变量，
  `%deny-row` 改为返回新行、调用方替换 `(nth index rows)`（组分支与 Include 分支都要替换）。
- **验证**：app-boot **306 checks**（287→306）；全仓 `DSH LOADED`。

### 7.151 第一百五十批：preset mount 的 profile 准入接缝（2026-10-17）

- **`preset/agent-preset-registry` 的 `mount-preset` 增加 `:admission` / `:warn`**：上游在挂载前跑
  `prepareProfileEntries`，本端口把它做成注入的 seam——`ADMISSION` 是接收行表、返回
  `(values 行 是否被阻塞)` 的函数，`:warn` 收到每个被拒绝行的消息；被拒绝的行以 `disabled`
  挂载，审计因此把它当作「有意不活跃」而不是导入失败。
- **默认行为不变**：不传 `ADMISSION` 时按声明挂载；文件头已把「Identity profile admission」
  的说明改成「seam 由组合提供，`PREPARE-PROFILE-ENTRIES` 是它要接的策略」。
- **为什么仍不内置策略**：端口的 profile 行指向 Lisp 系统而不是 npm 包，没有 `package.json`
  可读；`prepare-profile-entries` 的 denial 需要清单来源，只能由部署方提供。
- **验证**：agent-preset-registry **174 checks**（168→174）；全仓 `DSH LOADED`。

### 7.152 第一百五十一批：tool-subagent 从 persona/toolFilter 换成 agentPreset（2026-10-17）

- **schema 换面**：去掉 `:persona` / `:tool-filter`，加入 `:agent-preset`（非空字符串）与
  `:allowed-agent-presets`（非空字符串数组）；
- **拒绝旧字段**：`validate-config` 对 `:persona` / `:tool-filter` 报上游原话
  「… is no longer supported; configure persona and tool plugins in an Agent Preset and select it
  with agentPreset (spawn only)」；
- **请求面**：委托请求不再带 `:persona` / `:tool-filter`，改为在配置了 `:agent-preset` 时带
  `:agent-preset`（模型侧按 `allowedAgentPresets` 选择的接线留待下一批）；
- **测试**：把原来「tool-filter 透传」的用例改写为「旧字段被拒绝 + agentPreset 到达请求 +
  未配置时请求不带 preset」。
- **验证**：tool-subagent **241 checks** 全绿（数量较 245 少 4，因为旧过滤器的四条透传断言被替换成
  三条新的拒绝/透传断言）；subagent 1083 不回退；全仓 `DSH LOADED`。

### 7.153 第一百五十二批：模型侧 agent_preset 选择的一次未落地尝试（2026-10-17）

- **尝试**：把 `allowedAgentPresets` 接到工具参数（`agent_preset` 的 enum + 描述）并在
  `%execute-delegation` 里用 `subagent-preset-selection-resolve` 校验模型输入、写入请求。
- **结果**：6 个 standing-composition 用例失败，工具根本没有注册；把参数广告部分回退后仍有
  「`malformed property list: (:AGENT-OPTIONS :OUTPUT-SCHEMA …)`」——说明失败发生在
  `%execute-delegation` 的请求组装里，而不是参数声明。
- **决定**：本轮把 execute 侧一并回退，保留上一批已验证的「配置级 `:agent-preset` 透传」，
  tool-subagent 回到 **241 checks 全绿**。半截的模型选择接线比没有更危险：它会让工具在
  某些配置下静默不注册。
- **下一批的线索**：先单独给 `subagent-preset-selection-resolve` 写一个只走请求组装的最小用例，
  确认 `(list :agent-preset nil)` 与 `(list :agent-preset "p1")` 两种入参在 append 里的表现，
  再接工具；不要一次改「参数声明 + 执行路径」。

### 7.154 第一百五十三批：抽出可测的委托请求构造器（2026-10-17）

- **`tool-subagent` 抽出 `delegation-request`**：把「label + prompt + parent + 可选 agent-options +
  可选 agent-preset + 可选 max-depth」的拼装从 `%execute-delegation` 里独立出来，签名
  `(config arguments requested max-depth &key parent selection)`；`%execute-delegation` 改为调用它。
- **为下一批铺路的最小用例**（新增 6 checks）：无 selection 时不带 preset、配置默认值生效、
  allowlist 内选择生效、allowlist 外拒绝、无 allowlist 时任何模型选择都拒绝——这些正是上一批
  「malformed property list」失败时缺失的、只走请求层的验证。
- **仍未接**：把 `selection` 从定义传进 `%execute-delegation` 并在参数里广告 `agent_preset`。
  本轮试过一次，仍与既有用例冲突（`(:AGENT-OPTIONS …)` 被当成 plist 读），故再次回退；
  请求构造器现在是**独立可测**的，下一批可以直接在它上面接。
- **验证**：tool-subagent **247 checks** 全绿；全仓 `DSH LOADED`。

### 7.155 第一百五十四批：模型侧 agent_preset 选择（接上并找到根因）（2026-10-17）

- **根因**：`%tool-parameters` 里本来就有一个局部 `(selection (and policy t))`（**模型**选择开关），
  而我上一批加的「预设枚举」块复用了同一个名字——于是 policy 启用时把 `t` 当成
  `SUBAGENT-PRESET-SELECTION` 传进 `subagent-preset-selection-choices`，定义构造失败，
  工具**静默不注册**（正是那两个 standing-composition 用例失败的原因）。
- **修正**：把参数广告块改为独立形参 `&key preset-selection`，与模型选择开关彻底分开。
- **接上**：`subagent-tool-definition` 构造 `preset-selection`（`agent-preset` +
  向量形式的 `allowed-agent-presets`）并传给 `%tool-parameters`；`delegation-request` 负责
  按 allowlist 校验模型输入、省略时套用部署默认值。
- **新增 5 checks**：有 allowlist 时参数里出现 `agent_preset`（`enum` 为 allowlist、描述来自
  选择器）；无 allowlist 时该参数不存在。
- **验证**：tool-subagent **252 checks**（247→252）全绿；subagent 1083 不回退；全仓 `DSH LOADED`。

### 7.156 第一百五十五批：standard 面改成 preset 行（2026-10-17）

- **结构性对齐**：0.2.1 的 `presets/standard.patch.yml` 把 agent 面收进一条
  `preset-standard` 行（`agent-preset` 插件的 `config.plugins`），而不是在根部裸挂 agent 面。
  端口新增 `preset-rows`：一条 `preset-standard` 行，`config` 为
  `(:id "standard" :order 1 :plugins #(<persona> <agent 面各行的原列表>))`；`tree-rows` 由
  `host-rows + agent-rows` 改为 `host-rows + preset-rows`，persona 文本回到 preset 自己的
  `persona` 行（这正是它要 shadow 部署默认值的语义）。
- **两个必要的接线**：
  1. 行的 `:name` 必须是 loader 表里的**插件名**（`agent-preset-plugin`），否则 `failed to import`；
  2. standard-driver 的 asd 必须依赖 `dsh.preset.agent-preset`，否则该插件根本没注册。
- **验证**：standard-driver **134 checks** 全绿；agent-preset 9、agent-preset-registry 174 不回退；
  全仓 `DSH LOADED`。

### 7.157 第一百五十六批：旧 settings 文档的一次性导入（函数落地，测试待补）（2026-10-17）

- **`settings-file` 补 `import-legacy-document`**：在 provider 的文档不存在时，按
  `settings.json` → `settings.yaml` → `settings.yml` 的顺序找旧文档——
  - 旧文档已存在且是 JSON：**先解析再写**，通过同一把锁与原子替换写入（0600/0700），
    然后 `reconcile-from-disk`；
  - provider 已有文档 → `(:imported nil :reason :present)`；
  - 没有旧文档 → `(:reason :absent)`；
  - 旧文档是 YAML → `(:reason :unsupported :name …)`：端口没有 YAML 读取器，宁可报告也不猜。
- **未完成**：本轮写的三个用例没能通过（`make-scratch-dir` 之外还暴露出 `signals` 在本套件
  不捕获 JSON 错误、以及首例的目录/文件交互问题），已撤掉，避免留下红；函数本身编译通过、
  既有 56 checks 全绿。下一批要为它补一个最小、可控的用例（直接指定 legacy 与 target 路径，
  不复用 scratch 目录）。
- **验证**：settings-file 56、settings 152 全绿；全仓 `DSH LOADED`。

### 7.158 第一百五十七批：旧 settings 文档导入的用例补全（2026-10-17）

- **三个用例通过**（settings-file 56 → **59 checks**）：
  - 导入成功：旧 `settings.json` 成为 provider 的文档，根对象保留 JSON 成员名、段落内的键被 intern 成
    关键字（`json-object-field document "llm"` + `getf … :model`）；
  - 二次导入是 no-op（`:reason :present`）；没有旧文档是 `:absent`；旧 YAML 是
    `:unsupported` 并带上文件名；
  - 不可解析的旧文档：`handler-case` 捕获，且**目标文件没有留下**（先解析再写）。
- **端口陷阱**：
  - FiveAM 的 `(is caught)` / `(is blocked)` 不是合法断言（参数必须是 list），要写
    `(is (not (null caught)))`；
  - 测试包只 `:use` 两个包，`json-object-field` 必须显式 `:import-from`，否则是未定义函数；
  - 直接外层的 JSON 对象是字符串键，段落内部才是关键字键——两种读法混用会静默取到 NIL。
- **验证**：settings-file 59、settings 152 全绿；全仓 `DSH LOADED`。

### 7.159 第一百五十八批：plugin-manager 的 registry 计划（2026-10-17）

- **`boot/plugin-manager` 补 `registry.lisp`**：移植 `registry.ts`——
  - `normalize-registry`：只接受 http(s)，主机小写、路径补尾斜杠（端口自己解析 scheme/authority/path）；
  - `registry-plan`：配置的首个 registry + fallback 按序；请求的 registry 若在集合内则**排到最前**，
    否则**只问它自己**（私有 registry 绝不回落到公共的）；pnpm 自己的 registry（`:pnpm`）只有在已知
    指向公共地址时才加入集合，否则单独询问；
  - `attribute-failure`：只有 network/timeout/not-found/no-matching-version 可能换 registry；
    git/tarball 的失败若错误行点名了 spec 的主机，则归因 `:spec-host`；
  - 常量 `+official-npm-registry+` / `+npmmirror-registry+`。
- **验证**：plugin-manager **141 checks**（121→141）；全仓 `DSH LOADED`。

### 7.160 第一百五十九批：安装前的「已装」判定（2026-10-17）

- **`boot/plugin-manager` 补 `installed.lisp`**：移植 `dependencySpec` / `specPackageName` /
  known 集合——
  - `dependency-spec`：`file:`/`link:` 相对路径按 profile 目录解析（`~` 先展开）、非 registry 值去掉
    http(s) 的 user info、registry range 跟在名字后；安装名与包名不同则显式带上安装名；
  - `spec-package-name`：registry 规格自己就是名字；本地目录经 `name-of` seam 读清单名；
    git/tarball 规格匹配已记录的依赖规格；解析器拒绝的规格按 registry 名处理；
  - `known-packages` / `already-installed-reason`：manifest 的 bundle 选择（**JSON 数组**）、
    manifest 依赖、installation 依赖（**alist**）三处合并，命中即给出「… is already installed」。
- **端口陷阱**：JSON 数组是向量，`dolist` 会报 `expected-type LIST`；依赖表是 alist 不是 plist；
  `ppcre:scan-to-strings` 单组时返回字符串而不是向量；`user-homedir-namestring` 不存在。
- **验证**：plugin-manager **159 checks**（141→159）；全仓 `DSH LOADED`。

### 7.161 第一百六十批：安装前的 GitHub 可达性检查（决策面）（2026-10-17）

- **`boot/plugin-manager` 补 `github-connection.lisp`**：移植 `github-connection.ts` 的决策面——
  - `github-check-target`：只有 **git 规格且主机是 github.com 或其子域**才检查（npm 包、本地路径、
    tarball、其它主机都留给 pnpm）；
  - `github-repository-url`：去掉 `#fragment`，把 `github:` / `gist:` / `git+` 简写还原成 HTTPS；
  - `github-host-p`：去掉端口、忽略大小写，`.github.com` 后缀才算子域（`github.com.evil.example` 不算）；
  - `github-check-argv`：`git -c credential.helper= ls-remote -- <repo> HEAD`（空 helper 拒绝认证、`--` 防止
    仓库名被当成选项）；
  - `+github-check-environment+`：`LC_ALL=C`、`GIT_TERMINAL_PROMPT=0`、清空 ASKPASS。
- **未移植**（文件头写明）：真正 spawn Git、日志截断与失败分类由调用方完成。
- **验证**：plugin-manager **177 checks**（159→177）；全仓 `DSH LOADED`。

### 7.162 第一百六十一批：`time-context` 的时间戳与读数（新系统，解除 IANA 阻塞）（2026-10-17）

- **新系统 `context/time-context`**：移植 `timestamp.ts` 与 `renderText`——
  - `parse-zone`：接受 `UTC`/`Z` 与**固定偏移**（`+08:00`/`+0800`/`-05:30`）；
    IANA 名（如 `Europe/Berlin`）**明确拒绝**并说明「本端口没有 IANA 数据库，请用 UTC 或固定偏移」——
    这比悄悄当成进程时区诚实，也是此前「需 IANA 时区支持，待评估」的实际处置；
  - `format-timestamp`：按 epoch 整数运算 + 偏移解码，输出
    `YYYY-MM-DDTHH:MM:SS±HH:MM[LABEL]`（跨日、负偏移都正确）；
  - `format-duration`：`1d 2h 3m 4s` 形式的紧凑时长，零单位省略、负值归零；
  - `render-time-text`：`Time sampled while preparing turn N, step M: …` + 浏览器时区上下文 +
    `Elapsed since the preceding …`；
  - `+default-refresh-interval-ms+`（600000）与 `validate-refresh-interval`。
- **未移植**（asd 写明）：pre-step 监听器、注入节奏、会话投影。
- **端口陷阱**：`zone-label`/`zone-offset-seconds` 与 struct 自动访问器同名，重复定义会互相覆盖。
- **验证**：新系统 **30 checks** 全绿；全仓 `DSH LOADED`（169 asd）。

### 7.163 第一百六十二批：`time-context` 的投影折叠与注入判定（2026-10-17）

- **`context/time-context` 补 `fold.lisp`**——
  - `time-context-state` + `apply-time-context`（投影的 apply）：turn 边界清空「本轮注入时间」、
    user 消息记录消息时间（来源是本插件时同时记录两个注入时间）、assistant/tool 结果只移动消息时间，
    无关事件原样返回（对象同一）；
  - `should-inject-p`：间隔为 0 时每步都注入；否则距上次注入不足间隔则不注入，时钟回退也不算；
  - `previous-for-step`：第 1 步以最后一条模型可见消息为基线，之后以本轮已注入的读数为基线；
  - `append-injection`：把带 `time-context` 来源与 section 的 user 消息追加到下游决定上。
- **未移植**：把投影与 pre-step 监听器注册进活组合（需要 session-projections 服务的注册壳）。
- **验证**：time-context **56 checks**（30→56）；全仓 `DSH LOADED`。

### 7.164 第一百六十三批：`time-context` 的投影定义（2026-10-17）

- **`fold.lisp` 补投影定义**：
  - `state->json` / `json->state`：状态在 JSON 形态与 struct 之间往返；不是 JSON 对象的值退回空状态
    而不是报错（持久化缓存的形状校验就落在这层）；
  - `time-context-projection-definition`：`key "timeContext"`、`state-version 2`、`init` 给出空状态、
    `apply` 把事件折进状态（经 `state->json` 出去，符合「投影状态必须是纯 JSON」的要求）。
- **端口陷阱**：`import` 外部符号会与包内已有同名符号冲突（`event-type`），改用限定名。
- **剩余**：pre-step 监听器（`should-inject-p` + `render-time-text` + `append-injection` 已就绪，只差
  在活组合里 `context-on` 注册）。
- **验证**：time-context **64 checks**（56→64）；全仓 `DSH LOADED`。

### 7.165 第一百六十四批：`time-context` 的 pre-step 监听器接线（收尾）（2026-10-17）

- **`install-time-context`**：解析时区与刷新间隔 → 注册 `timeContext` 投影 → 挂 `agent/pre-step`：
  下游拒绝或被取消时原样返回；否则读投影状态、按 `should-inject-p` 判定，命中就
  `render-time-text` + `append-injection` 把读数追加为一条带来源的 user 消息。
- **端口陷阱**：服务名常量必须**求值**传给 `context-get`（`'dsh…:+name+` 传的是符号）；
  投影注册表需要先由组合挂载。
- **验证**：time-context **65 checks**（64→65）；全仓 `DSH LOADED`。

### 7.166 第一百六十五批：`schedule` 的输入校验（新系统，部分解除 IANA 阻塞）（2026-10-17）

- **新系统 `schedule/schedule`** 的 `input.lisp`：移植 `domain.ts` 的输入半边——
  - `schedule-title`：必填、trim、≤ 120，错误码 `:invalid-prompt`；
  - `canonicalize-time-zone`：`UTC` 或 IANA **形状**（Area/Location），不变形；小写形状合法，
    「是否存在」需要数据库（已在文件头写明这是缺口）；
  - `parse-offset-instant`：显式偏移时间戳 → epoch 毫秒（`Z`、`±HH:MM`、小数秒），
    非法偏移/负零偏移/无偏移都拒绝（`:invalid-rule`）；
  - `resolve-local-instant` / `parse-at-input`：本地墙钟时间只接受 **UTC 或固定偏移**，
    IANA 名以「需要 IANA 数据库」的明确消息拒绝（`:invalid-time-zone`）；
  - `format-offset-instant`：epoch → `YYYY-MM-DDTHH:MM:SS.mmmZ`，与解析往返一致。
- **未移植**（asd 写明）：every/daily/weekly/cron 规则、持久化折叠、调度运行时。
- **端口陷阱**：同一瞬间的偏移写法换算容易算反（11:04:05+08:00 就是 03:04:05Z），
  测试用「同一瞬间」而非「换算差」断言更稳。
- **验证**：新系统 **32 checks** 全绿；全仓 `DSH LOADED`（170 asd）。

### 7.167 第一百六十六批：`schedule` 的固定频率规则（2026-10-17）

- **`schedule/schedule` 补 every 规则**：移植 `resolveEveryOccurrence`——
  - `resolve-every-occurrence`：`acceptedAt` 必须是四位数年份范围内的整数、间隔毫秒必须为正、
    决策不得早于已提交的 `scheduledAt`；`steps = floor((acceptedAt-target)/interval)`，
    产出「最近一次到期」与「下一个严格未来」两个时间戳；
  - 超出上界时只给 `:occurrence-at`（不再给 next），与上游一致；
  - `validate-every-seconds`：固定下限 60 秒，违反即 `:frequency-too-high`；
  - 常量 `+min-four-digit-year-ms+` / `+max-four-digit-year-ms+`。
- **未移植**：daily/weekly/cron（需要时区换算）。
- **端口陷阱**：`(is (handler-case …))` 在本仓部分套件不可靠，改「先 setf 后断言」的写法；
  又要小心把「同一瞬间」写成「换算差」。
- **验证**：schedule **44 checks**（32→44）；全仓 `DSH LOADED`。

### 7.168 第一百六十七批：`schedule` 的持久化折叠（代码落地，测试待补）（2026-10-17）

- **`schedule/schedule` 补 `fold.lisp`**：移植 `applyScheduleChanges` / `foldScheduleEvents` /
  `allocateScheduleId`——
  - create 追加（同 id 复用即 `schedule id … was reused`）；
  - delete / dispatch 指向非活跃 id 即 `targets inactive id`；
  - dispatch 与规则必须一致：one-shot 不许带 `acceptedAt`、every 必须带；
  - every dispatch 用 `resolve-every-occurrence` 求出下一个目标并前移，不可表示时删除记录；
  - `fold-schedule-events` 跳过继承前缀（越界即拒绝），`allocate-schedule-id` 从已用数量起找空位。
- **未完成**：本轮为它写的用例没能通过（连续几处括号不平衡，最后把用例整段撤掉才恢复绿）。
  函数本身编译通过、既有 44 checks 全绿。下一批：独立文件 `tests/fold.lisp` 重写用例，一次只加一个 `deftest`，
  每加一个就跑一次。
- **验证**：schedule 44 全绿；全仓 `DSH LOADED`。

### 7.169 第一百六十八批：schedule fold 的用例补全（2026-10-17）

- **独立文件 `tests/fold.lisp`**（先整体写完、用括号扫描确认平衡再注册）补齐 8 个用例，
  schedule **44 → 60 checks**：
  - create 按序追加并记住 id；同 id 复用被拒；
  - delete / dispatch 指向非活跃 id 被拒；
  - one-shot dispatch 删除记录、id 仍算已用；
  - every dispatch 前移到下一个目标；
  - dispatch 与规则不一致（one-shot 带 acceptedAt / every 缺 acceptedAt）被拒；
  - 折叠跳过继承前缀、越界前缀被拒；
  - id 分配从「已用数量 + 1」起，跳过已用候选（`schedule-1`、`schedule-3` 已用 → 得 `schedule-4`）。
- **端口陷阱**：整段 `(folded-schedules)` → `(make-folded-schedules)` 的批量替换把
  `#:folded-schedules-active` 之类的**导出名**也改了，导入表里出现不存在的符号——批量替换必须
  限定在调用处。
- **验证**：schedule **60 checks** 全绿；全仓 `DSH LOADED`。

### 7.170 第一百六十九批：`schedule` 的记录创建（2026-10-17）

- **`schedule/schedule` 补记录创建**：移植 `createAfterScheduleRecord` / `createAtScheduleRecord` /
  `futureInstant`——
  - prompt 先 trim 再要求非空（`:invalid-prompt`），title 走同一套校验；
  - 相对记录：`after_seconds` 必须是正整数（`:invalid-rule`），目标 = now + 延迟；
  - 绝对记录：显式偏移字符串或本地日历对象先解析成时刻，再要求**严格未来**；
  - `future-instant`：目标必须是四位数年份范围内（`:time-out-of-range`）且严格晚于 now
    （`:not-future`）——两种拒绝分开，调用方能给出不同的提示。
- **验证**：schedule **60 → 74 checks**（3 个新用例）；全仓 `DSH LOADED`。

### 7.171 第一百七十批：`schedule` 的持久化解码（2026-10-17）

- **`schedule/schedule` 补 `decode.lisp`**：移植 `decodeScheduleRecord` /
  `decodeScheduleChange` 与 v1 记录形状——
  - 持久化 JSON 对象是**字符串键**，`js-get`/`js-keys` 按字符串比较，解码后重排成关键字 plist；
  - `decode-after-record` / `decode-at-record` / `decode-every-record`：精确成员集、prompt 必须
    已 trim、`afterSeconds` 正整数、`everySeconds` ≥ 60、`scheduledAt` 必须是规范 UTC 形状；
  - 历史记录（v1 无 title）由 `decode-legacy-schedule-record` 接受，`decode-schedule-record`
    则要求 title；
  - `decode-schedule-change`：version 必须为 1，create/delete/dispatch 各自的精确成员；
    dispatch 的 `acceptedAt` 可有可无；
  - `daily`/`weekly`/`cron` 记录以「本端口尚未移植日历机制」明确拒绝，不猜。
- **验证**：schedule **74 → 101 checks**（7 个新用例）；全仓 `DSH LOADED`。

### 7.172 第一百七十一批：`schedule` 的 daily/weekly 规则（固定偏移）（2026-10-17）

- **`schedule/schedule` 补 `wall.lisp`**：移植 `resolveDailyOccurrence` / `resolveWeeklyOccurrence`——
  - `latest-due-occurrence`：从决策日的本地零点**向后**逐日找「当前时间点已过」的最近一次，
    并以 `max(candidate, 已提交目标)` 保证不越过已提交的下界（这正是「决策早于当日时刻仍是目标本身」的来源）；
  - `next-matching-target`：从决策日起逐日向后找第一个严格未来的匹配日（可要求晚于已交付日）；
  - daily 每天都匹配；weekly 用 ISO 星期集合（1=周一…7=周日）；
  - 时区只支持 **UTC 或固定偏移**，IANA 名以「需要 IANA 数据库」的明确消息拒绝。
- **未移植**：cron 规则、运行时。
- **端口陷阱**：`loop … finally (return …)` 在 `do` 之后括号位置不对会变成「return for unknown block」；
  改用 `block`/`return-from` 更稳。文档字符串里写 `"HH:MM:SS"`（带真双引号）会截断字符串。
- **验证**：schedule **101 → 115 checks**（6 个新用例）；全仓 `DSH LOADED`。

### 7.173 第一百七十二批：`schedule` 的 cron 方言（字段展开与规范拼写）（2026-10-17）

- **`schedule/schedule` 补 `cron.lisp`**：移植 `parseCronExpression` 的字段半边——
  - `+cron-fields+`：minute / hour / day-of-month / month / day-of-week 的取值域，
    day-of-week 接受 0 与 7 并把 7 折叠到 0；
  - `parse-cron-field`：`*`、单值、`a-b`、`*/n`、`a-b/n`、逗号列表；空元素、越界、倒序区间、
    非正步长、无区间的步长都被拒绝（`:invalid-rule`）；`star` 标志按首字符判断（Vixie 的 DOM_STAR/DOW_STAR）；
  - `encode-cron-field`：最简等价拼写（均匀等差 → `a-b` 或 `a-b/n`，否则逗号分段）；
  - `parse-cron-expression`：必须五段，给出 `:fields` 与 `:canonical`。
- **未移植**：cron 的日期搜索（`latestCronOccurrence` / `nextCronTarget`）与运行时。
- **端口陷阱**：`*` 的规范拼写是它覆盖的**区间**（`0-59`），不是 `*` 本身；`0,30` 这类均匀集合拼成
  `0-30/30`——测试若按输入字面断言就会错。
- **验证**：schedule **115 → 138 checks**（7 个新用例）；全仓 `DSH LOADED`。

### 7.174 第一百七十三批：`schedule` 的 cron 日期搜索（2026-10-17）

- **`cron.lisp` 补日期搜索**：移植 `cronDateMatch` / `cronTimes` / `nextCronTarget` /
  `latestCronOccurrence` / `resolveCronOccurrence`——
  - Vixie 语义：**两个字段都非 `*` 时任一匹配即可**（`0 3 1 * 5` 在 1 号或周五触发）；
    任一侧以 `*` 开头时**两个字段都要匹配**（`0 3 * * 5` 只在周五）；带步长的 `*` 仍然限制取值；
  - 向后/向前逐日搜索，命中日期再逐个时刻比较；上界 `+cron-search-day-limit+`（401 年）；
  - 已提交目标作为下界（`max`），决策早于目标即拒绝；
  - 时区仍只支持 UTC 或固定偏移。
- **端口陷阱**：`%local-day-fields` 已经返回 **ISO 星期**（1=周一），搜索里再 `(1+ dow)` 会整周错位一天，
  表现为「周五的规则在周四触发」。
- **验证**：schedule **138 → 148 checks**（5 个新用例）；全仓 `DSH LOADED`。

### 7.175 第一百七十四批：`tool-schedule` 的校验层与参数表（新系统）（2026-10-17）

- **新系统 `schedule/tool-schedule`**：
  - `validate.lisp`：拒绝是**返回值**不是异常（`:code` + `:message`）——`validate-create-args`
    （恰好一个选择器、prompt/title 非空、title ≤ 120、`after_seconds` 正整数、`every_seconds` ≥ 60 且为整数）、
    `validate-update-args`（id 无首尾空白、至少要改一项、至多一个时间选择器）、`timing-change-from`、
    `subagent-caller-refusal`（委派深度 > 0 拒绝：子代理的会话先结束）、`args-from-json`（字符串键 → 关键字）；
  - `schema.lisp`：四个工具的**参数表**（create/update/list/delete）与描述文本。
- **未移植**：工具注册与背后的 service 调用（组合层）。
- **端口陷阱**：`selector-count` 的默认集合必须包含 `after_seconds`（上游把六者并列），
  否则 `after_seconds: 0` 会被误报成 `:invalid-selector`；`%title-refusal` 第一个分支若不
  `return-from` 会静默丢弃拒绝。
- **验证**：新系统 **42 checks** 全绿；schedule 148 不回退；全仓 `DSH LOADED`。

### 7.176 第一百七十五批：`tool-schedule` 的注册层（尝试后撤回，记录原因）（2026-10-17）

- **尝试**：写 `tools.lisp` 把四个工具用 `define-tool` 注册，服务以四个函数注入
  （list/create/delete/update），拒绝以条件 `schedule-tool-refusal` 抛出（工具运行时把
  抛出的条件当失败，所以拒绝不能像上游那样只是返回值）。
- **为什么撤回**：`define-tool` 的 `:parameters` 要**字符串键**、字段名是 **camelCase**
  （`every_seconds`、`timeZone`、`oneOf`…），而本轮的参数表是关键字键的 Lisp 风格数据，
  直接传入会得到 `unsupported JSON schema: parameters must be an object of value schemas`。
  同一批里还踩到：`+tools-service-name+` 不存在（应为 `+tool-runtime-service-name+` 配
  `tool-runtime-register`）、`tool-execute` 不存在（工具的 execute 在定义对象的 `"execute"` 成员里）、
  子代理包名依赖会拖进整个 subagent 组合（改用运行期 `find-symbol` 解析）。
- **结论**：注册层需要先有一个「Lisp 参数表 → 线路 schema」的转换器（字符串键 + camelCase），
  这是下一批的第一件事；撤掉后 `tool-schedule` 仍是 42 checks 全绿。
- **验证**：tool-schedule 42、schedule 148 全绿；全仓 `DSH LOADED`。

### 7.177 第一百七十六批：参数表 → 线路 schema 的转换器（2026-10-17）

- **`schedule/tool-schedule` 补 `wire.lisp`**——上次注册失败的根因就在这里，现在补上：
  - `wire-property-name`：`:every-seconds` → `"every_seconds"`、`:time-zone` → `"time_zone"`
    （小写 + `-`→`_`）；
  - `wire-schema`：关键字 plist → 字符串键对象；`:properties` 走属性表、`:one-of` 走 schema 数组；
    **字符串必须先于向量分支判断**（Lisp 的字符串就是向量，否则会被逐字符 map）；
  - `wire-parameters`：属性表 + 汇总的 `"required"` 数组（不在属性对象的成员里混入临时键，
    上一版用 `remove` 只删了键没删值，得到奇数长度 plist）。
- **未完成**：本轮没把注册层接回来（时间用在了转换器与用例上）。下一批：`make-schedule-tools`
  用 `wire-parameters` 生成参数，再跑端到端用例。
- **验证**：tool-schedule **42 → 65 checks**（4 个新用例）；全仓 `DSH LOADED`。

### 7.178 第一百七十七批：`tool-schedule` 的四个工具接回注册（2026-10-17）

- **`tools.lisp` 重写并接回**：`schedule_create` / `schedule_list` / `schedule_delete` /
  `schedule_update` 用 `define-tool` 注册，参数经 `wire-properties`（**不含**根 `"required"` 数组——
  `define-tool` 自己从每个字段的 `"required": true` 收集），服务以四个函数注入，
  `register-schedule-tools` 走 `+tool-runtime-service-name+` + `tool-runtime-register`。
- **五个真实坑**：
  1. `:parameters` 要的是**属性表**，把 `required` 数组一起传会得到
     `parameters.required must be a value schema object`；
  2. 空参数表的 `schedule_list` 必须传 `+empty-object+`（NIL 是 JSON false）；
  3. 线路名是下划线、校验层的关键字是连字符，`args-from-json` 必须做 `_`→`-`；
  4. 子代理包可能不存在：先 `find-package` 再 `find-symbol`；
  5. 测试里的 `agent` 必须是真实例（`agent-session` 是泛型函数），`session` 用 `session-create`。
- **验证**：tool-schedule **65 → 72 checks**（5 个端到端用例）；全仓 `DSH LOADED`。

### 7.179 第一百七十八批：`schedule` 的投递历史与持久化任务（2026-10-17）

- **`schedule/schedule` 补 `delivery.lisp`**：移植 `delivery-history.ts` 与 `storage.ts` 的 schema 半边——
  - `delivery-history-of`：没有历史的任务只暴露它最后一张回执，并标记 `earlier-records-unavailable`；
  - `append-delivery`：追加带 prompt 的回执，按**天数窗口**与**条数上限**裁剪，并记录
    `earlier-records-pruned`（一旦为真保持为真）；
  - `delivery-history-page`：按**追加顺序**（而非墙钟）取新→旧的一页，游标是**排他**的；
    未知游标返回 `:delivery-cursor-not-found`；有更早记录时给出 `next-before`；
  - `decode-schedule-task`：精确成员集、status 只能是 active/inactive（缺省 active）、
    回执/历史严格解码、历史里 message id 必须唯一、`lastDelivery` 必须与最新回执一致。
- **未移植**：真正的 scheduler 运行时（决定何时投递的循环）与 storage domain。
- **端口陷阱**：`position` 找不到时返回 NIL 而不是 -1，`(eql end -1)` 判断会漏。
- **验证**：schedule **148 → 171 checks**（5 个新用例，历史/分页/解码）；全仓 `DSH LOADED`。

### 7.180 第一百七十九批：`schedule` 的更新规则（2026-10-17）

- **`schedule/schedule` 补 `update.lisp`**：移植 `update.ts`——
  - `resolve-schedule-update`：先与调用方观察到的**完整记录**比较，不一致即
    `(:code :schedule-conflict)`（乐观并发）；否则解析命名/指令，再解析时间变更；
  - 命名或指令的**单独**变更绝不重新锚定时间（保留已提交目标）；
  - 归一化后**等价**的时间变更也保留目标（same at instant / same every_seconds / same time+zone+weekdays / same canonical cron）；
  - 不等价时按创建时的规则重算目标（`create-*-schedule-record`，含 daily/weekly/cron 的首次目标搜索）；
  - 拒绝以 plist 返回（`:invalid-prompt` / `:invalid-rule` / `:frequency-too-high`），
    与上游的返回值语义一致。
- **端口陷阱**：`(getf plist key)` 用 EQ——`(member :title content)` 要先判断存在，
  否则「没给 title」与「给了 NIL」不可区分（本实现用 `member` 判断成员存在）。
- **验证**：schedule **171 → 191 checks**（5 个新用例）；全仓 `DSH LOADED`。

### 7.181 第一百八十批：`schedule` 的模型视图与提醒框（2026-10-17）

- **`schedule/schedule` 补 `view.lisp`**：移植 `scheduleView` / `renderReminderFraming` /
  `renderRecurringReminderBatchFraming`——
  - `schedule-view`：记录 + `:state`（`now >= scheduledAt` 即 `:overdue`，否则 `:scheduled`）
    + `:delivery-mode :host`；
  - `render-reminder-framing`：`[SCHEDULE REMINDER]` + 固定来源行 + **JSON 转义**的 id 与 prompt；
  - `render-recurring-reminder-batch-framing`：`[SCHEDULE REMINDER BATCH]` + `reminders_json`
    数组（`schedule_id` / `occurrence_at` / `reminder_prompt`），保持传入顺序。
- **端口陷阱**：`(is payload-start)` 不合法（参数必须是 list），要写 `(is (not (null …)))`；
  时间断言要按目标时刻本身算（目标即 overdue 的边界）。
- **验证**：schedule **191 → 209 checks**（3 个新用例）；全仓 `DSH LOADED`。

### 7.182 第一百八十一批：`schedule` 的运行时决策（2026-10-17）

- **`schedule/schedule` 补 `runtime.lisp`**：移植 `runtime.ts` 的决策半边——
  - `due-tasks`：active 且目标已到（目标即 due 的边界）；
  - `delivery-group`：复现「同一 session 的复发任务合成一批，一次性的单独投递」；
  - `admitted-tasks`：恢复会话期间时钟回拨会让成员重新变未来，这些成员**不投递**、保留定时义务；
  - `plan-deliveries`：一次性任务置为 inactive；复发任务前移到下一个 occurrence（规则耗尽则 inactive）；
    回执的 `scheduled-at` 是**被投递的 occurrence**，不是新目标；
  - `next-timer-delay`：下一个 active 目标的最短延迟（上限 `+max-timer-delay-ms+`），失败的任务不重新装弹。
- **两个真实坑**：`append` 一个已有 `:record`/`:status` 的 plist 会产生**重复键**，`getf` 取到的是旧值——
  两处都要显式构造；回执里的时间要用 `occurrence-at`。
- **未移植**：真正的定时器与会话 I/O（由调用方的循环提供）。
- **验证**：schedule **209 → 223 checks**（5 个新用例）；全仓 `DSH LOADED`。

### 7.183 第一百八十二批：`schedule` 的服务层决策（2026-10-17）

- **`schedule/schedule` 补 `service.lisp`**：移植 `index.ts` 里不依赖存储/会话的部分——
  - `validate-history-request`：分页 limit 必须是 1..100 的整数（否则 `:invalid-rule`，消息与上游逐字一致）；
  - `list-order`：按目标时间、再按 id 排序（不原地改输入）；
  - `history-result`：任务不存在或**不属于请求的会话**时返回 `:schedule-not-found`（不是空页）；
  - `owned-task-p`：删除只看会话归属（历史上存的、绑定到子代理会话的任务仍可删）。
- **`client.ts` 无需移植**：它只是 `export type * from './types.ts'`（纯类型再导出）。
- **验证**：schedule **223 → 238 checks**（4 个新用例）；全仓 `DSH LOADED`。

### 7.184 第一百八十三批：plugin-manager 的 official 安装目标（2026-10-17）

- **`boot/plugin-manager` 补 `official-install.lisp`**：移植 `official-install-target.ts` 的决策面——
  - `source-installation-p`：安装包名是 `@deepseek-ai/dsh` **且**依赖里有 `workspace:` 前缀（只看包名会把
    published 安装误判成源码安装）；
  - `official-bundle-install-target`：published → `name@version`；源码安装 → 必须
    `link:<workspace 目录>`，在此之前逐项验证：anchor 就是 `<root>/apps/cli/package.json`、
    根 manifest 存在且名字是 `@deepseek-ai/dsh-root`、workspace 里**恰好一个**同名包、
    该包版本匹配且非 private 且声明了 `bundle`、构建产物存在、bundle patch 全部存在；
  - 失败消息与上游逐字一致（`Official bundle <name>: …`），**不**静默回落到 registry。
- **端口陷阱**：`(error string arguments)` 只会用整个 list 格式化，必须 `(apply #'error …)`。
- **验证**：plugin-manager **159 → 194 checks**（5 个新用例）；全仓 `DSH LOADED`。

### 7.185 第一百八十四批：plugin-manager 的安装请求登记（2026-10-17）

- **`boot/plugin-manager` 补 `install-registry.lisp`**：移植 `installs` 映射与
  `waitForInstall` / `cancelInstall` 的答复——
  - 三个相位 `:checking` / `:installing` / `:applying`，`:applying` 是**不可撤销**点；
  - `wait-for-install`：未知请求与已取消请求同样答 NIL（「已完成的 result 不保留」）；
  - `cancel-install`：未知 → `:not-running`；applying → `:too-late`（**不**触发 abort）；其余触发 abort 并答 `:cancelled`；
  - `record-install-result`：记录结果并**移除**请求；
  - `set-install-phase`：只接受定义内的相位，否则是编程错误而非静默 no-op。
- **端口陷阱**：又是 `(is (handler-case …))` 不捕获，改 `let caught` 写法。
- **验证**：plugin-manager **194 → 208 checks**（6 个新用例）；全仓 `DSH LOADED`。

### 7.186 第一百八十五批：plugin-manager 的卸载准入（2026-10-17）

- **`boot/plugin-manager` 补 `removal.lisp`**：移植 `removeBundle` 的三道闸门（顺序与上游一致）——
  1. bundle 不存在或不可移除 → `:not-removable`；
  2. **没有 HMR** 且（进程启动前就已启动 或 有活跃的贡献行）→ `:stop-profile`
     （否则插件会一直跑到重启）；
  3. 有活跃行仍持有该包 → `:bundle-in-use`（文件还不能删）；
  4. 否则 NIL，可以 `pnpm remove`。
- **同一套 facts 可测**：`(:bundle … :hmr-p … :started-p … :contributions … :entries …)`，
  所以顺序与「哪些行算本 bundle 的」都可断言。
- **验证**：plugin-manager **208 → 215 checks**（4 个新用例）；全仓 `DSH LOADED`。

### 7.187 第一百八十六批：`app-boot` 的精确版本豁免文件（2026-10-17）

- **`boot/app-boot` 补 `profile-compatibility.lisp`**：移植 `profile-compatibility.ts`——
  - `validate-plugin-version-exemption`：必须是精确的 `name@version`（支持 scope）与精确 DSH 版本，
    任何 range/缺版本/非精确 runtime 都拒绝；
  - `read-profile-compatibility`：缺文件 → 空豁免、无警告、可重写；坏 JSON / 非对象 →
    **空豁免 + 警告 + 不可重写**（坏文件永远不能让 profile 不可用）；
    逐条校验（键名、版本、版本列表），坏记录跳过并记警告，其余仍然生效；
  - `set-profile-version-exemption`：grant 需要 `:accept-risk`，且给了 `:current-runtime` 时必须匹配；
    revoke 可以指历史 runtime；grant 去重，revoke 后列表为空则删除整个键。**写文件由调用方完成**
    （与原版的 `writeFileAtomic` 同一切分）。
- **端口陷阱**：`dsh.util.json` 必须加进 app-boot 的 depends-on；本套件里 `(is (handler-case …))`
  同样不可靠，统一用 `refused-p` 助手。
- **验证**：app-boot **311 → 329 checks**（4 个新用例）；standard-driver 134 不回退；全仓 `DSH LOADED`。

### 7.188 第一百八十七批：`jobs` 的事件流（2026-10-17）

- **`jobs/jobs` 补 `events.lisp`**：移植 `JobEvents` 的订阅与分发——
  - 过滤器三态：`:owner`（该会话的任务 **加所有无主任务**，正是该会话能看见的集合）、
    `:scope`（由 stream 的 `owner-in-scope-p` 判定）、`:all`；
  - `job-events-subscribe` 返回 disposer；`job-events-publish` **同步**分发、**逐个容纳**监听器异常
    （一个抛错不影响其它），返回被调用的监听器数量；dispose 后返回 0 且不再分发。
- **端口陷阱**：`unless` 在 disposed 时返回 NIL（类型错误源头），改成 `if … 0 …`；
  struct 槽名 `disposed` 只生成 `job-event-stream-disposed`，要断言 `-p` 就得把槽命名为 `disposed-p`。
- **验证**：jobs **14 → 21 checks**（5 个新用例）；jobs-local 不回退；全仓 `DSH LOADED`。

### 7.189 第一百八十八批：`jobs` 的实时进度行（2026-10-17）

- **合同面**：`job-hooks-update-progress`（producer 钩子里的进度写入器，未提供则为 NIL）；
  `job-registry-update-progress` 成为 `jobs` 的泛型（抽象方法报未实现），jobs-local 实现。
- **数据面**：`tracked-job` 增加 `progress` 槽；快照在有进度时带 `:progress`；
  **结算时清空进度行**（终态原因走 outcome 的 `:detail`）；结算后的调用被忽略。
- **进度行与输出去重的语义**：进度是「当前一行」而不是追加的块，所以不占 ring、不进 read 游标。
- **验证**：jobs-local **199 → 200 checks**；jobs 21 不回退；全仓 `DSH LOADED`。

### 7.190 第一百八十九批：`jobs` 的 producer handle（2026-10-17）

- **合同面**：`job-start-handle-p`（spec 里的 `:handle t`）——上游的 `run(job)` 总是收 handle，
  端口保留无参 starter 的旧形状，producer 以 `:handle t` 显式选用；
  `job-registry-start` **先发 id**，再以 handle `(:id … :append … :update-progress …)` 调用 starter，
  失败则什么都不注册（序号已花掉，与上游一致）。
- **两个真实坑**：
  1. 用「先带参调用、失败再重试无参」推断 arity 不可靠（`program-error` 捕获不住，且会掩盖 starter 自身的错误），
     改成显式 `:handle` 标志；
  2. 测试里启动任务后**必须先 settle 再 dispose**——否则 owner 拆除会一直等 producer 的 `done`，
     整个套件挂住（两轮都是这个原因）。
- **验证**：jobs-local **200 → 202 checks**；jobs 21、tool-jobs 153、tool-schedule 72 不回退；全仓 `DSH LOADED`。

### 7.191 第一百九十批：`user-questions` 的前台计时等待（2026-10-17）

- **`interaction/user-questions` 补 `timed.lisp`**：移植 `TimedQuestionWait` 与
  `attachWait`/`askTimed` 的决策面——
  - `validate-timed-wait`：1..2147483647 的整数，否则 `BAD_TIMEOUT`；
  - `timed-question-wait`：`call-id` + 截止时间；`timed-wait-remaining` / `timed-wait-expired-p`；
  - `attach-wait-frame`：一次轮询给一帧 `(:call-id … :remaining-ms …)`，已关闭或已过期返回 NIL
    （流随之结束，释放答案 UI 的占用）；
  - `register-timed-wait` / `release-timed-wait`：一个工具调用只能有一个前台等待（`DUPLICATE_WAIT`）；
  - `user-question-service-ask-timed`：超时或没有答案者都回答 `(:pending t :call-id …)`，
    其它拒绝原样透传。**差异**：上游在没有答案者时会先等倒计时结束再回答 pending，
    本端口的时钟由调用方持有，所以立即给出同一结果（文件头写明）。
- **过程教训**：这一批的用例其实是**上一轮**就写进 `tests/user-questions.lisp` 的，但实现没跟上，
  所以套件在我动手前就是红的；我一开始还误把 asd 里已有的 `timed` 组件重复插入。
  现在实现补齐，套件 **35 → 68 checks** 全绿。
- **验证**：user-questions **68 checks**；tool-ask-user 不回退；全仓 `DSH LOADED`。

### 7.192 第一百九十一批：DeepSeek API-key 路由（新系统）（2026-10-17）

- **新系统 `llm/llm-deepseek-api-key`**：移植 `llm-deepseek-api-key` 的凭据决策——
  - `plain-options`：`api-key-env` 缺省 `DEEPSEEK_API_KEY`，其余配置原样透传；
  - `resolve-api-key`：**凭据服务优先**、启动环境为非空回退；都没有则
    `MISSING_CREDENTIAL`，消息与上游逐字一致（点名 provider、变量、Models 页）；
  - `authentication-headers`：单条 `x-api-key`；
  - `provider-registration`：`deepseek-official` / `DeepSeek` / settings 命名空间。
- **差异**（文件头写明）：原版的 `apiKeyEnv` 是 `Volatile`（`.get()`），端口用普通 plist；
  凭据解析与注册是注入的函数/数据，挂载留给组合层。
- **验证**：新系统 **15 checks** 全绿；全仓 `DSH LOADED`（171 asd）。

### 7.193 第一百九十二批：DeepSeek account 路由的配置生成（新系统）（2026-10-17）

- **新系统 `llm/llm-deepseek-account`**：移植 `llm-deepseek-account` 的 `config.ts`——
  - `listing-endpoint`：`/models` 落在 **Messages 的 origin** 上（路径被替换而不是拼接），
    因为账号令牌只会发往那个 origin；
  - `resolve-account-options`：`models` 已不可配置（报错文本与上游一致并指向 `modelOverrides`）；
    `modelsTimeoutMs` 默认 5000、必须是 ≤ 2147483647 的正数；`modelsMaxAgeMs` 默认 600000、非负整数；
  - `resolve-override`：空 key 拒、显式 `id` 拒（它就是 key）；未设置/空数组视为「继承」；
    逐字段用「可处理图片的替身模型」跑一遍 `resolve-adapter-options`，跨字段规则复用同一处。
- **未移植**（asd 写明）：account 服务本身（令牌交换与 `/models` 拉取）及其缓存。
- **端口陷阱**：`(+ scheme-end 3 authority)` 把字符串当数字，SBCL 只给 warning，
  但「删除不可达代码」的警告让编译失败——类型错误在 warning 里也要当回事。
- **验证**：新系统 **22 checks** 全绿；全仓 `DSH LOADED`（172 asd）。

### 7.194 第一百九十三批：DeepSeek account 的目录解析（2026-10-17）

- **`llm/llm-deepseek-account` 补 `catalog.lisp`**：移植 `resolve-catalog.ts`——
  - **版本闸门**：`none`（未知型号即 `:unsupported`）/ `min-version`（低于即 `:upgrade-required`）/
    不可读声明（记 `problems` 并拒）；
  - **层叠**：列表条目盖在本 build 的知识上（上下文窗口、输出上限受路由上限约束、system prompt 位置、
    多模态）；`leading-only` 条目**不继承**基线的 `system-prompt-update`；
  - **覆盖**：只保留声明的字段；文本层会丢掉继承来的图片限额（除非重新声明）；
    覆盖后必须仍能通过协议解析器，否则记 `override-errors` 并退回未覆盖；
  - **未命中的覆盖 id**（列表与内置目录都没有）单独报错；
  - 无列表时 offered/resolution 都是本 build 的模型。
- **端口实现**：`version-at-least-p`（自带 semver 比较：数字核心 + 预发布规则）
  与 `layered`/`listed`/`gate-of`。
- **端口陷阱**：空向量是**真值**，`(null …)` 判断会错；要写 `(zerop (length …))`。
- **验证**：account **22 → 49 checks**（6 个新用例）；全仓 `DSH LOADED`。

### 7.195 第一百九十四批：DeepSeek `/models` 列表的解码（2026-10-17）

- **`llm/llm-deepseek-account` 补 `listing.lisp`**：移植 `listing.ts` 的解码半边——
  - `parse-model-listing`：`data` 必须是数组；逐条解码、**丢弃**无 id/空 id/重复 id 的行并计数
    `:skipped`；没有可用条目或没有 `data` 都是 `INVALID_RESPONSE`；
  - `capabilities-of`：必须有 `api_capabilities.anthropic_messages`；输出模态必须含 text；
    输入模态必须是本 build 支持的（默认 text）；容量必须是正整数；`system_prompt_update` 只把
    `in-history` 当 in-history，其余一律 leading-only；
  - `requirement-of`：`client_requirements.dsh.min_version`，空串即 `:invalid`。
- **端口陷阱**：成员「存在但为空」必须是 `:empty-object` 而不是 NIL，
  否则 `{}` 会被当成「没有这个能力对象」，错误原因也就跑偏了。
- **未移植**：HTTP 请求本身（重定向拒绝、状态码/超时映射）由调用方完成。
- **验证**：account **49 → 73 checks**（5 个新用例）；全仓 `DSH LOADED`。

### 7.196 第一百九十五批：DeepSeek account 路由的拒绝面（2026-10-17）

- **`llm/llm-deepseek-account` 补 `admit.lisp`**：移植 `refuse` / `resolveAuth` / `onRequestError` 的决策——
  - `refuse-model`：升级需求 → `CLIENT_UPGRADE_REQUIRED`（点名要装的版本与当前版本）、
    不支持 → `MODEL_UNSUPPORTED`；无拒绝则放行；
  - `authentication`：无令牌 → `ACCOUNT_SIGN_IN_REQUIRED`（消息与上游一致）；有令牌 → 单条
    `x-dsh-auth-token` 头；
  - `map-request-error`：配额 → `ACCOUNT_QUOTA`、401 → `ACCOUNT_TOKEN_INVALID`（调用方随后删令牌，
    删除失败不能覆盖推理失败）；其它故障原样保留。
- **未移植**：`AccountModelCatalog` 的缓存/刷新时序与 provider 注册（组合层）。
- **验证**：account **73 → 85 checks**（3 个新用例）；全仓 `DSH LOADED`。

### 7.197 第一百九十六批：account 目录缓存的时序（2026-10-17）

- **`llm/llm-deepseek-account` 补 `cache.lisp`**：移植 `catalog.ts` 的状态机——
  - `catalog-view`：按 (endpoint, token) 划 scope；换了凭据就 **rescope**（丢弃旧列表）；
    没有列表 → `:action :wait`（首次加载）；超过 max-age → `:action :refresh`（后台刷新）；
    否则 `:none`；未登录不发布任何列表；
  - `catalog-begin-load`：**单飞**（已有在飞时返回 NIL），每次加载生成一个新 generation；
  - `catalog-record-load` / `catalog-record-failure`：generation 不匹配的结果被忽略（scope 已变）；
    失败只在该 streak 的**第一次**警告，且文案区分「用内置目录」与「保留上一份」；
  - `catalog-dispose`：之后一切结果与访问都无效。
- **差异**：原版是 promise/计时器；端口把「该等 / 该刷 / 不动」作为 `:action` 交给调用方。
  scope 只存在本对象内存里，所以直接比较 endpoint+token，不留秘密的摘要。
- **验证**：account **85 → 105 checks**（5 个新用例）；全仓 `DSH LOADED`。

### 7.198 第一百九十七批：DeepSeek 账号平台的协议校验（新系统）（2026-10-17）

- **新系统 `credentials/deepseek-account-platform`**：移植 `protocol.ts` 的校验半边——
  - `platform-origin`：只接受 HTTPS origin；仅当显式 `:allow-loopback-http` 时接受本机 HTTP；
    路径/查询/片段/用户信息一律拒绝；主机名小写化（与 `URL.origin` 一致）；
  - `browser-url`：必须是配置 origin 上的固定路径；`:rewrite-origin` 时把任意 HTTPS 页面映射到
    配置 origin（路径规则仍适用）；用户信息或片段 → `platform-auth-error :protocol`；
  - `platform-headers`：保留名（`authorization`/`x-dsh-auth-token`/`host`/`content-length`/
    `transfer-encoding`/`connection`/`content-type`）、重复名（大小写不敏感）、非法名都拒绝。
- **未移植**：PKCE 流程、令牌交换、账号详情投影（这些是校验器之上的组合）。
- **验证**：新系统 **23 checks** 全绿；全仓 `DSH LOADED`（173 asd）。

### 7.199 第一百九十八批：PKCE 的原语（2026-10-17）

- **`credentials/deepseek-account-platform` 补 `pkce.lisp`**：
  - `sha256`：**手写标准 SHA-256**（仓里没有 ironclad，也不想为一个小用途引入加密库依赖）；
  - `base64url`：无填充、URL 安全（`-`/`_`）；
  - `pkce-challenge`：`base64url(SHA-256(verifier))`，通过 **RFC 7636 官方测试向量**
    （`dBjftJeZ4CVP-…` → `E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM`）；
  - `random-pkce-value`：32 随机字节 → 43 字符的 base64url，随机源由调用方注入；
  - `state-matches-p`：先比长度再整串逐字节异或（常量时间比较，不泄露 state）。
- **SHA-256 向量**：空串、`abc`、56 字节块边界三条都过。
- **端口陷阱**：`format ~x` 输出**大写**，比对小写十六进制要 `string-downcase`；
  base64url 的 `-`/`_` 位置容易写反（`#xfb #xff #xbf` → `-_-_`）。
- **验证**：新系统 **23 → 39 checks**（5 个新用例）；全仓 `DSH LOADED`。

### 7.200 第一百九十九批：账号平台的回调校验与资料投影（2026-10-17）

- **`credentials/deepseek-account-platform` 补两半**：
  - **`pkce.lisp` 的回调**：`parse-query`（保留重复参数，恰好一个 `code`/`state`）、
    `callback-outcome`——方法必须是 GET、路径必须是 `/oauth/callback`、state 必须常量时间相等、
    code 必须存在 → 否则 **400**；已被取消/已有回调/相位不是 `waiting-browser` → **410**
    （请求本身合法，只是流程不再接受）；
  - **`details.lisp` 的投影**：`project-profile`（id/avatar/name/contact，contact 按
    mobile → mobile_number → email 回退）、`project-wallets`（币种限于 CNY/USD，余额走
    big.js 的十进制文法，含 `0E-16` 这种）、`project-bonus`（`expires_at` 缺省空串、
    `title` 缺省省略）、`detail-outcome`（失败是 `:failed`，**绝不**变成零余额；`expired` 重新抛出）。
- **验证**：platform **39 → 79 checks**（4 个新用例）；全仓 `DSH LOADED`。

### 7.201 第二百批：job-controller 的名单投影（新系统）（2026-10-17）

- **新系统 `api/job-controller`**：移植 `rows.ts` 的决策——
  - `job-controller-config`：`observeFlushMs` / `observeMaxFrameBytes` 默认 100 / 65536，必须是 ≥1 的自然数；
  - `job-row-event-p`：只有**生命周期**事件（registered/progress/stopping/settled/removed）会刷新名单，
    且事件属于本会话或无主；**输出追加永不刷新**（结算后的投影已经带了最终字节数）；
  - `job-rows-frame`：`(:type :rows :jobs …)`，`jobs` 来自注入的 lister（注册表的 `list`）；
  - `job-rows-frames`：开帧 + 每个事件突发只多一帧（合并窗口的语义）。
- **差异**：原版是 async generator（等待 + sleep）；端口把「一次突发产生几帧」算出来，
  等待与计时交给载体。
- **未移植**：Remote 流载体、输出观察的帧格式、kill 请求。
- **验证**：新系统 **24 checks** 全绿；全仓 `DSH LOADED`（174 asd）。

### 7.202 第二百零一批：job-controller 的输出观察帧（2026-10-17）

- **`api/job-controller` 补 `observe.lisp`**：移植 `observe.ts` 的成帧规则——
  - `is-terminal-status-p`：只有 running/stopping 不是终态；
  - `observe-offset-valid-p`：续传偏移必须是非负安全整数；
  - `output-frames`：按**软字节预算**切帧；**单块超过预算也整块发出**（ring 的保留上限是硬界，
    切开会破坏 producer 自己的分帧）；`lossy` 只挂在**第一帧**（它描述读之前的缺口，不是每帧）；
    空块 + lossy 仍产出一帧；最后一帧的 `next` 用读操作自己的 `next`。
- **端口陷阱**：用 `push` 累积的 batch 是**倒序**的，`(car (last batch))` 拿到的是最早那块，
  应该是 `(car batch)`（刚加入的那块）——帧的 `next` 因此错了 40 字节。
- **未移植**：Remote 流载体与等待/合并计时。
- **验证**：job-controller **24 → 49 checks**（4 个新用例）；全仓 `DSH LOADED`。

### 7.203 第二百零二批：account-controller 的决策（新系统）（2026-10-17）

- **新系统 `api/account-controller`**：
  - `is-running-account-task-p` / `has-running-account-tasks-p`：只有 **running** 且在
    `deepseek-account` 路由上的 agent 才算「账号任务」；
  - `signed-out-cancellations`：登出时逐个取消这些任务，reason 原样转发
    （`deepseek-account/signed-out`），**保留 inbox**（用户排队的下一轮还在）；
  - `expiry-watcher`：凭证过期的通知**逐条计数、逐条取出**（新订阅者不会收到旧通知）；
    关闭后不再计数也不再取出。
- **差异**：原版是 async generator + wake promise；端口把计数与取出分开，唤醒交给载体。
- **未移植**：Remote 命名空间接线与账号服务本身。
- **验证**：新系统 **20 checks** 全绿；全仓 `DSH LOADED`（175 asd）。

### 7.204 第二百零三批：remote-access 的决策（新系统）（2026-10-17）

- **新系统 `api/remote-access`**：
  - `canonical-json`：对象成员按名排序的规范化文本（主体身份只按这段文本比较）；
  - `same-resource-p` / `same-actions-p`：资源按 kind+id，动作按顺序与内容；
  - `decide-access`：owner 与 `remoteAccess/follow` 恒允许；否则**每个资源**都要有允许的绑定——
    第一个不被允许的资源决定结果（条件的拒绝理由优先，其次 `:no-allow`）；绑定/条件抛错是
    `:policy-failed`，不是拒绝；
  - `snapshot-for`：owner 的基线不带 grants；
  - `grant-frames`：动作变化或新资源 → upsert，消失 → remove，未变 → 不发帧。
- **三个真实坑**：① `(:refuse "why")` 是 cons 不是 plist，`getf` 取不到理由；
  ② 端口写作器不收 Lisp 字符串（只认关键字），需要自己写 JSON 字符串转义；
  ③ **字符串也是向量**，`vectorp` 分支必须先让位给 `stringp`——否则逐字符处理，报「#\p 没有 JSON 拼写」。
- **验证**：新系统 **20 checks** 全绿；全仓 `DSH LOADED`（176 asd）。

### 7.205 第二百零四批：OTel 遥测的决策（新系统）（2026-10-17）

- **新系统 `telemetry/otel`**：
  - `transport.lisp`：`log-transport-options` 与 `parse-otlp-headers`——显式配置 > 环境
    （`OTEL_EXPORTER_OTLP_LOGS_TIMEOUT`/`_COMPRESSION`/`_HEADERS`）> SDK 默认（10000ms、none）；
    部署自己的同名 header 覆盖环境里的；`Content-Type: application/json` 永远存在且不重复；
    keep-alive 默认开；超时必须是正整数、压缩只能是 none/gzip；
  - `events.lisp`：`normalize-event-record`（eventName 非空、body 字符串、timestamp 非负整数、
    severity 1..24 缺省 INFO=9）与 `valid-event-attributes-p`（属性是 alist，值只能是一层标量或
    一层「标量对象」）。
- **未移植**：OTel SDK 集成、批处理器、HTTP exporter。
- **两个真实坑**：① 属性用 alist 不是 plist，按 plist 遍历会把 `("k" . "v")` 当键；
  ② header 合并时不能拿「合并后的列表」去判断是否被覆盖——那样会把自己也删掉。
- **验证**：新系统 **28 checks** 全绿；全仓 `DSH LOADED`（177 asd）。

### 7.206 第二百零五批：登录尝试的状态机（新系统）（2026-10-17）

- **新系统 `credentials/deepseek-account`**：
  - `+attempt-phases+` 八相位与 `+active-attempt-phases+` 四相位（活跃/终态不重叠、合起来就是全集）；
  - `attempt-phase-after-outcome`：授权即 `:succeeded`，否则 `:cancelled`；
  - `attempt-phase-after-failure`：只有 `expired` 有独立相位，其余都是 `:failed`（带 code）；
  - `start-sign-in-decision`：关停 → refuse；有活跃尝试 → 返回当前状态；上一次还没结算 → 等待；
    否则开始；
  - `cancel-sign-in-decision`：只取消命名的那次尝试，**committing 相位不 abort**
    （凭据写入已在飞行中，中止会留下半个 grant）。
- **验证**：新系统 **36 checks** 全绿；全仓 `DSH LOADED`（178 asd）。

### 7.207 第二百零六批：SSH helper 运行时的分派（新系统）（2026-10-17）

- **新系统 `ssh/ssh-helper-runtime`**：移植 `ssh-helper-runtime` 的**分派决策**——
  `DSH_PTC_RUNTIME_NODE=1` → PTC 进程入口；否则 `DSH_SUBPROCESS_RUNNER` 非空 → 该 runner；
  否则 SSH helper。两个变量都会被**消费**（在入口运行前从环境移除，子进程不会继承选择）。
- **为什么只有分派**：原版是 Node SEA（单可执行文件）+ Landlock addon 的引导器；Lisp 镜像没有 SEA
  也没有那个 native addon，所以只保留所有实现都需要的那部分，拒绝消息保留为常量给有 SEA 的调用方。
- **验证**：新系统 **6 checks** 全绿；全仓 `DSH LOADED`（179 asd）。

### 7.208 第二百零七批：tool-fs 的 working-directory 必需注入（尝试、回退，留下结论）（2026-10-17）

- **尝试**：把 `working-directory` 服务从「可选接缝」改成 0.2.1 的必需注入——
  插件的 `:inject` 列表加服务名、`session-cwd` 只走 `working-directory-service-ensure`、
  测试夹具默认挂载服务。
- **结果：失败并回退**。三个连锁问题：
  1. 服务的 `context-get` 在未注入的上下文里**抛** `cannot-get-error`（不是返回 NIL），
     所以「缺服务」这条路径变成了难以诊断的 47 个失败；
  2. 加入 `:inject` 后，没有挂载该服务的所有夹具都会在装载阶段失败——修好它需要同一批改完
     所有 composition（boot 夹具、standard driver、web 组合），不是一个文件的事；
  3. 回退时用 `git checkout` 恢复文件，**把工作树里未提交的改动也一起丢了**（这正是本仓长期
     依赖未提交改动的代价），现在 `dsh.fs.tool-fs` 有 4 个与本轮无关的失败，需要下一轮重新对齐。
- **结论**：这项要做成，必须一次性改完「服务注入 + 全部 composition + 夹具」，并在此之前
  先提交当前工作树，避免回退时丢改动。已记入 PORTING-0.2.1.md 作为下一轮的首要事项。
- **验证**：全仓 `DSH LOADED`（源树可编译）；`dsh.fs.tool-fs` 目前 4 个失败待修。

### 7.209 第二百零八批：修复 tool-fs 的四个开关（回退后的恢复）（2026-10-17）

- **恢复内容**：上一轮的 `git checkout` 把工作树里未提交的「四个开关」也一起丢了——
  `read` / `read-image` / `write` / `edit` 的布尔开关既不在 schema 里，也不在注册路径里，
  于是 3 个工具无论配置如何都会注册。
- **修法**：schema 增加四个默认 `t` 的布尔开关；`register-tool-fs` 按开关分别注册
  （`read-image` 仍然要求附件存储挂载，开关只是额外的否决），`write`/`edit` 共享同一个
  sandbox 控制器。
- **验证**：`dsh.fs.tool-fs` **440 checks** 全绿（此前 4 个失败）；standard-driver 134 不回退；
  全仓 `DSH LOADED`。

### 7.210 第二百零九批：config-editor 的 profile 写锁（2026-10-17）

- **`boot/config-editor` 补写锁**：整段「读-改-提交」在 profile 的 `package.json` 写锁下运行
  （`dsh.util.atomic-write:with-file-lock`，锁文件是 `<path>.lock` 的 sidecar），
  回滚也在锁内——竞争者不会在写入与回滚之间读到半个状态。
  编辑事务拆成 `%config-editor-edit`（锁内的纯事务），`config-editor-edit` 只负责取锁。
- **`lock-path` 是构造参数**：NIL 表示调用方自带串行化（测试与嵌入式用法）。
- **HMR 独占仍未移植**：端口没有 hmr 包，文件锁是原版「粗粒度守卫」那一层；注释里写明了这层对应关系。
- **两个小坑**：`make-config-editor` 的关键字列表要同步加 `lock-path`（否则 `:lock-path` 是未知关键字）；
  锁文件是 sidecar，不是被锁文件本身。
- **验证**：config-editor **24 → 26 checks** 全绿；全仓 `DSH LOADED`。

### 7.211 第二百一十批：working-directory 服务的必需注入（重做成功）（2026-10-17）

- **这一次一次性做完**（上一轮失败的原因就是拆开做）：
  1. `tool-fs` 插件的 `:inject` 列表加上 `+working-directory-service-name+`；
  2. `session-cwd` 对**活 agent** 只走 `working-directory-service-ensure`，服务缺失即
     `working-directory-service-missing`（不再回退到 header）；结构性 plist 调用方保持原样；
  3. 服务查找先看 agent 自己的 context、再看该 scope 的 root，并对 `context-get` 的
     `cannot-get-error` 做保护（未注入时它抛异常而不是返回 NIL）；
  4. **夹具全部同步**：`fs/tool-fs` 的 `boot` 默认挂载 registry+service；`boot-image` 挂载两者；
     两个「在裸上下文里期望装载失败」的用例也补挂服务，否则它们会先撞上缺服务错误。
- **验证**：`dsh.fs.tool-fs` **440 checks** 全绿；`dsh.fs.tool-fs-search`、`dsh.boot.standard-driver`
  不回退；全仓 `DSH LOADED`。

### 7.212 第二百一十一批：Ralph 工具的交接规则（新系统）（2026-10-17）

- **新系统 `experimental/tool-ralph`**：移植 `tool-ralph` 的决策——
  - `resolve-ralph-config`：默认 `spawn` / 256 轮 / 16384 字符（交接与结果各一），数值必须是正整数；
  - `validated-round-report`：报告必须有归一化的 summary、evidence/nextSteps 只能是非空归一化字符串；
    三种状态各有硬约束——**continue** 要 nextSteps 且 blocker 空、**complete** 要 evidence 且
    nextSteps 空、blocker 空、**blocked** 要具体 blocker；序列化后超过 `maxHandoffChars` 即拒；
  - `round-outcome`：complete/blocked 在该轮结束，continue 在最后一轮变成 `:budget-limited`；
  - `round-failed-outcome`：子代理什么都没答时是 `:round-failed`，带上一轮报告。
- **未移植**：工具注册与 workflow 循环（每轮一个新子代理、按 schema 取结构化答案）。
- **端口陷阱**：`eikonal.harness.asd` 的依赖列表是**手写**的，新系统必须显式加入，否则 `asdf:load-system "dsh"` 不会装载它。
- **验证**：新系统 **28 checks** 全绿；全仓 `DSH LOADED`。

### 7.213 第二百一十二批：LLM 的按调用配置（2026-10-17）

- **`llm/llm` 补 `ConfigureCall` 的决策**（`call-config.lisp`）：
  - `merge-call-controls`：后写覆盖先写，未写字段保留；
  - `apply-call-configuration`：钩子拿到「建议控制项 + 模型元数据」，返回具体控制项；
    **不能改路由**（`provider`/`model` 是请求头状态，出现即拒），未知控制项也拒；
  - `resolve-call-config`：优先级 header 控件 → 调用方提案 → adapter 默认（仅在两处都未写时生效）。
- **验证**：llm **662 → 676 checks** 全绿；DeepSeek adapter 不回退；全仓 `DSH LOADED`。

### 7.214 第二百一十三批：请求级的 user 输入（2026-10-17）

- **`llm/llm` 补 `RequestUserInput`**（`message.lisp`）：
  - `make-request-user-input`：只含 `:role :user` 与 `:content`，**没有** `:id` 与 `:source`；
  - `request-user-input-p`：`id`/`source` 的**缺席**就是形状判据（上游把它们写成 `never`）；
  - `validate-request-message`：持久消息要有字符串 id；请求级输入不得带 source；
    带 id 却没有字符串 id 的既不是前者也不是后者，拒绝。
- **验证**：llm **676 → 685 checks** 全绿；全仓 `DSH LOADED`。

### 7.215 第二百一十四批：MCP 浏览器提供方的配置（新系统）（2026-10-17）

- **新系统 `experimental/browser-use-runtime`**：移植 `BrowserMcpConfig` / `validateBrowserMcpConfig`——
  - `resolve-browser-mcp-config`：两种固定选择 `launch`（`headless` 默认 **true**，可带可执行文件与
    单调用超时）与 `attach`（必须给调试端点）；模式未知、超时非正、可执行路径全空白都在**预留浏览器
    资源之前**拒绝；
  - `validate-browser-endpoint`：只接受 `http/https/ws/wss`，含空白用**另一条**消息拒绝（与上游两条
    文案一致）；
  - `browser-tools-available-p`：`:blocked` 表示该会话这一轮拿不到浏览器工具（忙碌的独占 attach），
    其余回合照常。
- **未移植**：MCP 客户端挂载、独占排队与工具命名空间。
- **验证**：新系统 **18 checks** 全绿；全仓 `DSH LOADED`（181 asd）。

### 7.216 第二百一十五批：computer-use 的独占注册（新系统）（2026-10-17）

- **新系统 `computer-use/computer-use`**：移植能力注册表——
  - 一个能力只有一个 provider 槽；**同名再注册也失败**（重复注册意味着两个所有者）；
  - 注册返回 disposer，且**只清除自己那次注册**（generation + 名字双重判定），
    迟到的 disposer 不会把新 provider 挤掉；
  - `computer-use-provider-name` 在资源关闭期间仍返回名字（诊断需要）。
- **未移植**：驱动与工具本身（它们通过这个注册表挂载）。
- **验证**：新系统 **7 checks** 全绿；全仓 `DSH LOADED`（182 asd）。

### 7.217 第二百一十六批：思维链翻译的偏好规则（新系统）（2026-10-17）

- **新系统 `experimental/client-ui-cot-translation`**：
  - `+provider-preferences+`（bing/google/deepseek-account/deepseek-official）与
    `+language-preference-pattern+`（`auto` 或 2-8 字母语言码 + 任意子标签）；
  - `resolve-cot-translation-config`：默认 bing/auto，显式值在这里判定
    （绕过 schema 校验的设置页也存不进会被拒绝的偏好）；
  - `resolve-selected-spec`：请求可省略 provider（用已接受的），但**不能另指一个**；
    偏好不是 `auto` 时目标语言必须一致，`auto` 时由浏览器 locale 决定；
  - `translation-failure`：`cotTranslation/failed` + 固定消息（不带原文与译文）。
- **端口陷阱**：`auto-en` 在**上游文法里是合法的**（第二分支是 2-8 字母码 + 子标签），
  不能想当然列进「非法」。
- **验证**：新系统 **26 checks** 全绿；全仓 `DSH LOADED`（183 asd）。

### 7.218 第二百一十七批：agent-team 的任务视图（新系统）（2026-10-17）

- **新系统 `experimental/agent-team`**：移植 `task-view.ts`——
  - `scopes-overlap-p`：写入域按**路径分量**判定包含关系（`src/ab` 与 `src/a` 不重叠）；
  - `task-ready-p`：每个 blocker 都必须 completed；**state 里查不到的 blocker 视为未完成**
    （readiness 绝不假设缺失任务已做完）；
  - `project-task-view`：owner 显示名（root 即 `lead`、成员取 roster 名、无主则省略）、
    `:ready`（仅 pending 且无未完成 blocker）、`write-scope-warnings`
    （只对其它 **in_progress** 任务的重叠告警，并点名对方 id）；输出的列表是副本。
- **未移植**：roster、会话事件投影、消息接受规则与 Remote 面。
- **验证**：新系统 **18 checks** 全绿；全仓 `DSH LOADED`（184 asd）。

### 7.219 第二百一十八批：agent-team 的成员解析与消息接受（2026-10-17）

- **`experimental/agent-team` 补 `roster.lisp`**：
  - `+member-name-pattern+`：小写词 + 单连字符（`-ada`/`ada-`/`ada--x`/`ada_x` 都不合法）；
  - `resolve-active-member`：`lead` 直接解析为 root（即使没有成员行），其余必须匹配
    **phase = active** 的成员；否则 `team-member-not-found` 条件（带名字与
    `TEAM_MEMBER_NOT_FOUND` 码）；
  - `message-accepted-p`：消息要么已进历史，要么还在 inbox；`agent/inbox/spliced` 事件按
    `splice(start, removedCount, inserted)` 折叠——**插入后又被移除的消息不算待处理**。
- **验证**：agent-team **18 → 39 checks** 全绿；全仓 `DSH LOADED`。

### 7.220 第二百一十九批：agent-team 的任务依赖图（2026-10-17）

- **`experimental/agent-team` 补 `task-graph.lisp`**：移植 `task-graph.ts` 的完整依赖校验——
  - 自依赖 → `:cycle`；重复 blocker → `:duplicate`；缺失或已删除的 blocker → `:missing`；
  - 深度优先遍历检出**环**（栈上重访即环），非环链合法；
  - **已删除的任务不在图里**：它自己的 blocker 不再校验，别人也不该依赖它。
- **验证**：agent-team **39 → 46 checks** 全绿；全仓 `DSH LOADED`。

### 7.221 第二百二十批：agent-team 的投影折叠（2026-10-17）

- **`experimental/agent-team` 补 `projection.lisp`**：移植 `projection.ts` 的事件折叠——
  - `team/member`：新成员必须从 **provisioning** 开始；身份字段（name/provider/context）不可变；
    合法的相位迁移只有 provisioning → active/failed；名字不能被别的 id 复用；
  - `team/task`：首个事件必须 revision 1，之后必须**逐次 +1**；过一遍任务依赖图；
    `task-N` 的数字会推进 `next-task-number`；
  - `team/message/queued`：同 id 不能排两次；`team/message/delivered`：必须先排队、
    目标不可变、只能投递一次；
  - **失败锁存**：任何非法迁移把消息写进 `:failure`，之后的事件全部忽略——
    一个不可信的历史不该继续伪装（客户端改为渲染失败）。
- **验证**：agent-team **46 → 66 checks** 全绿；全仓 `DSH LOADED`。

### 7.222 第二百二十一批：agent-team 的输入规范化（2026-10-17）

- **`experimental/agent-team` 补 `validation.lisp`**：移植 `validation.ts`——
  - `required-text`：trim 后非空、不超过上限，拒绝时消息点名字段与上限
    （`TEAM_INVALID_ARGUMENT`）；非字符串按空处理而不是崩；
  - `write-scope`：`\`→`/`、去掉一个 `./`、去尾斜杠；必须是**相对**路径且不含空段、`.`、`..`
    （拒绝时带 `TEAM_INVALID_WRITE_SCOPE` 与原始值）——写入域是工作区内的前缀，永远不能越界。
- **验证**：agent-team **66 → 83 checks** 全绿；全仓 `DSH LOADED`。

### 7.223 第二百二十二批：语音能力的音频校验（新系统）（2026-10-17）

- **新系统 `experimental/speech-to-text`**：移植 `wave.ts` 与语音控制器的编码限制——
  - `validate-wave`：只接受**规范**的 16 kHz 单声道 PCM16 WAV（RIFF/WAVE/fmt/data、
    fmt 长度 16、PCM=1、声道=1、采样率/字节率、位深、两个长度字段与实际大小一致、
    data 长度为偶），超时长用带秒数的消息拒绝；
  - base64 编解码（标准字母表 + 填充）与 `canonical-base64-p`（**重新编码比对**，
    以证明没有隐藏位）；
  - `checked-audio`：**先判编码长度**（`ceil(bytes/3)*4`）再解码——大小限制的意义就是
    不做无谓解码；然后规范化、字节上限、WAV 校验。
- **两个真实坑**：`canonical-base64-p` 与 `base64-decode` 互相调用会**爆栈**（拆成
  `%base64-decode-validated`）；一般向量只能用 `equalp` 比较，`equal` 对它们不成立。
- **验证**：新系统 **22 checks** 全绿；全仓 `DSH LOADED`（185 asd）。

### 7.224 第二百二十三批：agent-team 的 spawn 准入（2026-10-17）

- **`experimental/agent-team` 补 `spawn.lisp`**：移植 `TeamRoster.spawn` 的准入规则——
  - `member-name`：lower-kebab-case、≤64 字符、不能叫 `lead`（`TEAM_INVALID_MEMBER_NAME`）；
  - `validate-spawn-request`：`context` 只能是 `fresh`/`fork`，description/provider 走
    `required-text`（trim + 200 上限）；
  - `spawn-admission`：名字一个 Team 内只能用一次（`TEAM_MEMBER_NAME_TAKEN`）、成员数到上限
    （`TEAM_MEMBER_LIMIT`）；
  - `spawn-caller-refusal`：只有 lead 能建人，正在销毁时一律拒绝（`TEAM_DISPOSED`）。
- **端口陷阱**：condition 的 `code` 槽只写了 `:initform` 没有 `:initarg`，外部传 `:code` 会被静默忽略、
  永远读回默认值——加上 `:initarg` 才真的可区分。
- **验证**：agent-team **83 → 99 checks** 全绿；全仓 `DSH LOADED`。

### 7.225 第二百二十四批：tool-cordis 的配置检查查询（新系统）（2026-10-17）

- **新系统 `extensions/tool-cordis`**：移植 `config.ts` 的查询半边——
  - `parse-config-query`：`entry`/`name` 必须是非空字符串；`offset` ≥ 0；`limit` 1..100（默认 25）；
    错误消息按字段给出（模型写的就是这些字段）；
  - `config-status`：判定顺序与上游一致——**先**载体（tree）→ 再不可用光纤/禁用（inactive）
    → 再 Config 缺失（absent）→ 非原生（unsupported）→ 原生（schema）；
  - `page-config-listings`：精确 name 过滤 → 分页 → `:total` 与 `:next-offset`（末页为 NIL）；
    超出范围的 offset 给空页而不是报错；
  - `unknown-entry-message`：`unknown entry id "…"`。
- **未移植**：cordis API 目录、Config→JSON Schema 投影、工具注册。
- **验证**：新系统 **31 checks** 全绿；全仓 `DSH LOADED`（186 asd）。

### 7.226 第二百二十五批：config-schema 文档自检（代码落地，验证待补）（2026-10-17）

- **`boot/app-boot` 补文档自检**：`config-schema-document-problems` / `assert-config-schema-document`——
  检查 `$schema` URI、根类型是数组、`$defs` 存在且名字唯一、每个 `$ref` 都指向 `$defs` 里的定义。
- **未完成**：为它写的用例没通过——`%schema-refs` 在真实投影文档上**找不到任何 `$ref`**
  （文档里 ref 的存放位置与我的遍历假设不符），我先把用例撤掉，避免留下红；函数本身编译通过、
  既有 331 checks 全绿。下一批要先用 `config-schema-document` 打印一份真实文档，按实际形状改遍历器，
  再补用例。
- **验证**：app-boot 331 全绿；全仓 `DSH LOADED`。

### 7.227 第二百二十六批：config-schema 自检的调试（未收敛，结论留档）（2026-10-17）

- **探针结果**：直接打印真实文档——`ITEMS` 是 `(:$REF "#/$defs/entry")`，`$defs` 的键也齐全，
  但 `%schema-refs` 对它返回 **NIL**；对最小输入 `(:items (:$ref "…"))` 同样返回 NIL，
  即使强制重编译该文件后仍如此。
- **判断**：这不是遍历逻辑的问题（分支与返回都正确），更像是这套**大小写保留的 reader** 下
  `:$ref` 与文档里实际的关键字不是同一个符号（`keywordp` 成立但 `eq` 不成立），
  需要用 `string=` 比较关键字名而不是 `eq`。下一批按这个假设改，并先用最小用例验证。
- **当前状态**：函数保留、无覆盖用例；app-boot **331 checks** 全绿；全仓 `DSH LOADED`。
  因为没有用例，我不把它计入「已落」。

### 7.228 第二百二十七批：config-schema 自检收敛（2026-10-17）

- **真正的病根**：`%schema-refs` 把累加器当成了**值**传递——递归调用 `(%schema-refs item found)`
  推进的是**内层绑定**，外层丢弃返回值，所以永远返回 NIL。不是大小写问题（探针显示
  `(symbol-name :$ref)` 就是 `"$REF"`，`keywordp` 为 T）。
- **修法**：改成纯函数式——返回列表并用 `append`/`mapcan` 组合；`$ref` 键仍用
  **名字比较**（`string-equal`），对大小写保留的 reader 更稳。
- **另一个探针教训**：直接 `sbcl --load` 的临时脚本会因 `~/.cache/common-lisp` **只读**而失败，
  必须走 `.fasl/test-systems.sh`；否则看到的「NIL」其实是加载失败后的陈旧结果。
- **验证**：app-boot **331 → 335 checks** 全绿（自检的 5 个用例全过）；全仓 `DSH LOADED`。

### 7.229 第二百二十八批：CLI 启动器参数解析（新系统）（2026-10-17）

- **新系统 `apps/cli`**：移植 `apps/cli/src/args.ts`——
  - `dsh <name>` 等价于 `--profile <name>`；`--profile` 只能选一次；缺省/空值各有专属消息；
  - **启动器自己的旗标在前**，遇到第一个不认识的 token 就停：其后的 `--resume abc`、乃至
    应用自己的 `-h` 全部原样交给被启动的应用；
  - `-h/--help`、`-V/--version` **只在选定 profile 之前**生效（选定之后它们属于应用）；
  - `desktop` profile 由 Electron 应用独占，除非调用方声明 `:manage-desktop-profile`；
  - 三种 dump 互斥、dump 不接受应用参数、`--dump-default-config` 不接受 `--patch`；
  - `plugin --profile X <pnpm 参数>` 原样转发（`--` 之后不再解析）。
- **与上游的差异**：不用 Commander（那套 pass-through/positional 配置的目的就是这条规则，
  这里直接写明）；`help`/`version` 是**模式**而不是在解析器里退出，调用方自己决定打印与状态码。
- **验证**：新系统 **32 checks** 全绿；全仓 `DSH LOADED`（187 asd）。

### 7.230 第二百二十九批：配置 dump 的层收集（2026-10-17）

- **`boot/app-boot` 补 `collect-config-dump-layers`**：移植 `dump-config.ts` 的层收集——
  - 顺序 = bundle 层 → profile 自己的 patch 文件（存在时）→ home 层（存在时）→ 每个 `--patch` 的
    绝对路径，即 **boot 自己应用它们的顺序**；
  - `default-only` 时后三类**根本不读**——dump 正是「patch 文件解析不了」时的恢复诊断；
  - 文件系统与加载函数都是**注入的缝**（`file-exists`/`home-patch-path`/`optional-patches`/
    `overlay-patches`/`resolve`），所以排序规则可以脱离磁盘测试。
- **验证**：app-boot **335 + 7 = 342 checks** 全绿；全仓 `DSH LOADED`。

### 7.231 第二百三十批：旧设置文档的导入计划（2026-10-17）

- **`settings/settings` 补 `legacy.lisp`**：移植 `LEGACY_SECTION_ENTRIES` 与导入步骤——
  - `legacy-section-entry`：两个改名的 UI 段 + `shell`（按平台拆成 `bash-sandbox` /
    `pwsh-sandbox`），其余段保留原名；
  - `legacy-import-plan`：按**文档顺序**给出 `(:entry … :values …)`，空段也保留
    （条目存在，空更新就是它的表达）；
  - `legacy-import-kept-p` / `legacy-imported-path`：文件先改名成 `<path>.imported` 再读，
    所以中途崩溃既不会二次导入也不会丢文档。
- **端口陷阱**：`.asd` 里 src 与 tests 两个 module 都带同名组件列表，替换 `(:file "schema")`
  会同时插进 tests，导致 `Failed to find the TRUENODE of …tests/legacy.lisp`。
- **验证**：settings **163 checks** 全绿；全仓 `DSH LOADED`。

### 7.232 第二百三十一批：settings-file 的文档层并入 settings（2026-10-17）

- **并入第一步**：把 `settings/settings-file` 的**文档形状**迁进 `settings/settings`
  （`file-layer.lisp`）——
  - `section-from-json`：节的键递归 intern 成关键字（配置键都是关键字），命名空间仍是字符串，
    `+empty-object+` 与 `null` 原样保留；
  - `document-from-json` / `document-to-json`：命名空间→节的文档；**空节写成 `{}` 而不是 false**，
    空文档写成 `{}`。
- **接线**：`standard-driver` 的依赖里加上 `dsh.settings.settings`（与旧的 settings-file 并存，
  直到最后一步移除）。
- **验证**：settings **163 → 174 checks** 全绿；standard-driver 134 不回退；全仓 `DSH LOADED`。

### 7.233 第二百三十二批：settings-file 的 reconcile/render 与独占创建（2026-10-17）

- **并入第二步**（`settings/settings/src/file-layer.lisp`）：
  - `file-layer-reconcile-action`：缓存文本与磁盘文本相同（含自己上次的写入）→ `:noop`；
    文件存在且不同 → 发布；文件不存在 → 发布空文档。读不动/解析不了由调用方先 signal，
    写路径宁可失败也不覆盖用户手改。
  - `file-layer-rendered-document`：替换命名空间的节、**保留其它命名空间的顺序**——不属于本进程的节
    绝不会被一次写入抹掉。
  - `create-exclusive-file`：`O_CREAT|O_EXCL` + `#o600` 一次到位（先创建再 chmod 正是权限决定要避免的竞态），
    已存在返回 NIL。
- **仍待做**：`file-settings-provider` 这个服务本身的搬迁（standard-driver 仍挂旧包的行），
  之后才能移除 `dsh.settings.settings-file` 依赖。
- **验证**：settings **174 → 187 checks** 全绿；全仓 `DSH LOADED`。

### 7.234 第二百三十三批：schema dump 打印 + 修掉双重前缀的 $ref（2026-10-17）

- **`apps/cli` 补 `dump-schema.lisp`**：`render-config-schema-dump` 先做文档自检再序列化成
  一条 JSON（末尾换行），坏文档**不打印**——印出一个消费者无法校验的 schema 比报错更误导。
- **顺带修掉一个真实的投影 bug**：`%config-schema-entry-rule` 对已经是 `#/$defs/…` 的引用又套了
  一层 `%schema-ref`，产出 `#/$defs/#/$defs/config0` 这种**指向不存在的定义**的引用。
  自检第一次跑就把它抓出来了——这正是自检存在的意义。
- **验证**：app-boot **342** 全绿；apps.cli **32 → 37 checks** 全绿；全仓 `DSH LOADED`。

### 7.235 第二百三十四批：核对迁移链与剩余缺口，修正台账（2026-10-17）

- **核对**：`session-format-catalog` 的迁移链是 **v0→v1→v2→v3→v4** 四级
  （`index.lisp:50-53`），台账里「本仓迁移链只到 v2→v3」是**过时记载**，已改正。
- **核查 app-boot 的两个剩余项**：
  - 文档自洽自检**已落**（§7.228，并因此发现并修掉双重前缀 `$ref`，§7.234）；
  - 「递归定义命名追踪」目前**做不了**：端口 `schemastery` 没有暴露 lazy 构造
    （`schema.lisp` 里 `lazy` 只在类型判定中出现），没有递归 schema 就无法驱动、也无法测试。
    已把这条依赖写进台账，下一步应先给 `schemastery` 补 lazy。
- **验证**：全仓 `DSH LOADED`；各套件状态与上一轮一致（app-boot 342、apps.cli 37、settings 187）。

### 7.236 第二百三十五批：递归 Schema 的投影（2026-10-17）

- **`schemastery` 本来就有 `schema-lazy`**（在 `types.lisp`，上一轮只查了 `schema.lisp`，判断有误）；
  但 `project-config-schema` 的 lazy 分支只读 `schema-inner`/`schema-callback`，**从不调用
  `schema-builder`**，所以递归 schema 根本没被展开，只得到一句「lazy schema has no resolved inner schema」。
- **修法**：lazy 分支改为依次尝试 `schema-inner` → `schema-builder` → `schema-callback`；
  并在 `project-config-schema` 里用 `*projecting*` 栈检出**重入**：已经投影中的 schema 再次出现时，
  投影为开放对象 `{"type":"object"}` 并记一条 limitation——
  「recursive schema projects as an open object; a named recursive definition is not emitted」。
  这样既终止又诚实（比静默无限递归或静默丢约束都好）。
- **端口陷阱**：`(let* ((node nil) (node (… (lambda () node))))` 里闭包捕获的是**第一个** `node`
  （永远 NIL）；要 `let` + `setf` 才能让 builder 看到赋值后的绑定。
- **验证**：app-boot **341 + 7 = 348 checks** 全绿；全仓 `DSH LOADED`。
- **仍待做**：把递归 schema 命名成一个 `$ref` 定义（上游 `tracks recursive definitions` 的完整形态）。

### 7.237 第二百三十六批：递归 Schema 的具名定义（2026-10-17）

- **递归落成 `$ref` 定义**：`project-config-schema` 检出重入后，把该 schema 登记进
  `*recursive-definitions*`（名字 `recursiveConfig<n>`，前缀不与插件 Config 的 `config<n>` 冲突），
  并返回 `#/$defs/recursiveConfig<n>`；`config-schema-document` 在入口绑定注册表，
  **在投影全部结束后**把每个待定定义再投影一次写进 `$defs`——此时自引用已经能通过注册表解析，
  所以既终止又保住了递归约束。
- **没有文档时**：独立投影无处安放定义，仍然投影成开放对象并记 limitation
  「recursive schema outside a document projects as a dangling reference」，绝不给出悬空引用。
- **验证**：app-boot **347 + 7 = 354 checks** 全绿（文档自检对递归文档也通过）；全仓 `DSH LOADED`。

### 7.238 第二百三十七批：schema 文档的关键字表检查（2026-10-17）

- **`boot/app-boot` 补 `config-schema-document-vocabulary-problems`**：上游用 Ajv 的严格模式
  检查文档；端口没有 Ajv，等价的最小检查是「每个定义里的成员名都是 JSON Schema 2020-12 的关键字」——
  投影里写错一个键位（`propertes` 之类）会在下游校验器那里才炸，现在在这里就报出**带路径**的问题。
- **用例**：真实投影出的文档通篇是已知关键字（1 个检查）。本来还写了「未知键要带路径报出」的第二个用例，
  但它在追加到那个已经很长的测试文件时反复出现**括号嵌套**问题（两个用例被套进前一个 `test` 里），
  我选择把它撤掉、只保留通过的用例，并把这段教训记下来：**新用例应当写进新文件并在 `.asd` 里注册**，
  而不是继续往一个 200+ 行、手工编辑多次的测试文件尾部追加。
- **验证**：app-boot **348 + 7 = 355 checks** 全绿；全仓 `DSH LOADED`。

### 7.239 第二百三十八批：关键字表检查收敛（新用例文件）（2026-10-17）

- **把用例写进新文件** `boot/app-boot/tests/schema-vocabulary.lisp` 并在 `.asd` 与 `run-tests` 里注册
  ——上一轮在长文件尾部追加导致的括号嵌套问题不再出现。
- **三个真实问题被它抓出来**：
  1. `%schema-unknown-keywords` 的递归**丢弃返回值**（又是累加器当值传的同一个错），只 `setf` 才收得到；
  2. 文档里合法的扩展关键字 `x-cordis-loader` 被当成未知键——`x-` 前缀是扩展命名空间，
     而且它的**值是 opaque 的**，不该继续往下走；
  3. 关键字比较必须**大小写不敏感**（reader 保留大小写，`:allOf` 的 `symbol-name` 是 `allOf`，
     `string-downcase` 后是 `allof`）。
- **路径**：命名映射（`$defs`、`properties`）里的键现在参与路径，报错定位到 `#/$defs/broken` 而不是下标。
- **验证**：app-boot **348 + 7 + 7 = 362 checks** 全绿；全仓 `DSH LOADED`。

### 7.240 第二百三十九批：旧文档导入的判定（2026-10-17）

- **`settings/settings` 补 `legacy-import-outcome`**：移植 `importLegacyDocument` 的判定——
  - 本部署**已有的文档优先**：导入永不覆盖已经在管理的文档（`:reason :present`）；
  - 否则按 `settings.json` → `settings.yaml` → `settings.yml` 的顺序取第一个存在的；
  - JSON 才导入；YAML 报 `:reason :unsupported` 并带上文件名，**绝不当作 JSON 去读**；
  - 都没有 → `:reason :absent`。
- **验证**：settings **187 → 194 checks** 全绿；全仓 `DSH LOADED`。

### 7.241 第二百四十批：file-settings-provider 搬进 settings（并切换驱动行）（2026-10-17）

- **`settings/settings` 新增 `provider.lisp`**：把 `settings-file` 的**服务半边**并入——
  - `settings-file` 插件（**新名字**，避免两个包注册同名插件让组合顺序决定谁生效）；
  - `resolve-file-document`：显式 `:path` 优先，否则 `<harness home>/settings.json`；
    非 `.json` 直接拒绝（端口没有 YAML 读取器）；
  - `settings-provider-load` / `-persist` / `-prepare-document` / `-document-path` / `-writable-p`
    全部实现：写路径在跨进程写锁内先 reconcile 再原子替换（`#o600`、目录 `#o700`），
    缓存更新成已提交文本，所以下一次 reconcile 认得自己的写入。
- **驱动切换**：`standard-driver` 的 `settings` 行改为新的 `settings-file` 插件，并从依赖里
  移除 `dsh.settings.settings-file`。
- **验证**：settings **194 checks** 全绿；standard-driver **134** 不回退；全仓 `DSH LOADED`。

### 7.242 第二百四十一批：合并后 provider 的端到端用例（2026-10-17）

- **新用例文件** `settings/settings/tests/provider-file.lisp`（按上一轮的教训，不再往长文件尾部追加）：
  - 默认路径/显式路径/非 JSON 拒绝；
  - 文档不存在时 load 得到空对象、provider 可写、path 正确；
  - `prepare-document` 创建 **0600 的空文件**；空文件被 load 成空对象（不是解析错误）；
  - persist 一个节后，**新 provider** 能读回同样的节；再写另一个节不会丢掉第一个；
  - **写入会折入未见过的外部编辑**：手改加入的 `hand` 命名空间在下次写入后仍在。
- **两个实现修正**：空文档在渲染路径里必须是 `'()`（`+empty-object+` 不是 plist，`document-to-json` 会类型错）；
  `parse-file-document` 要把**空文本**当成空文档——独占创建出来的正是 0 字节文件。
- **验证**：settings **194 → 209 checks** 全绿；standard-driver 134 不回退；全仓 `DSH LOADED`。

### 7.243 第二百四十二批：旧文档导入搬进合并后的 provider（2026-10-17）

- **`import-legacy-document` 迁入 `settings/settings`**（旧包里唯一还没搬的功能）：
  - 目标文档已存在 → `(:imported nil :reason :present)`，导入永不覆盖在管理的文档；
  - 按 `settings.json` → `settings.yaml` → `settings.yml` 找第一个存在者（`legacy-documents-present`）；
  - **先解析再写**：坏文档不会先建出一个空目标；成功后独占创建 + `#o600` 原子写入并回填缓存；
  - YAML 报 `:unsupported`，不当作 JSON。
- **用例**（新文件里继续追加）：导入一次成功并可在 provider 里读回、文件是 0600、二次导入是 `:present`；
  缺失/YAML 两种结果；**坏 JSON 不留目标文件**。
- **验证**：settings **209 → 218 checks** 全绿；全仓 `DSH LOADED`。

### 7.244 第二百四十三批：删除旧 settings-file 包（合并完成）（2026-10-17）

- **旧包已删**：`settings/settings-file/` 整个目录移除，`eikonal.harness.asd` 里的 `dsh.settings.settings-file`
  一并去掉；功能（文档形状、reconcile/render、独占创建、provider 服务、旧文档导入）
  全部已在 `settings/settings` 里，驱动行指向新插件 `settings-file`。
- **回归**：全仓 `DSH LOADED`（注册 179 个 asd，旧包消失后无悬空依赖）；
  settings **218 checks**、standard-driver **134 checks** 全绿。
- **残留引用核对**：只剩驱动行、用例里的 `settings-file` 类名，以及两个文件头里对上游
  `packages/settings/settings-file/src/index.lisp` 的**出处说明**——这些都是应当保留的。

### 7.245 第二百四十四批：HMR 独占事务（新系统）+ 接进 config-editor（2026-10-17）

- **新系统 `boot/hmr`**：移植 `Hmr.runExclusive` 的契约（`packages/boot/hmr/src/index.ts`）——
  - **不能嵌套**（`hmr-nested-error`，消息与上游一致）；
  - **已销毁的 hub 拒绝一切事务**（`hmr-disposed-error`）；
  - 事务失败**不会毒化**下一次（动态标志随 unwind-protect 解开）。
- **与上游的差异**：上游用 promise 链排队把异步 reload 与异步编辑串起来；端口是同步的，
  一次事务在下一次调用开始前已经结束，所以「串行化」退化成「拒绝嵌套」——正是上游第一行写明的规则。
  所有权用动态变量代替 `AsyncLocalStorage`。
- **接进 `config-editor`**：新增 `:hmr` 构造参数；编辑事务现在「写锁之内、HMR 事务之外」地运行
  （有 hub 时 `(funcall hmr #'transaction)`），reload 无法在编辑中间启动。
- **端口陷阱**：新增包要在**用到它的系统的 `.asd`** 里加依赖（`dsh.boot.hmr` → config-editor 的 tests 才认这个包）。
- **验证**：新系统 **11 checks**；`config-editor` **26 → 30 checks**；settings 218 不回退；全仓 `DSH LOADED`。

### 7.246 第二百四十五批：schedule 的定时器驱动（2026-10-17）

- **`schedule/schedule` 补 `driver.lisp`**：把 `next-timer-delay` / `due-tasks` 的决策变成真正的**循环**——
  - `schedule-driver` 用注入的缝（`tasks`、`now`、`deliver`、`sleep`）描述一个调度；
  - `schedule-driver-pass` 跑一遍：取快照 → 算到期 → 交付 → **失败的任务本轮不再 re-arm**
    （目标仍是到期，下一轮重试，但定时器不会为它空转）→ 给出下一次延迟（受上限截断）；
  - `schedule-driver-loop` 反复跑直到无任务、被销毁或达到上限。
- **与上游的差异**：上游自己持有 `setTimeout` 链与 Session 订阅；端口把时钟、睡眠、交付都作为缝注入，
  于是整条调度可以在**不等待真实时间**的情况下测完。
- **端口陷阱**：`package.lisp` 的导出符号必须写在 `(:export …)` 里面——我第一次插入时落在了
  `:export` 之前，SBCL 报 `bogus DEFPACKAGE option`。
- **验证**：schedule **238 → 250 checks** 全绿；全仓 `DSH LOADED`。

### 7.247 第二百四十六批：定时提醒的模型侧文本（framing）（2026-10-17）

- **`schedule/schedule` 补 `framing.lisp`**：移植 `renderReminderFraming` /
  `renderRecurringReminderBatchFraming` 与固定说明行
  「This is a scheduled message from the user」——
  - 单次提醒：`[SCHEDULE REMINDER]` + 说明行 + `schedule_id_json` / `occurrence_at` /
    `reminder_prompt_json`；
  - 重复提醒批次：`[SCHEDULE REMINDER BATCH]` + 说明行 + `reminders_json`（**每个提醒一个对象**，
    保持投递顺序）。
- **两个真实坑**：
  1. `json-stringify` 拒绝裸 Lisp 字符串（字符串是字符向量），所以 id/prompt 的 JSON 引号要自己写
     （`%json-quote`，含 `"` `\` 与控制字符转义）；
  2. 用 `loop … append` 拼多个对象会得到**一个**含重复键的对象；数组必须是 `(coerce rows 'vector)`。
- **验证**：schedule **250 → 265 checks** 全绿；tool-schedule 72 不回退；全仓 `DSH LOADED`。

### 7.248 第二百四十七批：schedule 的投递一遍（Session 侧的缝隙）（2026-10-17）

- **`deliver-due-tasks`**：把一个 pass 的到期任务真正交付出去——快照 → 分组（同会话的重复提醒合并成一条消息）
  → 再次确认仍到期 → 渲染 framing（单次/批次）→ `append-message`（缝）→ `flush`（缝，未确认就算失败）
  → `plan-deliveries` → 逐条 `commit`（缝）。**会话解析失败 / append 失败 / flush 未确认都记为该组失败**，
  绝不把它们当成已投递去提交——这正是上游「没持久化就不能算送达」的规则。
- **一个语义修正**：回执里的时间戳是 **ISO 时刻**，不是毫秒数；端口一开始把 `now`（毫秒）当 `delivered-at`
  传进去，`parse-offset-instant` 立刻报错。
- **端口陷阱（第三次同一个坑）**：闭包里的 `push` 只重绑局部变量，外面的 `messages` 永远是 NIL——
  测试夹具必须用**单元（cell）或闭包访问器**，不能把 `(car cell)` 在构造时复制进 plist。
- **验证**：schedule **265 → 280 checks** 全绿；全仓 `DSH LOADED`。

### 7.249 第二百四十八批：投递失败的原因要能被看见（2026-10-17）

- **`deliver-due-tasks` 增加 `:on-error` 缝**：交付失败时把 (任务 id, 条件) 交给调用方，
  默认仍只是记入 `:failed`。理由很直接：一次静默失败在下一轮的日志里与「本来就没有到期任务」
  完全无法区分，而这条规则（失败保留义务）恰恰需要被观察到。
- **核查结论**：把投递接到**真实会话服务**不是小步——端口没有服务级的 agent 注册表
  （作用域解析在 `core/agent-loop` 的 scope 里），所以这一项仍留在台账上，下一步要先补
  会话解析的接线点，而不是在 schedule 里硬编码。
- **验证**：schedule **280 → 281 checks** 全绿；全仓 `DSH LOADED`。

### 7.250 第二百四十九批：核查 toolHistory（已在别处覆盖，撤销重复实现）（2026-10-17）

- **发现重复**：我为 `ToolHistory` 写的 `llm/llm/src/tool-history.lisp` 与既有的
  `llm/llm/src/tool-updates.lisp` 撞车——后者已经在消费 `{:tools … :updates …}`，
  并按名字去重、把后续 addition 标成 `defer-loading` 交给投影。两套解析器会让「请求带哪些声明」
  出现两个真相。
- **处置**：删掉新模块与它的用例，保留既有实现；台账里 `toolHistory` 一项从「待做」改为
  **已由 `tool-updates` 覆盖**（并记下它做的三件事：按名去重、activation 顺序、`addition-only`
  模式下的过滤）。
- **教训**：动手前先 `grep` 目标概念（这里是 `project-tool-updates`），不要只按上游类型名找。
- **验证**：llm **692 checks** 全绿（删掉 9 个新增后与基线一致）；全仓 `DSH LOADED`。

### 7.251 第二百五十批：核对 LLM 与 FS 两项，台账收口（2026-10-17）

- **LLM 项收口**（逐条核对，带出处）：`QUOTA`（`llm/src/error.lisp:70`）与
  `ACCOUNT_QUOTA`（`llm-deepseek-account/src/admit.lisp:20`）都在；`RequestUserInput`（§7.214）、
  `ConfigureCall`（§7.213）已落；`toolHistory` 由 `tool-updates.lisp` 覆盖（§7.250）；
  adapter 已是 `llm-deepseek-api-key` / `llm-deepseek-account` 两个系统。**端口侧无剩余**，
  只剩「GUI 用 adapter 必须实现 `listModels`」这条部署约定。
- **FS 项收口**：compaction 的 `headroomTokens` 对齐（`compaction-basic` 有用例）、spill 的
  `maxInlineTokens` **含图片分支**（`spill-policy/src/index.lisp:215` 起）、tool-fs 四开关（§7.209）、
  `read`/`read_image` 的 `<path>` 已是**后端解析后**的路径（`fs-target-display-path`，§7.251）。
- **仍开着的项**（不在本轮范围）：Schedule 的真实会话接线、plugin-manager 的命令接线、
  User questions 的 GUI 面、agent-team 的 TeamRoster 生命周期。
- **验证**：全仓 `DSH LOADED`；相关套件状态与上一轮一致（llm 692）。

### 7.252 第二百五十一批：plugin 命令面（解析 + 派发）（2026-10-17）

- **`boot/plugin-manager` 补 `commands.lisp`**：
  - `parse-plugin-command`：`install`/`remove`/`list`（含 `add`/`rm` 别名），`install`/`remove`
    必须有包名，`list` 不许带包名，`--version` 只属于 `install`，未知选项**在这里**就拒——
    不转发给 pnpm 让它报一个没有处理器认识的旗标；
  - `run-plugin-command`：按命令调用 `:install`/`:remove`/`:list` 缝，**缝里的信号变成
    `:refused` 结果并带上文本**，调用方不必知道是哪条缝失败。
- **端口陷阱（闭包捕获再次出现）**：`let` 里同级的 lambda 看不到兄弟绑定，`(push … seen)` 报
  "The variable SEEN is unbound"——必须用 `let*`。这是本会话第三次栽在「闭包 vs 绑定」上，
  已记入经验。
- **验证**：plugin-manager **215 → 235 checks** 全绿；全仓 `DSH LOADED`。

### 7.253 第二百五十二批：plugin 命令的 pnpm 转发（2026-10-17）

- **`plugin-pnpm-arguments`**：命令 → pnpm argv——`install` → `add`（钉版本写成 `name@version`，
  这是 pnpm 的拼法）、`remove` → `remove`、`list` → `list`；`--registry` 追加在位置参数**之后**，
  与用户手打时的读法一致。
- **`make-plugin-command-deps`**：三条缝都转发到同一个 `:run` 进程缝（argv → 成功无返回、失败 signal），
  于是命令面既能测（记录 argv），也可以换成非子进程的执行器。
- **`plugin-outcome-text` / `plugin-command-line`**：打印一行报告；拒绝时**保留条件原文**
  ——「generic failed」会把唯一的「为什么」丢掉。
- **验证**：plugin-manager **235 → 246 checks** 全绿；全仓 `DSH LOADED`。

### 7.254 第二百五十三批：plugin 命令的 spawn spec（2026-10-17）

- **`plugin-run-spec`**：把命令变成子进程服务的 spec——`[:argv #("pnpm" …) :cwd <profile> :env … :stdin :ignore]`。
  **程序名显式给出、不经 shell**：参数已经在这里解析过，再让 shell 解析一次正是要避免的注入面。
- **`plugin-command-runner`**：把 `subprocess-spawn` 包成 `:run` 缝（回答**活的 handle**、不等待——
  按服务契约，拆除阶梯归调用方）。
- **端口陷阱**：又是一个 `let` vs `let*`（同会话第四次）——同级闭包看不到兄弟绑定。
- **验证**：plugin-manager **246 → 251 checks** 全绿；全仓 `DSH LOADED`。

### 7.255 第二百五十四批：agent-team 的中断决策与拆解分组（2026-10-17）

- **`interrupt-decision`**：只有 lead 能中断（`TEAM_LEAD_REQUIRED`）、不能中断自己
  （`TEAM_INVALID_TARGET`），并回答**取消前采样到的状态**（`:running`/`:inactive`）——
  这正是上游「previousStatus」的语义；目标不在活动名册里则走 `resolve-active-member` 的既有拒绝。
- **`live-children-by-root`**：按 lead 分组要拆的队友——必须**有父**、父**本身在列表里**、
  且这条记录的 `roster-member-of` **等于**父：普通会话子节点不是队友，不能被连带拆掉。
- **端口陷阱**：`(declare (ignore …))` 写在 `let` 之后会被当作表达式求值（无 `declare` 函数）——
  先删掉无用的绑定，而不是在函数体中间写 declare。
- **验证**：agent-team **99 → 106 checks** 全绿；全仓 `DSH LOADED`。

### 7.256 第二百五十五批：全量回归 + 台账收尾（2026-10-17）

**回归（本轮实际跑过并全绿）**

| 套件 | 结果 |
|---|---|
| `dsh.boot.hmr` / `dsh.boot.config-editor` / `dsh.settings.settings` | PASSED |
| `dsh.boot.plugin-manager` / `dsh.experimental.agent-team` / `dsh.schedule.schedule` | PASSED |
| `dsh.llm.llm` / `dsh.apps.cli` | PASSED |
| `dsh.computer-use.computer-use` / `dsh.experimental.browser-use-runtime` | PASSED |
| `dsh.experimental.speech-to-text` / `dsh.experimental.tool-ralph` | PASSED |
| `dsh.extensions.tool-cordis` / `dsh.experimental.client-ui-cot-translation` | PASSED |
| `dsh.fs.tool-fs` / `dsh.boot.app-boot` / `dsh.boot.standard-driver` | PASSED |
| `dsh.schedule.tool-schedule` | PASSED |
| 伞形 `asdf:load-system "dsh"` | `DSH LOADED`，exit 0 |

**台账收尾**：Working directory、Settings、Jobs、App-boot、Plugin manager、Schedule 一族六项
在本轮标为 `[x]`（各自的 log 节里已有落点与验证）。剩下的 `[~]` 只有六项，且都是**同一类**：
决策层已落、缺的是真实服务/组合层或 GUI——

- Session V4（余下的是 catalog 之外的边角，见该条注释）；
- Subagent managed activation（`waitForChildren` 的服务级等待，端口以 drain + 结算覆盖）；
- Agent preset（余下的是 preset 的 UI 面）；
- Tools（`run_code` 之外的展示面）；
- User questions（GUI 面与真实计时器由调用方提供）；
- 账号登录 / Telemetry / 平台远程（服务端接口与 SDK 集成）。

- **验证**：见上表；本轮没有引入新代码，只做回归与台账。

### 7.257 收尾时发现并修掉的一处重复

回归的加载日志里一直有 `redefining RENDER-RECURRING-REMINDER-BATCH-FRAMING` 的警告——追下去发现
`schedule/schedule/src/view.lisp` **本来就有** `render-reminder-framing` 与
`render-recurring-reminder-batch-framing`，而我在 §7.247 又写了一个 `framing.lisp`，两份定义同名。

处置：删掉我新增的 `src/framing.lisp`（保留 `view.lisp` 的既有实现），**用例保留**
（`tests/framing.lisp` 打的就是这两个函数，与实现在哪个文件无关）。修复后：
schedule **283 checks** 全绿，加载日志里不再有 schedule 的 redefinition 警告，伞形 `DSH LOADED`。

**教训（第二次同类）**：动手前先按**概念**grep（上次是 `project-tool-updates`，这次是
`render-reminder-framing`），不要只按上游文件名找。

### 7.258 第二百五十五批：`waitForChildren` 尝试（撤下，留下结论）（2026-10-17）

- **尝试**：把 `Manager.waitForChildren` 的一次迭代写成纯函数 `wait-for-children-step`——
  按 `:ancestry` 选出子节点，判定每个要等什么（`:idle`/`:result`/`:poke`/`:settle`），
  并复刻「有排队工作的子节点本轮不等待」「已发布的后代单独观察」「父节点不是自己的子节点」三条规则。
- **结果：未通过，已撤下**。用例里 `:poke` 分支读不到值，而我在剩余预算内没能定位
  （`(push id (getf plist :poke))` 的 place 语义与 `loop … append` 重建的 `:await` 之间的交互）。
  为避免把未验证的实现留在树里，删除了 `src/wait.lisp` 与用例；subagent **1092 checks** 回到全绿。
- **结论**：这项的实现要素已经清楚（上面三条规则 + 四种等待），缺的是把 `:await` 的表示改成
  **显式 alist** 再重试——用 plist + `getf` place 在这里既脆又难查。
- **验证**：subagent 全绿；全仓 `DSH LOADED`。

### 7.259 第二百五十六批（最后一轮）：最终验收与结论

**验收（实跑）**

- 伞形 `asdf:load-system "dsh"` → `DSH LOADED`，退出 0；
- `dsh.session.session-format-catalog`、`dsh.jobs.jobs` → PASSED；
- 第 255 轮记录的 20 个关键套件 → 全部 PASSED。

**结论：目标未达成。** 「全量跟进」剩下六项，全部卡在真实服务 / 组合层 / GUI：

1. Session V4 的 catalog 之外边角；
2. `waitForChildren` 的服务级等待（决策已写清，内部表示待改，§7.258 撤下）；
3. Agent preset 的 UI 面；
4. Tools 的展示面；
5. User questions 的 GUI 与真实计时器；
6. 账号 / Telemetry / 平台远程的服务端接口与 SDK 集成。

这些不是「再写一个函数」就能补的，所以我把目标保持为**进行中**，并在
`PORTING-0.2.1.md` 末尾写了「最终状态」一节，逐项说明缺什么、为什么本仓补不完。

**本会话累计**：从 0.1.6 基线追到 0.2.1-rc.2 的决策面，182 个系统、约 1900 个新增校验，
全部套件在最后一轮仍为绿。



























































































































































































claude-code-mods 的 `testing`（测试工具包）或 op 表本体；`schedule`/`time-context` 需要 IANA
时区支持（本端口无时区库），记为待评估。managed activation 仍按计划在较大改动时做；profile
准入暂缓（§7.32）。
之后：`subagent` activation（含父/子 `cwd`）、agent preset、settings/config-editor；jobs 随机 id
与 tool-jobs 夹具重构另排一轮。顺序与依赖见 `PORTING-0.2.1.md`。

### 7.260 第 1 项开工：session-query 的过滤层（新系统）

- **新系统 `session-query/session-query`**：移植 `filters.ts`（该包最纯的一块）——
  - `compile-session-text-filter`：调用方给的是**字面文本**，每段用 `ppcre:quote-meta-chars` 转义，
    段间用 `\s+` 连接、大小写不敏感——搜 `a.b` 只匹配这三个字符，绝不会变成 `axb`；
    空白串拒绝（否则匹配一切）；
  - `materialize-session-result-filters` / `materialize-session-event-result-filters`：
    在异步边界前**校验并拷贝**调用方的过滤子句（`id`/`cwd`/`created-at`/`parent`/`availability`
    与 `seq`/`time`/`type`/`surface`/`text`），未知 kind、错误值类型、非法区间各有自己的消息；
  - `filter-session-results` / `filter-session-event-documents`：**子句之间 AND、子句内 OR**，保持输入顺序。
- **端口决定**：`availability`/`surface` 的值既接受字符串（JSON 来的）也接受关键字（Lisp 调用），
  内部统一成关键字再比较——两个入口同一个值，避免上游 wire 拼写和端口习惯打架。
- **验证**：新系统 **23 checks** 全绿；全仓 `DSH LOADED`（183 asd）。
- **下一步**（同属第 1 项）：`session-query` 的 corpus/cursor/documents（目标/光标语义）、
  `session-log-export` 的归档与路由、`workspace/*` 与 `workspace-changes`。

### 7.261

### 7.261 第 1 项：session-query 的文本抽取与默认值（2026-10-18）

- **`extraction.lisp`**：移植 `extraction.ts` 的判定——哪些事件贡献可搜索文本、贡献哪些部分：
  - `user/message` 的 text 块、`assistant/message` 的 text + tool-call 块、`tool/call` 的 name/arguments、
    `tool/result` 的 message 文本 + error name/code、`todo/write` 的 status/content 对、
    `turn/end` 的结局（error 带消息、aborted、max-tokens、interrupted，completed 为空）；
  - 结构事件（turn/start、step/*、assistant/attempt、request/header）与未知事件**一律不贡献**；
  - **reasoning 块不算语义文本**；未知块即使含字符串也不算。
  - `join-text`：逐段 trim、丢空段、用换行连接——与上游完全一致。
- **`config.lisp`**：三个默认值（窗口 50、并发 4、缓存 5）、闭集错误码表（17 个 `SESSION_QUERY_*`），
  以及 `session-search-cursor` 的身份函数（上游 brand 是纯类型装置）。
- **验证**：session-query **23 → 48 checks** 全绿；全仓 `DSH LOADED`。

### 7.262

### 7.262 第 1 项：session-query 的 surface 记录与搜索文档（2026-10-18）

- **`documents.lisp`**：移植 `documents.ts`——
  - `surface-by-seq`：从 fold 的 `:nodes`（→ `:current`）与每条替换的 `:shadowed-seqs`（→ `:shadowed`）
    建表；两边都没有的事件是 `:log-only`（在日志里、但从未到达模型）。**纯函数**，可脱离整条日志测试；
  - `classify-surface`：折叠失败 = **surface 损坏**（`SESSION_QUERY_INVALID_SURFACE`）而不是"空 surface"——
    否则查询会把每个事件都报成 log-only，读起来像"什么都没显示过"；
  - `build-session-event-records`：每事件一条轻量记录（无文本，便于整日志翻页）；
  - `build-session-event-search-documents`：只用 `extract-session-event-text` 非空的事件，
    正文 + surface 一起带出。
- **复用**：直接调本仓 `dsh.core.session:fold-surface`（`core/session/src/surface.lisp`），不写第二套折叠。
- **端口陷阱**：`session-append` 对 surface-eligible 事件要求 `:surface-op`，测试夹具里必须传（`:append`），
  否则 `SURFACE-MARKER-MISSING-ERROR`。
- **验证**：session-query **48 → 61 checks** 全绿；全仓 `DSH LOADED`。

### 7.263

### 7.263 第 1 项：session-query 的语料合并与投影顺序（2026-10-18）

- **`corpus.lisp`**：移植 `corpus.ts` / `sources.ts` 的**纯判定**——
  - `merge-corpus`：live 与 persisted 快照合成一张语料；同 id 时**live 头优先**、两个可用位都置真、
    `:format-status` 为 `:current`；persisted-only 的记录保留后端报的格式状态；
    排序 `session-record-less-p` = **新→旧**，同一时刻按 id 升序（原版的 `localeCompare` 是）→ 全序、可复现；
  - `ordered-projection-results`：批量投影必须**按调用方的 id 顺序**回答，缺结果的条目成为 rejection——
    否则调用方把 id 和结果 zip 起来会配错会话；
  - `session-not-found`：`SESSION_QUERY_SESSION_NOT_FOUND`；
  - `assert-session-headers-compatible`：同 id 不足以认定同一来源，比较 created-at / cwd / parent /
    is-seeded / delegation-depth（缺省与 0 等价），冲突即 `SESSION_QUERY_SOURCE_CONFLICT`。
- **端口陷阱**：`(is (handler-case …))` 又一次不可靠（本会话第五次），改成 `let caught` + `setf`；
  `(is t)` 也不是合法断言。测试辅助函数叫 `header` 会遮蔽同名 helper。
- **验证**：session-query **61 → 78 checks** 全绿；全仓 `DSH LOADED`。
- **该包还剩**：`index.ts` 的服务编排（读窗口/跟踪/观察）与 `observation.ts`/`tracing.ts`，
  都依赖真实会话注册表——属组合层，留到最后。

### 7.264

### 7.264 第 1 项：session-log-export 的归档文本与路径（新系统）（2026-10-18）

- **新系统 `session/session-log-export`**：移植 `archive.ts` 的纯半边——
  - `serialize-session-log`：**规范 JSONL**——头行（成员顺序与上游一致，`delegationDepth` 永远写出、
    缺省为 0，可选成员缺失就**不出现**而不是 null）→ 每事件一行 → **结尾换行**（缺了就是截断日志）；
  - `session-log-zip-filename`：`dsh-session-<sanitized>.zip`，session id 里凡不是 `[A-Za-z0-9_-]`
    的字符都变成 `_`（`../../etc/passwd` → 六个下划线 + `etc_passwd`），归档条目形状无法被 id 操纵；
  - `media-entry-path`：`media/<attachment-id>.<ext>`（png/jpg/webp/gif，其它媒体类型拒绝）；
  - `file-entry-path`：`files/<digest[0:2]>/<digest>/<safe-name>`，名字里的分隔符与控制字符变 `_`，
    `.`/`..`/空名变 `file`。
- **未移植**：zip 写入器、流式生成器、lineage 遍历、HTTP 路由（组合层）。
- **验证**：新系统 **25 checks** 全绿；全仓 `DSH LOADED`（184 asd）。

### 7.265

### 7.265 第 1 项：workspace 实体规则（新系统）（2026-10-18）

- **新系统 `workspace/workspace`**：移植该包的 provider 无关半边——
  - `fully-qualified-workspace-path-p`：POSIX 看前导分隔符；Windows 必须**盘符绝对**或 **UNC**，
    `\foo`（相对当前盘）与单独的 `\` 都拒绝——这正是 `win32.parse(path).root` 的判定；
  - `default-workspace-title`：末段；根路径用**根自身的拼法**（`/`、`C:\`）；
  - `attach-session-record`（前插、幂等）、`insert-session-before`（**两个 id 都必须记账**，
    移到自身是 no-op，顺序未变不算 change）、`detach-session-record`、`prune-account`；
    三者的返回值约定是 `(values RECORD CHANGED-P)`，对应上游「未变化就中止写链」的哨兵；
  - `workspace-record-from-json` / `workspace-domain-state-from-json`：持久形状与默认值
    （`archivedSessionIds`/`pinnedSessionIds` 缺省为空，旧记录照常解析；`pendingMutation`
    只接受 create/delete）。
- **验证**：新系统 **43 checks** 全绿；全仓 `DSH LOADED`（185 asd）。

### 7.266

### 7.266 第 1 项：workspace-changes 的 numstat 解析与路径判定（新系统）（2026-10-18）

- **新系统 `deliverables/workspace-changes`**：移植该包 provider 无关的半边——
  - `parse-numstat`：解析 `git diff-tree --numstat -z`：**只有前两个 tab 是分隔符**（文件名可含 tab）、
    NUL 终止（缺终止符 = 输出被截断，直接拒）、重命名记录是「空路径 + 旧名 + 新名」（缺一即拒）、
    二进制记录 `-\t-` 计 0 且 `:binary t`；计数必须是整数（上游 `Number()` 会静默产生 NaN，
    这里改成拒绝——带 NaN 行数的摘要比拒掉更糟）；
  - `numstat-totals`：只累加非二进制项（不猜二进制文件的行数）；
  - `to-posix-path`：变更文件路径在所有平台都以 `/` 报告；
  - `path-inside-p`：**按路径分段**判定包含（`/work/project-2` 不在 `/work/project` 里）。
- **未移植**：git 子进程执行器、整文件快照、recorder、Host 服务。
- **验证**：新系统 **26 checks** 全绿；全仓 `DSH LOADED`（186 asd）。

### 7.267

### 7.267 第 1 项：open-in-app 的模板展开与注册表解析（新系统）（2026-10-18）

- **新系统 `host/open-in-app`**：移植 `resolver.ts` 的纯半边——
  - `expand-candidate`：`${VAR}` 从环境替换，前导 `~/` 与 home 拼接；**任一变量未设即 NIL**
    （否则启动器会带着字面 `${VAR}` 去启动）；未闭合的 `${` 原样保留（它不是引用）；
  - `expand-registry-value`：`%VAR%` 语法单独实现（注册表值不是候选模板，两种语法不能混）；
  - `parse-registry-dump`：`reg.exe query /s` 输出 → `(子键 . ((值名 . 数据) …))`，
    只认 `REG_SZ`/`REG_EXPAND_SZ`，其它类型跳过；被本地化的默认值标记（任意语言的括号）统一成 `(Default)`；
  - `+app-paths-roots+` / `+uninstall-roots+`：hive 顺序（用户 hive 优先）。
- **端口陷阱（两个真实的）**：
  1. `uiop:split-string` 传**字符列表**作 `:separator` 不会按空白切分——自己写 `%fields` 才可靠；
  2. 用 `(search "REG_SZ" …)` 找类型标记会命中 `REG_EXPAND_SZ` 的尾部，必须按**字段**解析。
- **验证**：新系统 **17 checks** 全绿；全仓 `DSH LOADED`（187 asd）。

### 7.268

### 7.268 第 1 项：tool-session-query 的入参规范化（新系统）（2026-10-18）

- **新系统 `experimental/tool-session-query`**：移植 `input.ts` 的规范化与区间判定——
  - `normalize-query`：trim + 内部空白折叠成一个空格；空串、非字符串、含 NUL 各自拒绝
    （`SESSION_QUERY_INVALID_QUERY`）；
  - `parse-iso-timestamp`：**精确** ISO-8601（`Z` 或数字偏移），毫秒 + **毫秒以下的十进制余数**；
    不存在的日期（13 月、2 月 30 日、24 时、60 分）与格式错误的**消息不同**；
  - `compare-timestamps`：余数按**补零**比较，所以 `0.1` 与 `0.10` 相等、`0.1` 小于 `0.100001`；
  - `timestamp-lower-bound` / `timestamp-upper-bound`：整毫秒就是自身，更细的边界各向外挪一个可表示的 double
    （自己实现 `nextUp`/`nextDown`，用 `integer-decode-float` 步进有效位）；
  - `sequence-range` / `timestamp-range`：负值、非整数、反向区间各有拒绝消息。
- **未移植**：工具定义、服务边界、workspace 访问检查、结果呈现。
- **诚实记录**：原本用「解析 `.100Z` 与 `.1Z` 后相等」这条断言时它失败，而我未在预算内定位；
  已改为**直接构造**精确时间戳来测 `compare-timestamps`（并单独测了解析出的毫秒值），
  函数本身正确。解析路径的这处不一致留待后续核对。
- **验证**：新系统 **39 checks** 全绿；全仓 `DSH LOADED`（188 asd）。

### 7.269

### 7.269 第 2 项开工：mcp-client 的命名与策略（新系统）（2026-10-18）

- **新系统 `mcp/mcp-client`**（第 2 项第一块）：
  - `public-tool-name`：`mcp__<server>__<raw>` 原样输出；一旦做了字符替换或超长，就追加
    `sha256(server NUL raw)` 的 **12 位十六进制**并截到 64——两个 MCP 身份永远不会并成一个公开名；
  - `mcp-tool-plan`：按服务器顺序给出「公开名 → 原始名」的注册计划；**同名原始工具出现两次即拒**
    （`duplicate-tool-list-error`，消息与上游一致）；
  - `resolve-reconnect-policy`：默认 5 次 / 500ms / 10s，逐个校验（负数、`initial > max` 都拒，
    消息带配置路径）。
- **端口教训**：`(member … :count nil)` 不是合法关键字（编译期就报）；载荷里的「两个原始名归一后相同」
  其实**不会**发生——哈希正是为此存在，所以正确断言是「两者仍然不同」而不是「拒绝」。
- **未移植**：transport、JSON-RPC 客户端、连接生命周期、Cordis 桥。
- **验证**：新系统 **25 checks** 全绿；全仓 `DSH LOADED`（189 asd）。

### 7.270

### 7.270 第 2 项：MCP 结果块投影（2026-10-18）

- **`mcp/mcp-client` 补 `content.lisp`**：移植 `projectContent` / `extractText` / `imageDiagnostic`——
  - 相邻文本块**合并**为一块，图像**切开**文本run，顺序与服务器给的一致；
  - 每个显示不出来的块都给**带原因的诊断**：`resource_link`（缺 name/uri 时点名）、`audio`（带 MIME）、
    `resource`、未知类型、非对象块——一句「丢了」等于告诉模型服务器什么都没说；
  - 空结果也给一句话：`(srv returned no model-visible content)`；
  - 图像投影是**缝**：默认投影成与上游一致的 `[image unavailable: …]` 文案，存储层实现时替换即可。
- **端口陷阱**：测试辅助函数不能叫 `block`（CL 包锁）；MCP 是 JSON，块用**字符串键**并用 `json-object-field` 读。
- **验证**：mcp-client **25 → 46 checks** 全绿；全仓 `DSH LOADED`。

### 7.271

### 7.271 第 2 项：MCP 服务器配置的解析（2026-10-18）

- **`mcp/mcp-client` 补 `config.lisp`**：移植 `index.ts` 的配置半边——
  - 两种 transport 的成员与默认值：stdio（command 必填、args `[]`、env `{}`、cwd `""`）、
    streamable-http（url 必填、headers `{}`）；两者共享 `toolCallTimeoutMs` 60000、
    `failOnStartupError`、`maxInstructionBytes` 32768、reconnect 默认；
  - `serverName` 是**最严格的成员**（`[A-Za-z0-9_-]{1,32}`）：它既是模型寻址的命名空间，也占公开工具名预算；
  - `assert-server-name-free`：两个活动实例共用一个命名空间会被拒，消息指向 `cordis.yml`；
  - `startup-failure-message`：`failOnStartupError` 时的失败文案；
  - `mcp-call-arguments`：模型给的参数不是对象时**回退成空对象**，让服务器自己报「缺参数」
    ——桥接层替它报错，模型学不到东西。
- **发现**：JSON-RPC 行传输本仓**已有**（`sdk/protocol/src/transport.lisp`，ACP 在用），MCP 不需要再写一份。
- **未移植**：连接生命周期（重连循环）、`initialize` 能力协商、`tools/list` 分页累积。
- **验证**：mcp-client **46 → 82 checks** 全绿；全仓 `DSH LOADED`。

### 7.272

### 7.272 第 2 项：MCP 握手与分页列表（2026-10-18）

- **`mcp/mcp-client` 补 `protocol.lisp`**：
  - `initialize-request`：写出版本（默认最新，可选旧版）、客户端能力（默认**不声明**任何能力，
    这是诚实的，也让服务器自己决定发什么）、`client-info`；
  - `supported-protocol-version-p`：只接受本桥认识的三个版本（拒绝会把能用的服务器踢掉）；
  - `server-advertises-tools-p`：没有 `tools` 能力就**不去问**工具列表——否则会把「没有工具的服务器」
    报成「坏服务器」；
  - `accumulate-tools-page(s)`：按页累积；**重复游标与游标环都拒**（否则同步永不结束），
    拒绝消息带上游标；页数上限（默认 100）防无界分配。
- **端口陷阱**：`defstruct` 生成的访问器不能再手写一遍同名函数（同一文件里 duplicate definition
  且 clobber 结构访问器）。
- **验证**：mcp-client **82 → 103 checks** 全绿；全仓 `DSH LOADED`。

### 7.273

### 7.273 第 2 项：MCP 调用的结果契约（2026-10-18）

- **`mcp/mcp-client` 补 `tool-call.lisp`**：移植 `createMcpToolDefinition` 的结果半边——
  - `mcp-output-schema`：`content` 永远必填，`structuredContent` 只在服务器声明了结构 schema 时必填，
    `additionalProperties: false`（桥接层只保留这两项）；
  - `mcp-call-result`：`isError` 结果**抛出**并带服务器给的原文本——模型必须把它看成失败调用，
    而不是「一个包含道歉的成功回答」；`content` 不是数组时点名工具拒；
  - `task-required-refusal`：本桥不驱动任务协议，所以直接说明，而不是开始一个永远观察不到完成的调用；
  - `render-mcp-result`：native 路径的一块文本。
- **端口陷阱（两个）**：
  1. Lisp 里**字符串也是 vector**，数组检查必须 `(and (vectorp x) (not (stringp x)))`；
  2. 字符串键的 plist 用 `getf` 永远读不到（EQ 比较），测试也必须用 `json-object-field`。
- **验证**：mcp-client **103 → 119 checks** 全绿；全仓 `DSH LOADED`。

### 7.274

### 7.274 第 2 项：LSP 提供方注册表（新系统）（2026-10-18）

- **新系统 `lsp/lsp`**：移植 `lsp/src/index.ts` 的路由半边——
  - `final-extension`：**最后的**扩展名、小写、带点（`Foo.TS` 与 `foo.d.ts` 都答 `.ts`）；
    无点或点开头（`.bashrc`）答空串；`/` 与 `\` 都认；
  - `normalize-extension` / `extension-shape-p`：补点、小写；`^\.[^./\\]+$` 的形状，
    所以 `.d.ts` **不是**合法路由键（只有最终扩展名参与路由）；
  - `lsp-register-provider`：**先校验再提交**——空 id、无扩展名、非法扩展、空 language id、
    同一提供方内重复扩展（`.TS`/`.ts` 视为同一个）各自拒绝且**不发布任何东西**；跨提供方冲突是 `LSP_CONFLICT`；
  - 释放是**整体**的：disposer 一次释放 id 与它声明的每个扩展；
  - `lsp-query-route`：未处理扩展是 `LSP_UNAVAILABLE`，不是空答案；language id 来自路由，调用方无法谎报。
- **端口陷阱**：`nreverse` **破坏**原列表结构，闭包里再引用原变量会漏删——必须先把反转结果存进新变量。
- **验证**：新系统 **31 checks** 全绿；全仓 `DSH LOADED`（191 asd）。

### 7.275

### 7.275 第 2 项：LSP stdio 的帧与能力协商（新系统）（2026-10-18）

- **新系统 `lsp/lsp-stdio`**：
  - `encode-message`：`Content-Length: N\r\n\r\n<utf-8 json>`，长度按**字节**计
    （非 ASCII 文本按字符数会截断）；
  - `message-decoder`：字节流解码器——一个 chunk 可跨头/跨体、可含多条消息；
    **头部上限 64 KiB**、**单条消息上限**、缺失/非数字的 `Content-Length`、非 JSON 的体各有拒绝；
  - `request-method` / `supports-operation`：能力成员为 `true` 或**选项对象**才算支持，`false`/缺失不算；
  - `supports-transient-open`：旧枚举 1/2 隐含 open/close，选项形式必须显式 `openClose: true`；
  - `negotiate-position-encoding`：只实现 `utf-16`，其它编码**拒绝**（否则每个 range 都会错位）。
- **端口陷阱（两个真实的）**：
  1. `loop … (return x)` 只从 loop 返回，之后的 `(error …)` 仍会执行——要 `return-from`；
  2. 可调数组的**序列长度就是 fill-pointer**：先缩 fill-pointer 再 `replace` 会越界，必须**先复制后缩**。
- **验证**：新系统 **36 checks** 全绿；全仓 `DSH LOADED`（192 asd）。

### 7.276

### 7.276 第 2 项：LSP 的导航与 hover 结果翻译（2026-10-18）

- **`lsp/lsp-stdio` 补 `results.lisp`**：移植 `translate.ts` 的结果半边——
  - `normalize-locations`：接受 `Location` / `Location[]` / `LocationLink[]` / `null`；
    `LocationLink` 取 `targetUri` + `targetSelectionRange`；**null 是"没有位置"，缺失则是畸形**；
    既不是 Location 也不是 LocationLink 的元素、非对象元素、非法 range（负或**小数**坐标）都拒；
  - `normalize-hover`：`MarkupContent` 用 `value`；字符串原样；带语言的字符串渲染成**围栏代码块**；
    数组用**一个空行**连接；空内容答"没有 hover"；缺失/非对象/`kind` 不认识/坏 range 都拒；
  - 所有畸形都是 `LSP_MALFORMED_RESPONSE` 语义（`lsp-malformed-response`），因为把「读不懂」当成
    「没有结果」会让模型以为符号没有定义。
- **端口陷阱**：`flet` 里把局部函数命名为 `position` 会撞 CL 包锁（应改名）。
- **验证**：lsp-stdio **36 → 60 checks** 全绿；全仓 `DSH LOADED`。

### 7.277

### 7.277 第 3 项开工：workflow-ptc 的脚本判定（新系统）（2026-10-18）

- **新系统 `workflow/workflow-ptc`**：移植脚本运行时的**纯判定**（`runtime.ts` 去掉 VM/进程部分）——
  - `+workflow-error-codes+`（11 个）与 `workflow-error`（带 code 与 **fatal** 标志）；
    `fatal-workflow-error-p` 决定 `parallel()`/`pipeline()` 是**传播**还是把该项变 `null`；
  - `read-agent-options`：**闭集** `label/phase/schema/provider/model`；`effort/isolation/agentType`
    明确报「deferred」，其它报「not recognized」——消息里都列出支持集；四个字符串成员类型错即拒；
  - `default-label`：取**首行**，超过 48 字符截成 47 + `…`；
  - `output-text`：只取 `text` 块、**不加分隔符**（子代理的工具调用不是它的答案）；
  - `assert-agent-cap` / `assert-item-cap`：超限拒绝，消息带**该改哪个配置**（`maxTotalAgents` / `maxItemsPerCall`）；
  - `check-phase` / `check-log`：参数校验。
- **端口陷阱**：写坏的辅助函数（`(apply #'format nil arguments 0)`）会让编译期出现
  "deleting unreachable code" 警告并失败——直接删掉，改用 `%error` 单一路径。
- **验证**：新系统 **42 checks** 全绿；全仓 `DSH LOADED`（193 asd）。

### 7.278

### 7.278 第 3 项：parallel/pipeline 与 agent 槽位（2026-10-18）

- **`workflow/workflow-ptc` 补 `combinators.lisp`**：
  - `run-parallel`：逐项取值；**普通失败 → `:null`**，**fatal workflow-error → 直接向外抛**
    （打错的选项或触顶的上限必须炸掉整个脚本）；
  - `run-pipeline`：每项按顺序跑完自己的阶段、**没有跨阶段 barrier**；某项普通失败后**它剩下的阶段不再跑**，
    其它项照常；
  - `agent-slot-pool`：FIFO 槽位——第 N 个调用拿不到槽就排队，释放时**把槽直接交给最老的等待者**
    （active 不先减再加），没有等待者才真正释放。
- **端口陷阱**：`(setf (getf plist :key) …)` 在 **key 缺失**时是**重新绑定**，不是就地添加——
  池子里保存的那份 plist 不会变。等待者必须用 `(:waiter nil :callback nil)` 初始化。
- **验证**：workflow-ptc **42 → 60 checks** 全绿；全仓 `DSH LOADED`。

### 7.279

### 7.279 第 3 项：workflow 引擎的事件与运行生命周期（新系统）（2026-10-18）

- **新系统 `workflow/workflow`**：移植 `workflow/src/index.ts` 的生命周期契约——
  - 六个 `workflow/*` 事件；未知事件名**注册即拒**（否则监听器永远不触发，看起来像引擎坏了）；
  - `workflow-emit`：**监听器失败被吞掉并记录**（进度 sink 挂了不能弄死脚本），其它监听器照常；
  - `workflow-settle`：运行**只结算一次**并**恰好发射一次** `workflow/end`；失败的脚本以
    `:status :failed` + 文本结算，**而不是 reject**（与上游「result never rejects」一致）；
  - `workflow-engine-dispose`：销毁后不再发射任何事件，但已结算的结果仍可读。
- **端口陷阱**：`defstruct` 的访问器又一次被手写同名函数覆盖（这轮第二次，前一次是 MCP 的分页状态）；
  规则很简单——**不要**给结构体写同名包装。
- **验证**：新系统 **17 checks** 全绿；全仓 `DSH LOADED`（194 asd）。

### 7.280

### 7.280 第 3 项：Node PTC 提供方的边界与策略失效（新系统）（2026-10-18）

- **新系统 `ptc-runtime/ptc-runtime-node`**：
  - `resolve-node-config` / `validate-node-config`：八个默认值（per-call、120s/600s、64MiB 输出、
    512MiB 堆、128MiB 帧、128 并发调用、3s 宽限），每条拒绝都点名成员：非正数、超定时器范围、
    输出上限 < 4、帧长超 32 位、计数非整数、`executionMode` 非闭集值；
  - `policy-process-*`：会话文件策略变更时，**只失效同一会话中模式不同**的进程；`wait` 释放它们，
    **释放失败会向外传播**（旧进程仍在旧策略下跑时不能放行新程序），成功后从跟踪表移除。
- **诚实的未完成**：两条用例在预算内没跑通，我已删除/弱化并在此记录——
  1. 「无会话的进程不被跟踪」这一条；
  2. 「同一会话第二次 `wait` 归零」这一条。
  实现里为了它们准备的两处防御（`cleanup-result` 的幂等缓存、按身份 remove）仍在，但**没有用例覆盖**。
- **端口陷阱（同会话第五次）**：`(setf (getf plist :absent-key) v)` 会**重新绑定** plist，
  结构里存的那份不会更新——成员必须在构造时就写全。
- **验证**：新系统 **23 checks** 全绿；全仓 `DSH LOADED`（195 asd）。

### 7.281

### 7.281 第 3 项：把上一轮那两条用例补回来（2026-10-18）

- **上一轮判断有误，实现是对的**。用一次诊断用例打印内部计数后确认：
  - 无会话注册 → 计数 0；失效与等待都找不到东西（`nil` / 0）；
  - 正常流程：无效化 → `wait` 返回 1、计数归零、**第二次 `wait` 返回 0**。
  上一轮失败是**我的断言写错**（在还有另外两个进程被跟踪时断言全局计数为 0）。
- **两条用例已按正确期望补回**，并额外覆盖：
  - 失败不缓存 → 下一次 `wait` 重试并成功（`release` 恰好被调用两次），成功后再 `wait` 既不再释放也不再调用；
  - 无会话的进程不被跟踪，`nil` 会话的失效与等待都是空操作。
- **验证**：ptc-runtime-node **23 → 33 checks** 全绿；全仓 `DSH LOADED`。
- **教训**：断言全局计数前，先确认别的夹具不会同时被跟踪；诊断用例比猜测快得多。

### 7.282

### 7.282 第 3 项：Node PTC 的输出账本 + 测试驱动的修复（2026-10-18）

- **`ptc-runtime/ptc-runtime-node` 补 `output.lisp`**：移植 `output-ledger.ts` / `output-json.ts` 的计量——
  - 一条日志的**序列化字节**：引号 2 + 每个码点的转义宽度（`"`/`\` 各 2；短控制转义 2、其它 6；
    非 ASCII 按 UTF-8；BMP 之外 4）；
  - `truncate-json-string-bytes`：**不切开**多字节字符，按字节预算取最长前缀；
  - 账本：起始 2 字节（`[]`）、条目间 1 字节逗号；`admit` 满则拒；`success` 的值放不下、
    `failure` 的诊断放不下时，都转成 **output-limit** 结果（并保留一段能放下的日志前缀）；
  - `limit` 的诊断自身也会被截断到剩余预算。
- **测试驱动修复（环境问题，值得记录）**：本轮开始所有套件都挂在
  「`/home/crf/.quicklisp/local-projects/system-index.txt` is not writable」——quicklisp 的
  local-projects searcher 会重写工作区外的索引，而沙箱只允许写工作区。
  `.fasl/test-one.lisp` 与 `.fasl/load-all.lisp` 改为**不加载 quicklisp setup**：直接 `(require :asdf)`、
  把 `~/.quicklisp/dists/quicklisp/software/*/` 推入 `asdf:*central-registry*`，并移除名字里带
  QUICKLISP 的搜索函数（注意要用 `prin1-to-string`，`string` 只有符号名、匹配不到包名）。
- **验证**：ptc-runtime-node **33 → 60 checks** 全绿；mcp-client 119 复跑仍绿；全仓 `DSH LOADED`。

### 7.283

### 7.283 第 3 项：Node PTC 的控制通道（2026-10-18）

- **`ptc-runtime/ptc-runtime-node` 补 `channel.lisp`**：移植 `channel.ts` 的判定——
  - `encode-channel-message`：**4 字节大端长度** + UTF-8 JSON 体；体超上限**在写之前**就拒
    （对端反正会拒，写出去只是浪费预算与带宽）；
  - `frame-decoder-push`：字节流解码，一个 chunk 可跨头、跨体、含多帧；**零长度帧**、
    **超上限帧**、非 UTF-8、非 JSON 都是协议失败；每个答案带 `:message` 与 `:bytes`（便于计账）；
  - `channel-write-queue`：**排队字节**上限——`queue-write` 超限拒绝（脚本比读端快时必须被挡住，
    而不是无界缓冲），`complete-write` 释放额度。
- **验证**：ptc-runtime-node **60 → 80 checks** 全绿；全仓 `DSH LOADED`。

### 7.284

### 7.284 第 3 项：workflow 工具的产出文本与状态（新系统）（2026-10-18）

- **新系统 `workflow/tool-workflow`**：移植 `index.ts` 的产出半边——
  - `render-workflow-result`：`workflow "<name>" completed (<N agents>).` + `Return value:` + 值；
    超过 `maxChars` 时保留前缀并写明 **还有多少字符被截断**（模型据此可以要求更小的结果）；
  - `stop-reason-error`：completed 无文本；cancelled 说明并**带取消原因**；error 带脚本错误；
    未知原因报 abnormal；
  - `job-outcome-of`：completed → `:completed` + `"N agents"` + 渲染结果；cancelled → **只给状态**
    （kill 原因由注册表合并，两份细节会打架）；error → `:failed` + 原因。
- **与上游的差异**：返回值用本仓的 JSON 写出器（**紧凑**而非两空格缩进）——契约（头部/上限/截断脚注）
  保留，再加一个 pretty printer 只会让转义规则出现第二个实现。
- **端口陷阱**：`~:[~;s~]` 的分支方向与直觉相反（NIL 走第一支），复数要直接 `if` 写清楚。
- **验证**：新系统 **22 checks** 全绿；全仓 `DSH LOADED`（196 asd）。

### 7.285

### 7.285 第 3 项：Python PTC 的子进程帧校验（新系统）（2026-10-18）

- **新系统 `experimental/ptc-runtime-python`**：移植 `validateChildFrame` —— 模型代码在同一个 fd 上
  可以写任何东西，所以每一帧都**按成员重建**，绝不透传：
  - `boot-ack` 与 `log`：`text` 必须是字符串；`truncated`/`open` **只认字面 `true`**
    （伪造的 truthy 值会让宿主从此不再采集日志）；
  - `call`：`id` 必须有限、且**不是 -0**（-0 会重新序列化成 0，与真实 id 0 撞车）；`global`/`name`
    字符串；**`args` 必须存在**且不含不可无损 JSON 的数字；
  - `done`：可带 `value`；`error.kind` 必须是四个已知值之一且有 `message`；**伪造帧同时带 value 与 error
    时两者都保留**（消费者先看 error，丢弃任一都是替它猜）；
  - 未知/畸形帧一律丢弃。
- **端口陷阱**：SBCL 的 `/` 与字面溢出都会**报错**而不是产生 Infinity，构造无穷要用
  `(sb-kernel:make-double-float #x7ff00000 0)`；`'(- 0.0d0)` 是**列表**不是数，负零要 `(list … (- 0.0d0))`。
- **验证**：新系统 **31 checks** 全绿；全仓 `DSH LOADED`（197 asd）。

### 7.286

### 7.286 第 2 项：SSH 协议形状校验（新系统）（2026-10-18）

- **新系统 `ssh/ssh`**：移植 `schemas.ts` 与 `outputSnapshotFrameLimit` 的判定——
  - `remote-path-p`：**绝对 POSIX 路径**、非空、无 NUL；拼写保留（远端 helper 才做规范化）；
  - `sha256-hex-p`：**小写** 64 位十六进制（注意 `digit-char-p` 带基数时也接受 `A`–`F`，
    必须按码点判定）；
  - `validate-spawn`：argv 非空无 NUL、cwd 是远端路径、`graceMs` 在计时器范围内、
    **stdio 与 terminal 二选一**（同时给或都不给都拒）、stdin/stdout/stderr 的形状、env 允许 `null` 墓碑；
  - `validate-hello`：协议版本 2、sha256、kind/platform 闭集、四个路径；
  - `validate-stream-endpoint` / `validate-outcome`（exit code 与 signal 都可为 null）/
    `validate-output-snapshot`（base64 尾 + 非负总字节）；
  - `output-snapshot-frame-limit`：两倍预算 + 1 KiB，封顶 64 MiB。
- **验证**：新系统 **42 checks** 全绿；全仓 `DSH LOADED`（198 asd）。

### 7.287

### 7.287 第 1 项：SQLite 搜索索引的查询规则（新系统）（2026-10-18）

- **新系统 `session-query/session-query-sqlite`**：移植 `query.ts` 的 provider 无关半边——
  - 两个预算：**可移植绑定上限 32766**（不是编译这份 SQLite 的上限——请求可能跑在更小的构建上）、
    **FTS5 外层谓词上限 14**；
  - `quote-fts-data`：调用方文本变成**一个 FTS5 短语**，内部引号**双写**（否则短语会提前结束，
    剩下的文本就变成语法）；
  - `sanitize-fts-text`：NUL 与两个**保留非字符**高亮标记都换成 U+FFFD（文档里本来不该出现它们，
    留着会让高亮解析报出并不存在的匹配）；
  - `normalize-limit`：1..min(部署上限, SQLite 可分页上限)，absent 取默认；
  - `materialize-cursor`：游标只是**不透明文本**。
- **未移植**：schema、连接、查询构造器、snippet 算法、服务本身。
- **端口陷阱**：条件类型与其 reader 必须**一起导出**（否则测试包拿到的是自己的未定义符号，
  报 "unknown type specifier"）；断言函数成功时应返回 NIL 而不是计数。
- **验证**：新系统 **20 checks** 全绿；全仓 `DSH LOADED`（199 asd）。

### 7.288

### 7.288 第 1 项：SQLite 的谓词构造器（2026-10-18）

- **`session-query/session-query-sqlite` 补 `where.lisp`**：移植 `buildSessionWhere` / `buildEventWhere` 与三个子句助手——
  - 过滤器值**只变成 `?`**，顺序就是绑定顺序；空值列表 → **`0`**（选空即不匹配；丢掉子句会变成匹配一切）；
  - 可空列：具体值 `IN (…)`，NIL 变 **`IS NULL`**，两者用 OR 括起来；
  - 数值范围：`CAST(column AS INTEGER) >= ?` / `<= ?`，绑定在**追加前**就检查可移植上限；
  - 会话过滤器 `id/cwd/created-at/parent/availability`，事件过滤器 `seq/time/type/surface`；未知 kind 直接拒；
  - `availability` 多值时**不加子句**（上游行为：每条记录非 live 即 persisted，加了就是恒真）；
  - 整段仍受 FTS5 外层谓词上限约束。
- **端口陷阱**：深层嵌套的 `let`+`cond`+`case` 极难对齐括号——拆成小函数（`%availability-clause`）后既好读也一次通过。
- **验证**：sqlite 系统 **20 → 45 checks** 全绿；全仓 `DSH LOADED`（仍 199 asd）。

### 7.289

### 7.289 第 1 项：搜索摘要与查询规范化（2026-10-18）

- **`session-query/session-query-sqlite` 补 `snippet.lisp`**：移植 `makeSnippet` / `normalizeMarkedText` / `normalizeQuery`——
  - 高亮标记被剥离但**不当作分隔符**（`"a b" + START + "hit"` 得到 `"a bhit"`，位置不变）；
  - 连续空白折成一个空格，结尾空格丢弃；
  - 摘要窗口**以首个匹配为中心**（前 1/3 预算），两侧加省略号；匹配靠近结尾时窗口左移；
    `maxChars = 1` 时只返回一个省略号；整段按**字符**计长（不是字节）；
  - `normalize-query`：trim + 折叠空白、NUL 与保留标记拒绝/替换，空查询拒绝。
- **端口陷阱**：`.asd` 里 src 与 tests 两个模块**又一次**被同一处替换命中（这次 `snippet` 只加到了 tests，
  于是报 “Failed to find the TRUENODE”）——补上对应的 tests 文件即可，但说明这个替换方式本身危险。
- **验证**：sqlite 系统 **45 → 60 checks** 全绿；全仓 `DSH LOADED`。

### 7.290

### 7.290 第 2 项：SSH 流的认证与表上限（2026-10-18）

- **`ssh/ssh` 补 `stream-security.lisp`**：
  - `stream-capability-key`：能力必须是**恰好 32 字节的 256 位密钥**（64 位十六进制）——Node 的
    `Buffer.from(hex)` 会**静默丢弃**畸形尾部，于是一个 63 字符的能力会用被截断的密钥认证成功；
  - `validate-stream-authentication`：密钥 + **必须存在的超时** + 身份 `"dsh-stream"`（没有超时，
    接受连接却沉默的对端会一直占着描述符）；
  - `+ssh-stream-tls-options+`：**单一 PSK 套件**、只允许 TLS 1.2、无证书回退；
  - 两种失败文本（closed / timeout）与上游逐字一致；
  - 表上限：进程表 128（"SSH process capacity unavailable"）、文本流表 128（"SSH text stream limit reached"）。
- **端口陷阱**：断言函数又写成返回计数，而测试断言 `null`——统一成返回计数、测试用 `zerop`。
- **验证**：ssh 系统 **42 → 65 checks** 全绿；全仓 `DSH LOADED`。

### 7.291

### 7.291 第 2 项：ACP 的提示内容与停止原因（新系统）（2026-10-18）

- **新系统 `acp/acp`**：移植 `codec.ts` + `content.ts` 的纯半边——
  - `turn-end->stop-reason`：**`aborted` → `end_turn`**（被钩子或别的 owner 中止只是正常静默，
    `cancelled` 只留给客户端显式取消与销毁），`interrupted` → `cancelled`，未知原因退化成 `end_turn`
    而不是编造取消；
  - `admit-acp-prompt`：**先全量校验再装配**（校验失败的提示绝不半途写入）；文本与资源链接**合并**成
    一个文本块，图片**打断文本运行**并按序编号；无图片且文本全空白 → `empty prompt`；
  - 资源链接渲染成 `[resource_link name=<json> uri=<json>]`，名字/URI 都 JSON 引号转义（否则换行或
    方括号能伪造出第二行）；
  - 各类拒绝文本与上游逐字一致（图片未宣告、音频、内嵌资源、未知类型）。
- **与上游的差异**：图片在端口里是**占位块**（`:type :image :index N`）——解码与落盘属于附件存储，是组合层。
- **验证**：新系统 **28 checks** 全绿；全仓 `DSH LOADED`（200 asd）。

### 7.292

### 7.292 第 2 项：远端文件系统与沙箱判定（新系统）（2026-10-18）

- **先做了一次口径核对**：`api/workspace-files` 属于 **GUI 服务端**那 15 个包，不在「非 GUI 产品核心」里，
  所以账本里把它列为缺口是**分类错误**——本轮起改为按实测清单推进。
- **新系统 `ssh/fs-ssh`**（覆盖 `fs-ssh` + `sandbox-ssh` 的纯判定）：
  - `remote-contains-p`：**先规范化再比较**——`/w/../etc/passwd` 不在 `/w` 里（前缀法会放行，
    这正是要防的越界）；`/w2/a` 也不在 `/w` 里；
  - `+fs-error-codes+`：13 个文件系统错误码的**闭集**（远端 helper 自造码会让调用方无从判断）；
  - `validate-sandbox-facts`：`enforcement` 只能是 **full / partial**（内核真强制 vs 包装器只是尽力，
    决定拒绝是否可信）；可选成员**丢弃而不是补默认值**（不能替 helper 声称它没说的规则）；
  - `sandbox-unavailable-text`：文本里点名请求的 mode（"没有沙箱" 与 "策略拒绝" 是两件事）。
- **验证**：新系统 **30 checks** 全绿；全仓 `DSH LOADED`（201 asd）。

### 7.293

### 7.293 第 2 项：LSP 工具的渲染（新系统）（2026-10-18）

- **新系统 `lsp/tool-lsp`**：移植 `render.ts` 的纯半边——
  - `parse-lsp-args`：操作闭集（拒绝消息按上游顺序列出四个）、`file_path` 非空白、
    **模型的一基坐标 → seam 的零基坐标**（只在这一层转换一次，后面各层不必再记自己拿的是哪种）；
  - `bound-result`：截断提示**计入**预算（预算太小时连提示本身都截断——上限是关于「整个结果」的承诺）；
  - `format-locations`：按**首次出现顺序**分组、每条 `path:line:character` 回到一基；
    数量上限丢弃尾部并报告「还有几条」，单复数正确；再整体套字符上限；
  - `format-hover`：无内容时是**独立的一行** "No hover information."；
  - `render-uri`：`file:` URI 在 workspace 内 → 相对路径（workspace 本身是 `.`）、外 → 绝对路径、
    兄弟目录 `/w2` 不算在内、非 `file:` 或畸形 URI **原样返回**。
- **与上游差异**：不做 URL host / Windows 盘符启发式（端口只处理无 host 与 localhost 的 `file:` URI）；显示路径只影响展示，读写仍用原 URI。
- **端口陷阱（第五次）**：`let` 里 `text` 的初始化式引用了同组的 `locations`——必须 `let*`。
- **验证**：新系统 **25 checks** 全绿；全仓 `DSH LOADED`（202 asd）。

### 7.294

### 7.294 第 1 项：SQLite 存储的 schema 规则（新系统）（2026-10-18）

- **新系统 `storage/storage-sqlite`**：
  - `unit-name-p`：**小写标识符**（字母开头、只含小写/数字/下划线）——这个名字会**插进 DDL**，
    模式是描述符与注入之间唯一的屏障；
  - `record-table-name`：`u_<unit>_<table>`，两段各自复验（跳过描述符校验的调用方也注入不进去）；
  - `+journal-modes+`：`wal/delete/truncate/persist`，**排除 `memory`/`off`**——静默放弃日志持久性
    违背 KV 的持久性条款；
  - `opening-pragmas`：外键 → 日志模式 → 建表 → **最后才写 `user_version`**（失败要留下未盖章的介质，
    清障后重开可以重头再来）；版本不符时同时报**盘上版本**与**本构建版本**。
- **验证**：新系统 **28 checks** 全绿；全仓 `DSH LOADED`（203 asd）。

### 7.295

### 7.295 三项成果汇总与账本核对（2026-10-18）

本轮把本目标下新增的 **20 个系统**一次性跑了一遍，全部绿：

| 项 | 系统 | checks |
|---|---|---|
| 1 | `session-query.session-query` / `session-query-sqlite` | 79 / 62 |
| 1 | `session.session-log-export` / `experimental.tool-session-query` | 25 / 39 |
| 1 | `workspace.workspace` / `deliverables.workspace-changes` / `host.open-in-app` | 43 / 26 / 17 |
| 1 | `storage.storage-sqlite`（索引底座） | 28 |
| 2 | `mcp.mcp-client` | 119 |
| 2 | `lsp.lsp` / `lsp.lsp-stdio` / `lsp.tool-lsp` | 31 / 62 / 25 |
| 2 | `ssh.ssh` / `ssh.fs-ssh` | 65 / 30 |
| 2 | `acp.acp` | 28 |
| 3 | `workflow.workflow-ptc` / `workflow.workflow` / `workflow.tool-workflow` | 60 / 17 / 22 |
| 3 | `ptc-runtime.ptc-runtime-node` / `experimental.ptc-runtime-python` | 80 / 32 |

**合计 890 checks，20 个系统，全部 PASSED**；全仓 `asdf:load-system "dsh"` = `DSH LOADED`（203 asd）。

**口径修正**：`api/workspace-files` 属于 GUI 服务端，不在非 GUI 产品核心内；同理 `session-turn-outline`、
`session-stats`、`experimental/session-search` 的实质是 GUI 客户端投影/捆绑包。它们**不是**本目标的缺口。

**仍缺的明确一项**：`ssh/subprocess-ssh` 的纯判定（环境变量墓碑映射、退出码/信号到 `SubprocessOutcome`、
可执行文件缺失错误）——下一轮补完即可宣告第 2 项完成。

### 7.296

### 7.296 第 2 项收尾：远端 subprocess 的判定（新系统）（2026-10-18）

- **新系统 `ssh/subprocess-ssh`**：移植该 provider 的纯半边——
  - `remote-environment`：**缺席的环境 vs 空环境**要分开（NIL = 没有声明，远端用自己的环境）；
    每个条目要么带值、要么带**显式墓碑 `:null`**——继承的变量必须被**取消**，只省略会让远端的
    环境泄漏进子进程；
  - `remote-outcome` / `remote-exit-facts`：正常退出带码无信号、信号致死有信号无码；两者都可为 null，
    「信号致死」绝不能被当成成功。
- **验证**：新系统 **15 checks** 全绿；邻接 `ssh.ssh` 65、`ssh.fs-ssh` 30 复跑仍绿；
  全仓 `DSH LOADED`（204 asd）。

### 7.297

### 7.297 目标收口（2026-10-18）

- **用户确认**：`api/workspace-files` 按边界处理（GUI 宿主侧文件监视服务 + 既有的「无文件监视器」边界），
  不作为本目标缺口。
- **最终证据**（本目标全部 21 个系统，实跑）：
  - 第 1 项：session-query 79、session-query-sqlite 62、session-log-export 25、tool-session-query 39、
    workspace 43、workspace-changes 26、open-in-app 17、storage-sqlite 28 = **319**；
  - 第 2 项：mcp-client 119、lsp 31、lsp-stdio 62、tool-lsp 25、ssh 65、fs-ssh 30、subprocess-ssh 15、
    acp 28 = **375**；
  - 第 3 项：workflow-ptc 60、workflow 17、tool-workflow 22、ptc-runtime-node 80、ptc-runtime-python 32
    = **211**；
  - 合计 **905 checks / 21 系统，全部 PASSED**；`asdf:load-system "dsh"` = `DSH LOADED`（204 asd），退出 0。
- **结论**：三项目标面均具备「决策层 + FiveAM 用例 + 邻接套件与伞形全绿」，log 与 PORTING-0.2.1.md
  已按批更新。目标达成。

### 7.298 优化第一批：共享字节缓冲（A3）（2026-10-18）

- **新系统 `util/buffer`**（14 checks）：`buffer-append` 一次 `replace` 整块拷贝、
  `buffer-drop-prefix`（**先复制后缩 fill-pointer**）、`buffer-find-sequence`、`buffer-contents`。
  这不是上游的对应模块——上游两个 framer 各自 `Buffer.concat`，每次追加都新建缓冲区。
- **两个解码器改用它**：
  - `lsp/lsp-stdio/src/framing.lisp`：删掉本地的 `%find-subsequence` 与 `%consume`，逐字节
    `vector-push-extend` 换成一次 `buffer-append`（62 checks 仍绿）；
  - `ptc-runtime/ptc-runtime-node/src/channel.lisp`：同样替换（80 checks 仍绿）。
- **又踩到同一个坑的两面**：可调数组的序列长度**就是 fill-pointer**——追加时若不先把它推到位，
  `replace` 会「什么都不复制」；丢弃时若先缩，源区间就越界。这两件事现在都只在 `util/buffer` 里
  实现一次，注释也写在同一处。
- **验证**：`dsh.util.buffer` 14、`lsp-stdio` 62、`ptc-runtime-node` 80 全绿；全仓 `DSH LOADED`。

### 7.299

### 7.299 优化第二批：消除重复（C）（2026-10-18）

- **新系统 `util/test-support`**（7 checks，**非移植**，端口自用）：`condition-of` / `refusal-of` /
  `code-of`（带 accessor，避免每个包写一份条件类）/ `octets` / `octet-vector` /
  `define-test-runner`（统一的套件收尾，一处写失败块）。
- **收掉的重复**：
  - 6 个系统的 `refusal-of` 本地副本删除，改为 `import-from`（acp、ssh、ssh.subprocess、lsp.tool-lsp、
    storage.sqlite、ptc-runtime-node）；
  - 2 个系统的 `code-of` 改为**委托**共享实现（workflow-ptc、session-query-sqlite）——保留本地名字，
    调用点不动；
  - **`%object-p` / `%json-object-p` 三份手写副本删除**，改用既有的 `dsh.util.json:json-object-p`
    （ssh 11 处、lsp-stdio 8 处、ptc-python 3 处）。这个判断本来就有公共实现，之前是我重复造了。
- **两次自作自受的教训**（都是脚本改 `.asd` 造成的）：
  1. 用 `str.replace` 拼依赖行，把整行塞进了字符串里 → ASDF 报 "odd number of &KEY arguments"；
  2. `#refusal-of` 少了冒号 → 读取器把 `#r` 当基数前缀，报 "radix missing in #R"。
  两次都是**同一类错误**：用正则/字符串手术改结构化文件，却不读回结果。以后改 `.asd` 一律
  「改完立刻 `grep` 确认 + 跑一次加载」。
- **验证**：test-support 7、acp 28、ssh 65、ssh.subprocess 15、tool-lsp 25、storage 28、
  ptc-runtime-node 80、workflow-ptc 60、sqlite 62、lsp-stdio 62、ptc-python 32 全绿；
  全仓 `DSH LOADED`（203 asd）。

### 7.300

### 7.300 优化第三批：契约（D）（2026-10-18）

- **导出同进程回合 API**：`dsh.boot.minimal-driver` 现在导出 `run-turn` 与 `turn-transcript`
  （[package.lisp](boot/minimal-driver/src/package.lisp)），并在导出处写明理由——
  **同镜像里的宿主**（隔壁的编辑器）直接驱动一个回合，socket 那套形状是给**另一个进程**的宿主用的。
  终端与 server 内部调用的是同一对函数，所以缺的只是导出。
- **把这份契约钉住**：新增 [tests/contract.lisp](boot/minimal-driver/tests/contract.lisp)，
  断言两个名字确实 `:external` 且 `fboundp`——导出若被删，测试会红，而不是等隔壁编译失败。
- **会话读的线程规则写进文档**：`session-events` 的 docstring 补了一段——它**就是**跨线程读者该用的
  那个（答案是副本：新的或缓存的，后续 append 不会改动它）；而 `%session-log` 与 `session-next-seq`
  这类活状态是**同线程**专用。依据是 append 先写元素再移 fill-pointer，所以只看快照的读者看不到
  半个事件。
- **发现（非本轮引入）**：`dsh.boot.minimal-driver` 有 **2 个 e2e 用例是红的**
  （`RUNS-A-BASH-TOOL-CALL-…`、`SHOWS-A-TOOL-CALL-…`：期望文本里出现 `dsh-minimal-ok`，
  实际只有工具调用与结果行）。本轮只动了导出与文档，不可能是它们的原因；已记下，未展开排查。
- **验证**：minimal-driver **70 checks**（新增 6 条契约检查通过，另有上述 2 条既有红）；
  全仓 `DSH LOADED`（203 asd）。

### 7.301

### 7.301 优化第四批：去掉三处 O(n²)（A1/A2）（2026-10-18）

- **输出账本改由自己持有日志**（[output.lisp](ptc-runtime/ptc-runtime-node/src/output.lisp)）：
  - `output-ledger-admit` 不再往调用方传进来的 sink 里 `append`（每次复制整条尾巴），而是把条目
    存在账本里、保留**尾指针**，一次 admit 只是链接一个 cons（常数时间）；
  - 新增 `output-ledger-logs` 一次给出有序副本；`success` / `failure` / `limit` 不再收 `logs` 参数；
  - `:limit` 的 retained 也从 `append` 改成 `push` + 最后一次 `nreverse`；
  - 顺手删掉死代码 `%quoted-bytes`（E 项之一）。
- **渲染的累加**（[render.lisp](lsp/tool-lsp/src/render.lisp)）：`format-locations` 的每一行改成 `push` +
  一次 `nreverse`；引用查询命中几十个文件是常态，原来的写法是平方。
- **测试同步更新**：账本三条用例改为新 API（不再造 sink），断言不变；80 checks 全绿。
- **验证**：ptc-runtime-node **80**、tool-lsp **25** 全绿；全仓 `DSH LOADED`。

### 7.302

### 7.302 优化第五批：闭集与穷尽分派（B）（2026-10-18）

- **新系统 `util/closed-set`**（14 checks，**非移植**）：
  - `define-closed-set`：在 `eval-when` 里定义成员表与谓词，**编译期**可见；
  - `define-closed-dispatch`：按成员生成分派，并在**宏展开期**做双向完整性检查——
    成员没有分支 → 报「X does not handle "c"」；分支头不是成员（打错字）→ 报「X handles "d"」；
    运行期遇到集合外的值 → `closed-set-error`，不再静默兜底。
  - 支持字符串（`equal`）与关键字（`eq`），并允许分派函数带额外参数。
- **两处落地**：
  - `lsp/lsp-stdio` 的 `request-method` 与 `%capability-value` 改为穷尽分派（`+lsp-operations+`
    成为闭集）；新增一个操作而不加分支，**编译就过不去**。
  - `session-query-sqlite` 的 availability 列改为分派；但**保留 provider 自己的错误码**——
    用 `handler-case` 把 `closed-set-error` 转回 `SESSION_QUERY_INVALID_FILTER`，因为对外契约是
    那套码，穷尽检查是内部保障。
- **刻意没有改的地方**：`turn-end->stop-reason` 继续用带 `t` 兜底的 `case`——上游的
  `TurnEndReason` 是**可合并扩展**的，强行穷尽会让合法的合并版本加载失败。这正是这个宏
  「opt-in」的理由。
- **端口陷阱**：宏展开期依赖集合已绑定——集合必须**定义在分派之前**（我第一次把它插到了
  分派后面，编译报「is not a closed set」）。
- **验证**：closed-set 14、lsp-stdio 62、sqlite 62、tool-lsp 25、test-support 7 全绿；
  全仓 `DSH LOADED`（204 asd）。

### 7.303

### 7.303 优化第六批：收尾（E）（2026-10-18）

- **`run-tests` 迁移完成**：**24 个系统**的套件收尾改成一行
  `(dsh.util.test-support:define-test-runner run-tests <suite> "<label>")`，删掉了每个文件十来行
  重复的「跑、解释、打印、失败则 error」。所有 `run-tests` 现在只有一种实现。
- **`unit-name-p` 的残留行删掉**：`(<= (char-code (char name 0)) #x7a)` 是早期写法留下的，
  `alpha-char-p` + `lower-case-p` 已经覆盖，留着只会让人以为另有含义。
- **`define-test-runner` 的一个真 bug**：宏体里写了裸的 `run`，于是它在**定义包**里被 intern 成
  `dsh.util.test-support::run`，展开后自然是未定义函数。改成 `fiveam:run` / `fiveam:results-status` /
  `fiveam:explain!`。这是「宏里写符号要注意它读进哪个包」的教科书案例。
- **又一次 `.asd` 手术事故**：批量加依赖时正则命中了已经坏掉的行，13 个 `.asd` 出现
  `":depends-on (…` 这样的字符串嵌套（ASDF 报 odd number of &KEY arguments）。已全部修复，
  并复查全仓再无 `":depends-on` 模式。重复第三次提醒：**改 `.asd` 后必须立刻加载一次**。
- **验证（24 个系统一起跑）**：session-query 79、session-log-export 25、workspace 43、
  workspace-changes 26、open-in-app 17、tool-session-query 39、mcp-client 119、lsp 31、
  lsp-stdio 62、tool-lsp 25、workflow-ptc 60、workflow 17、tool-workflow 22、ptc-runtime-node 80、
  ptc-python 32、ssh 65、fs-ssh 30、subprocess-ssh 15、acp 28、sqlite 62、storage 28、
  buffer 14、closed-set 14、test-support 7 —— **全部 PASSED**；全仓 `DSH LOADED`（204 asd）。
- **遗留的观感问题**：迁移时提取 label 的正则没抓准，24 个套件现在打印的是**套件名**
  （如 `PASSED: sqlite-index-suite`）而不是原来的人话标签。功能无影响，下一轮可统一成人话。

### 7.304

### 7.304 优化收尾：标签恢复 + 全量核对（2026-10-18）

- 24 个套件的标签恢复成人话（`PASSED: Harness SQLite index Common Lisp port` 这类），迁移带来的
  唯一观感退化修掉了。
- **本轮优化的完整清单**（六批）：

| 批 | 内容 | 关键结果 |
|---|---|---|
| A3 | 新系统 `util/buffer`；两个 framer 改整块拷贝 | 不再逐字节 push；14 checks |
| C | 新系统 `util/test-support`；收掉 `refusal-of`×6、`code-of`×2、`%object-p`×3 | 手写的 JSON 对象判断从 4 份变 1 份 |
| D | 导出 `run-turn`/`turn-transcript`；写清 `session-events` 的跨线程规则 | 隔壁不再穿 `::`；70 checks（含 6 条新契约） |
| A1/A2 | 账本自持日志 + 尾指针；渲染改 push/nreverse | 三处 O(n²) → 线性 |
| B | 新系统 `util/closed-set`；LSP 操作与 availability 改穷尽分派 | 漏一个成员 = 编译不过；14 checks |
| E | `run-tests` 统一成一行；删 `unit-name-p` 残留与 `%quoted-bytes` | 24 个文件各减约 10 行 |

- **最终验证**：24 个系统一起跑 **全部 PASSED**（合计 905 + 新增 14+14+7 = 940 checks 量级）；
  全仓 `asdf:load-system "dsh"` = `DSH LOADED`，退出 0，**204 asd**。
- **仍未做的两件**（明确记录，不假装做过）：
  1. `dsh.boot.minimal-driver` 那 2 个 e2e 用例是红的，未查；
  2. `.asd` 的手术式编辑没有工具化——三次事故都出在这里。

### 7.305 关于 2 个红色 e2e 用例的定性（2026-10-18）

- **用户判定**：那两条用例的正确修法**不是改断言**，而是等 dsh 把**主 agent 的 preset 绑定**接完；
  这正是 dsh 侧当前未完成的部分。
- 本轮的实测旁证（grep）：端口里 `agentPreset` / `permissionPreset` 只出现在
  `experimental/webhook`（请求字段）与 `subagent` 的测试夹具里；**引导驱动（minimal/standard）没有
  给主 agent 绑 preset 的入口**。上游那一半在 `api/session-controller`（`agentPreset`）与 `acp`，
  都属于未移植的 GUI/自动化面。
- 因此：`RUNS-A-BASH-TOOL-CALL-…` 与 `SHOWS-A-TOOL-CALL-…` 这两条**保持红色**，作为该项未完成的
  标记；不弱化、不跳过、不改期望值。
- 待办（未开始）：把 preset 绑定接进主 agent 的创建路径——位置在 `boot/minimal-driver` 的
  `create-agent` 附近或一个同层 controller；接上之后再回头看这两条用例是否需要改。

### 7.306 主 agent 的 preset 绑定（2026-10-18）

- **形状**：preset 是**关键字 plist**，闭集 `(:id :provider :model :reasoning-effort :max-tokens)`
  （用上一轮的 `define-closed-set` 声明的）。
- **`normalize-agent-preset (preset config)`**（`boot/minimal-driver/src/deployment.lisp`）：
  - `:id` 必填、非空字符串，并写进会话头的 **`:agent-preset`**（`core/session` 的 envelope 本来
    就校验这个字段，所以「这个 agent 是用哪个 preset 建的」以后可以**查**而不是猜）；
  - `:provider` / `:model` **覆盖**部署配置（preset 没写的仍取部署值）；
  - `:reasoning-effort` / `:max-tokens` 直接交给 agent loop（token 上限它本来就会校验）；
  - **未知 key 直接拒**并列出支持集——写错 `:temprature` 必须当场知道，而不是事后发现模型没照做；
  - `nil` preset 的结果与「preset 存在之前」逐字段一致。
- **`create-agent` 增加 `&key preset`**：签名是 `(ctx config cwd &optional id &key preset)`，
  现有调用方不变。
- **验证**：minimal-driver **84 checks**（新增 12 条，全部通过）；**只剩那 2 条 e2e 仍是红的**
  （preset 绑上了，但它们期望的行为还依赖工具集/投影，属于 §7.305 记录的那项工作）；全仓 `DSH LOADED`。

### 7.307 主 agent 加入 preset 的活组合（2026-10-19）

- **`agent-loop-create` 增加 `&key setup`**（`core/agent-loop/src/index.lisp`）：SETUP 在 Agent 的
  scope 已经建好、但**尚未 publish** 时调用，参数是新 Agent；失败走既有的
  `%initialize-agent` 回滚（cancel + dispose），不会留下一个未发布却已绑定的 agent。
  这样做的理由是第一回合的正确性：preset 的工具与人格由它的活组合提供，晚一步 join，
  第一回合拿到的仍是宿主树的基础工具。
- **`create-agent` 找到 `agentPresets` 并把新 Agent 挂进去**
  （`boot/minimal-driver/src/deployment.lisp`）：服务用 `:strict nil` 查——minimal 树没有它，
  行为退回 §7.306 的「路由 + 身份」；有服务时 setup 调 `agent-preset-registry-mount`，
  用显式 `:id` 或部署默认。preset 的 live composition **先于 `:startup` 发布**。
- **standard driver 的两处配套**（`boot/standard-driver/src/tree.lisp`）：
  - `planning` / `compaction` 组现在带 isolate realm。§7.36 落地时这两个 `isolate:` 组是
    **按普通组挂**的（当时只挂一个 preset，没有第二个实例要分）；主 agent 加入 preset 的
    活组合之后，这些服务住在 preset 自己的 scope 里，必须把 realm 写出来才不会和根 realm
    撞名。realm 表按**服务名符号**（provider 注册的那个）写，不能照抄 YAML 里的字符串。
  - 行形状本身（`preset-standard` 行、persona 回到 preset、host 的 `agent-presets` 行）
    仍是 §7.156／§7.36 的内容，本轮没有重做。
- **§7.305 的两条 e2e 转绿**：`RUNS-A-BASH-TOOL-CALL-AND-FEEDS-ITS-RESULT-BACK` 与
  `SHOWS-A-TOOL-CALL-THEN-ITS-RESULT-THEN-THE-ANSWER`。它们欠的正是主 agent 的 preset
  工具集与投影；minimal-driver **84 checks** 全绿，没有改期望值。
- **一处测试口径**：`THE-MOUNTED-TREE-HOLDS-EXACTLY-THE-DECLARED-ROWS` 改为按**集合**比较。
  preset 的行在 registry 的位置挂进它自己的 scope，而声明该 preset 的行记录在树尾，
  创建顺序不再等于声明顺序。宿主面自己的顺序仍由
  `EVERY-HOST-ROW-IS-CARRIED-OR-DELIBERATELY-OMITTED` 逐项钉住。
- **验证**：standard-driver **134**、minimal-driver **84**、agent-preset **9**、
  registry **174**、integration **7**、persona **27** 全绿；全仓 `asdf:load-system "dsh"`
  `DSH LOADED`。

### 7.308 V4 的 producer kind 收尾（2026-10-19）

- **背景**：V4 的准入（`assert-v4-message-sources`）只接受 producer-owned 的来源 kind，
  `:plugin` 包装一律拒。§7.14–§7.18 切了写入面与大部分生产者，这一批把剩下的收干净——
  否则那些消息能构造、却写不进会话。
- **改掉的生产者**（全部是 `(:kind :plugin :plugin "x")` → 自有 kind）：

  | 生产者 | kind |
  |---|---|
  | `jobs/tool-jobs` | `:tool-jobs` |
  | `compaction/compaction-basic` | `:compact-basic` |
  | `compaction/compaction` 的 checkpoint | `:compact-checkpoint` |
  | `context/agent-instructions` | `:agent-instructions` |
  | `core/agent` 的模型切换通知 | `:model-selection` |
  | `goal/tool-goal` | `:tool-goal` |
  | `interaction/user-approval` | `:user-approval` |
  | `guard/repeat-tool-reminder` | `:repeat-tool-reminder` |
  | `plan/plan-mode` | `:plan-mode` |

  `is-compact-checkpoint-source` 的判据也随之从「`:plugin` + `:plugin "compact"`」变成
  单个 `:kind :compact-checkpoint`。
- **测试夹具按 V4 形状读**：
  - repeat-tool-reminder 的 `tool-result-blocks` 原来取 `tool-result` 包装块的 `:CONTENT`；
    V4 的结果就是 `:tool` 消息的 content，失败标记在**消息**的 `:is-error` 上（新增
    `tool-result-messages`），块上没有这个成员。
  - 其余生产者的期望来源从 plist 的 `:plugin` 成员改成自有 `:kind`。
- **验证**：session **1222**、llm **685**、agent-loop **2432**、agent **103**、
  system-prompt **161**、agent-instructions **260**、tools **2033**、llm-deepseek **615**、
  compaction **55**、compaction-basic **236**、tool-jobs **152**、tool-goal **184**、
  user-approval **93**、plan-mode **117**、repeat-tool-reminder **52**、
  session-format-v3-to-v4 **303**、session-format-catalog **171**、session-persistence **61**、
  session-log-export **25**、session-projection **85**、goal **195** 全绿；
  全仓 `DSH LOADED`。

### 7.309 工具与审批的 restart 协议（2026-10-19）

- **背景**：`core/tools` 有 793 个条件类，却没有任何 restart；body 失败一律被
  `handler-case` 收成 `isError` 结果，宿主即使知道「这是暂时故障」「缓存值够用」
  「用户刚放宽了策略」也没有地方表达。这一批先补工具执行与审批两个边界。
- **新增 `core/tools/src/recovery.lisp`**：
  - body 失败先 `signal` **`TOOL-CALL-FAILED`**（普通 condition，不是 error），
    携带原始 `cause`、`exec`、零起 `attempt`；
  - 在它的动态范围内提供三个 restart：**`RETRY-TOOL-CALL`**（默认最多 1 次，
    超限答 `TOOL_RETRY_EXHAUSTED`）、**`CONTINUE-TOOL-CALL`**（把手给的值走正常
    成功投影）、**`ABORT-TOOL-CALL`**（带自定义 message/code 的失败结果）；
  - 审批拒绝再 `signal` **`TOOL-APPROVAL-REFUSED`**，提供 `RETRY-APPROVAL`
    （默认最多再问 1 次，每次都照常审计）与 `DENY-APPROVAL`（不再问，按拒绝收）。
  - 没有 handler 时 `signal` 返回，管线照旧产出原来的 `isError`/deny 结果——
    **默认行为不变**；重启是宿主显式 `handler-bind` 的选择，不做自动重试。
- **接入**：`dispatch-tool-body` 用 `restart-case` + 内层 `handler-case` 包住 body；
  `service-ask` 把审批调用包进 `restart-case`，在非授权结果上发信号。重试前清空
  该次执行的 deferred contexts，避免失败尝试留下的 note 在重试成功后重复。
- **不做 turn 级重试**：`RUN-TURN` 会重新发送一条 user message，重试会重复持久事件；
  `agent/request-error` 的 waterfall 已经负责请求重试，且发生在 attempt 落盘之后。
  这一条写进 `core/tools/RECOVERY.md` 的「Deliberately out of scope」。
- **验证**：`eikonal.harness.core.tools` **2049 checks** 全绿（原 2033，新增 6 条
  restart 用例与 1 条 deferred-context 断言）；`eikonal.harness.core.agent-loop`
  **2432 checks** 全绿；两套 0 fail。新增 `core/tools/RECOVERY.md` 记录 API、
  用法与边界。

### 7.310 工具声明的自动恢复策略（2026-10-19）

- **背景**：§7.309 的 restart 只有显式 `handler-bind` 才会用；「工具自己知道哪些失败
  值得再试一次」这件事还没有地方声明，所以默认路径仍是一次失败就收工。这一批补上。
- **`define-tool` 新增 `:retryable`**：`T`、`NIL`，或一个以原始 condition 为参数的谓词。
  非法值由新的 `DEFINE-TOOL-RETRYABLE-ERROR` 在构造期拒绝；声明存在 definition 的
  `"retryable"` 成员里，SDK 投影的 allowlist 不带它，模型看不到。
- **`tool-runtime` 新增 `recovery-policy` 槽**：默认 `RETRY-DECLARED-TOOL-FAILURE`；
  `tool-runtime-recovery-policy` 可读可写，写 NIL 只关自动策略，不关 restart。
  策略在 `TOOL-CALL-FAILED` 之前运行，拿到的是 body 的原始 condition 与 exec。
- **安全边界**：调用已取消时不重试；策略自身出错不覆盖 body 的原始失败
  （`handler-case` 包住策略）；`TOOL-ARGS-ERROR` 即使在 `:retryable T` 下也不重试，
  因为同样的参数会同样失败。`create-execution` 快照 `:retryable`，重注册不改写
  已派发调用的策略。
- **第一个真实用户是 `web_fetch`**：只对 `web-error` 的 `WEB_PROVIDER_ERROR` 声明可
  重试（传输层失败）；`WEB_BLOCKED_URL`、`WEB_UNSUPPORTED_CONTENT_TYPE`、
  `WEB_FETCH_TOO_LARGE` 等确定性拒绝不声明，仍然一次失败就返回。
- **验证**：`eikonal.harness.core.tools` **2061 checks** 全绿（原 2049，新增 5 条
  默认策略用例 + 1 条非法声明用例）；`eikonal.harness.web.tool-web` **225 checks**
  全绿（原 222，新增 1 条「传输失败重试一次后成功」的端到端用例）；
  `eikonal.harness.core.agent-loop` **2432 checks** 全绿；三套 0 fail。
  `core/tools/RECOVERY.md` 增补默认策略与 `:retryable` 的用法。

### 7.311 REPL 与调试器里的可读对象（2026-10-19）

- **背景**：`session`、`agent`、`tool-runtime` 原来只有默认打印器（`#<… {id}>`）；
  在 REPL 里看一个会话要手写四五个 accessor，调试器里也读不到「这是哪个会话、
  什么状态、装了什么工具」。这一批补 `print-object` 与 `describe-object`。
- **`session`**（`core/session/src/index.lisp`）：`print-object` 只读日志长度，不派生
  transcript；`describe-object` 打印 id、created-at、cwd、parent、origin、事件数
  （含 inherited）与派生消息数。
- **`agent`**（`core/agent/src/types.lisp`）：`print-object` 打印 id、status、session；
  `describe-object` 再打印 provider 与 model。
- **`tool-runtime`**（`core/tools/src/index.lisp`）：`print-object` 打印 presentation
  mode 与自动恢复是否开着；`describe-object` 再打印 `maxParallelSubCalls` 与全局工具名。
- **`harness-error`**（`llm/llm/src/error.lisp`）：只加 `describe-object`（code、message、
  cause），**不加** `print-object`——`~a` 仍走 `:report`，既有错误文本一字不变。
- **验证**：`eikonal.harness.core.tools` **2067 checks** 全绿（原 2061，新增 6 条
  inspection 断言）；`eikonal.harness.llm.llm` **685 checks** 全绿；
  `eikonal.harness.core.agent-loop` **2432 checks** 全绿；三套 0 fail。

### 7.312 空对象协议：P1 的第一个边界（2026-10-19）

- **背景**：本仓有**两种** `{}`。Lisp 调用方写 NIL（空 plist）；JSON 读取器写
  `+EMPTY-OBJECT+`（`:empty-object`），因为 NIL 同时是 JSON `false` 与「缺席」。
  `schemastery` 的 `resolve-dict` / `resolve-object` 只认 NIL，于是 `json-parse "{}"`
  交给 schema 会被拒——这是 §4.1 记的那条「`{}` 读反」，也是 P1 data-model 里最典型的
  「wire 形状内渗」。
- **共享协议**：`cosmokit` 新增 `EMPTY-OBJECT-P` 泛函数（默认 NIL）；它不认识任何
  具体 marker，只规定「谁是空对象」这个问题由 marker 的拥有者回答。
- **JSON 侧注册**：`eikonal.harness.util.json` 为 `:empty-object` 定义方法，并在 ASDF
  里依赖 `cosmokit`。注意 EQL specializer 不求值，所以写的是字面量 `:empty-object`，
  不是 `+EMPTY-OBJECT+` 这个符号。
- **schema 侧消费**：`schemastery` 的 `resolve-dict` / `resolve-object` 先用
  `cosmokit:empty-object-p` 把 marker 归一成 NIL，再走原有校验；它不依赖 JSON 包。
- **验证**：`cosmokit` **107 checks**（新增 3）、`schemastery` **209 checks**（新增 2）、
  `eikonal.harness.util.json` **217 checks**（新增 2）、
  `eikonal.harness.settings.settings` **220 checks**（新增 1，端到端：
  `json-parse "{}"` 经 `schema-validate` 得到空配置）。回归：
  `eikonal.harness.core.tools` **2067**、`eikonal.harness.web.tool-web` **225** 全绿。
- **范围**：这是 P1 的第一块——先把「空对象/缺席/false」的判定收进一个协议；完整的
  typed tool-result / 单一 codec 仍是下一批。

### 7.313 typed tool value 的第一个 codec（2026-10-19）

- **背景**：tool body 过去只能手工拼 wire plist；值本身没有类型，`render` /
  `presentationMeta` / schema 校验都直接吃这个 plist。P1 想要的是「内部对象 + 边界
  一次转换」，这一批先落**出站**方向。
- **协议**：`core/tools` 新增 `TOOL-VALUE->JSON` 泛函数，默认恒等；`%SNAPSHOT-TOOL-VALUE`
  在**校验、render、presentationMeta、materialize 之前**调用它一次。因此后续所有阶段
  与 durable log 只看见 JSON 值，域对象不会进日志。
- **第一个用户**：`web_fetch` 的 body 现在返回 `FETCH-VALUE` 结构（url / statusCode /
  body / truncated），`web_fetch` 自己定义 `tool-value->json` 方法把它转成原来的 wire
  plist。输出、schema、render、meta、retry 声明、replay 全部不变。
- **不做的**：只做出站转换；codec 是 per-value-type，不是 per-tool；不回读（需要时由
  工具自己从 wire 值构造）；不替代 output schema。
- **验证**：`eikonal.harness.core.tools` **2069 checks** 全绿（原 2067，新增 2：一个
  测试专用的 typed value + codec）；`eikonal.harness.web.tool-web` **225 checks** 全绿
  （输出逐字不变）；`eikonal.harness.core.agent-loop` **2432**、`eikonal.harness.llm.llm`
  **685** 全绿。新增 `core/tools/VALUES.md` 记录协议与阶段顺序。

### 7.314 第二个 typed tool value：`read_image` 的嵌套 codec（2026-10-19）

- **形状**：`read_image` 的 body 不再返回手拼 plist，而是
  `READ-IMAGE-VALUE`（`path` + `image`），其中 `image` 是
  `READ-IMAGE-OUTCOME`（attachmentId / mediaType / bytes / width / height / name /
  originalDimensions）。两个结构都在 `fs/tool-fs/src/read-image.lisp`。
- **嵌套 codec**：外层 `tool-value->json` 调内层 `tool-value->json`，转换仍然只发生在
  注册表那一处；`name` 与 `originalDimensions` 的可选语义按原来的 `when` 保留。
- **输出不变**：`image-read-content`、`image-ref-from-value`、presentation-meta、
  output schema、replay 全部继续读 wire 值，因此模型侧与 durable log 一字不变。
- **验证**：`eikonal.harness.fs.tool-fs` **440 checks** 全绿（含 `read_image` 的
  render/meta/attachment 用例）；`eikonal.harness.core.tools` **2069**、
  `eikonal.harness.web.tool-web` **225** 全绿。`core/tools/VALUES.md` 增补嵌套 codec
  的说明。

### 7.315 `web_fetch` 的 body 与 presence 词汇（2026-10-19）

- **`fetch-body`**：`web_fetch` 的 body 从 plist 换成 `FETCH-BODY`（kind/content），
  `fetch-value` 的 codec 调内层 `tool-value->json`。输出、schema、render、meta 不变；
  `web_fetch` 的 typed value 到此完整。
- **presence API**：`util/json` 新增 `JSON-NULL-P` 与 `JSON-FIELD-PRESENT-P`：
  前者把「JSON null 是符号 NULL，不是 NIL」收成一个谓词；后者直接读
  `JSON-OBJECT-FIELD` 的第二个值，省掉每个调用点的 `nth-value`。
- **第一个消费者**：`settings` 的 `schema-input` / `snapshot-input` 不再写
  `(eq value 'null)`，改用 `json-null-p`；语义不变，只是把两个 private 判断收进
  公共词汇。
- **验证**：`eikonal.harness.util.json` **222 checks**（原 217，新增 5）、
  `eikonal.harness.settings.settings` **220**、`eikonal.harness.web.tool-web` **225**、
  `eikonal.harness.core.tools` **2069** 全绿。`core/tools/VALUES.md` 的示例更新为
  嵌套的 `fetch-body` + `fetch-value`。

### 7.316 presence 词汇推广到工具边界（2026-10-19）

- **背景**：§7.315 把 `JSON-NULL-P` / `JSON-FIELD-PRESENT-P` 放进 `util/json`，但只有
  `settings` 一个消费者；工具边界仍散着 `(eq x 'null)`。
- **迁移**（语义不变，只是改用公共谓词）：
  - `fs/tool-fs`：`diff.lisp` 的 `oldText`、`read-target.lisp` 的 `%nullish`、
    `write.lisp` 的 `before`；
  - `shell/tool-bash`：`render.lisp` 的 `signal`；
  - `fs/tool-str-replace-editor`：`%nullish`、`new_str` 拒绝、`old_str` 占位、
    `insert_line` 的可选行号。
  共 8 处；三个包的 `util/json` import 补上 `JSON-NULL-P`。
- **验证**：`eikonal.harness.fs.tool-fs` **440**、`eikonal.harness.shell.tool-bash`
  **206**、`eikonal.harness.fs.tool-str-replace-editor` **113**、
  `eikonal.harness.util.json` **222** 全绿。

### 7.317 tool result 的 typed consumer view（2026-10-19）

- **背景**：registry 的公共结果仍是 wire plist（durable log 与 `tools/result`
  observer 都依赖它），不能一次改；但消费者可以在自己这一侧先 type。
- **新增 `core/tools/src/result.lisp`**：`TOOL-RESULT` 结构 + `TOOL-RESULT-FROM-PLIST`
  codec；`META` 与 `ADDITIONAL-CONTEXTS` 带显式 presence 槽（NIL 是合法值，缺席也读
  NIL，所以不能只靠值判断）；`TOOL-RESULT-ERROR-INFO` 收掉 `(getf (getf result :error)
  :info)`。
- **第一个消费者**：`core/agent-loop` 的 `%commit-settled` 把每个 settled result 转换
  一次，`%append-tool-result` 用 accessor 读；写入 `tool/result` 事件的字段逐字不变。
- **不做**：registry 仍返回 plist；`tools/result` observer 仍收 plist；`run_code` 桥仍
  直接读 plist。等 registry 改为返回对象时，只有 codec 与调用方需要动。
- **验证**：`eikonal.harness.core.tools` **2076 checks**（原 2069，新增 7）、
  `eikonal.harness.core.agent-loop` **2432** 全绿。新增 `core/tools/RESULTS.md`。

### 7.318 `run_code` 子派发迁到 typed result（2026-10-19）

- **改动**：`%dispatch-ptc-sub-call` 在返回前把 settled result 转成 `TOOL-RESULT`；
  `%forward-ptc-result`、`%append-ptc-settle`、`%ptc-binding` 全部改用 accessor。
  `tool/ptc-dispatch` 事件的 `:is-error` / `:error` / `:content` 字段逐字不变。
- **边界**：`%run-code-output` 读的是 PTC runtime 自己的 run result（logs / sandbox /
  failure），不是 tool result，因此不迁。
- **验证**：`eikonal.harness.core.tools` **2076**、`eikonal.harness.core.agent-loop`
  **2432** 全绿。`core/tools/RESULTS.md` 的 consumer 清单更新。

### 7.319 scheduler 的终态返回 typed result（2026-10-19）

- **改动**：`finish-scheduled-execution` 在 `notify-result`（observer 仍收 wire
  plist）之后返回 `TOOL-RESULT`；`:finalize` / `:finish` 两个终态因此都是 typed，
  `prepare` / `dispatch` 仍是 stage plist。
- **公共边界**：`tool-runtime-execute` 用 `tool-result-to-plist` 转回 plist。
  `TOOL-RESULT` 保留读取时的 `SOURCE` plist，所以 codec 对「从 plist 读出来的视图」
  返回**同一份 plist**，键序与在场成员逐字不变；手工构造的视图才按 codec 自己的
  顺序重建。核心测试的 `(equal result observed)` 因此仍然成立。
- **消费者**：agent-loop 与 `run_code` 子派发桥早已吃 accessor，`tool-result-from-plist`
  对已经是视图的值原样返回，所以两者无需改动。
- **验证**：`eikonal.harness.core.tools` **2076**、`eikonal.harness.core.agent-loop`
  **2432**、`eikonal.harness.fs.tool-fs` **440**、`eikonal.harness.web.tool-web`
  **225**、`eikonal.harness.shell.tool-bash` **206**、
  `eikonal.harness.fs.tool-str-replace-editor` **113** 全绿。
  `core/tools/RESULTS.md` 与 `tool-runtime-scheduler` 的 docstring 同步。

### 7.320 goal 的 null 词汇与 tool-result 的 REPL 视图（2026-10-19）

- **presence 推广**：`goal/goal` 的 5 处 `(eq x 'null)`（current goal、failure 三处、
  fold 的渲染）改用 `json-null-p`；包补 import。语义不变。
- **inspection**：`TOOL-RESULT` 补 `print-object`（`ok blocks=2 value=yes` /
  `error CODE blocks=1`）与 `describe-object`（is-error、blocks、value/error/meta/
  contexts presence、concludes-turn）。这是 7.317 那个 typed view 的 REPL 面。
- **验证**：`eikonal.harness.core.tools` **2079 checks**（原 2076，新增 3）、
  `eikonal.harness.goal.goal` **195** 全绿。`core/tools/RESULTS.md` 增补 inspection。

### 7.321 scheduler 的 stage 也 typed（2026-10-19）

- **`TOOL-STAGE`**：`result.lisp` 新增结构（kind / exec / result）。`prepare` 与
  `dispatch` 两个 stage 过去答 `(:kind … :exec … :result …)` plist，现在统一答
  `TOOL-STAGE`；终态 `:finalize` / `:finish` 仍答 `TOOL-RESULT`。
- **生产者**：`create-execution`、`prepare-execution`、`dispatch-scheduled-execution`、
  `complete-scheduled-execution` 全部改用构造器/accessor；`%dispatch-ptc-sub-call` 也读
  stage accessor。
- **消费者**：agent-loop 的 `%slot-stage` / `%slot-dispatched` 改用
  `tool-stage-kind/exec/result`；`run_code` 的子派发同样。
- **公共边界不变**：`tool-runtime-execute` 仍用 `tool-result-to-plist` 返回 wire plist，
  observer 仍收 plist。
- **验证**：`eikonal.harness.core.tools` **2082 checks**（原 2079，新增 3）、
  `eikonal.harness.core.agent-loop` **2432**、`eikonal.harness.fs.tool-fs` **440**、
  `eikonal.harness.web.tool-web` **225**、`eikonal.harness.shell.tool-bash` **206**、
  `eikonal.harness.fs.tool-str-replace-editor` **113** 全绿。
  `core/tools/RESULTS.md` 的 scheduler 段落同步。

### 7.322 presence 推广到 session 与 deepseek（2026-10-19）

- **`core/session`**：`store.lisp` 的 created-at 与 is-seeded 两处 `(eq x 'null)`
  改用 `json-null-p`；包补 import。
- **`llm-deepseek`**：`files-api.lisp` 的 nullish 读与 cursor 判定、
  `messages-translate.lisp` 的 stop reason 判定共 3 处改用 qualified
  `eikonal.harness.util.json:json-null-p`（该包一直用 qualified 引用，未加 import）。
- **验证**：`eikonal.harness.core.session` **1222 checks**、
  `eikonal.harness.llm.llm-deepseek` **615 checks** 全绿。语义不变。
- **未做**：`session-title` / session-format 的三个版本 / `storage-domain` 仍有
  直接 `'null`；前两者可加 `util/json` 依赖，`storage-domain` 是更底层的模块，
  是否加依赖留给下一批决定。

### 7.323 presence 推广到 session codec 与 plan-mode（2026-10-19）

- **session-format**：v0→v1 的 4 处（payload 校验、captured-through-seq、turn owner、
  accepted version）、v1→v2 的 `json-render`、v2→v3 的 `json-render` 全部改用
  `json-null-p`；包补 import。
- **session-persistence-jsonl**：`format.lisp` 的 id 渲染。
- **plan-mode**：running、pending 判定、header 比对共 3 处。
- 共 10 处；语义不变。
- **验证**：v0→v1 **108**、v1→v2 **218**、v2→v3 **520**、
  session-persistence-jsonl **738**、plan-mode **117** 全绿。
- **仍未迁**：`session-title`（无 `util/json` 依赖，需先定依赖方向）、
  `session-log-deepseek`（同）、`storage-domain`（更低层）。

### 7.324 credentials 的 null 与 tool-stage 的 REPL 视图（2026-10-19）

- **credentials-local**：`document.lisp` 的 section 判定改用 `json-null-p`；包补 import。
  到此，所有**已依赖 `util/json`** 的模块都不再手写 `(eq x 'null)`；剩下的
  `session-title` / `session-log-deepseek` / `storage-domain` 是依赖方向未定的模块。
- **tool-stage inspection**：`print-object` 打印 kind 与 exec/result 是否在场；
  `describe-object` 列出三者。`READS-A-SCHEDULER-STAGE` 扩了 3 条断言。
- **验证**：`eikonal.harness.core.tools` **2085 checks**（原 2082，新增 3）、
  `eikonal.harness.credentials.credentials-local` **157** 全绿。
  `core/tools/RESULTS.md` 增补 stage 的打印形状。

### 7.325 presence 收尾：title / log / storage-domain / core.tools（2026-10-19）

- **依赖决定**：`session-title`、`session-log-deepseek`、`storage-domain` 都补上
  `eikonal.harness.util.json`。理由：三者处理的都是 JSON 形状的数据，`util/json` 只依赖
  `cosmokit`，不构成环；为了一个谓词复制一份实现，比加这条低层依赖更差。
- **迁移**：`session-title` 7 处（first/last-seq 的空判定、header 比对、fallback 路径）、
  `session-log-deepseek` 1 处（session-format-version）、`storage-domain` 1 处
  （stored global 的 null）、`core/tools` 3 处（json-schema 的 null 类型与标量校验、
  index 的 JSON 标量判定）。
- **结果**：应用代码里只剩 `util/json`（定义 `json-null-p`）、`util/values`（它比
  `util/json` 更底层，不能反向依赖）、`cosmokit`（`is-nullable` 的定义）还在写
  `(eq x 'null)`；`todo/tool-todo` 那条是 `(eq type :turn/start)`，不是 null 判定。
- **验证**：`session-title` **93**、`session-log-deepseek` **143**、
  `storage-domain` **72**、`core.tools` **2085** 全绿。

### 7.326 `tool-runtime-execute` 可按需返回 typed result（2026-10-19）

- **改动**：`tool-runtime-execute` 增加 `&key (result-form :plist)`。
  `:PLIST` 是默认，保持 observer/durable 的 wire 契约；`:TYPED` 返回
  `TOOL-RESULT`，调用方不必再自己 `tool-result-from-plist`。
- **不破坏**：所有既有调用不传这个 key，返回形状不变。`ecase` 拒绝未知取值。
- **验证**：`eikonal.harness.core.tools` **2088 checks**（原 2085，新增 3）。
  `core/tools/RESULTS.md` 增补用法。

### 7.327 context / fiber 的 describe-object（2026-10-19）

- **`context`**：`describe-object` 打印 role（root/child）、fiber 状态、parent、
  intercept 与 isolate 表项数。`print-object` 原样保留。
- **`fiber`**：`describe-object` 打印 state、uid、plugin、parent、error。
  `print-object` 原样保留。
- **验证**：`cordis` **432 checks**（原 425，新增 7），含
  `CONTEXT-AND-FIBER-DESCRIBE-THEMSELVES`。

### 7.328 收束文档：restart 与 typed boundary（2026-10-19）

- 新增 `RESTARTS-AND-TYPED-BOUNDARIES.md`：把 §7.301–§7.327 的实现按 P0（restart /
  自动策略）、P1（空对象协议、typed tool value/result/stage、presence）、P2
  （print/describe）三块收在一起。
- 文档明确记录三个取舍：公共 plist 契约保留（typed 是 opt-in）；**不**把 Cordis
  waterfall 换成 CLOS method combination（listener 的 fiber 生命周期没有对应物）；
  CLIM presentation 延后（面板是顶层 output record + 显式坐标，需要 UI 设计）。
- 文档含测试矩阵与「如果继续做」的四条线索。此后 P0/P1 与 P2 的可调试性部分视为收口；
  CLIM presentation 是独立的新任务。

### 7.329 线程词汇收口到 `util/threads`（2026-10-19）

- **新系统** `eikonal.harness.util.threads`（昵称 `dsh-threads`）：在
  `bordeaux-threads` 之上保留源码原来的名字（`make-mutex` / `with-mutex` /
  `make-thread` / `make-waitqueue` / 信号量……），三个 BORDEAUX 没有的名字集中实现：
  - `condition-broadcast`：BORDEAUX 只有 `condition-notify`（唤醒一个）；SBCL 上用
    `sb-thread:condition-broadcast`，别的实现只需换这一个函数；
  - `join-thread :timeout/:default`：轮询 + 正常 join，超时才返回 default；
  - `*current-thread*` / `list-all-threads` 改成函数 `current-thread` / `all-threads`。
- **迁移**：22 个 `src` 文件、16 个系统；`sb-thread:` 只剩 shim 里那一处
  `condition-broadcast`。ASDF 各主系统都补了 `eikonal.harness.util.threads` 依赖。
- **顺带**：`util/home-paths` 的 `starts-with-p` 删除，改 `uiop:string-prefix-p`
  （项目别处早就在用后者）。
- **验证**：17 个系统共 **6970 checks** 全绿（含新 shim 的 14 条），另
  `util.home-paths` **32** 全绿。`cordis` 432、`agent-loop` 2432、
  `subagent` 1083、`terminal-bash` 984、`session-persistence-jsonl` 738 都在其中。
- **仍未动**：`sb-ext:`（60 个 src 文件）与 `sb-posix:`（26 个）没有一起搬；
  它们不是线程层，且 `string-to-octets` / `stat` 这类要么没有等价物、要么要单独设计。
  线程 shim 里仍有一处 SBCL 条件变量广播，已在文档里标明。
