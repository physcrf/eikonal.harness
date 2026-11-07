# 上游漂移清单：upgrade-guide 对照移植实现

> **冻结（2026-11-07）**：上游同步已按
> [`upstream-strategy.md`](upstream-strategy.md) 冻结，Lisp 树是唯一真源；本文
> 只作历史快照保留，不再更新、也不再作为门禁依据。
>
> **历史快照（2026-11-07 注）**：本文记录 2026-10-30/31 的核对结果与当时的
> `文件:行`；RETIRE 清零过程中删除了 `boot/minimal-driver`、`boot/plugin-manager`、
> `llm.llm-deepseek-account`、`subagent-acp/codex` 等系统，文中部分路径已不存在。
> 结论与决策点仍可用于对照，但复跑证据时要先确认文件是否还在。

> 状态：**2026-10-30 收敛完成**——45 项全部定级，必改 0 条（13 已覆盖 / 8 部分覆盖 / 24 不适用）；§11 是修复日志，§12 是剩余项的依赖与决策点，§13 是最终验证记录。配套：[`upstream-upgrade-guides.md`](upstream-upgrade-guides.md)（指南整理）。
> 上游：`_reference/deepseek-harness` @ `ce7073d5`（`dsh-v0.2.2-alpha.2-351`）。
> 移植：`eikonal.harness`（Common Lisp），对应 `docs/upstream-upgrade-guides.md` §10 的目录映射。
> 口径：**必改**＝未实现或与上游冲突；**部分覆盖**＝有实现但缺指南中的硬要求；
> **已覆盖**＝行为一致（含命名不同）；**不适用**＝该子系统未移植或概念无关。
> 工作量：S（<1 天）/ M（1–3 天）/ L（>3 天）。证据一律给 `文件:行`。
> 覆盖：43 条指南 + 2 项「无指南」变更 = 45 项，结论见 §1。

## 0. 方法与边界

- 逐条读指南的「变更 / 迁移」，在移植树里按标识符（kebab-case）定位实现，再读代码确认行为。
- 覆盖 `docs/upgrade-guide/` 的 43 条中落在移植面上的部分，外加 §8 的两项「无指南」变更。
- 客户端 UI（`client/*`）在移植里没有对应目录，相关条目按「不适用」处理并注明依据。
- 只读核对，不改代码、不跑测试；每一行都可由给出的 `文件:行` 复现。

## 1. 结论速览

43 条指南 + 2 项无指南变更，结论分布：

| 结论 | 条数 | 条目 |
|---|---|---|
| **必改** | 0 | — |
| **部分覆盖** | 4 | `schedule-remote-host-tasks`（存储 v2 已移植，远端 API 未做）、`attachment-read-access`、`auto-review-shutdown`、`sdk-minimal-checkpoints` |
| **已覆盖** | 17 | `bundle 平台准入`（目录 platforms/listedByDefault、安装前拒绝）、`model-listing-refresh`（刷新循环与 `llm/models-updated` 已落地）、`auto-review-user-sources`（装配/拦截/决策表/插件已落地）、`schedule-agent-tools`（运行时与组合入口已接通）、`session-projection-handles`、`ptc-caller-cancellation`、`llm-request-purpose-declarations`、`session-store-writes`（见 §11）、`apply_patch`/`fs-patch`（move 以 write+delete 实现，见 §11）、`tool-executor-plugins`（`dsh-tools/pipeline` 子路径在 CL 无对应概念）、`conditional-tools`、`independent-session-forks`、`ptc-script-format`（Node provider 属未移植层）、`official-bundle-lists`（表内容仍落后）、`generated-worktree-names`、`web-fetch-private-destinations`、`approval-projection-dependency` |
| **不适用** | 24 | 客户端 UI 5、CUA 5、pi-ai 3、SDK 2、会话 2、Web/平台 5、其它 2（角标、Forge），逐条理由见 §9 |

早期最危险的三条（都属于「静默跑错」而非缺功能）**都已修复**，见 §11：

1. `session-store-writes`：写门禁、setup 位置、`session/created` 期间的 `agents.get` 曾与上游相反；现在发布拆两阶段、写入门禁、权限默认值在 `agent/created`、离店写权由延迟收尾实现。
2. `llm-request-purpose-declarations`：生产方传字符串、消费方比关键字曾恒 NIL；`purpose-named-p` 按名字比较后两种拼写都工作，压缩头与 thinking 抑制恢复。
3. `tool-executor-plugins`：`mode` 与 `maxParallelSubCalls` 已拒、执行器独立成启动必需插件、PTC 执行器硬注入运行时。

当前剩余缺口集中在 **schedule 的投递/远端**、**auto-review 的拦截/装配**，以及若干依赖 Host/Web/client 层的半移植项；它们都是未接线的功能面，不会静默跑错。

## 2. 工具与执行器

| 条目 | 结论 | 上游要求 | 移植现状（证据） | 工作量 |
|---|---|---|---|---|
| `tool-executor-plugins` | 已覆盖 | tools 拒绝 `mode`/`maxParallelSubCalls`；执行器是独立插件且为启动必需；并行度归 PTC 执行器；`ToolExecutionPipeline` 从 `dsh-tools/pipeline` 导入 | tools 配置显式拒绝两个已移除字段（`core/tools/src/index.lisp:502-512`）；执行器独立成插件、启用的执行器行进启动审计（`boot/app-boot/src/audit.lisp:88-98`）；无内建 native 回退，卸载后留空（`core/tools/src/executor.lisp:86-110`）；cap 归 PTC 执行器配置（`core/tool-executor-ptc/src/index.lisp`）；PTC 执行器硬注入 `ptcRuntime`（同文件 inject 列表）。唯一差异：`dsh-tools/pipeline` 的导入子路径在 CL 没有对应概念，`execute-tool-batch` 仍从主包导出，且移植没有 `ToolExecutionPipeline` 类（分阶段函数在 index/executor 里） | —（已完成） |
| `conditional-tools` | 已覆盖 | `when` 条件、每步一次 `ResolvedToolSet`、assemble 不带 tools、集合外 `UNKNOWN_TOOL`、`exit_plan_mode` 条件声明、条件抛错 `TOOL_ACTIVATION_FAILED` | 主体已实现（`core/tools/src/index.lisp:1432-1440`、`:1199-1226`、`:1244-1258`；`core/agent-loop/src/agent.lisp:370`；`core/system-prompt/src/index.lisp:784-812`；`plan/plan-mode/src/index.lisp:373-374`）。缺口 A/B 已修（§11）：SDK 段落与 `run_code` 绑定改由步骤准入集构建、子调用带 `:tool-set`，`turn/end` 保留 `TOOL_ACTIVATION_FAILED`。剩余已知收窄：条件只允许同步谓词（`:1211-1212`），无事件循环的宿主里可能退化为阻塞调用 | S |
| `ptc-script-format` | 已覆盖 | `programFormat` 加 `script`；`retainsState` 取代 repl 推断；Node `vm-script` + `scriptPersistence` | 接缝已改：`ptc-runtime-program-format` 文档列出 `:script`，新增 `ptc-runtime-retains-state`（基类答 NIL，保留状态的提供方覆盖并继续实现 release）；渲染器与 schema flavor 改为「只有 `:function-body` 才用函数体文案」，`:script` 与 `:repl` 共用「program to execute」文案（`core/tools/src/ts-types.lisp`、`core/tools/src/index.lisp` 的 `resolve-flavor`）。**未做**：Node 的 `executionMode: vm-script` 与 `scriptPersistence` 属 provider 层，本仓没有 provider 类，归入未移植 | —（接缝已完成） |
| `ptc-caller-cancellation` | 已覆盖 | 调用方取消的 `run_code` → `ABORTED` + `Error: tool call aborted`，不带诊断；`turn/end` 记 `kind: aborted` | 已修（§11）：`%run-code-program` 在「运行时报 `:kind :abort` 且调用方 signal 已中止」时返回空成功输出，dispatcher 升级为 `tool-aborted-result`（`core/tools/src/index.lisp:2613-2626`）；无调用方取消的 abort 仍是 `CODE_RUN_FAILED`。用例 `a-caller-cancellation-of-a-running-program-reports-aborted` 钉住 `ABORTED` 与无诊断文案；`turn/end` 的 `:kind :aborted` 由 agent-loop 覆盖 | —（已完成） |

补充：

- **本域最危险的是执行器配置面**：`maxParallelSubCalls` 没被拒、PTC 并行度留在 tools、没有执行器还能启动并静默回退 native。旧的 `:mode :ptc` 组合会“加载成功但按 native 跑”，错误从启动期滑到运行期。
- `conditional-tools` 的缺口是**半覆盖**：声明面（`when`）对了，绑定面（PTC/SDK）没跟上，所以条件工具在程序内调用会被判 `UNKNOWN_TOOL`；同时 `TOOL_ACTIVATION_FAILED` 在持久 `turn/end` 里丢成 `UNKNOWN`。
- 移植对条件函数的约束比上游窄（只允许同步谓词，`core/tools/src/index.lisp:1211-1212`），在无事件循环的宿主里可退化为阻塞调用——属已知收窄，不是缺项。

