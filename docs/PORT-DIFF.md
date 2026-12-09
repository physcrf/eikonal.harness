# PORT-DIFF：与上游不同的地方，以及为什么

> 状态：2026-12-09，RH3.4 收口。上游 TypeScript `deepseek-harness` 已冻结；
> 本文件是**唯一**维护 divergence 叙述的地方，每模块 ≤10 行，只写“为什么不同”。
> 文件头只保留契约与这一行的指针；`Port of` 头是语义出处，不是对齐目标。
>
> 读法：先看 §0 的全局决定，再按模块查。细节证据仍在
> [`native-architecture.md`](native-architecture.md)（七不变量）、
> [`architecture.md`](architecture.md)（当前分层）与各文件头的契约段落。

## 0. 全局决定

- **上游冻结**：不追 DSH 版本；新模块的立项理由必须是 eikonal 的需求。
- **row 名与插件名**：row id 沿用上游；`:name` 用本 port 注册的插件关键字。没有
  插件的 row 不静默消失，列入 `+OMITTED-*-ROWS+` 并写原因。
- **配置一次解析**：上游在 loader 的表达式作用域里读 `process.cwd()`、环境与
  `dshHomePath()`；这里在 `RESOLVE-CONFIG` 解析一次，把字符串写进行。
- **权限模式是关键字**：`DSH_PERMISSION_MODE` 的三种拼写在解析期映射为
  `:read-only` / `:workspace-write` / `:danger-full-access`，typo 在配置期失败。
- **服务 key 是消费者 API**：`+…-service-name+` 常量是公开注册键。RH3.1 后组合根
  用构造函数构造服务并以该键发布；`:provide` 映射只保留给 extra-rows 与
  command-feedback 这类一个 row 两个服务的场景。
- **系统按 activation 合并**：源系统已从 82 收到 60（RH3.4），包名保留为 API；
  合并的必要条件是“同一批激活者”。
- **wire 契约**：`fixtures/wire/` 的 8 条冻结字节是唯一字节契约，由
  `tools/wire-fixtures.lisp` 回放；其余内部协议传对象。
- **失败边界**：五类合法 `handler-case`（边界投影/清理回滚/有记录的隔离/断言/
  测试），`ignore-errors` 已归零；协议层不得吞错。
- **非目标**：事件循环/异步回合句柄、跨 Lisp 实现、跨 OS、上游 wire 兼容、GUI 在本仓。
  逐字增量已经存在（adapter `:on-chunk` → `:agent/assistant-stream`），缺的是宿主侧非阻塞驱动。

## 1. boot.minimal

- row id 取上游 `sdk-minimal`；`:name` 用本 port 的插件关键字，`timer` 与
  `deepseek-llm-api-extensions` 沿用上游名，因为本 port 的插件同名。
- workspace 与 base-url 是配置数据，不是 loader 表达式。
- 不挂 `sandbox`：本树没有服务注入它，`danger-full-access` 下也不读；唯一读者
  terminal-bash 在缺省时 fail closed。
- 省略行：`session-log-deepseek`、plugin inventory、`session-title`、
  `mcp-resources`、`jobs-local`、四条 `invariants`、pwsh 两行、
  `session-persistence-jsonl`、`sandbox`；各有 +OMITTED-UPSTREAM-ROWS+ 的理由。
- 组合根用构造函数（RH3.1），行表只是部署清单。

## 2. boot.standard-driver（host face 与 agent face）

- host face 的 row id 与注入顺序是上游 bundle 的；插件名换成本 port 的关键字。
- `!!js` 的取值（cwd/env/home）在 `RESOLVE-CONFIG` 解析，不在 loader 求值。
- `planning` / `compaction` 组保留上游的组结构；本驱动只挂一个 preset，所以不写
  `isolate` realm——没有第二个实例可冲突。
- 两个 cut（delegation、workflow）整组不挂，host/agent 行一起省略，并登记在
  `+OMITTED-HOST-ROWS+` / `+OMITTED-AGENT-ROWS+`，不逐行解释。
- agent face 是 preset 的 `config.plugins`；`persona` 行在 preset 作用域里 shadow
  部署默认，因为本 port 的 persona 文本属于 preset。
- 组合根用构造函数（RH3.1）；host face 55 行、agent face 18 行、preset 1 行。

## 3. boot.turn

- transcript 从 session 的已结算历史读，不订阅 provider 的 live stream：这样
  surface 与 JSON-RPC answer 只有一个真相。
- agent 由 `CREATE-AGENT` 显式创建并返回 dispose 函数；上游 bundle 让 agent 活到
  进程结束，而本 port 的宿主需要在保留身份用于 resume 的同时释放树。
- `START-TURN` 是本 port 的加性非阻塞入口（一个线程一个 `TURN-JOB`），上游没有
  对应物；它只移动等待，不改变 agent loop 的单写者语义。

## 4. 其它模块（每组一行，细节看文件头）

- **session / session-persistence-jsonl**：事件是 typed class，plist 只在 codec；
  JSONL 版本迁移走 `session-format-*` codec，8 条 wire fixture 钉字节。
- **native.host / native.service**：Cordis 的 inject/provide/scope 译为
  `:inject` / `:provide` / group realm；服务生命周期是四个泛函，loader 用 fixpoint
  而不是文件顺序。
- **native.tools / tool-bundle**：工具是 typed class（args + tool + decoder +
  展开期 predicate）；`define-tool (list …)` 只留给测试。
- **native.llm / llm-deepseek**：provider wire 是 plist codec；DeepSeek 的
  session-log 与 request-field registry 与 provider 在同一系统（RH3.4）。
- **native.sandbox / sandbox-policy**：bwrap 只实现 Linux rung；缺 bwrap 时 fail
  closed，不静默不隔离。
- **native.skill / skill-filesystem**：frontmatter 用本 port 的 YAML 子集；
  filesystem provider 与 registry 同系统（RH3.4）。
- **native.workflow / workflow-ptc**：PTC 引擎是 workflow 的执行形态；delegation
  是可选 seam，缺 subagent runtime 时仍可挂。
- **native.agent / agent-loop**：initiator scope 是进程内单线程的因果归因，不是
  权限或活性证明。
- **test-support / tools**：测试 kit 只提供 mount 与 fixture；工具/服务测试可白盒。

## 5. 维护规则

- 新 divergence 先写这里，再在文件头留一行指针；不在文件头展开。
- 每模块超过 10 行说明它不该在这里，而该进 [`native-architecture.md`](native-architecture.md)
  或 [`condition-outcome.md`](condition-outcome.md) 的契约段落。
- 合并/删除一个系统时，更新 §0 与相关模块行；`facts.sexp` 与伞表是计数真源。
