# 原生契约（HN1.0）

> 状态：2026-12-29 作者确认；HN1 的起点契约（2026-12-30 对齐公开 API 入口与依赖清单）。相关任务页见 eikonal 的
> [`documentation/tasks/HN1-harness-native-lisp.md`](../../eikonal/documentation/tasks/HN1-harness-native-lisp.md)。
> 本文记录“哪些形状是原生决定、由谁做决定、哪些格式仍需互操作”，不是新的实现
> 规格。现有架构见 [`architecture.md`](architecture.md)，硬不变量见
> [`native-architecture.md`](native-architecture.md)。

## 0. 一句话

可信组合在 Lisp 里编译，内部只流动对象，失败用 condition/restart 决定，宿主只经
公开 API 接入；dsh 退为语义参考和旧会话 importer，不再作为逐项 wire 兼容的目标。

## 1. 域对象

内部模块之间传递对象，不传 plist。对象身份与生命周期由所属 owner 系统定义。

| 域对象 | 归属 | 边界 |
|---|---|---|
| agent / turn-job | `native/agent`、`native/agent-loop`、`boot/turn` | 回合提交到 agent 自己的 runner 线程，同一 agent 的回合由命令邮箱串行化；turn-job 是可等待、可取消的回合句柄 |
| session | `native/session` | 会话事件是 typed event 对象；JSONL 只是 codec 出口 |
| event | `native/session` | `handle-event` 是 listener 的 decode 边界；typed reader 只读 decode 后的对象；raw plist 只在 decode/encode 边界，不再进入内部表示 |
| execution | `native/tools` | scheduler、pipeline、tool body 共用的唯一调用形状 |
| tool / service / config | `native/tools`、`native/service`、`native/config` | 定义面由宏展开；运行时读对象，不读临时 plist |
| approval / recovery 决策 | `native/user-approval`、各 owner + host handler | 决策记录是会话事件/typed 记录，不是隐式状态位 |

plist 只允许出现在四个 wire 出口：工具结果、会话日志、LLM provider 请求/响应、
配置。codec 由出口 owner 拥有，不设独立 `native/wire` 系统。

## 2. 失败与决定由谁做

- 失败点所属模块定义并导出 typed condition（带 `:code`、cause 链）；跨系统只 import，
  不复制类。
- 处理或外部投影确实不同的失败才建条件类；没有不同处理的失败不因“一个上游 code”
  增加类。上游 code 留给投影层。
- 可恢复通知用 `condition`，失败用 `error` 子类；`restart-case` 建在产生失败的动态
  范围内，handler 由拥有该生命周期的宿主安装。
- 默认行为不变：没有 handler 时走文档写明的 fallback；自动重试是 policy 的决定，
  不是加了 restart 就自动发生。模型请求失败、上下文超限、turn 预算耗尽、工具失败
  都要能在决策点被宿主选择，且决定能被读到（session 事件或 typed 记录）。
- eikonal 侧通过公开 API 展示/选择 restart；不直接拿 internal plist 或上游 code 做
  控制流。

## 3. 执行模型（已决定）

**目标模型：agent 线程 + 命令邮箱。** eikonal 的聊天支持回合中打断、流式重绘和
多个会话，需要回合在后台推进且能接收取消/steering 命令。因此 HN1.5 按 agent 线程 +
命令邮箱收敛；`start-turn` 与 `run-turn` 都提交到 agent 线程（`run-turn` 对真实
agent 没有 runner 时自动建一个；非 agent 参数仍在调用线程失败），不再以“等待移植
补偿”作为生命周期设计前提。同一 agent 的回合经邮箱串行化；跨线程 `agent-cancel`
立即 abort，并把丢弃排队命令与 inbox 清理排给 agent 线程（取消仍是协作式边界，见
[`cancellation.md`](cancellation.md)）。宿主自己的 `handler-bind` 通过
`:turn-wrapper` 带进 agent 线程。`agent-send`（`followup`/`steer`/`inject` 的公共
路径）从别的线程调用时也进入这条邮箱：目标忙时排队立即返回，目标空闲且唤醒时等
这一回合结束；`agent-when-idle` 把邮箱里待处理的命令也算作未空闲。subagent 子
agent（one-shot 与 continuable）在发布后各自建立 runner，回合在子 runner 上执行；
调用方仍同步等待投递的回合完成。continuable 结算的 registry 并发锁与 `agent-send`
空闲唤醒调用方评估已在 HN1.5.5 收口；空闲唤醒仍保持上面的同步契约。

线程所有权、命令、ticket 与跨线程协议见 [`agent-thread.md`](agent-thread.md)。

## 4. 信任边界

- 可信：源码里的组合宏、预置定义、服务元数据、image 内的 Lisp 代码。
- 不可信：用户配置、会话文件、模型输出、工具参数/结果。配置读取保持
  `*read-eval* nil` 和“只 read，不 load”；不把不可信输入变成可执行 Lisp。