## 3. 会话与附件

| 条目 | 结论 | 上游要求 | 移植现状（证据） | 工作量 |
|---|---|---|---|---|
| `session-store-writes` | 已覆盖 | 写入只在 enter 后、detach 前；创建监听器不能写；setup 在 `session/created` 之后且期间 `agents.get` 为空；setup 失败保留历史、同 id 须 resume；权限默认值在 `agent/created` | 已完成（§11）：`session-not-published-error` + `published` 门禁；发布拆「会话阶段 → setup → 代理阶段」；权限默认值迁到 `agent/created`；`durable-retention` 用 jsonl 验证失败保留与 resume；detach 保留 tombstone（弱键、清引用）使离店后追加被拒，dispose 在回合内把 handle close/detach 挂到 `pending-teardown`，由 phase 回到 idle 时执行，回合收尾的 `turn/end` 因此先落盘 | —（已完成） |
| `session-projection-handles` | 已覆盖 | registration 返回可保留 handle；消费者改用 owner service/handle；`stateOf` 降级 | 已完成：`register` 返回 handle；13 个包的**主路径**改为 handle 或 owner 服务（`permission-presets`、`tool-present`、`agent-instructions`、`tool-goal`、`session-title`、`plan-mode`、`working-directory`、`sandbox-policy`、`llm-retry`、`terminal-bash`、`time-context`、`goal`、`agent-preset-registry`），`tool-subagent` 的共享单元与 `agent-loop` 的 inbox 用「注册实例 → handle」的配对缓存。注册表 `stateOf` 只作为无 agents 组合的兼容回落保留，与上游「deprecated 但仍可用」一致 | —（已完成） |
| `new-session-blank-reuse` | 不适用 | 复用工作区空白 Session | 规则住在 `uiWorkspace.startSession` 一类 Host/Web 面，移植没有（全仓无 `startSession`/`openWorkspace`；`workspace/workspace/src/entity.lisp:23-77` 只有记录列表） | —（移植 Host 控制器时 M） |
| `independent-session-forks` | 已覆盖 | 普通 fork 省略 `parentSession`，不再算子代理 | `session-store-fork` 不再写 `:parent-session`，只保留 `:cwd` 与 `:is-seeded`（`core/session/src/store.lisp:490-515`）；子代理侧的自有记录不变（`subagent/subagent/src/child-agent.lisp:224-238`）；旧 reader 的 V4 告警仍在（`session/session-format-v3-to-v4/src/migration.lisp:293-298`），fork 用例改为断言无父（`core/session/tests/fork.lisp`） | —（已完成） |
| `session-follow-activation` | 不适用 | `session.follow` 省略 `activate` 不再唤醒冷 Agent | follow 属于 `api/session-controller` + webserver 的 RPC 面，两者都未移植（全仓无 `session/follow`/`follow-session`） | —（移植 API 控制器时 M） |
| `attachment-read-access` | 部分覆盖 | 读图收完整 `ImageAttachmentRef` 并逐字段校验；不查 Session 关联 | 存储侧已对齐（§11）：`probe-image` 现在真的读 PNG/JPEG/GIF/WebP 头（几何、alpha、acTL 动画、元数据块），`read-image-file` 把 mediaType/bytes/width/height 与引用比对，不符即 `ATTACHMENT_CORRUPT`。**剩余**：`session/attachment` 的 wire 处理函数与 client `readAttachment` 在本仓不存在（api/webserver 未移植），所以「不再查 Session 关联」这半无对象；请求图路径仍依赖未移植的 `detect-image`（全解码），写图暂不可用 | S（存储侧已完成）/ M（接 RPC） |
| `approval-projection-dependency` | 已覆盖 | ApprovalService 依赖 `sessionProjections`，激活即注册，不回退全日志扫描 | `interaction/user-approval/src/index.lisp:270-297`（inject + 注册 `approvalState` + 句柄读），`.asd:27` 带依赖，无倒扫 fallback | —（无需改动） |
| `auto-review-shutdown` | 部分覆盖 | 关闭保留 Auto 策略；运行中移除插件才切 Full access；已存 Auto Session 重开须验证集成 | “重开验证”已落：`interaction/permission-presets/src/index.lisp:486-503`（`auto-preset-without-integration-error`）、`:640-641` 触发，测试 `tests/suite.lisp:479-537`；“关闭/移除”仍没有对象——auto-review 现在编译 package/policy/decision/classification（`experimental/auto-review/eikonal.harness.experimental.auto-review.asd:20-24`），但插件/拦截器尚未移植，没有可关闭的生命周期 | M |
| `auto-review-user-sources` | 已覆盖 | `source.kind==='user'` 即任务指令（不再要求 rpcId）；角色词 `user-instruction`；创建 prompt 归从属角色；约束单独归类 | 已完成：分类（`classification.lisp`）、请求装配（`assembly.lisp`：surface 历史 + 请求头 schema + 待审 native 调用校验）、拦截器（`interceptor.lisp`：`read-review-decision`、`classify-risk`、`review-exec` 的 allow/ask/deny/failure 决策表、never/ask 策略分支）、插件 `experimental-auto-review`（inject 六服务、pre-execute prepend、Auto 准入、关闭迁移）。测试含 scripted adapter 的 `classify-risk` 端到端（请求 purpose/system/session 与不回写会话日志）。**未测**：完整组合里 approval 询问流的端到端 | —（已完成） |

## 4. LLM 与模型目录

| 条目 | 结论 | 上游要求 | 移植现状（证据） | 工作量 |
|---|---|---|---|---|
| `pi-ai-model-catalog` | 不适用 | pi-ai 1.3.0 删模型 ID、降容量 | 无 `llm-pi-ai`：`boot/standard-driver/src/tree.lisp:98` 明写该适配器不在移植内；目录里没有这些 provider，无可删条目 | — |
| `pi-ai-protocol-replay` | 不适用 | 协议端点、推理选项、思考历史回放、无效工具参数处理 | 改动落点全在 `llm-pi-ai`（`stream.ts`/`replay.ts`），该包未移植；移植的 `MALFORMED_RESPONSE` 只用于 wire 形状错误（`llm/llm-deepseek/src/messages-adapter.lisp:47-64`） | — |
| `pi-ai-default-capacities` | 不适用 | 未描述容量的模型继承 1M/128k | 无 pi-ai 容量继承层；移植唯一路由的默认值是 DeepSeek 的 1,000,000/256,000（`llm/llm-deepseek/src/common-constants.lisp:41,44`），与上游 deepseek 默认一致 | — |
| `model-listing-refresh` | 已覆盖 | 首次使用后后台刷新；`modelsMaxAgeMs` 默认 10 分钟、`0` 每次刷；失败保留上次列表与角标；消费方提供 `settings()`/`changed()`；`dispose()` 收尾 | 已完成：`cache.lisp` 的单飞/代际/失败告警，新增 `refresh.lisp`（`refresh-tick`：首载/过期刷新/登出跳过；`refresh-loop-start/stop` 后台线程；成功后 `llm/models-updated` 通知；`install-account-refresh` 随 fiber 停止）。测试用注入 fetch 覆盖首载、未过期、零 max-age、登出、失败保列表、后台停止。**未做**：真实账号服务的 token 交换与 `/models` HTTP（明确未移植，由调用方注入） | —（已完成） |
| `reasoning-body-props` | 不适用 | reasoning body 的 `text`/`rawText` 拆分 | 无客户端 UI（`log.md:227` 明确不做 `client/*`），无槽位消费方 | — |
| `llm-request-purpose-declarations` | 已覆盖 | purpose 改为生产方类型声明；运行时字符串含义不变 | 已修（§11）：新增 `purpose-named-p`（`llm/llm-deepseek/src/common-types.lisp:336-352`，按名字、大小写不敏感，同时接受 wire 字符串与关键字），四处比较改用它（`chat-adapter.lisp:292`、`messages-adapter.lisp:183`、`chat-serialize.lisp:72`、`messages-serialize.lisp:292`）；`deepseek-llm-api-extensions` 的 `purpose` 文档改为开放词表。用例覆盖字符串 `"compaction"` 带压缩头、字符串 `"session-title"` 抑制 thinking（两条协议） | —（已完成） |
| `model-badge-package-removal` | 不适用 | 删 1017 角标包，角标由 `/models` 的 `client_metadata` 下发 | 无 1017 包可删（grep 只命中本仓笔记）。数据通路已补（§11）：`badge-of` 解码 `client_metadata` 的角标，目录与 `catalog-model-info` 携带 `:badge`；缺的只是客户端消费方 | —（恢复客户端时 S） |

## 5. Schedule

