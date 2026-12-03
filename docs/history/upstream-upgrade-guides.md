# 上游升级指南整理：rc.2 → 0.2.2-alpha.2

> **冻结（2026-11-07）**：上游同步已冻结，决策与边界见
> [`upstream-strategy.md`](upstream-strategy.md)；本文只作历史整理保留。
>
> 状态：整理笔记（2026-10-30）。参考树 `_reference/deepseek-harness` 已更新到 `ce7073d5`
> （`dsh-v0.2.2-alpha.2-351`），本文按上游 `docs/upgrade-guide/` 归纳。
> 范围：该目录共 43 条，本次拉取（`22ddee37..ce7073d5`）新增 19 条，其余 24 条在旧 checkout 里已存在。
> 目的：把「上游改了什么、要求怎么迁」按子系统摊平，供后续逐条核对移植代码。
> **本文不做**「必改 / 已覆盖 / 不适用」的判定——那是下一步的漂移清单，见 §11。
> 约定：`动作` 是压缩后的迁移要点，细节以原文为准；路径均指上游包。

## 0. 怎么读

- 版本轴：`v0.2.1-rc.2` → `rc.3` → `rc.4` → `rc.5` → `v0.2.2-alpha.2`；master 再往后 351 个提交。
- 每条 guide 只有「变更 / 迁移」两节，文件头 `description` 是一句话概括；中英文各一份（`guide.md` / `guide.zh.md`）。
- 级别（本文自定，便于排序）：
  - **A**：后端/协议契约变化，移植必须处理（工具执行、会话存储、LLM 请求、SDK、Schedule、PTC）；
  - **B**：客户端/UI 组合契约（右键菜单、文件动作、下载）；
  - **C**：CUA 专用（Computer Use）；
  - **D**：平台、工具链与功能特有（Node 版本、bundle 列表、worktree 命名、Forge、包迁移）。

## 1. 速查表（本次新增 19 条）

| 版本 | 条目 | 一句话 | 级 |
|---|---|---|---|
| rc.2 | `context-menu-services` | 自定义 Client 组合必须提供右键菜单与文件动作服务 | B |
| rc.2 | `cua-consent-storage` | CUA 应用授权从 profile 配置迁到按 profile 隔离的持久存储 | C |
| rc.2 | `model-badge-package-removal` | 固定的 1017 角标包移除，角标改由模型列表下发 | B |
| rc.2 | `ptc-script-format` | `programFormat` 新增 `script`，用 `retainsState` 判断内存保留 | A |
| rc.3 | `attachment-read-access` | 读图必须携带完整附件引用，且不再校验 Session 关联 | A |
| rc.3 | `computer-use-helper-permissions` | CUA 需给自己的 helper 授权 | C |
| rc.3 | `cua-bundle-id-consent` | macOS CUA 授权改用 Bundle ID | C |
| rc.3 | `generated-worktree-names` | 自动 worktree 名改为 `dsh-` 前缀 + Session 名 | D |
| rc.3 | `ptc-caller-cancellation` | 调用方取消的 `run_code` 用 `ABORTED` | A |
| rc.3 | `session-follow-activation` | follow 调用方须显式请求后台 Agent 激活 | A |
| rc.3 | `web-file-downloads` | Web 走浏览器下载，仅 Desktop 提供「另存为」 | B |
| rc.4 | `model-listing-refresh` | 模型列表自动刷新，缓存持有者须提供实时配置与通知 | A |
| rc.4 | `reasoning-body-props` | 推理 Slot 的 `text` 是显示文本，新增 `rawText` | A |
| 0.2.2 | `context-menu-target` | 右键菜单类型/hook 须带前缀并注册 keyed 图标 | B |
| 0.2.2 | `forge-git-permissions` | Forge 的 Git 查询走 Session 权限并禁用 diff 辅助程序 | D |
| 0.2.2 | `llm-request-purpose-declarations` | 请求用途改为生产方类型声明合并 | A |
| 0.2.2 | `schedule-agent-tools` | Schedule 工具改为 `create/list/view/edit` + RRULE + target | A |
| 0.2.2 | `schedule-remote-host-tasks` | Schedule 改为宿主级管理 API，存储升 v2 | A |
| 0.2.2 | `sdk-run-commands` | SDK `run()` 识别原生命令并返回 `RunResult` | A |

