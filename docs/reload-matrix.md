# reload / live 语义矩阵（P8.4）

> 2026-12-09；2026-12-30 复核 sessions 行。协议：`RELOAD-SERVICE` = `DEACTIVATE` → `MIGRATE-STATE` → `ACTIVATE`，
> 在**同一个实例**上执行（[`native/service/src/service.lisp`](../native/service/src/service.lisp)）。
> 槽位里的状态天然保留；活状态若在槽位之外（全局注册表、OS 句柄、外部监听器），必须由
> `DEACTIVATE` 撤销、`ACTIVATE` 重建，或提供 `MIGRATE-STATE`。失败的 reload 会把实例
> 标成 inactive 并在 fiber 上记录错误。

## 1. 通用结论

对象身份保持（依赖方捕获的实例在 reload 后继续可用）；注册不翻倍（注册都进
`service-disposers`，`DEACTIVATE` 逆序执行并清空，`ACTIVATE` 每次重置列表再登记）；
默认 `MIGRATE-STATE` 是 no-op，只有状态不在槽位里的服务需要自己的方法（本仓生产服务
目前没有）；需要“重载即清空”的服务在 `DEACTIVATE` 里清槽位是显式选择（当前没有）。

## 2. 可选模块矩阵

| 服务 | 状态所在 | 重载结果 |
|---|---|---|
| `sessions`（session store） | 槽位：entries（live 表）、counter、projections；事件向量在 session 对象上 | 身份保持；store 自身不安装订阅或注册（live 表与 projections 由调用方 context/fiber 管理），ACTIVATE 只重置空的 disposer 列表，DEACTIVATE 不碰 live 表与 projections |
| `session-persistence`（JSONL） | 槽位：root、编码、live 路由表 | 身份保持；live 监听器撤销后重建 |
| `session-title` | 槽位：store/projections/agents；投影注册 | 身份保持；投影单元与监听器撤销后重建 |
| `goals` | 槽位：durable projection handle、activation 标志 | 身份保持；projection unit 与监听器撤销后重建 |
| `skills`（registry） | 槽位：分层注册表、cache bound | 身份保持；监听器撤销后重建 |
| `skill-filesystem` | 槽位：config、watchers | 身份保持；订阅撤销后重建 |
| `jobs`（job registry） | 槽位：holder/controller 关联 | 身份保持；监听器由持有者撤销重建 |
| `subagents` | 槽位：provider 表、continuation manager | 身份保持；provider 事件监听器撤销后重建 |
| `workflow-engine` | 槽位：provider/seam 表 | 身份保持；无全局注册 |
| `compaction`（engine/token-meter） | 槽位：meter、offload 表 | 身份保持；meter 计数跨 reload 保留 |
| `tool-runtime` | 槽位：tool 注册表、policy | 身份保持；activation 注册由重载测试覆盖 |
| `session-projection` | 槽位：registry、cache handle | 身份保持；生命周期由 registry 管 |
| `system-prompt` | 槽位：section 表 | 身份保持；无外部注册 |
| `timer` | 槽位：fiber 定时器表 | 身份保持；定时器随 ACTIVATE 重建 |
| `settings` | 槽位：registration/revision 表 | 身份保持；provider 监听器撤销后重建 |
| `approvals` / `sandbox` | 槽位：policy 实例、override 表 | 身份保持；决策表在槽位 |
| `user-questions` | 槽位：pending 表 | 身份保持；pending 问题跨 reload 保留 |
| `attachments` | 槽位：admission 表 | 身份保持；store 句柄在槽位 |

证据在各系统套件；live 树路径由 `tools/smoke-reload.lisp` 钉住。

## 3. 两侧驱动与维护规则

标准驱动：`context-reload` 走 `start` 时构建的同一实例；`tools/smoke-reload.lisp` 在
live 树上 reload `sessions`。精简驱动：`boot/minimal/tests` 的
`reload-keeps-the-object-on-the-graph`。代理激活：agent 由 `boot.turn:create-agent`
显式创建，dispose 与服务的 ACTIVATE/DEACTIVATE 分离。CLI：`boot/delivery` 覆盖
“定义被替换后 reload 走 MIGRATE-STATE”和“reload inactive 服务被拒”。HTTP：本仓不
提供；eikonal 的 HTTP/SSE 面复用同一 `context-reload`，属宿主侧（文档化例外）。

维护：新增有状态服务在 §2 加一行；状态在槽位之外时必须实现 `MIGRATE-STATE` 或“重置”
并在此声明，同时加 reload 测试。新增监听器/注册进 `service-disposers`；`DEACTIVATE`
逆序清空是唯一正确写法。不把 Slynk attach 作为 CI 依赖。