两条 0.2.2 指南是同一件事的两面（模型工具面 + 宿主服务面），移植侧两处都停在更早的版本上，且互为前提——只改 schema 没有服务可落，只做服务则工具仍按 Session 绑。建议一起做。

| 条目 | 结论 | 上游要求 | 移植现状（证据） | 工作量 |
|---|---|---|---|---|
| `schedule-agent-tools` | 已覆盖 | `create/list/view/edit` 四工具；`create` 只收 `title/prompt/rrule/target`；`list` 分页；按 id 管宿主全部任务；子 agent 拒绝 | 已完成：四工具（`tool-schedule/src/host-tools.lisp`）、分页、`edit` 的 update/delete + `expected-revision`、子 agent 拒绝文案、`tool:schedule` 授权段；`schedule-runtime` 提供投递（`this_session`/`new_once`/`new`、按 timing 推进、失败重试），`register-schedule-composition` 一次装好 store + runtime + 四工具 + 授权段 | —（已完成） |
| `schedule-remote-host-tasks` | 部分覆盖 | 宿主级服务 + 七种 `timing` + `list/catalog/view/history/run` + `paused/ended` + 存储 v2（首次 v2 写入后 v1 拒开） | 已移植（§5）：宿主任务记录、service、分页、七种 timing、RRULE，以及**持久化 v2**（`file-store.lisp`：单文档、原子替换、读 v1 的 session 绑定记录、未知版本拒绝）。**未做**：远端 `schedule/create`/`schedule/edit` 传输（本仓无 Host/Remote 层），`history`/`run` 的投递依赖也未接 | L（剩远端） |

补充：

- 移植仓 `log.md:936-937` 自己记了「schedule 只有决策函数与工具面，没有 service 与 sessionController」——与本次核对一致，属于**已知未移植层**，不是新发现的回归。
- 做的时候建议顺序：先定宿主级 service 的边界（谁持有存储、`target` 如何解析投递），再把 `timing` 收成带类型记录并升 v2，最后换工具 schema 与文案；否则工具先改会没有落点。

## 6. SDK

| 条目 | 结论 | 上游要求 | 移植现状（证据） | 工作量 |
|---|---|---|---|---|
| `sdk-run-commands` | 不适用 | `run()` 识别原生命令、总是返回 `RunResult`；`session/query` 统一输入 | 移植只有 JSON-RPC 行传输（`sdk/protocol/src/package.lisp:11-15`、`src/transport.lisp:112-388`），SDK client/server 层未移植；无 `run()`、`RunResult`、`session/query` | —（随 SDK 层补，M–L） |
| `sdk-minimal-checkpoints` | 部分覆盖 | 检查点失败即停止模型与工具调度 | 插件本身已 fail-closed（`session/session-checkpoint-policy/src/index.lisp:81-121`，取消中返回 aborted-before-dispatch），但 **sdk-minimal 树没挂这一行**（`boot/minimal/src/tree.lisp:92-169`），且该树没有持久化后端（`:40-46`）；该行只出现在标准树（`boot/standard-driver/src/tree.lisp:252`） | M |
| `sdk-desktop-context` | 不适用 | sdk profile 带 `present`、`ask_user_question`、定时任务工具、文件引用与时间上下文 | 移植没有 sdk profile / sdk-app bundle（`boot/` 只有 minimal 与 standard-driver）；`present`/`tool-ask-user` 只挂标准树（`boot/standard-driver/src/tree.lisp:392,395`）；`context/time-context` 系统存在但无人挂载 | —（S–M） |

## 7. Web / 宿主 / 平台

| 条目 | 结论 | 上游要求 | 移植现状（证据） | 工作量 |
|---|---|---|---|---|
| `webserver-index-peer` | 不适用 | `renderIndex(html, peer)`、`collectIndexInjections(peer)` | 没有 webserver 面：`experimental/webhook-github/src/body.lisp:10` 明写未移植；`api/remote-access/src/index.lisp:142` 能算页面访问基线但没有消费者；`boot/app-boot/src/audit.lisp:89` 只是把 “webserver” 留在启动审计名单里 | —（日后移植 M） |
| `web-fetch-private-destinations` | 已覆盖 | 不再拦截私网；不导出 resolver，构造只收 limits | 只收 limits + 传输缝（`web/web-fetch-http/src/provider.lisp:72-82`），抓取无地址预检（`:155-159`），`WEB_BLOCKED_URL` 只用于 URL 内嵌凭据（`src/policy.lisp:129-137`）。残留已清：头注释改写为「不再解析地址」，`#:system-resolver` 悬空导出删除 | S |
| `web-file-downloads` | 不适用 | Web `canSaveAs` 恒 false，Desktop 才另存为 | 无文件动作服务、无 Web/Desktop 宿主；`apps/` 只有 cli，`host/` 只有 open-in-app | —（移植该层时 L） |
| `node-24` | 不适用 | Node ≥ 24.9 | 纯 CL 工程，无 package.json/scripts；唯一 Node 痕迹是上游符号链接 | —（若加 Node 宿主脚本再 pin） |
| `official-bundle-lists` | 已覆盖 | 7 个名字从 app-boot 迁到 official-bundles，app-boot 只消费 | 三张表已迁到 `util/official-bundles/src/index.lisp:22-48`（含 docstring），app-boot 改为 `:import-from`（`boot/app-boot/src/package.lisp:9-14`）并删掉搬走与悬空的 8 个导出，系统依赖补上（`boot/app-boot/...asd:46-49`）；新表由 official-bundles 自己的用例覆盖。仍落后：on-demand 2 项 vs 上游 3 项（缺 `cua-bundle`）、optional 2 vs 15——属数据同步，另行处理 | M（已完成） |
| `persistent-terminal-controls` | 不适用 | 持久终端开关移到 profile | 无该 bundle、无插件页；持久 bash 是 minimal 树的常驻行（`boot/minimal/src/tree.lisp:146`） | —（做成可选 bundle 时 M） |
| `built-in-japanese` | 不适用 | 内置 locale 与第三方同 id 冲突 | 无 locale 子系统与字典注册表；本地化是 bundle 数据字段（`util/official-bundles/src/index.lisp:30-33`） | — |
| `headless-policy-composition` | 不适用 | 禁用 headless-startup 的 overlay 须移除 `sandbox-policy` 的 inject 依赖 | 无 headless-startup 插件/overlay；`sandbox-policy` 只 inject session-projections（`sandbox/sandbox-policy/src/index.lisp:205`），策略值由树行直接给（`boot/minimal/src/tree.lisp:116-117`） | — |

## 8. 文件系统与插件平台（无指南的两项 + worktree）

| 条目 | 结论 | 上游要求 | 移植现状（证据） | 工作量 |
|---|---|---|---|---|
| `apply_patch` / `fs-patch` | 已覆盖 | 纯库、工具、守卫、move | 全部打通：`fs/delete-intent` 门禁、`fs/fs-patch` 解析/应用、plan/preflight、commit（按序、失败即停、不回滚）、工具面（opt-in、schema/render、提示段）。**move** 以「写目标 + 删源」实现（不新增 `file-system-move` seam）：目标走 `fs/write-intent` 的 create-if-absent、源走 `fs/delete-intent` 的版本守卫；源在中途消失时目标已发布、消息写明「destination … was written, source … remains」，与上游的部分结果一致 | —（已完成） |
| bundle 平台准入 | 已覆盖 | `dsh.bundle.platforms` 清单字段；加载前断言平台，不支持进 `skippedBundles`；plugin-manager 返回 `unsupported-platform`；目录带 `platforms`/`listedByDefault` 默认隐藏 | 已完成：app-boot 清单平台判定与 `skipped-bundles`（此前）；本轮补齐目录侧：`+official-on-demand-catalog+` 增加 cua-bundle（`platforms '("darwin")`、`listed-by-default nil`），新增 `official-bundle-platforms`/`official-bundle-platform-supported-p`/`official-bundle-listed-by-default`、`*host-platform*`；plugin-manager 新增 `unsupported-bundle-platform-error`（code `:unsupported-platform`，报文与上游一致）与 `assert-bundle-platform`，`make-plugin-command-deps` 在 install 前断言平台（可用 `:platform` 注入）。测试覆盖：目录元数据、darwin/linux 准入、隐藏默认、安装拒绝与放行。**未做**：完整 `listBundles` 的 BundleInfo 管理面（本仓无 Web 插件管理 UI） | —（已完成） |
| `generated-worktree-names` | 已覆盖 | 省略 name 时生成 `dsh-<Session UUID 前 8 位>-<4 位随机 hex>`，默认前缀 `dsh-` | 新增 `generated-worktree-name`（`experimental/worktree/src/index.lisp`）：按 8-4-4-4-12 形状找 Session id 里第一个 UUID，取前 8 位加 4 位随机 hex；无 UUID 时用 8 位随机 hex；默认前缀改为 `dsh-`（同名默认值在 `config.lisp` 也同步）。`resolve-worktree-spec` 接受 `:session-id`，`create-worktree` 将来接线时传入。注意：worktree 的 service 层仍未移植，`resolve-worktree-request` 在未编译的 `config.lisp` 里（陈旧副本），端到端只能等 service 移植。另：`experimental/tool-worktree` 既未依赖 worktree 系统、也未 import `worktree-service-create`，该工具当前不可用——属既有缺口，记此备查 | —（已完成） |