## 2. 工具与执行器（A）

### 2.1 执行器变成独立插件（rc.2 `tool-executor-plugins`）

- `@deepseek-ai/dsh-tools` 只保留注册与执行器选择，加载时**拒绝** `mode` / `maxParallelSubCalls` 配置字段。
- 原生与 PTC 执行分别要求挂 `dsh-tool-executor-native` / `dsh-tool-executor-ptc`；内置 profile 已挂，自定义组合必须补一个，且属于**启动必需项**——配置无效直接启动失败。
- `DSH_TOOLS_MODE` 环境变量移除；Web / headless / SDK 统一继承 base 的原生执行。
- 并行度移到 PTC 执行器配置（需 `ctx.ptcRuntime` 提供方）；`agent-loop.maxParallelToolCalls` 仍是 `10`，实时修改**下一批**生效。
- PTC 模式只给模型 `run_code`；`ToolExecutionPipeline` / `executeToolBatch` 改从 `@deepseek-ai/dsh-tools/pipeline` 导入。
- 落点：`core/tools`、`core/tool-executor-native`、`core/tool-executor-ptc`。

### 2.2 条件工具与步骤准入（rc.2 `conditional-tools`）

- `ctx.tools.register(definition, { when })`：条件在**每个拟议步骤**计算一次，产出的 `ResolvedToolSet` 决定声明、原生分发、PTC 绑定与嵌套调用。
- 条件 false ⇒ 工具完全移除；条件抛错 ⇒ 轮次以 `TOOL_ACTIVATION_FAILED` 结束。
- `system-prompt/assemble` waterfall **不再携带 tools**；监听器读 `assembly.tools` 会拿到 `undefined`。工具过滤必须改为注册时的 `when`。
- 不在准入集合内的调用（未解析、集合释放后、步骤内重新注册导致未开始的调用）一律 `UNKNOWN_TOOL`；热重载 / MCP 重连 / skill 重载会让该步骤内该工具尚未开始的调用失败。
- `exit_plan_mode` 改为「首次进入计划模式后」才声明，因此在从未进入计划模式的会话里不再出现在请求中。
- 落点：`core/tools`、`core/agent-loop`、`core/system-prompt`。

### 2.3 PTC 两种格式演进（A）

rc.2 `ptc-script-format`（新）：

- `PtcRuntime.programFormat` 从 `'function-body' | 'repl'` 扩为包含 `'script'`；对旧联合穷举匹配的消费者必须补分支。
- `retainsState` 取代「`programFormat === 'repl'` 即保留内存」的推断；自定义保留状态的提供方要覆盖该 getter 并继续实现 `release(owner)`。
- Node 默认仍是 `per-call`；`executionMode: vm-script` 接受语句与顶层 await，`scriptPersistence` 单独控制跨调用保留。

rc.3 `ptc-caller-cancellation`（新）：

- 调用方取消运行中的 `run_code` 时，`tool/result` 错误从 `CODE_RUN_FAILED` 变为 `ABORTED`，内容为 `Error: tool call aborted`，不再带运行时诊断/捕获输出/沙箱摘要。
- 取消原因在 `turn/end` 的 `data.reason`（`kind: aborted`）里；超时、清理失败与运行时内部取消仍是 `CODE_RUN_FAILED`；历史日志不重写。
- 落点：`ptc-runtime/ptc-runtime`、`ptc-runtime/ptc-runtime-node`、`core/agent-loop`。

## 3. 会话与存储（A）