- 工具参数由工具定义导出 JSON Schema；权限/审批在工具执行边界检查，沙箱在进程/
  fs 边界检查；任何边界失败都要显式投影，不得吞成 NIL 后继续。
- live image 重定义只在可信运行时由操作者触发；重启后由定义面重建，不依赖未保存的
  运行时改动。

## 5. 公开 API

`eikonal.harness.api` 是 eikonal 唯一依赖的 API 接入面；HTTP host、CLI、桌面入口都是
适配层。当前入口（以 [`api/src/package.lisp`](../api/src/package.lisp) 的 `:export`
为完整清单，共 25 个）：

- 原有十个：`open-session`、`run-turn`、`register-tool`、`on-event`、
  `set-approval-policy`、`flush-session-store`、`define-context-provider`、
  `context-sections`、`context-prompt`、`define-tool`。
- HN1.1 driver / 回合入口：`resolve-config`、`configuration-option`、`boot-tree`、
  `dispose-tree`、`resume-agent`、`turn-transcript`、`default-recovery-policy`。
- HN1.5 非阻塞回合句柄：`start-turn`、`turn-job`、`turn-job-p`、`turn-job-agent`、
  `turn-job-thread`、`turn-job-done-p`、`turn-job-wait`、`turn-job-cancel`。

宿主持有的值、服务名、条件类、请求事件符号，以及 goal/plan/compaction/subagent
等对象上的操作在 `eikonal.harness.api.values`；两个系统合起来是公开 API 层。
eikonal 聊天后端只依赖公开 API（`eikonal.harness.api` / `api.values`）与公开工具库
（`eikonal.harness.util.json` / `eikonal.harness.util.timeout`），不依赖 boot/native；
依赖清单见 eikonal 的 `code/chat/harness/eikonal.chat.harness.asd`。API 不暴露临时
plist，也不要求调用方知道 boot/native 系统名。内部系统可以重构，公开 API 的调用方
不需要跟着改依赖。

HN1.2 的恢复控制平面同样经 `api.values` 暴露：`provider-request-failed` /
`turn-budget-exhausted` 条件及其槽、`retry-model-request` / `use-fallback-chunks` /
`continue-turn` restart、`recovery-policy` 与 `decide-*-recovery` 泛型，以及
`:turn/recovery` typed event 的构造器。`boot/turn` 的 turn wrapper 安装
`handler-bind` 并把决定写成事件，eikonal 只经公开 API 在 `compute-restarts` 上展示
选项。

## 6. 保留互操作的格式

| 格式 | 定位 |
|---|---|
| dsh JSONL | importer/exporter，不是原生会话真相；旧 v3→v4 codec 只服务导入 |
| 原生会话格式 | HN1.6 定义版本化 JSONL（v5）；记录 typed event、restart/审批决策，供 resume 与 roundtrip；见 [`session-format.md`](session-format.md) |
| LLM provider wire | 保留 JSON 请求/响应 codec；模型/provider 策略为 DeepSeek-only，见 [`provider-policy.md`](provider-policy.md) |
| 工具参数 JSON Schema | 为 LLM 工具层保留；harness 自身配置改用 CLOS/`defconfig` 校验 |
| 配置 | HN1.4 定配置协议；不使用 JavaScript schema 组合器，不执行不可信配置 |

以上格式在边界做 codec，内部不保留双表示。dsh 兼容不再是日常约束；新增“上游
一致性”需求先证明有外部消费者，并作为显式格式工作记录。

## 7. 组合方式（已决定）

standard/minimal driver 的上游组合行改为源码级 `defpreset`/`defharness` 等原生组合，
依赖顺序从服务元数据推导；行树只保留动态加载和 reload 所需的部分。配置由 CLOS
对象 + `defconfig` 生成校验；参数 JSON Schema 只服务 LLM 工具声明。不为了“更 Lisp”
新增宏/CLOS/方法组合；每个定义面都要有 `macroexpand-1` 负例或等价审计。

## 8. HN1.0 基线（2026-12-29 复跑）

- harness HEAD `247344a`；`python3 tools/audit-native.py`：
  57 systems / 724 files / 166,980 lines；I1 outside-allowlist `getf` 4,556
  sites / 691 files；I2 handler sites restart=22, resignal=251, codec=76,
  isolation=171, review=17；I3 context-get=9；I4 schemastery refs=0；
  I5 native systems 3/3；I6 save-lisp-and-die=1；I7 bench cases=13。
- `python3 tools/stats.py`：59 source / 119 tests，768 prod files，169,032 prod
  lines，getf 6,221，plist 2,439，handler-bind 11，restart-case 11。
- 定义面快照见 HN1 任务页 §1.2；数字用于对照，不作永久阈值。