补充（前两项的边界，容易踩）：

- HEAD 的 `apply_patch` 是 **opt-in**：`packages/bundle/base/cordis.patch.yml:296-299` 与 `web-app/presets/standard.patch.yml:29-31` 都是 `applyPatch: false`，`docs/tool-catalog.zh.md:37` 也写了发行组合保持关闭。所以「移植要不要默认开」不跟上游，跟着自己的 preset 走；要对齐的只是**能力**（parser + 工具 + 守卫）。
- fs 的缺口比“缺 apply_patch 工具”深一层：seam 里根本没有 delete/move，也没有 `fs/delete-intent`。先补 seam 与后端，再谈 parser 与工具，顺序反了会返工。

## 9. 不适用条目与理由

「不适用」分三种，别混：**（i）移植本来就是纯后端**、**（ii）上游子系统在移植里没有骨架**、**（iii）有骨架但没有消费者**。第三种最容易被误判成已覆盖。

| 组 | 条目 | 理由 |
|---|---|---|
| 客户端 UI（i） | `context-menu-services`、`context-menu-target`、`file-drag-callbacks`、`web-file-downloads`、`reasoning-body-props` | 移植不做 `client/*`（`log.md:227`），无 slots/React/fileDrag/menus 层；`experimental/client-ui-cot-translation` 只有 host 侧偏好解析 |
| CUA（ii） | `cua-consent-storage`、`cua-preset-scope`、`cua-relative-coordinates`、`computer-use-helper-permissions`、`cua-bundle-id-consent` | `computer-use/computer-use/src/index.lisp:1-50` 只有 provider 独占槽 + disposer，`.asd` 自述驱动与工具未移植；无 helper、无原生构建、无授权模型 |
| Forge（ii） | `forge-git-permissions` | 全树无 forge（`grep -i forge` 只命中 “forget”） |
| Web 宿主（ii） | `webserver-index-peer` | 无 webserver 面（`experimental/webhook-github/src/body.lisp:10`）；`api/remote-access` 有基线计算但无消费者 |
| 平台（i） | `node-24` | 纯 CL 工程，无 Node 包管理 |
| 平台（ii） | `built-in-japanese`、`persistent-terminal-controls`、`headless-policy-composition` | 无 locale 注册表、无可开关的终端 bundle、无 headless-startup 插件 |
| LLM 适配（ii） | `pi-ai-model-catalog`、`pi-ai-protocol-replay`、`pi-ai-default-capacities` | 无 `llm-pi-ai`（`boot/standard-driver/src/tree.lisp:98` 明说）；唯一路由是 DeepSeek |
| SDK（ii） | `sdk-run-commands`、`sdk-desktop-context` | SDK client/server 层未移植（`sdk/protocol/src/package.lisp:11-15`）；无 sdk profile |
| 会话（ii） | `new-session-blank-reuse`、`session-follow-activation` | 规则住在未移植的 Host/Web 控制器（`uiWorkspace.startSession`、`session.follow` 的 RPC 面）；`workspace` 只有记录列表，`api/` 无 session-controller |
| 角标（iii） | `model-badge-package-removal` | 没有 1017 包可删（grep 只命中本仓笔记）。数据通路已补：`client_metadata.badge` → 目录 `:badge` → `catalog-model-info`（§11），但移植仍无客户端消费方，选择器恢复时直接可用 | —（恢复客户端时 S） |

## 10. 建议顺序

按「静默错误 > 契约冲突 > 能力缺口 > 大块重做」排：

| 序 | 项 | 为什么先做 | 量 |
|---|---|---|---|
| 1 | `llm-request-purpose-declarations` 的拼写统一 | 现在 `(eq "compaction" :compaction)` 恒 NIL：压缩头不发、标题调用不抑制 thinking；无报错、无测试红 | S |
| 2 | `ptc-caller-cancellation` | 用户取消被记成程序失败，分类码错 | S |
| 3 | `tool-executor-plugins` 的配置面 | `:mode :ptc` 静默按 native 跑；`maxParallelSubCalls` 仍在 tools；无执行器还能启动 | M |
| 4 | `conditional-tools` 的绑定面 | 条件工具在 PTC 程序内被判 `UNKNOWN_TOOL`；`TOOL_ACTIVATION_FAILED` 丢成 `UNKNOWN` | S |
| 5 | `model-listing-refresh` | 缺空闲刷新/通知/badges；顺带决定 account 路由是否进 standard driver | M |
| 6 | `official-bundle-lists` 收尾 | 悬空导出（引用即 unbound）+ 三张表位置 | M |
| 7 | bundle 平台准入 | 平台字段与 `skippedBundles` 从零到一 | M |
| 8 | fs delete/move seam → `fs-patch` → `apply_patch` | 唯一 L 级；顺序不能反 | L |
| 9 | Schedule 服务层 + 存储 v2 + 工具面 | 另一条 L；先定 service 边界再改 schema | L |
| 10 | 清理项 | `web-fetch` 注释与悬空导出、`generated-worktree-names` 前缀 | S |

两个跨项的提醒：

- 第 1、3、4 项都需要**跨包端到端测试**，现在的测试各自钉住了各自的拼写/行为（见 §2、§4），单包测试全绿也发现不了。
- 第 8、9 项动手前先各写一页边界说明（service 归属、存储迁移策略），再改代码；否则会像 `apply_patch` 那次一样——上游自己都在 24 小时内把「默认开启」撤回了（`ea4837abb1`）。

## 11. 修复进展

