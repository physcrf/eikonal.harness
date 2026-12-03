# Schedule migration boundary and staged plan

> 目标：把 `schedule-agent-tools` 与 `schedule-remote-host-tasks` 两条「必改」拆成可独立交付的步骤，并先把边界写清楚。
> 上游：`_reference/deepseek-harness` 的 `packages/schedule/schedule` 与 `packages/schedule/tool-schedule`，指南见 `docs/upgrade-guide/v0.2.2-alpha.2/schedule-{agent-tools,remote-host-tasks}/guide.md`。
> 移植：`eikonal.harness/schedule/{schedule,tool-schedule}`。

## 1. 上游要什么（一句话版）

Schedule 从「每个 Session 自己的提醒」变成「宿主级任务表」：

- 任务按 id 管理，任何 Session（含子 agent，除委派子 agent 外）都能读写宿主全部任务；
- 计时统一成类型化的 `timing`：`after | at | every | daily | weekly | cron | rrule`；
- 模型工具是 `schedule_create`（`title/prompt/rrule/target`）、`schedule_list`（分页 `items/shown/total/limit/offset`）、`schedule_view`、`schedule_edit`（`action: update|delete`，可改 `rrule`/`target`、暂停/恢复）；`schedule_update`/`schedule_delete` 删除；
- 存储域写 v2、读 v1；首次 v2 写入后 v1 二进制拒开（备份要求）；
- `target` 决定投递到 `this_session`、`new_once`、`new`；投递历史用 `targetSessionId` 记收件人。

## 2. 移植现状

| 层 | 现状 | 依据 |
|---|---|---|
| 域与决策 | 有：`after/at/every/daily/weekly/cron` 的解析、下一次发生、投递历史裁剪、list 排序、history 分页 | `schedule/schedule/src/{input,runtime,wall,cron,delivery,service,view,update}.lisp` |
| 时间类型 | 无 `timing` 判别联合；记录是 `(:kind :after|:at|:every|:daily|:weekly|:cron …)`；无 `rrule` | `decode.lisp:106-176`、`runtime.lisp:99-105` |
| 存储 | 未移植 storage 域；任务形如 `(:session-id … :record … :status :active|:inactive)` | `delivery.lisp:12-14` 自述；`log.md:936-937` 记「没有 service 与 sessionController」 |
| 事件版本 | `schedule/change` 硬钉 1 | `decode.lisp:17-18,177-182` |
| 服务 | 只有决策函数，没有宿主级 service；task 读取按 `:session-id` 绑定 | `service.lisp:32-50` |
| 工具 | `create/list/update/delete`；`create` 收六个时间选择器；`list` 无分页；文案写 “in this session” | `schedule/tool-schedule/src/{schema,tools,validate}.lisp` |
| 子 agent | 拒绝码已是 `:subagent-session`，文案仍是 “reminders” | `validate.lisp:168-176` |

结论：这是**缺一层宿主级 store/service**，不是改几个函数。工具的 `rrule`/`target` 也没有域对象可落。

## 3. 边界与阻塞点

### 3.1 时区：IANA 名不在本仓

`wall.lisp` 只解析 `UTC` 与固定偏移（`+08:00`），遇到 `Asia/Shanghai` 明确报 `invalid-time-zone`，理由是本仓没有 IANA 数据库（`wall.lisp:22-29`）。上游指南的 RRULE 示例恰好用 `DTSTART;TZID=Asia/Shanghai`。

**决定（建议）**：RRULE 先只支持 `TZID=UTC` 与固定偏移；遇到 IANA 名给出与 `wall.lisp` 一致的拒绝文案。这与现有 `daily/weekly` 的收窄相同，不引入新缺口。等引入 tz 数据库时再统一放开，届时 `timing` 解析与下一次计算是唯一要改的地方。

### 3.2 存储域：不重造通用 domain

上游 `defineDomain` 是存储组合的一部分，本仓没有对应层。移植侧已经有「解码即校验」的做法（`decode.lisp` 的注释）。

**决定（建议）**：不引入通用 domain；为宿主任务定义一层薄接口：

```
schedule-store-list   (store)            -> vector of task records
schedule-store-get    (store id)         -> task or nil
schedule-store-put    (store task)       -> task
schedule-store-delete (store id)         -> boolean
```

先给内存实现（测试与 standalone），JSONL/SQLite 由宿主后续接入。v2 的「首次写后拒开 v1」放在持久化适配器，不放这层。

### 3.3 事件与历史兼容

`schedule/change` 继续以 v1 解码历史事件（冻结数据），新写入走 v2 记录；不重写旧事件，也不提供迁移命令（上游同样「编辑与投递按当前行保存」）。

## 4. 分阶段（每步可独立提交、带测试）

### 阶段 A：类型化 `timing` 与 RRULE（域层）——**已完成（2026-10-30）**

