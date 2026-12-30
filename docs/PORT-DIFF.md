# PORT-DIFF：与上游不同的地方，以及为什么

> 状态：2026-12-09，RH3.4 收口；2026-12-21 复核系统数与驱动行数；2026-12-30 按
> `docs/facts.sexp` 更新源系统数。上游 TypeScript
> `deepseek-harness` 已冻结；
> 本文件是维护 divergence 叙述的历史位置，每模块 ≤10 行，只写“为什么不同”。
> 文件头只保留契约与这一行的指针；`Port of` 头是语义出处，不是对齐目标。
> 细节证据见 [`native-architecture.md`](native-architecture.md) 与
> [`architecture.md`](architecture.md)。
>
> HN1.7（2026-12-29）：本文件与模块头的 “Differences from the original” 是语义
> 出处与历史记录，不再是日常变更的必填项或对齐约束；新增上游兼容需求按
> [`native-contract.md`](native-contract.md) §6 证明外部消费者后作为显式格式工作。

## 0. 全局决定

- **上游冻结**：不追 DSH 版本；新模块的立项理由必须是 eikonal 的需求。
- **row 名与插件名**：row id 沿用上游；`:name` 用本 port 注册的插件关键字。没有插件
  的 row 不静默消失，列入 `+OMITTED-*-ROWS+` 并写原因。
- **配置一次解析**：上游在 loader 的表达式作用域里读 `process.cwd()`、环境与
  `dshHomePath()`；这里在 `RESOLVE-CONFIG` 解析一次。
- **权限模式是关键字**：`DSH_PERMISSION_MODE` 的三种拼写在解析期映射为
  `:read-only` / `:workspace-write` / `:danger-full-access`，typo 在配置期失败。
- **服务 key 是消费者 API**：`+…-service-name+` 常量是公开注册键；RH3.1 后组合根用
  构造函数构造服务并以该键发布，`:provide` 映射只保留给 extra-rows 等一个 row 两个
  服务的场景。源系统已从 82 收口到 62（RH3.4 起；当前值以 `docs/facts.sexp` 为
  准），包名保留为 API。
- **wire 契约**：`fixtures/wire/` 的 8 条冻结字节是唯一字节契约，由
  `tools/wire-fixtures.lisp` 回放；其余内部协议传对象。失败边界遵循五类合法
  `handler-case`；`ignore-errors` 尚未归零（2026-12-21 的 `audit-native.py` 报 7 处）。
- **非目标**：事件循环与并行会话、跨 Lisp 实现、跨 OS、上游 wire 兼容、GUI。非阻塞
  回合句柄已有（`start-turn` / `turn-job`，提交到 agent 自己的 runner 线程）；逐字
  增量已存在（adapter `:on-chunk` → `:agent/assistant-stream`），仍缺宿主侧事件循环。

## 1. boot.minimal

row id 取上游 `sdk-minimal`；`:name` 用本 port 的插件关键字，`timer` 与
`deepseek-llm-api-extensions` 沿用上游名。workspace 与 base-url 是配置数据，不是
loader 表达式。不挂 `sandbox`（本树没有服务注入它；唯一读者 terminal-bash 在缺省时
fail closed）。省略行各自在 `+OMITTED-UPSTREAM-ROWS+` 写理由：`session-log-deepseek`、
plugin inventory、`session-title`、`mcp-resources`、`jobs-local`、四条 `invariants`、
pwsh 两行、`session-persistence-jsonl`、`sandbox`。组合根用构造函数（RH3.1），行表
只是部署清单。

## 2. boot.standard-driver（host face 与 agent face）

host face 的 row id 与注入顺序是上游 bundle 的；插件名换成本 port 的关键字；
`!!js` 的取值（cwd/env/home）在 `RESOLVE-CONFIG` 解析，不在 loader 求值。
`planning` / `compaction` 组保留上游结构；本驱动只挂一个 preset，所以不写 `isolate`
realm。两个 cut（delegation、workflow）整组不挂，host/agent 行一起省略并登记在
`+OMITTED-HOST-ROWS+` / `+OMITTED-AGENT-ROWS+`。agent face 是 preset 的
`config.plugins`；`persona` 行在 preset 作用域里 shadow 部署默认，因为本 port 的
persona 文本属于 preset。组合根用构造函数（RH3.1）；host face 55 行、agent face 19 行
（含 group 子行）、preset 1 行与 preset 内 persona 1 行；标准树共 76 行。

## 3. boot.turn

- transcript 从 session 的已结算历史读，不订阅 provider 的 live stream：surface 与
  JSON-RPC answer 只有一个真相。
- agent 由 `CREATE-AGENT` 显式创建并返回 dispose 函数；上游 bundle 让 agent 活到进程
  结束，而本 port 的宿主需要在保留身份用于 resume 的同时释放树。
- `START-TURN` 是本 port 的加性非阻塞入口：回合提交到 agent 自己的 runner 线程并返回
  一个 `TURN-JOB`（可等待/取消），同一 agent 的回合由 runner 邮箱串行化；上游没有对应物。

## 4. 其它模块（详看文件头）

- **session / persistence / host / service / tools**：事件是 typed class，plist 只在
  codec；JSONL 版本迁移走 `session-format-*` codec；Cordis 的 inject/provide/scope 译为
  `:inject` / `:provide` / group realm，loader 用 fixpoint；工具是 typed class。
- **native.llm / llm-deepseek / sandbox / skill / workflow**：provider wire 是 plist
  codec，DeepSeek 的 session-log 与 request-field registry 同系统；bwrap 只实现 Linux
  rung，缺 bwrap 时 fail closed；frontmatter 用本 port 的 YAML 子集；PTC 引擎是 workflow
  的执行形态，delegation 是可选 seam。
- **native.agent / agent-loop**：initiator scope 是进程内单线程的因果归因，不是权限或
  活性证明。
- **test-support / tools**：测试 kit 只提供 mount 与 fixture；工具/服务测试可白盒。

## 5. 维护规则

新 divergence 先写这里，再在文件头留一行指针，不在文件头展开。每模块超过 10 行说明
它该进 [`native-architecture.md`](native-architecture.md) 或
[`condition-outcome.md`](condition-outcome.md) 的契约段落。合并/删除一个系统时更新
§0 与相关模块行；`facts.sexp` 与伞表是计数真源。