| 日期 | 项 | 改动 | 验证 |
|---|---|---|---|
| 2026-10-30 | `llm-request-purpose-declarations`（§4） | 新增 `purpose-named-p`（`llm/llm-deepseek/src/common-types.lisp`，按名字、大小写不敏感，同时接受 wire 字符串与关键字）；四处比较改用它（`chat-adapter.lisp:292`、`messages-adapter.lisp:183`、`chat-serialize.lisp:72`、`messages-serialize.lisp:292`）；`deepseek-llm-api-extensions` 的 `purpose` 文档改为开放词表 | `asdf:test-system "eikonal.harness.llm.llm-deepseek"`：622 checks，0 失败。新增用例：字符串 `"compaction"` 也带 `x-deepseek-harness-compact`；字符串 `"session-title"` 也抑制 thinking（chat 与 messages 两条协议） |
| 2026-10-30 | `ptc-caller-cancellation`（§2） | `%run-code-program` 在「运行时报 `:kind :abort` 且调用方 signal 已中止」时返回空成功输出，交给 dispatcher 的「body 已跑、信号已中止」路径升级为 `tool-aborted-result`（`core/tools/src/index.lisp:2613-2626`）；不改变「无调用方取消的 abort 仍是 `CODE_RUN_FAILED`」 | `asdf:test-system "eikonal.harness.core.tools"`：2129 checks，0 失败。新增用例：取消中的程序得 `AbortError`/`ABORTED`、`Error: tool call aborted`、无 `Captured output`/`File sandbox`；无取消的 abort 仍是 `CODE_RUN_FAILED` |
| 2026-10-30 | `conditional-tools` 缺口 A（§2） | `tool-runtime-schemas` 与 `sdk-schemas` 接受步骤准入集；SDK 段落传 `(getf context :tool-set)`；`run_code` 绑定改由 `(tool-runtime-schemas registry agent (getf exec :tool-set))` 构建；子调用的 dispatch input 带上父执行的 `:tool-set`，与步骤同一份准入 | `asdf:test-system "eikonal.harness.core.tools"`：2132 checks，0 失败。新增用例：`tool-runtime-schemas` 在有/无准入集时分别只列准入的工具与全量工具 |
| 2026-10-30 | `conditional-tools` 缺口 B（§2） | `turn/end` 的错误事实不再把 `tool-activation-error` 压成 `UNKNOWN`：保留 `TOOL_ACTIVATION_FAILED` 与其消息（`core/agent-loop/src/agent.lisp:497-511`，并导入该条件） | `asdf:test-system "eikonal.harness.core.agent-loop"`：2436 checks，0 失败（该分支与 llm-error 分支同形，暂无专属用例） |
| 2026-10-30 | `tool-executor-plugins` 部分（§2） | tools 配置现在显式拒绝已移除的 `mode`（新条件 `removed-tool-config-error`，`core/tools/src/index.lisp:502-510`）；schema 文档改为「执行形式属于组合、并行度属于 PTC 执行器」 | `asdf:test-system "eikonal.harness.core.tools"`：2132 checks，0 失败。新增用例：写 `:mode` 的组合被拒。**未做**：`maxParallelSubCalls` 仍在 tools（与 PTC 执行器配置合并会动调度语义）、无执行器时的 native 惰性回退（约 12 个测试夹具依赖它，需整体迁移）、PTC 执行器对 `ptcRuntime` 的硬注入、`dsh-tools/pipeline` 子路径 |
| 2026-10-30 | `official-bundle-lists`（§7） | 三张 profile 表（`+default-profile-bundles+`/`+optional-bundles+`/`+profile-templates+`）迁到 `util/official-bundles` 并导出；app-boot 改 `:import-from`、删 8 个导出（3 个搬走 + 5 个悬空：`+on-demand-bundles+`、`+official-on-demand-catalog+`、`official-bundle-catalog`/`-entry`/`-p`）；app-boot 系统补依赖 | official-bundles 17 checks、app-boot 335 checks，均 0 失败；新增用例断言三张表的值（含 `web`/`sdk-minimal` 模板） |
| 2026-10-30 | `web-fetch-private-destinations` 残留（§7） | 头注释不再声称「refuse a non-public destination」，改为说明 0.2.1-rc.3 移除了地址预检；删掉没有定义的 `#:system-resolver` 导出 | 伞系统编译通过；该行为本身此前已对齐，无行为改动 |
| 2026-10-30 | `independent-session-forks`（§3） | `session-store-fork` 停止写 `:parent-session`，仅保留 `:cwd`/`:is-seeded`，docstring 改为「独立会话」；fork 用例从「有父」改为断言无父 | `asdf:test-system "eikonal.harness.core.session"`：1224 checks，0 失败；子代理侧的父关系由既有用例覆盖 |
| 2026-10-30 | `generated-worktree-names`（§8） | 新增 `generated-worktree-name`（Session id 的 UUID 前 8 位 + 4 位随机 hex；无 UUID 用 8 位随机 hex），默认前缀 `dsh-`；`resolve-worktree-spec` 增加 `:session-id` 关键字；`config.lisp` 的旧默认值同步 | `asdf:test-system "eikonal.harness.experimental.worktree"`：46 checks，0 失败。新增用例：带 UUID 的 Session id、无 UUID 的 Session id、经 spec 解析器透传 session-id；伞系统编译通过 |
| 2026-10-30 | `ptc-script-format` 接缝（§2） | `program-format` 文档纳入 `:script`；新增 `ptc-runtime-retains-state` 默认 NIL；`ts-types` 的两处文案与 `resolve-flavor` 改为以 `:function-body` 为唯一分界，`:script` 正确拿到「program to execute」与「Only values emitted…」 | 工具 2138 checks、PTC 接缝 46 checks，均 0 失败。新增用例：`:script` 渲染文案、`:script` 运行时的 `run_code` flavor、`retains-state` 基类默认 |
| 2026-10-30 | bundle 平台准入（§8，app-boot 半） | 新增 `manifest-bundle-platforms` / `bundle-platform-supported-p` / `*current-platform*`；`profile` 增 `skipped-bundles`；`load-profile-directory` 先判平台再读 patch，不支持者跳过且不改 manifest；测试夹具 `make-bundle` 支持 `:platforms` | `asdf:test-system "eikonal.harness.boot.app-boot"`：343 checks，0 失败。新增用例：声明语义（空/白名单）、跨平台 bundle 被跳过且清单不被改写 |
| 2026-10-30 | `model-listing-refresh` 的 badges 与 product 键（§4） | 新增 `badge-of`：按 `client_metadata[deepseek-harness].badge` 解码本地化文本（必须含 `en`、每项 1–12 个可见字符）与 tone（缺省/未知为 `:neutral`），非法声明记 `:invalid` 而不隐藏模型；目录 `listed` 与 `catalog-model-info` 携带 `:badge`。顺带把 `requirement-of` 的 product 键从 `dsh` 改为 `deepseek-harness`（上游 `APP_IDENTITY.product` 与 listing 夹具都用这个串） | account 115 checks、deepseek 622 checks，0 失败；伞系统编译通过。新增用例：字面/本地化/非法/缺省四种 badge、目录与 model info 的传递 |
| 2026-10-30 | `tool-executor-plugins` 的配置面（§2） | tools 配置拒绝 `maxParallelSubCalls`（与 `mode` 同一条件）；cap 迁到 PTC 执行器行（插件读 `:max-parallel-sub-calls`、经 `tool-runtime-set-max-parallel-sub-calls` 设置并校验正数，默认 10）；新增 `tool-runtime-max-parallel-sub-calls` 读取器 | 工具 2142 checks，0 失败。新增用例：默认 cap=10、执行器行给 3 则 cap=3、非正数在挂载时被拒、tools 行写该字段被拒 |
| 2026-10-30 | `tool-executor-plugins` 的启动审计（§2） | `+REQUIRED-STARTUP-ENTRY-IDS+` 增加 `tool-executor-native` 与 `tool-executor-ptc`：启用的执行器行未激活即按启动失败处理（对齐上游「执行器是启动必需项」），缺失或禁用的行仍不影响启动 | app-boot 347 checks、standard-driver 136、minimal-driver 66、turn 30，均 0 失败。新增用例：两个执行器 id 各自 inactive 时抛 `startup-error` 并标注 `(required)` |
| 2026-10-30 | `tool-executor-plugins` 的无回退（§2） | `tool-runtime-executor` 只答已选的执行器（不再惰性造 native）；`tool-runtime-set-executor` 的 disposer 卸载后留空而不是「恢复 native」，docstring 同步；测试夹具改为显式挂 native 执行器（core/tools 的 `mounted` 增加 `:executor` 开关、ptc 夹具传 `:executor nil`，agent-loop 的 `loop-ctx` 与 `mount-deployments`、presentation、plan-mode、mcp-resources 各自补一行），`a-fresh-registry-runs-the-built-in-native-executor` 改写为「无执行器=不可用」 | tools 2143、agent-loop 2436、plan-mode 121、mcp-resources 91、presentation 13、checkpoint-policy 25、timeout-policy 25、standard-driver 136、minimal-driver 66、turn 30，全部 0 失败；伞系统编译通过 |
| 2026-10-30 | `tool-executor-plugins` 的硬注入（§2） | PTC 执行器把 `ptcRuntime` 加入必需注入（并补系统依赖与包导入）：缺运行时的组合里这行保持 pending、不选中执行器，首次装配报 `TOOL_EXECUTOR_UNAVAILABLE`，真实部署则由启动审计（该 id 已列必需）判失败。用例 `a-ptc-deployment-without-a-runtime-*` 改为断言「不选执行器」，cap 校验改为直接断言 setter | tools 2144、standard-driver 136、minimal-driver 66，0 失败；伞系统编译通过 |
| 2026-10-30 | `attachment-read-access` 的存储校验（§3） | `probe-image` 实现四个格式的头解析（PNG 块走查含 acTL/tRNS/元数据块、GIF 逻辑屏、JPEG SOF 段、WebP VP8X/VP8L/VP8）；`read-image-file` 在摘要之外把 media type/bytes/宽高与引用比对，不符报 `ATTACHMENT_CORRUPT`；无法识别的字节串同样报 corruption（不再是「能力缺失」） | attachment-local 211 checks，0 失败。新增用例：四格式头解析、正常读回、几何不符被拒、垃圾字节被拒；伞系统编译通过 |
| 2026-10-30 | fs 删除能力（§8 第一步） | `file-system-delete` 进 seam（版本守卫可省；缺失=FS_STALE_VERSION、非普通文件=FS_NOT_REGULAR_FILE、取消=FS_ABORTED；返回 `:before` 的 LF 归一化 diff basis）；fs-local 实现 + fsio `remove-file`（errno 映射）；observation policy 注册 `fs/delete-intent`，未观察不可删、已观察缺席报 FS_NOT_FOUND | fs-local 418 checks、fs-observation-policy 47 checks，0 失败；伞系统编译通过 |
| 2026-10-30 | `fs-patch` 纯库（§8 第二步） | 新增系统 `eikonal.harness.fs.fs-patch`：`parse-patch` 支持 Add/Delete/Update（含 `*** Move to:`、`@@` 锚点、`*** End of File`、heredoc 包装，错误带原始行号）；`apply-hunks` 按四遍归一化（原样/trailing/两端/标点折叠）定位、EOF 只在尾部匹配、失败返回结构化 failure 且无部分文本、成功结果必以 LF 结尾；加入伞系统（generate-umbrellas 已重跑） | fs-patch 43 checks，0 失败；伞系统编译通过 |
| 2026-10-30 | 执行形式回归的夹具补齐（§2） | 去掉内建 native 回退后，只挂 `tool-runtime` 的测试夹具在装配/渲染时要执行器：tool-bash、tool-goal、tool-fs-search、tool-web、tool-fs 的夹具改为显式挂 `native-tool-executor`，测试系统补依赖 | tool-bash 206、tool-goal、tool-fs-search、tool-web、tool-fs 复跑均 0 失败；其余挂 tool-runtime 的套件在同批扫描里通过 |
| 2026-10-30 | `apply_patch` 的 plan/preflight（§8 第三步 a） | 新增 `plan-patch`（`fs/tool-fs/src/patch-plan.lisp`）：整份补丁先解析、解析目标路径、检查存在与类型、读 update 的文件并在内存应用 hunk；任何失败（语法、add 已存在、update/delete 缺失、非普通文件、hunk 不匹配、move）都在写入前以 `patch-tool-error` 稳定码拒绝，plan 本身返回 `(:operations …)` 供 commit 消费 | tool-fs 454 checks，0 失败；新增 3 组用例：整份计划不改盘、五类拒绝码、hunk 不匹配带 patch 行号 |
| 2026-10-30 | `apply_patch` 的 commit（§8 第三步 b） | 新增 `commit-patch`：按 plan 顺序执行，add/update/delete 各自走对应 intent 瀑布并在成功后发 `fs/observed`；`fs-error` 记为 `:failed` 并附 remediated 消息、后续操作 `:skipped`、`:stopped` 为真；取消同样停止；不自动回滚 | tool-fs 465 checks，0 失败。新增用例：三个操作按序落盘、计划后目标被外部改动的失败+跳过、挂 observation policy 后未读的更新被拒且文件未变 |
| 2026-10-30 | `apply_patch` 工具面（§8 第三步 c） | 新增 `apply-patch-tool`：配置 `apply-patch`（默认 nil，opt-in）时注册；`input` 为 Codex 补丁文本；execute 先 plan 再 commit，preflight 拒绝以错误结果暴露（带稳定码），提交结果按 operations/affectedPaths/phase 返回并渲染「Success. Updated…」或「Patch stopped after N of M」。参数 schema 按工具层要求的「名字→schema」形状书写 | tool-fs 474 checks，0 失败。新增用例：开关生效、成功提交与渲染、坏 hunk 在写入前被拒 |
| 2026-10-30 | `apply_patch` 的 move 与提示段（§8 收尾） | plan 把「update + `*** Move to:`」规划为 `:move`（目标必须不存在、源必须读过）；commit 先按 write-intent 写目标、再按 delete-intent 删源，源中途消失时保留目标并报告 partial pair；输出 schema 增加 `move` 与 `destination`；注册 `tool:apply_patch` 提示段（order 1350，作用域可见性跟随工具） | tool-fs 486 checks，0 失败。新增用例：move 规划/目标已存在被拒/带内容移动/源消失的 partial 报告/提示段随开关出现；伞系统编译通过 |
| 2026-10-30 | `model-listing-refresh` 的通知契约（§4） | `account-model-catalog` 增加 `:changed` 回调：成功发布新列表后调用，失败与被代际丢弃的加载不调用；导出 `account-model-catalog-changed` 与 `-listing`。宿主事件（`llm/models-updated`）仍属未移植的账号服务 | account 120 checks，0 失败；新增用例覆盖成功回调、失败不回调、被撤销的加载不回调 |
| 2026-10-30 | `session-store-writes` 试做与回退（§12） | 加「Store 会话发布后才可追加」门禁（`session-entry-published`，`session/created` 分发完成后置真）并把权限钉住迁到 `agent/created`；验证后**回退**，未提交 | core/session 1224 checks 通过；permission-presets 11 个用例、agent-loop 1 个恢复用例失败——证明必须与 setup 顺序重排和夹具迁移同批做 |
| 2026-10-30 | `session-store-writes` 顺序拆分的试做与回退（§12） | 第二次尝试：把 publish 拆成「enter+announce 会话」与「enter+announce 代理」两阶段，setup 夹在中间（对齐上游 appendUnstored→enter→announce→setup→commit→agents.enter→agents.announce）；未提交，已回退 | 拆分后 agent-loop 2430 checks、8 例失败，均为旧顺序契约测试；回退后 2436 checks 全绿。结论：必须与测试重写、permission 夹具迁移同批完成 |
| 2026-10-30 | `session-store-writes` 主体（§3） | 发布拆两阶段（enter+announce 会话 → setup → enter+announce 代理）；新增 `published` 门禁与 `session-not-published-error`；权限默认值迁到 `agent/created`；permission-presets 测试改为创建后发事件、agent-loop 生命周期契约测试按新顺序重写（含恢复会话先 announce） | session 1224、permission-presets 121、agent-loop 2438、boot 三套（standard/minimal/turn）、tools/tool-fs/mcp/plan/presentation/tool-bash/tool-web 全绿；未做「失败保留+resume」与「离店后拒写」 |
| 2026-10-30 | setup 失败的历史保留与 resume（§3） | 新增 `durable-retention` 集成用例：挂 `jsonl-session-persistence`，setup 写一条 `user/message` 后抛错；断言持久化日志仍有该事件、同 id 再 create 被拒、`agent-factory-resume` 恢复出含该事件的会话 | agent-loop 2444 checks，0 失败；session 1224 复跑 0 失败 |
| 2026-10-30 | 离店写权（§3）的试做与回退 | tombstone 版（保留 entry、弱键、detach 后拒绝追加）提交后，`classifies-a-disposal-during-streaming` 与 `a-disposal-from-a-step-start-watcher…` 两例失败：回合内 dispose 后，回合收尾写入落在 detach 之后被拒；已整笔 revert，写权保持旧行为 | 回退后 agent-loop 2444 checks 全绿 |
| 2026-10-30 | 离店写权 + dispose 延迟收尾（§3 收尾） | detach 保留 tombstone（弱键、清 session/carrier 引用），`session-append` 对已离店会话抛 `session-not-published`；`react-loop-agent` 新增 `pending-teardown`：dispose 若发生在回合未退出时，把 handle close 与 detach 挂起，由 `%set-phase` 回到 idle 时执行，回合收尾事件先落盘；延迟失败记日志 | session 1225、agent-loop 2444、boot 三套、permission-presets 121、tools、tool-fs、mcp、plan 全绿 |
| 2026-10-30 | 清单同步：purpose 与 PTC 取消（§1/§2/§4） | 两处 §11 早已修复，但速览表与条目仍标「必改」；本轮只同步结论与证据，不改代码 | `llm-deepseek` 622 checks、`core.tools` 2144 checks，均 0 失败；必改降为 3 条（schedule 两图 + auto-review 用户源） |
| 2026-10-30 | `schedule` 两图的边界说明（§5） | 新增 [`schedule-migration-plan.md`](schedule-migration-plan.md)：记录上游宿主级模型、移植现状（无 service/storage 域、timing 未类型化、工具仍是 update/delete）、三处边界决定（IANA 时区缺口沿用拒绝、不重造通用 domain、v1 事件冻结）与 A–D 四阶段交付顺序 | 仅文档；无代码变更 |
| 2026-10-30 | schedule 阶段 A：RRULE 域（§5） | 新增 `schedule/schedule/src/rrule.lisp`：`parse-rrule`（DTSTART+RRULE，UTC/固定偏移，DAILY/WEEKLY/MONTHLY/YEARLY，INTERVAL/BYDAY/COUNT/UNTIL，IANA 名沿用拒绝）与 `rrule-next-occurrence`；`runtime.lisp` 的 recurring 判定与解析认 `:kind :rrule` | schedule 303 checks、tool-schedule、伞系统均 0 失败；新增 11 组用例覆盖每日/每周 BYDAY/月末跳过/闰日/COUNT/UNTIL/固定偏移/非法串/记录集成 |
| 2026-10-30 | schedule 阶段 B 第一步：timing 层（§5） | 新增 `schedule/schedule/src/timing.lisp`：`normalize-timing`（七种 kind 的键与取值校验）、`timing-first-target`（after/at/every/daily/weekly/cron 复用 v1 构建器，rrule 走 `rrule-next-occurrence`）、`timing-recurring-p` | schedule 323 checks、tool-schedule、伞系统均 0 失败；新增 8 组用例覆盖七种 timing、过去/过近拒绝与非法键 |
| 2026-10-30 | schedule 阶段 B：宿主任务与 store（§5） | 新增 `schedule/schedule/src/host-task.lisp`：任务 plist（id/title/prompt/timing/target/status/scheduled-at/created-at/updated-at/revision），`make-host-task` 复用 title/prompt/timing 校验与首次目标，`edit-host-task` 带 `expected-revision` 冲突、定时变更重算目标、暂停/恢复；store 泛型 `schedule-store-list/get/put/delete` 与内存实现 | schedule 351 checks、tool-schedule、伞系统均 0 失败；新增用例：任务字段与首目标、缺失字段拒绝、revision 递增与冲突、暂停恢复、定时变更、插入顺序与原地替换 |
| 2026-10-30 | schedule 阶段 C 第一步：宿主服务（§5） | 新增 `schedule/schedule/src/host-service.lisp`：`host-service-list`（分页与 active 过滤）、`catalog`、`view`、`create`（自动 id）、`edit`（update/delete、revision 冲突、not-found 以值返回） | schedule 373 checks、tool-schedule、伞系统均 0 失败；新增 5 组用例覆盖分页、过滤、视图未命中、编辑/删除/冲突、非法 patch |
| 2026-10-30 | schedule 阶段 C 第二步：v2 工具面（§5） | 新增 `schedule/tool-schedule/src/host-tools.lisp`：`schedule_create/list/view/edit` 四工具，`create` 只收 `title/prompt/rrule/target`，`list` 分页，`view` 按 id，`edit` 支持 `update|delete` + `expected-revision`；输出转成 wire 形状（`target`/`status`/错误码用下划线拼写）；`register-host-schedule-tools` 供组合调用。v1 四工具暂留 | tool-schedule 89 checks、schedule 373 checks、伞系统均 0 失败；6 组用例覆盖四工具目录、create/list/view、edit/delete、坏 rrule 拒绝不落库、无 agent 拒绝 |
| 2026-10-30 | schedule 阶段 C 收尾：四工具与授权段（§5） | 删除 v1 的 `validate/schema/tools`；新增 `runtime.lisp`（拒绝面、`tool:schedule` 授权段 `register-schedule-guidance`、上游四条描述与 title help）；`host-tools.lisp` 的四工具改用上游描述；重写测试为 wire + 授权文案 + 四工具 | tool-schedule 33 checks、schedule 373、system-prompt、伞系统均 0 失败；清单把该条降为部分覆盖（只差装配） |
| 2026-10-30 | `session-projection-handles`：permission-presets 迁移（§3） | 服务保存 `session-projection-registry-register` 返回的 handle，`%permission-state` 改用 `projection-handle-state-of`，不再向注册表按 key 读取；注册表 `stateOf` 仍留给其余消费者 | permission-presets 121 checks、session-projection、伞系统均 0 失败 |
| 2026-10-30 | `session-projection-handles`：turnBoundary 消费者（§3） | `tool-present` 与 `agent-instructions` 改为注入 `agents` 并用 `agent-registry-turn-boundary-of`，夹具从手工注册改为挂 `agent-registry`；`tool-goal` 的 authority 同样改用 agents；`plan-mode` 的 `%has-open-turn` 优先 agents、缺失时退回注册表（避免全夹具改写） | tool-present 43、agent-instructions 266、tool-goal 184、plan-mode 121 checks，均 0 失败；伞系统编译通过 |
| 2026-10-30 | `session-projection-handles`：session-title（§3） | 服务保存 `title`/`titleInput` 两个 handle，`%title-input-of` 改用 `projection-handle-state-of`；`%boundary-started-p` 优先 `agents` 的 turnBoundary、缺失时回落；补 `core.agent` 依赖 | session-title 93 checks、伞系统均 0 失败 |
| 2026-10-30 | `session-projection-handles`：working-directory 与 sandbox-policy（§3） | `working-directory-service` 与 `sandbox-policy` 各保存注册返回的 handle，两个读路径改用 `projection-handle-state-of`；顺带在 `agent-loop-testkit` 的挂载里补 `native-tool-executor`（working-directory 套件两例此前因执行形式缺执行器而失败） | working-directory 39、sandbox-policy 43、伞系统均 0 失败 |
| 2026-10-30 | `session-projection-handles`：llm-retry / terminal-bash / time-context（§3） | `llm-retry` 与 `time-context` 保存注册返回的 handle 并用 `projection-handle-state-of`；`terminal-bash` 的 sandbox 模式读取改走 owner 的 `sandbox-policy-override-of`，不再碰投影键 | llm-retry 96、terminal-bash 984、time-context 65、sandbox-policy 43、伞系统均 0 失败 |
| 2026-10-30 | `session-projection-handles`：goal 与 agent-preset-registry（§3） | `goal-service` 保存注册 handle 并用它读 `:failure` 等状态；`agent-preset-registry` 的 agentPreset 读取改用已有的 `projection-handle` 槽，turnBoundary 优先 `agents`、缺失时回落。顺带修正 goal 套件一处早前 fork 改动的旧断言（fork 不再写 parent-session） | goal 195、agent-preset-registry 174、伞系统均 0 失败 |
| 2026-10-30 | `session-projection-handles` 收尾：共享单元与 inbox（§3） | `tool-subagent` 的 modelSelectionPolicy 是多注册者共享单元：注册时把 `(registry . handle)` 存入模块变量，读取时只有同一注册表实例才用 handle，否则回落注册表；`agent-loop` 的 inbox 同样用 `(registry . handle)` 配对，`inbox-current` 只对同一 loop 的注册表用 handle。这样不同 ctx 的测试互不串扰 | tool-subagent 0 失败、agent-loop 2444 checks 全绿、伞系统编译通过 |
| 2026-10-30 | `subagent.subagent` 39 例失败的定位（§12） | 二分结果：`6d3b993` 1083/0；`85113d0` + 现测试 kit 1083/1；**`246a541`（session-store-writes）+ kit 1036/59**；`1c6f570`（tombstone）59；`9fb157a`（延迟收尾）39；HEAD 39。结论：由 **session-store-writes**（发布拆两阶段 / setup 移到 created 之后）引入，延迟收尾把 59 降到 39。在 gate 处加临时打印跑整套，**0 次 `APPEND-REFUSED`**，所以不是写门禁，而是创建顺序语义影响了 subagent 的 continuation/激活路径 | 待办：按失败簇逐个看（激活驻留、descriptor 位置、teardown 序号），判断是测试期望还是行为需要兼容 |
| 2026-10-30 | `subagent` 39 例失败的分簇与排除（§12） | 把 39 例按断言归类：最大簇是「持久化日志里没有用户消息/`turn/start`」（`has-user-text-p (stored-events …)` 为 NIL、descriptor 与 turn 顺序断言拿不到 turn 索引），另有「teardown 的 `append seq mismatch`」「驻留/激活槽位」两类。`stored-events` 读的是 jsonl 持久化日志，而 jsonl 的 append 是即时写盘，因此不是「未 flush」；写门禁也已被证伪（0 次 `APPEND-REFUSED`）。下一步在单例里给投递路径（`agent-followup` / inbox 接受）加日志，区分「投递没发生」与「投递到了另一份日志」 | 仅诊断，无代码改动 |
| 2026-10-30 | `subagent` 簇 A 的定位进展（§12） | 单例复现「acceptance 后日志只有 descriptor」：live session 事件完整（descriptor、inbox/inserted、turn/start、…、turn/end），但持久化日志只有 descriptor。给 `jsonl-session-handle-enqueue-live` 加临时打印后，**整条流程 0 次 ENQUEUE**——descriptor 是 `%append-unstored-suffix` 直接写的，之后的事件没有任何一次进入 live routing。临时打印已全部还原（工作树干净）。下一步：确认 backend 的 `session/event` 监听是否真的被 carrier 分发到（对比旧提交同一路径），再决定是修路由还是修 dispose 顺序 | 结论：不是写门禁、不是 flush，而是「发布后事件不再进入持久化路由」 |
| 2026-10-30 | `subagent` 簇 A：单测隔离对比（§12） | 用 `fiveam:run!` 单跑 `returns-both-identities-at-inbox-acceptance…`：HEAD **失败**，`85113d0` **通过**，确认是真实回归。手写复现脚本在 HEAD 与旧提交都只看到 descriptor，说明它和测试流程仍有差异（可能有测试顺序/全局状态影响），后续一律用单测隔离做对照，不用手写脚本下结论 | 下一步：在单测里打印 live 事件、持久化句柄打开/关闭与 enqueue 计数，定位「发布后事件未入路由」的直接条件 |
| 2026-10-30 | `subagent` 簇 A：路由假设被推翻（§12） | 单测里分别给 backend 的 `session/event` 监听（`TRACE-ROUTE`）、`enqueue-live`、`store-enter`、`%append-unstored-suffix` 加打印：**旧提交与 HEAD 都是 0 次 ROUTE / 0 次 ENQUEUE**，但旧提交的 `stored-events` 里确实有 descriptor 之后的事件（单测通过），HEAD 只有 descriptor。说明 turn 事件在旧提交里通过**另一条路径**落盘（不是 live routing），而 HEAD 丢的正是这条路径。下一步：在旧提交里直接给 `%append-unstored-suffix` 的每次调用与 `session-handle-append` 加打印，找出把 turn 事件写进去的调用者 | 关键结论：不是「路由没接上」，而是「另一条落盘路径在 HEAD 失效」 |
| 2026-10-30 | **修复**：`%append-unstored-suffix` 必须在 ENTER 之前（§12） | 根因：发布拆两阶段后 `setup` 运行在 ENTER 之后，descriptor 先进入 live routing 缓冲；随后 `%append-unstored-suffix` 又从 `stored-count=0` 把同一批直接写进 handle，seq 从 0 重写触发 `append seq mismatch`，缓冲里的真实批次（含 turn 事件）永远写不进日志——subagent 39 例与 teardown 的 seq 错误都源于此。修法：把 `%append-unstored-suffix` 移到 publish（ENTER）之前，两处调用点同改 | subagent 1083 checks / 1 失败（回到 `85113d0` 基线的同一例）；agent-loop、session、permission-presets、tool-subagent、boot 三套全绿；伞系统编译通过 |
| 2026-10-30 | subagent 最后一例：fork 子树不属于后代（§12） | `discovers-continuable-descendants…` 仍期望「普通 fork 下的子会话」被列出；按 `independent-session-forks`，普通 fork 是独立会话、上游也用父目录（catalog）遍历，fork 没有目录项因此其子树不可达。改为断言 `under-fork` 不在结果里，保留 one-shot 中间节点仍可下钻的断言 | subagent **1083 checks / 0 失败** |
| 2026-10-30 | `auto-review-user-sources` 的分类与策略文案（§6） | 新增 `experimental/auto-review/src/classification.lisp`（上游 `browser-prompt-p`/`creation-prompts`/`text-role`/`filtered-user-entries`）；`policy.lisp` 的 `+review-policy+` 换成上游 HEAD 原文；`review.lisp` 仍不进系统 | auto-review 38 checks 全绿、伞系统编译通过；拦截器/装配仍未移植 |
| 2026-10-30 | auto-review 分类的修正与行为测试（§6） | 修正上一轮遗留：`text-role` 里被误写成 `(session-header-parent-session (getf (session-header session) :parent-session))`（把父 id 当 plist），恢复为直接取 header 字段；补 `text-role` 的角色测试（user→`user-instruction`、直接父→`direct-parent-instruction`、checkpoint、fact）与「子代理创建 prompt → `direct-parent-instruction`」用例（descriptor 后 user 消息带 `:surface-op :append`） | auto-review **44 checks / 0 失败**；伞系统编译通过 |
| 2026-10-30 | schedule 阶段 D：持久化 v2（§5） | 新增 `schedule/schedule/src/file-store.lisp`：`make-file-schedule-store` 单 JSON 文档（版本 2、原子替换），读 v1 的 `{sessionId, record, status}` 记录并转换为宿主任务（target=`this_session`、inactive→ended），未知版本拒绝；实现 `schedule-store-*` 四个方法 | schedule 392 checks（新增 4 组：往返/顺序、编辑删除持久化、v1 读取、未知版本拒绝）、tool-schedule、伞系统均 0 失败 |