### 3.1 Store 接管的 Session 才可写（rc.2 `session-store-writes`）

- `Session.append()` / `appendPluginRecord()` 只在实例**进入 Store 且 `session/created` 同步分发完成后**允许；`prepare()` / `enter()` 开始接管，离开 Store 再次拒绝写入。
- 创建监听器不能追加；宣告失败后仍不能写；独立 `Session.create()` / `fromRestore()` 不受限，也不通知 Store 观察者。
- `session/created` 期间 `ctx.agents.get(id)` 返回 `undefined`；setup 内注册的监听器会错过本 Session 的创建宣告（改听 `agent/created`）。
- setup 失败会**保留已写入的历史**：同一 id 不能重建，须用 `resume` 恢复。
- 权限默认值改在 `agent/created` 初始化；`dsh-permission-presets` 额外依赖 `agents`。

### 3.2 投影注册改异步句柄（rc.2 `session-projection-handles`）

- `SessionProjectionRegistry.register()` 从「同步释放函数」变为 `Promise<ProjectionHandle>`；运行时返回**可调用 thenable**（`typeof === 'function'`、不是 `Promise` 实例），调用它释放注册已弃用。
- 注册表级 `stateOf(session, key)` 弃用；`SessionProjectionStateMap` 移除，状态类型改为 `ProjectionDefinition<K, S>` 的第二类型参数。
- `@deepseek-ai/dsh-agent` / `@deepseek-ai/dsh-subagent` 依赖 `sessionProjections`；`turnBoundaryProjectionDefinition` 不再由 agent-loop 导出，改用 `ctx.agents.turnBoundaryOf(session)`。
- 组合顺序：先 `SessionProjectionRegistry`，再 `AgentRegistry` / `SubagentRuntime`。

### 3.3 其他会话语义（A/B）

- rc.3 `independent-session-forks`：普通 fork 复制历史后独立运行，省略 `SessionHeader.parentSession` 与客户端 `parentSessionId`，不再算子代理（判定改用 `origin === 'subagent'`），也不产生 `subagent.started`。Session 格式仍是 **V4**，但旧 reader 可能把「无父且有继承投递确认」的 fork 当成损坏（`current-generation delivery marker names the wrong Session`）——共享 Session 目录的 reader/writer 要一起升级。
- rc.3 `session-follow-activation`：`session.follow` 省略 `activate` 时**不再自动恢复冷普通 Agent**，只读开场快照并跟事件；需要恢复的调用方传 `activate: true`，且不能把收到快照当作激活完成。
- rc.2 `new-session-blank-reuse`：新会话复用工作区里的空白 Session，不再每次新建 Agent。
- rc.3 `attachment-read-access`：`session/attachment` 改为 `{ sessionId, attachment: ImageAttachmentRef }`，服务端校验 id / 类型 / 字节 / 宽高；**不再检查 Session 关联**，也不再因 Session 不存在返回 `session/not-found`。依赖 Session 隔离图片的部署要拆 Host / 各自 `DSH_HOME`。
- 落点：`session/`、`attachment/`。

## 4. LLM 与模型目录（A/D）

- rc.2 `pi-ai-model-catalog` / `pi-ai-protocol-replay` / `pi-ai-default-capacities`：pi-ai 升到 1.3.0——目录删了部分模型 ID、降低了部分容量；提供方协议、推理选项、历史回放、无效工具参数处理都变了；未描述容量的模型改为继承**更大**的默认上下文/输出，除非显式配置。
- rc.4 `model-listing-refresh`（新）：列表首次使用后**自动后台刷新**（`modelsMaxAgeMs` 默认十分钟，`0` 才每次都刷）；失败保留上次列表与角标。`ModelListingCache` 消费方必须提供 `settings()` 与 `changed()`，`dispose()` 返回 promise；`ListedCatalog` 必须给 `badges`；`ModelSelectInjected` 必须给 `resolveText`。
- rc.4 `reasoning-body-props`（新）：`conversation.chat.reasoning.body` 的 `text` 改为「Chat 处理后的显示文本」，新增 `rawText` 保留原始输出；`running` 不变。
- 0.2.2 `llm-request-purpose-declarations`（新）：`GenerateOptions.purpose` 由可声明合并的 `LlmRequestPurposeMap` 派生，共享包不再声明 `compaction` / `session-title`；插件要么加载生产方声明，要么 `declare module` 扩自己的键。
- rc.2 `model-badge-package-removal`（新）：`client/ui-deepseek-model-label-1017` 删除，角标统一由 `/models`（`client_metadata`）下发。
- 落点：`llm/`、`apps/`。