- 新增 `timing` 判别：`(:kind :after|:at|:every|:daily|:weekly|:cron|:rrule …)`；旧 `:kind` 记录用 `decode-schedule-record` 兼容读入。
- `parse-rrule`：一行 `DTSTART[;TZID=…]:YYYYMMDDTHHMMSS` + 一行 `RRULE:FREQ=…[;INTERVAL=…][;BYDAY=…][;COUNT=…][;UNTIL=…]`；只支持 `FREQ=DAILY|WEEKLY|MONTHLY|YEARLY`，其余拒绝为 `:invalid-rule`。
- `rrule-next-occurrence`：给定 `after` 与记录，答下一次命中；`COUNT/UNTIL` 用尽答 NIL（任务 `:ended`）。
- 测试：UTC/`+08:00` 的每日/每周/每月、INTERVAL、BYDAY、COUNT、UNTIL、非法串、IANA 拒绝。
- 落地：`schedule/schedule/src/rrule.lisp`（`parse-rrule`、`rrule-next-occurrence`），`runtime.lisp` 认 `:kind :rrule`；tests/rrule.lisp 11 组用例。

### 阶段 B：宿主 store 与 `target`——**已完成（2026-10-30）**

- 任务记录改为 `(:id :title :prompt :timing :target :status :created-at :updated-at :revision …)`；`status` 用 `:active|:paused|:ended`。
- 内存 store（阶段 B 的实现），`list` 分页与排序（沿用 `service.lisp:list-order` 的口径）。
- `target`：`this_session`（创建者 session-id）、`new_once`、`new`；投递收件人写入 receipt 的 `targetSessionId`。
- 测试：跨 session 可见、分页边界、`paused/ended` 过滤、`target` 三种投递收件人、revision 冲突。
- 已完成的第一步（`timing.lisp`）：`normalize-timing` 校验七种 `timing`，`timing-first-target` 复用 v1 record 构建器算第一次触发（rrule 走 `rrule-next-occurrence`），`timing-recurring-p`。
- 落地：`schedule/schedule/src/host-task.lisp`（`make-host-task`、`edit-host-task` 带 revision 冲突、`+schedule-targets+`/`+schedule-statuses+`，store 泛型 `schedule-store-*` 与内存实现 `make-memory-schedule-store`）；6 组测试。

### 阶段 C：服务与工具面——**已完成（2026-10-30；运行时与组合入口 2026-10-31）**

- `ScheduleService`：`create/edit/view/list/catalog/history/run`，方法签名照上游；本地与远端共用。
- 工具改为 `schedule_create/list/view/edit`：`create` 只收 `title/prompt/rrule/target`；`edit` 收 `action/update|delete + patch + expectedUpdatedAt`；`list` 分页；子 agent 文案改 “A delegated subagent cannot use scheduled tasks.”。
- 系统提示 `tool:schedule` 段改为共享授权说明；`complete: true` 覆盖必须自带。
- 测试：四工具的名字与 schema、分页形状、edit 两种动作、子 agent 拒绝、旧 `update/delete` 不再注册。
- 已完成（`host-service.lisp`）：`host-service-list`（`items/shown/total/limit/offset`、`active` 过滤）、`catalog`、`view`、`create`（自动 `schedule-N` id）、`edit`（`update|delete`，`expected-revision` 冲突与 `:schedule-not-found`），含 5 组测试。
- 已完成第二步（`tool-schedule/src/host-tools.lisp`）：`schedule_create/list/view/edit` 四工具（rrule + target、分页、`patch` 与 `expected-revision`、子 agent 拒绝沿用 `%execute`），`make-host-schedule-tools`/`register-host-schedule-tools` 可供组合调用；6 组测试。
- 已完成第三步：v1 的 `validate/schema/tools` 删除，改为 `wire` + `runtime` + `host-tools`；`runtime.lisp` 提供拒绝面、`tool:schedule` 授权段（`register-schedule-guidance`）与上游四条工具描述；描述与 `TEST` 对齐上游文案。
- 已完成：`schedule-runtime`（到期投递、`this_session`/`new_once`/`new`、按 timing 推进、失败重试）与 `register-schedule-composition`（store + runtime + 四工具 + 授权段一次装好）。

### 阶段 D：持久化适配与远端

- 适配器写 v2、读 v1；首次 v2 写标记（与上游一致，拒开旧二进制）。
- `schedule/create`、`schedule/edit` 的远端请求形状（`request` 参数）。
- 测试：v1→v2 读取兼容、v2 标记后拒开 v1、远端 create/edit 往返。

## 5. 验证口径

- 每个阶段跑 `asdf:test-system "eikonal.harness.schedule.schedule"` 与 `"eikonal.harness.schedule.tool-schedule"`，新增系统依赖要重新生成伞与索引。
- 阶段 C 完成后补一个「子 agent 调 schedule → `subagent_session`」的跨包用例。
- 阶段 D 用临时目录跑真实持久化，断言 v2 标记文件与拒开行为。

## 6. 不在本计划内

- IANA 时区数据库；
- 客户端 Automation 页面（移植无 `client/*`）；
- 历史 Session 日志里的旧提醒自动迁移（上游也要显式重建）。