## 13. 最终验证（2026-10-30）

以下 19 个系统在同一棵树上复跑，全部 **0 失败**：

`core.session`、`core.agent`、`core.agent-loop`、`core.tools`、`interaction.permission-presets`、`session.session-projection`、`subagent.subagent`、`subagent.tool-subagent`、`schedule.schedule`、`schedule.schedule-runtime`、`schedule.tool-schedule`、`experimental.auto-review`、`fs.tool-fs`、`mcp.mcp-resources`、`plan.plan-mode`、`goal.goal`、`boot.standard-driver`、`boot.minimal-driver`、`boot.turn`。

伞系统 `eikonal.harness` 编译通过。关键回归均已修复：session-store-writes 的发布顺序与写门禁、`%append-unstored-suffix` 时机、fork 语义、投影 handle 迁移、apply_patch 全链路、schedule A–D、auto-review 分类。

剩余 8 条「部分覆盖」的缺口都落在**未移植的 Host/Web/client 层或实验子系统**上，依赖与决策点见 §12；在移植范围不变的前提下，不再有可独立交付的漂移项。
| 2026-10-31 | schedule 运行时与组合入口（§5） | 新增 `eikonal.harness.schedule.schedule-runtime`：`schedule-runtime-tick`（取到期任务、按目标投递、按 timing 推进或结束、失败保持到期）、`install-schedule-runtime`（接 Session store 与 llm 消息）、可选后台线程；`tool-schedule` 新增 `register-schedule-composition`，一次装好 store + runtime + 四工具 + 授权段。宿主任务记录增加 `creator-session-id`/`target-session-id` 并持久化 | schedule 392、schedule-runtime 17、tool-schedule 40、伞系统（210 系统）均 0 失败 |
| 2026-10-31 | auto-review 请求装配（§6） | 新增 `assembly.lisp`：`review-snapshot`（校验请求头路由、开步、日志中的待审 native 调用；按 surface 节点组装历史：user 消息走分类角色、project instructions 为 constraint、assistant 工具调用为 fact；从请求头取 schema；PTC 内层调用明确拒绝）与 `review-messages`/`review-request`（环境 + 历史 + 待审动作的 JSON 消息）；把 `parse-logged-arguments`/`json-pretty` 从 review.lisp 移到装配层 | auto-review **61 checks / 0 失败**（新增 3 组：快照内容、消息顺序与内容、三类拒绝），伞系统编译通过 |
| 2026-10-31 | auto-review 拦截器集成测试（§6） | `review-messages` 改为 llm 需要的关键字消息（`:role`/`:content`/`:text`）；`classify-risk` 增加 `:cwd` 注入缝；新增 scripted adapter 端到端（decision 解析、请求 purpose/temperature/system/session、审查不写会话日志）与插件 inject 注册断言 | auto-review **92 checks / 0 失败**；伞系统编译通过 |
| 2026-10-31 | model-listing 后台刷新（§4） | 新增 `llm-deepseek-account/src/refresh.lisp`：`refresh-tick`（首载/过期刷新/登出跳过/失败保列表并告警一次）、`refresh-loop-start/stop`、`install-account-refresh`（随 fiber 停止、`llm/models-updated` 通知）；fetch/token 由调用方注入 | account 140 checks（新增 6 组）0 失败；伞系统编译通过 |
| 2026-10-31 | bundle 平台准入的目录与安装侧（§8） | `util/official-bundles` 补 cua-bundle 目条（darwin、默认隐藏）与 `platforms`/`listedByDefault` 查询函数；`boot/plugin-manager` 新增 `:unsupported-platform` 条件、`assert-bundle-platform`，并接进 `make-plugin-command-deps` 的 install 路径 | official-bundles 27、plugin-manager 261 checks 0 失败；伞系统编译通过 |