## 5. Schedule（A）——本轮最硬的两条

### 5.1 模型工具重命名（0.2.2 `schedule-agent-tools`）

- `schedule_create` / `schedule_list` / `schedule_view` / `schedule_edit`；**移除** `schedule_update` 与 `schedule_delete`。
- `schedule_create` 只接受 `title`、`prompt`、`rrule`（一行 `DTSTART` + 一行 `RRULE`）、`target`（`this_session` / `new_once` / `new`）；**不再有任何时间选择参数**（`after_seconds` / `at` / `every_seconds` / `daily` / `weekly` / `cron`）。
- `schedule_list` 返回 `{ items, shown, total, limit, offset }`，含活动/暂停/已结束；`schedule_edit` 用 `action: "update" | "delete"`，可改 rrule / target / 暂停恢复。
- 每个工具按 id 管理**宿主全部任务**，不再限于调用方 Session；委派子 agent 调用返回 `subagent_session`。
- 迁移示例：`daily: { time: "09:00:00", time_zone: "Asia/Shanghai" }` → `rrule: "DTSTART;TZID=Asia/Shanghai:20261013T090000\nRRULE:FREQ=DAILY"`。

### 5.2 宿主级服务与存储 v2（0.2.2 `schedule-remote-host-tasks`）

- 原生与 Remote 共用一个服务；移除按 Session 绑定的 `delete` / `update`，改用 `edit({ id, action, patch?, expectedUpdatedAt? })`。
- `timing` 变为带类型记录：`{ kind: "after" | "at" | "every" | "daily" | "weekly" | "cron" | "rrule", ... }`；模型工具层仍暴露 RRULE。
- 读接口：`list({active?, limit?, offset?})`、`catalog()`、`view({id})`、`history({id, limit, before?})`、`run({id})`；`paused` / `ended` 取代 `inactive`。
- 存储：`schedule` 领域写入版本升到 **2**，读 v1 不写入；**首次成功的 v2 写入后 v1 程序拒绝打开**（降级只能恢复备份；SQLite 物理 schema 仍是 v1）。
- 根入口助手 `scheduleView` / `decodeScheduleChange` / `foldScheduleEvents` / `SCHEDULE_CHANGE_VERSION` 移除。
- 落点：`schedule/schedule`、`schedule/tool-schedule`。

## 6. SDK（A）

- 0.2.2 `sdk-run-commands`（新）：`run()` 通过原入口接受字符串与内容块数组，**总是返回 `RunResult`**（`final_response` / `finish_reason` / Session id / 事件树）。内容块数组不再绕过原生命令路由；`/plan <task>` 会等待提交的活动。仅改状态的命令返回原生 handler 结果文本。纯图片输入仍接受；空/纯空白在创建 Session 前拒绝。
- 自定义客户端统一走 `session/query`（`{ sessionId, contentBlocks }`），结果由 `session.query.completed` 通知携带。
- rc.2 `sdk-minimal-checkpoints`：检查点无法完成时停止模型与工具调度（不再静默继续）。
- rc.2 `sdk-desktop-context`：SDK profile 带原生桌面工具与模型上下文。
- 落点：`sdk/protocol`。

