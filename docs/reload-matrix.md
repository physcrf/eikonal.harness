# reload / live 语义矩阵（P8.4）

> 2026-12-09。协议：`RELOAD-SERVICE` = `DEACTIVATE` → `MIGRATE-STATE` → `ACTIVATE`，
> 在**同一个实例**上执行（[`native/service/src/service.lisp`](../native/service/src/service.lisp)）。
> 因此槽位里的状态天然保留；活状态若在槽位之外（全局注册表、OS 句柄、外部监听器），
> 必须由 `DEACTIVATE` 撤销、`ACTIVATE` 重建，或提供 `MIGRATE-STATE`。
> 失败的 reload 会把实例标成 inactive 并在 fiber 上记录错误，不会假装 active。

## 1. 通用结论

- **对象身份保持**：依赖方捕获的实例在 reload 后继续可用；名字解析结果不变。
- **注册不翻倍**：所有注册都进 `service-disposers`，`DEACTIVATE` 逆序执行并清空；
  `ACTIVATE` 每次重置列表再登记。没有“重载后监听器翻倍”的路径。
- **状态迁移**：默认 `MIGRATE-STATE` 是 no-op。只有“状态不在槽位里”的服务需要
  自己的方法；本仓的生产服务目前没有这种状态，测试里用 `migrator` 探针证明协议。
- **重置声明**：需要“重载即清空”的服务在 `DEACTIVATE` 里清槽位是**显式**选择；
  当前没有生产服务这样做，矩阵里标为“保留（槽位）”。

## 2. 可选模块矩阵

| 服务 | 状态所在 | 重载结果 | 证据 |
|---|---|---|---|
| `sessions`（session store） | 实例槽位：事件向量、序号、订阅者 | 身份保持；订阅者由 ACTIVATE 重建 | `tools/smoke-reload.lisp`；`reloading-the-live-session-store-keeps-agent-and-session-state` |
| `session-persistence`（JSONL） | 槽位：root、编码、live 路由表 | 身份保持；live 监听器撤销后重建 | `jsonl-session-persistence` 的 `initialize-instance` 校验 + suite |
| `session-title` | 槽位：store/projections/agents；投影注册 | 身份保持；两个投影单元与监听器撤销后重建 | `session-title` suite；`first-prompt` 同协议 |
| `goals` | 槽位：durable projection handle、activation 标志 | 身份保持；projection unit 与 `agent/created` 监听器撤销后重建 | `goal` suite（含 `reload-keeps-object-on-graph` 同型断言） |
| `skills`（registry） | 槽位：分层注册表、cache bound | 身份保持；`skills/change` 监听器撤销后重建 | `skill` suite 的 registry/rendering 用例 |
| `skill-filesystem` | 槽位：config、watchers | 身份保持；`fs/observed` 订阅撤销后重建 | `skill-filesystem` 的 discovery 用例 |
| `jobs`（job registry） | 槽位：holder/controller 关联 | 身份保持；监听器由持有者撤销重建 | `jobs` suite；`a-background-process-survives-executor-fiber-disposal…` |
| `subagents` | 槽位：provider 表、continuation manager | 身份保持；provider 事件监听器撤销后重建 | `subagent` suite；continuation 用例 |
| `workflow-engine` | 槽位：provider/seam 表 | 身份保持；无全局注册 | `workflow` suite |
| `compaction`（engine/token-meter） | 槽位：meter、offload 表 | 身份保持；meter 计数跨 reload 保留 | `compaction-basic` suite |
| `tool-runtime` | 槽位：tool 注册表、policy | 身份保持；activation 注册的重载测试见 tools suite | `tools` 的 activation 用例 |
| `session-projection` | 槽位：registry、cache handle | 身份保持；projection unit 生命周期由 registry 管 | `session-projection` suite |
| `system-prompt` | 槽位：section 表 | 身份保持；无外部注册 | `system-prompt` suite |
| `timer` | 槽位：fiber 定时器表 | 身份保持；定时器随 ACTIVATE 重建 | `timer` suite |
| `settings` | 槽位：registration/revision 表 | 身份保持；provider 监听器撤销后重建 | `settings` suite |
| `approvals` / `sandbox` | 槽位：policy 实例、override 表 | 身份保持；决策表在槽位 | `user-approval` / `sandbox` suite |
| `user-questions` | 槽位：pending 表 | 身份保持；pending 问题跨 reload 保留 | `tools/user-questions` suite |
| `attachments` | 槽位：admission 表 | 身份保持；store 句柄在槽位 | `attachment` suite |

## 3. 两侧驱动与表面

- **标准驱动**：`context-reload` 走 `start` 时构建的同一实例；`tools/smoke-reload.lisp`
  在 live 树上 reload `sessions`，断言 store/session/agent 链接都在，且 `inactive=0`。
- **精简驱动**：`boot/minimal/tests` 的 `reload-keeps-the-object-on-the-graph` 断言
  reload 后服务表里还是同一个对象；对象图行没有 `:provide` 映射可重复。
- **代理激活**：agent 由 `boot.turn:create-agent` 显式创建，其 dispose 与服务的
  ACTIVATE/DEACTIVATE 分离；reload 服务不会 dispose agent（`smoke-reload` 断言）。
- **CLI**：`boot/delivery` 的 `reload-runs-a-replaced-definition-and-migrates-state`
  覆盖“定义被替换后 reload 走 MIGRATE-STATE”的路径；`reloading-an-inactive-service-is-refused`
  覆盖负例。
- **HTTP**：本仓不提供 HTTP 表面；eikonal 的 HTTP/SSE 面复用同一 `context-reload`，
  属于宿主侧，不在本矩阵的测试证据内（文档化例外）。

## 4. 维护规则

- 新增有状态服务：在 §2 加一行（状态所在 / 重载结果 / 证据）；若状态在槽位之外，
  必须实现 `MIGRATE-STATE` 或“重置”并在此声明，同时加一条 reload 测试。
- 新增监听器/注册：进 `service-disposers`；`DEACTIVATE` 逆序清空是唯一正确的写法。
- 不把 Slynk attach 作为 CI 依赖；它只是 dev image 的人工诊断路径。