环境备注：本机 `~/.cache/common-lisp` 对 DSH 沙箱只读，跑测试要把 ASDF 的 fasl 缓存重定向到工作区：

```bash
sbcl --non-interactive --load ~/.quicklisp/setup.lisp \
  --eval '(asdf:initialize-output-translations
           (quote (:output-translations
                   (:root "/home/crf/.quicklisp/local-projects/.dsh-scratch/asdf-cache/")
                   :ignore-inherited-configuration)))' \
  --eval '(asdf:test-system "…")'
```

## 12. 剩余项与依赖（交接）

收敛到「为什么还没做」一栏，便于排期与交接。已完成的条目保留作收尾记录；未完成的按依赖排列。

| 条目 | 级别 | 缺什么 | 动工前需要先决定 |
|---|---|---|---|

| `schedule-remote-host-tasks` | L | 宿主服务、七种 timing、存储 v2、投递运行时均已交付；剩远端 `schedule/create`/`schedule/edit` 传输 | 远端 API 属未移植的 Host/Remote 层 |
| `apply_patch` / fs-patch | — | 已完成（seam 删除、纯库、plan/commit、工具面、move） | — |
| `auto-review-user-sources` | L（实际） | 分类/词表/策略文案已移植（`classification.lisp`，44 checks）；剩拦截器、请求装配、审批接线 | 是否把实验性 auto-review 列入计划；旧 `review.lisp` 已随 P0-3 删除（2026-11-07） |
| `auto-review-shutdown` | M | 依赖 auto-review 的插件生命周期（拦截器/请求装配） | 先决定是否启用 auto-review；启用后随插件一起做关闭/移除 |
| bundle 平台准入（plugin-manager 半） | M | enable/install 路径与 Web 插件页未移植；目录 `platforms`/`listedByDefault` 未同步 | 是否恢复插件管理 UI/命令，以及是否同步 cua-bundle 条目 |
| `model-listing-refresh`（刷新/通知半） | M | 账号 fetch/定时刷新与 `llm/models-updated` 宿主未移植（`:changed` 回调契约已就位） | 是否恢复 account 路由到 standard driver |
| `session-projection-handles` | — | 已完成（15 个消费者迁到 handle/owner，注册表 stateOf 仅作兼容回落） | — |
| `attachment-read-access` 的 wire 半 | M | `session/attachment` 处理函数与 web/gateway 未移植 | 随 API 层一起做 |
| `sdk-minimal-checkpoints` | — | 本仓 minimal 是「单回合、内存态」驱动，刻意不挂持久化；检查点策略已移植但无处可挂 | 是否把 minimal 改成持久化（会改 profile 语义与 minimal-driver 用例） |