## 7. Web / 宿主 / 平台（A/D）

- rc.2 `webserver-index-peer`：`renderIndex(html, peer)`、`collectIndexInjections(peer)`、`webserver/index-inject` 第二参数为 Peer，remote-access 快照归属该 Peer。
- rc.2 `web-fetch-private-destinations`：`HttpFetchProvider` **不再**拦截 loopback/私有/link-local/保留地址（走代理策略与系统解析器）；`HttpFetchResolver` 停止导出，构造函数只收 `HttpFetchLimits`。需要拦截的部署改用 `tools/pre-execute` 策略或进程网络限制。
- rc.3 `web-file-downloads`（新）：自定义文件动作菜单只在 Desktop 提供「另存为」，Web 交给浏览器下载。
- rc.2 `node-24`：最低 Node.js **24.9**，不再支持 22.x。
- rc.2 `official-bundle-lists`：`PROFILE_TEMPLATES` / `DEFAULT_PROFILE_BUNDLES` / `OPTIONAL_BUNDLES` / `ON_DEMAND_BUNDLES` 等从 `dsh-app-boot` 移到新包 `dsh-official-bundles`。
- rc.2 `persistent-terminal-controls`：持久终端 bundle 开关移出插件页，改由 profile 配置。
- rc.2 `built-in-japanese`：内置 `ja` 语言包与同 id 的第三方语言包冲突。
- rc.2 `headless-policy-composition`：禁用 `headless-startup` 的 overlay 必须从 `sandbox-policy` 移除该依赖并直接给 `config`（否则策略与依赖工具保持 pending）。
- 落点：`web/`、`host/`、`boot/`、`preset/`。

## 8. CUA 与客户端（B/C，移植面较窄）

- CUA 五条：授权从 profile 配置迁到按 profile 隔离的持久存储（`cua-consent-storage`）；helper 需独立授权、终端授权不再传递（`computer-use-helper-permissions`）；macOS 改用 Bundle ID 授权、旧身份要重新授权（`cua-bundle-id-consent`）；独立原生组合需显式选择全局工具注册（`cua-preset-scope`）；相对坐标只收 0–999，拒绝 1000（`cua-relative-coordinates`）。
- 客户端组合契约：`context-menu-services`（须提供右键菜单 + 文件动作服务）、`context-menu-target`（带前缀类型与 hook、keyed 图标）、`file-drag-callbacks`（图片 Factory / Markdown 图片委托须给文件准备回调）。
- `generated-worktree-names`：自动 worktree 名由 `worktree-` + 完整 UUID 改为 `dsh-` + Session 名。
- `forge-git-permissions`：Forge 的 Git 查询用 Session 权限，并禁用已配置的 diff 辅助程序。
- `approval-projection-dependency` / `auto-review-*`：自定义 ApprovalService 组合要提供 `sessionProjections`；Auto review 关闭时保留权限预设、跨输入传输识别 user-source。
- 落点：`computer-use/`、`experimental/`、`apps/`。

## 9. upgrade-guide 之外的破坏性变更

并非所有破坏性改动都进了 `docs/upgrade-guide/`。已经确认的缺口：

- **apply_patch / fs-patch**：新增纯库 `fs/fs-patch`（`parsePatch` / `applyHunks`，不做 I/O），`tool-fs` 增 `apply_patch` 工具（**opt-in**：`applyPatch: true` 才注册，所有发行 preset 都是 `false`），delete/move 改走 `fs/*-intent` 守卫。注意：曾有一版提交把 `apply_patch` 默认打开、observation policy 移出预设，但已被 `ea4837abb1`（2026-10-29）撤回，HEAD 仍是 opt-in、policy 仍挂在 base。文档在 `docs/subsystems/filesystem.zh.md`、`docs/tool-catalog.zh.md`、`packages/fs/fs-patch/README.zh.md`。
- **bundle 平台准入**：`feat(plugins)` 系列（platform-aware 激活、Host 平台校验、不支持默认隐藏）只有 README 与子系统文档。
- **持久化 schema**：`docs/persistence-changes/`（11 个文件）与 `docs/persistence-schema.json` 有独立变更记录。
- 建议下一步顺带扫：`docs/subsystems/`（本轮改了 65 个文件）、`docs/persistence-changes/`。

## 10. 上游子系统 ↔ 移植目录

| 上游 | 移植目录 |
|---|---|
| `packages/tools`、`tool-executor-*`、`agent-loop`、`system-prompt` | `core/tools`、`core/tool-executor-native`、`core/tool-executor-ptc`、`core/agent-loop`、`core/system-prompt` |
| `packages/session`、`session-projection`、`session-query` | `session/`、`session-query/` |
| `packages/attachment` | `attachment/` |
| `packages/schedule` | `schedule/` |
| `packages/ptc-runtime` | `ptc-runtime/` |
| `packages/llm` | `llm/` |
| `packages/sdk` | `sdk/` |
| `packages/web`、`host-webserver`、`web-fetch-*` | `web/`、`host/` |
| `packages/boot`、`official-bundles`、profile | `boot/`、`preset/` |
| `packages/computer-use`、`experimental/cua*` | `computer-use/`、`experimental/` |
| `packages/skill`、`fs` | `skill/`、`fs/` |

## 11. 下一步（漂移清单）

逐条判定已产出，见 [`upstream-drift-checklist.md`](upstream-drift-checklist.md)：43 条指南 + 2 项无指南变更，11 必改 / 8 部分覆盖 / 2 已覆盖 / 24 不适用，每条带 `文件:行`。

落地顺序与理由见该文 §10，简版：

1. 先修「静默跑错」：purpose 拼写、PTC 取消码、执行器配置面、条件工具的绑定面。
2. 再补能力：模型列表刷新、official-bundles 收尾、bundle 平台准入。
3. 最后两块重做：fs delete/move seam → fs-patch → apply_patch；Schedule 服务层 + 存储 v2 + 工具面。
4. 顺手校 `log.md` 的定版记录（现写 `dsh-v0.2.1-rc.2` / `687f282e`，与实际树不符）。

已知两处明确落后（拉取时点核对，未展开）：

- `schedule/tool-schedule` 仍是 `create/list/update/delete` + 六个时间参数（工具定义 `src/tools.lisp:74`，参数表 `src/schema.lisp:33` 的 `selector-parameters`），未跟上 RRULE + `edit` + 宿主级 `view`。
- 移植树没有 `fs-patch` 与 apply_patch 语义（`fs/` 下只有 `fs-local`、`fs-observation-policy`、`tool-fs` 等）。

## 附录：另外 24 条（旧 checkout 已存在）

`rc.2`：`approval-projection-dependency`、`auto-review-shutdown`、`auto-review-user-sources`、`built-in-japanese`、`conditional-tools`、`cua-preset-scope`、`cua-relative-coordinates`、`file-drag-callbacks`、`headless-policy-composition`、`new-session-blank-reuse`、`node-24`、`official-bundle-lists`、`persistent-terminal-controls`、`pi-ai-default-capacities`、`pi-ai-model-catalog`、`pi-ai-protocol-replay`、`sdk-desktop-context`、`sdk-minimal-checkpoints`、`session-projection-handles`、`session-store-writes`、`tool-executor-plugins`、`web-fetch-private-destinations`、`webserver-index-peer`
`rc.3`：`independent-session-forks`

重新生成索引（在 `_reference/deepseek-harness/docs/upgrade-guide` 下）：

```bash
for v in v0.2.1-rc.2 v0.2.1-rc.3 v0.2.1-rc.4 v0.2.2-alpha.2; do
  for d in $v/*/; do printf '%-45s %s\n' "$(basename $d)" "$(sed -n '3p' $d/guide.zh.md)"; done
done
```
