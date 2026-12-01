# 平台自省层：规划（v3，0.2.0 之后按新代码复核）

> 状态：**completed（2026-10-31 提案，E0–E6 已落地）**；本文是当时的设计记录，
> 当前平台面以代码/测试与 [`lispification-status.md`](lispification-status.md) 为准。
> 0.2.0 已发布（`v0.2.0`，API v9，T8/M0 删完旧栈）；本版按 0.2.0 的代码复核了
> 行号、版本与前置，并把产物观察（E1c）提为正式工作包。
> v2（2026-10-30）按参考代码核对了 v1；v1 的十条修正在 §1。
> 范围：eikonal 认识自己、agent 操作平台的能力层。
> 上位目标：`eikonal/documentation/architecture.md` §1.0「平台，而不是编辑器」；
> 分层与阶段口径见 `eikonal/documentation/platform-roadmap.md`。
> 参考代码：`_reference/cl-agents/`（12 个浅克隆）。逐仓库事实与行号见
> [`reference-code-notes.md`](reference-code-notes.md)，本文只写结论与做法。
> 前提：0.2.0 已发布（T8 / K1 / A2 / I5 已收口）；本规划从现在开始，不再等待发布。
> 编号：本文件的 **E0–E6 是工作包**；`platform-roadmap.md` 的 P0–P4 是路线层，两套不通用。

---

## 0. 结论

1. **eikonal 已经是「宿主 image + 常驻 harness」的形态**，所以运行时自省不需要协议、
   不需要独立 provider：同进程 `sb-introspect` 就够。v1 的「runtime seam 放 harness core」
   是把一个不存在的跨进程问题当成第一优先级。
2. **真正缺的是「平台的查询与命令面」**：命令能被列出/描述/反查/调用，缓冲区与 document
   能被查询，选区/模式/point 能被读到；并且这些答案与 `C-h` 出自**同一份数据**。
3. **命令调用已经有现成路径**：M-x 走 `execute-frame-command (cons command args)`，
   `editor-write` 已经走命令 undo 组。`call-command` 应当复用这条路径，而不是新建 registry。
4. **三个机制必须分开**：**暴露**（哪些工具在 schema 里）、**审批**（这一次要不要问人）、
   **回退**（做完能不能撤）。参考实现里没有一个是把 safety-level 当审批用的。
5. **进程隔离不是安全边界**。dsmr-mcp 的 hermetic 只隔离崩溃；唯一被强制的行为边界是
   文件路径。对 eikonal，能真正约束 agent 的是动作空间 + 审批 + undo + 文件包含，
   不是「起个 worker」。
6. **image 内没有硬超时**。`bt:with-timeout` 能打断，但不能保证被打断的代码留下干净状态；
   硬杀只对 worker 成立。attached 下只能记录、提示、事后回滚。
7. **评测前置，且分两层**：脚本驱动的工具面一致性（无模型、可进 CI）+ 真模型的任务通过率
   （有重复、有显著性）。v1 只有后者，会让前六周没有可回归的信号。
8. **自举的最后一道闸是 image 代际，不是 reload**。不兼容的结构/类重定义会让 image 永久
   中毒；必须先外部编译，再决定是否在 image 内加载，并保留可回滚的 image。
9. **观察面按运行时收益排序**：点查询 > 渲染产物 > 整树；文件能答的不问 image。
   论文与数据两个场景都适用（§3.4）。

按此执行，E0–E4a 约 5 周可交付「命令 + 查询 + 产物观察 + 宿主运行时只读 + 受限写」；
E5 评测从 E1 起并行；E6（自举）按需再开。**目标 image 不在本版**（§3.2）。

---

## 1. v1 的十条修正

| # | v1 说法 | 代码事实（出处） | v2 结论 |
|---|---|---|---|
| 1 | 默认 hermetic，attached 显式开启 | dsmr-mcp 默认 `:attached`；hermetic 是「没有活 image」的退路（`dsmr-mcp/docs/modes-and-transports.org:20,33`） | eikonal 与 harness 同进程，**只能 attached**；不存在「默认 hermetic」这个选项 |
| 2 | 真正的边界是「独立 worker + sandbox」 | hermetic「isolates a crash, not a worker's actions」；任意 eval 是 accept 风险（`docs/threat-model.org:24,31`；`src/hermetic/pool.lisp:1-25`） | worker 不是安全层，本版也不用；边界改为动作空间 + 审批 + undo + 文件包含 |
| 3 | eval 要给 deadline | `bt:with-timeout` 包求值（`cl-mcp-server/src/evaluator.lisp:193-218`）；硬杀只对 worker，attached 永不强杀（dsmr pool 注释） | attached 下的 deadline 是**协作式**：超时只报告 + 提示，不承诺打断后状态干净 |
| 4 | 每条命令声明 safety-level 并审批 | agent-q 的 safety 只是**暴露上限**，默认 `:moderate` 让 dangerous 工具根本不出现（`src/tools/registry.lisp:19,43`；`src/llm-integration.lisp:67`）；真正的 ask 门是 cl-chariot 的纯函数（`src/permission.lisp:17-42`） | 拆成三件事：暴露上限 / 逐次审批 / 事后 diff 复核；safety-level 只负责第一件 |
| 5 | 命令统一要先建 command registry 再包工具 | M-x 已是 `(execute-frame-command frame (cons command args))`（`eikonal/code/gui/clim-esa/extended-command.lisp:581-583`）；`editor-write` 已走命令 undo 组（`editor-tools.lisp:227-303`） | 统一路径已存在且被验证；`call-command` 就是同一行，不新建 registry |
| 6 | 指纹用 SHA-256（引 cl-chariot） | cl-chariot 是 **FNV-1A**（`src/policy.lisp:62-65`），且 policy pack 明确不含 provider/工具（`:5-7`）；SHA-256 + 规范化形式在 cl-harness（`next/src/policy-pack.lisp:1-10`） | 指纹按 cl-harness 做：规范化 plist → SHA-256；显式包含工具 schema 与动作空间 |
| 7 | 评测在「一次性 sandbox」里判分 | operandi 一次性的是**目录与 oracle 子进程**，agent 仍在宿主 image 里跑（`evals/suite.lisp:150-200`） | 分两层：oracle/workspace 隔离（便宜）+ 整进程隔离（重启一个 eikonal 跑平台任务，与目标 image 无关） |
| 8 | Stage 6：改源码 → 重编译 → 跑测试 → 失败回滚 | 不兼容的 struct/class 重定义会让 image **永久**无法再 reload，回滚源码也没用（`cl-sm-harness/.../tool-catalog.lisp:875-890`） | 自举必须「先外部编译 → 只加载 defun 级改动 → image 代际快照」；不能只靠 reload |
| 9 | 会话 reset 可作为隔离手段 | cl-mcp 的 reset 只解绑记录过的定义，方法「skip for now」（`src/session.lisp:76-90`） | 不用 reset 做隔离；隔离只能靠新进程（本版只在评测/自举时用） |
| 10 | 错误面要给 condition + restarts | slynkmcp 解析 restart 但**从不打印**，因为下游没有东西能调用（`src/slynk/debug.ts:13-15`） | 没有 `invoke-restart` 之前不列 restart；错误先给「能定位的那一帧」，细节按需 |

还有两处事实性修正，影响排期：

- **v1 把「编辑器状态无查询 API」当成空白**：实际上已有 `editor-buffers` / `editor-read` /
  `editor-write` 三个工具与编辑器桥（`eikonal/code/chat/harness/harness.lisp:786-914`）。
  E1 是**扩面 + 服务化**，不是从零。
- **v1 的 MCP spike 直接删掉**。eikonal 的 agent 是原生居民，不存在外部调用者；
  这一项从排期里移除，不是延期（见 §3.3）。

---

## 2. 已经有的：不要重做

| 能力 | 位置 | 现状 |
|---|---|---|
| 编辑器读工具 | `editor-buffers` / `editor-read`，`eikonal/code/chat/harness/harness.lisp:872-892` | 可用；对象缓冲区返回 `.eikon` document form |
| 编辑器写工具 | `editor-write`，同文件 `:894-914` | 可用；走 frame 线程 + 命令 undo 组；对象缓冲区拒绝整段替换 |
| 编辑器桥 | `eikonal/code/chat/chat.lisp:684`（struct）、`chat.lisp:679-755`；装配在 `code/gui/clim-esa/gui.lisp:811-836` | 只读三函数 + 一个受限写；按会话选 frame |
| 帧线程调度 | `code/gui/clim-esa/editor-tools.lisp:246-303` | pending 槽 + 轮询等待；同一时刻只允许一个改动；10 秒上限 |
| 命令发现 | `extended-command.lisp:31-105, 514-535`；api v9 导出 `code/api/packages.lisp:303-316` | 显示名/函数名/按键/可见性都能查 |
| C-h 数据函数 | `code/gui/clim-esa/help.lisp` 的 `help-command-source-line:248`、`help-find-symbol:486`、`help-table-bindings:716`、`help-command-bindings:773`、`help-mode-buffer:957` | 数据与渲染混在同一层，但**数据已经存在** |
| 工具注册与可见性 | `eikonal.harness/core/tools/src/index.lisp:1427`（`:when` 说明）、`:1474-1506`（`tool-runtime-restrict`） | `:when` 谓词按 activation 判定；`tool-runtime-restrict` 支持 allow/deny |
| 审批 | `interaction/user-approval/src/index.lisp:104-125, 376` | `:ask` / `:never`；`allowed-once`/`rejected`/`cancelled`/`unavailable`；无 answerer 即拒 |
| 文件包含 | `fs/fs-sandbox/src/index.lisp:1-20`；`sandbox/sandbox-policy/src/index.lisp:126-133` | 策略级路径围栏（非内核边界）；默认 `:read-only` |
| 超时 | `guard/timeout-policy/src/index.lisp:1-20` | 协作式：工具自报 `timeout-ms`，包装器只发信号 |
| 会话审计 | harness 工具调用记录；审批的 ask/outcome 成对落会话 | 自省调用**天然**被记录，不需要新事件类型 |

缺口只有五类：命令工具、文件/选区/模式查询、document 结构查询、宿主运行时只读、
以及「C-h 与工具同源」的一致性证明。写路径、审批、undo、文件围栏都已具备。

---

## 3. 三个机制，两个运行时

### 3.1 三个机制

| 机制 | 回答的问题 | 实现 | 失败时 |
|---|---|---|---|
| **暴露** | 这个 preset 里，模型看得到哪些工具 | 动作空间模式（§4.3），装配期 `tool-runtime-restrict` | 看不到，也就不可能调用 |
| **审批** | 这一次操作要不要问人 | `tools/pre-execute` 瀑布返回 `:ask`，core 的 `service-ask` 走 approval seam；批准只对本次动作有效 | 无 answerer → 拒绝（fail-closed） |
| **回退** | 做完能不能撤 | 命令 undo 组；`editor-undo` / `editor-redo` 工具 | 不能撤的命令标 `:undo-group nil`，并在结果里说明 |

规则：

1. 一个操作**必须**落在某个模式里；模式决定暴露，不决定审批。
2. 审批只给「不可逆且没有 undo 组」的少数操作：`lisp-eval`、`lisp-load-system`、
   无 undo 的破坏性命令（关未保存缓冲区、删文件、退出）。
3. **有人复核的写可以降档**：参考实现里整文件写是 `:dangerous`，而「先出 diff 再让用户
   逐 hunk 接受」是 `:moderate`（agent-q `buffer.lisp:68-73` vs `diff.lisp:12-20`）。
   这条照搬：`editor-write` 因为整体可撤销而落在 `:write`（不是 destructive）；未来的「提案—复核—应用」
   走同一条降档逻辑。

### 3.2 两个运行时（只做宿主 image）

| | **宿主 image** | **目标 image** |
|---|---|---|
| 是什么 | eikonal 自己所在的 SBCL | 用户正在开发的那个项目 image |
| 现状 | 同进程；harness 常驻 | 未连接 |
| 自省手段 | `sb-introspect` / MOP，直接调用 | Slynk attach，或 fresh worker 加载系统 |
| 风险 | 改坏编辑器自己（结构重定义可致 image 中毒） | 改坏用户自己的 image |
| 本规划 | **E3 只读、E4a 受限写** | **不在本版**；需要时另立提案 |

**宿主 image 的自省是「平台认识自己」，目标 image 的自省是「帮用户调试项目」。**
两者共用工具名族与结果格式，但 provider、风险与阶段完全不同。本版只做前者：它不需要任何
网络协议、不需要新依赖，而且对平台自举直接有用。

目标 image 不是「以后再说」的含糊项，而是**明确未列入**：它要引入跨进程（或 Slynk）
的线格式纪律、连接生命周期、崩溃/挂死处理，而且能看到活状态的 attached 模式**不能强杀**。
等宿主 image 这条被评测证明有用、且出现「项目跑在另一个进程」的真实需求，再单独提案。

**自改（E6）不需要它**：改的是宿主 image 的源码，编译/测试用一次性 build 子进程
（无会话、无协议），加载走 E4a，回滚走 image 代际。三者都不用连另一个 image。

### 3.3 明确不做：MCP 与外部 agent

**不做 MCP server，不做 ACP/协议适配，不支持外部 agent 驱动 eikonal。** 理由不是排期，
是形态：eikonal 的 agent 与编辑器在同一个 image 里，工具就是函数调用；加一层协议只会
多出「stdio 护栏、跨端字面量、会话 reset」这些参考实现里已经踩遍的坑，换不到任何能力。

这条是硬边界，不列入开放问题，也不留「以后再说」的口子。参考仓库里的 MCP server
（cl-mcp-server、dsmr-mcp、slynkmcp）只借**机制**——错误分层、文件边界、报告顺序——
不借协议。跨 image 与外部 agent 是两件事：前者也不在本版（§3.2），后者永远不做。

### 3.4 观察面的运行时收益（只算运行时）

前提：不算开发成本，只问「跑起来之后，agent 多看一眼 image，值不值」。

| 观察 | 文件能答吗 | 运行时成本 | 收益 |
|---|---|---|---|
| 选区 / point / 这个位置是什么节点 | 不能 | 几十 token | **正** |
| 未保存、模式、脏标记 | 不能 | 几十 token | **正** |
| 这一页排出来什么样 | 不能（要编译） | 一张图 | **正** |
| 整篇 document 树 | 能（解析源文件） | 2–5 倍 token | **负** |
| 定义 / 类 / 调用链 | 能（grep 源码） | 中 | 论文/数据为零；平台开发为正 |

**粒度决定符号。** 点查询几乎免费；整树和整对象会挤掉上下文，还会因截断而要求重问。
现状的观察面是「整块缓冲区 / 整份 document form」，对长论文是负的。

**权威副本决定「文件能不能答」。** 先问一句：文件是真相，还是投影？

- `.tex`：文件是真相，PDF 是投影 —— 文件能答绝大多数问题，image 是多余的。
- `.eikon`：**document 是真相，页面是可运行形式的投影** —— 节点身份、位置、注解、事务、
  选区都不在文件里：

| 问题 | `.tex` | `.eikon` |
|---|---|---|
| 没保存的改动是什么 | 文件没有 | 只有 image 有 |
| 这个公式的哪个子式被选中 | 靠文本偏移猜 | 只有 image 有节点路径 |
| 注解/装饰覆盖哪些节点 | 文本里没有 | 只有 image 有 |
| 上一次编辑的 undo 组是什么 | shell 历史 | 只有 image 有 |
| 正文批量内容 | 文件更便宜 | 文件仍更便宜 |

所以 `.eikon` 抬高的是**点查询在全部问题里的占比**，不是整树的观察价值。用 `.tex` 时
「问 image」是例外；用 `.eikon` 时它是常规动作，但仍然是问点不问树。

**一个要避开的滑坡**：document 是 Lisp 对象，很容易让 agent 直接 eval 一段代码去改节点。
那会绕过事务与 undo —— 正是 `.eikon` 相对 LaTeX 的优势。改文档走 document 命令 + 事务，
不走任意 eval；E4a 不因 `.eikon` 变得更有价值。

四项运行时成本：token；快照漂移（拿到 selection 后用户动了光标）；序列化风险（大对象、
循环、闭包）；串行化（frame 操作排队）。

四条规则：

1. **权威副本**能答的用文件（便宜、可 diff、可复现）；投影答不了的问 image。
2. 只有 image 知道的，问 image，但**问点不问树**。
3. 判断「看起来对不对」看渲染产物（PDF 页图），不看结构树。
4. 数据的探索问 image，数据的记录写文件。

分任务：

- **论文**：点查询 + 单页渲染为正；整树 + 运行时定义自省为负。今天缺的正是点查询，
  补上就翻正。
- **数据**：同 image 探索为正（类型/形状/摘要、避免重算）；数据在子进程为零；
  落盘记录必须走文件。

对阶段的影响：

- E1 的工具优先级按此排：`editor-selection` / `editor-node-at-point` / 模式与脏标记先做；
  `editor-document` 默认只给摘要，整棵树必须显式要求。
- E3 的六件里，`lisp-describe` / `lisp-class` 只在「代码/数据跑在同一个 image」时为正；
  `lisp-callers` / `lisp-macroexpand` 对论文与数据为零，排在后面。
- E4a 对论文/数据不必要；它的目标用户是 E6 的平台开发。
- 运行时收益最高的**产物观察**（编译日志定位、PDF 单页图）目前不在工具面里。
  0.2.0 之后它已提为正式工作包 **E1c**（约 3 天，排在 E1b 之后，见 §5），
  而不是加强 E3/E4a；PDF 页图复用现有图片结果通路（`read_image` 已是同一形态）。

---

## 4. 设计

### 4.1 一个 seam：`eikonal.editor` 里的 platform 模块

**不开新系统**。依赖方向只有一个：`eikonal.editor` → `eikonal.editor.base`，
`eikonal.api` → `eikonal.editor`。插一个「依赖 editor.base、又被 editor 依赖」的新系统
会成环，所以平台查询放 `eikonal.editor` 内部，按加载顺序拆成两个文件：

- `help-data.lisp`：把 `help.lisp` 里**已经存在**的数据函数（`help-command-source-line`、
  `help-find-symbol`、`help-table-bindings`、`help-command-bindings`、`help-mode-buffer`）
  搬出来，纯函数、返回 plist；`help.lisp` 改为消费它，渲染代码不动。搬的时候把这些函数
  依赖的私有助手（`help-symbol-satisfies-p` / `help-parse-qualified-name` / `help-packages`）
  一起搬，否则会前向引用。加载顺序：`extended-command` → `help-data` → `help` →
  `help-commands`（键位查询要 `command-key-sequences`，它在前一个文件里）。
- `platform.lisp`：在 `help-data` 之上做组合——`commands` / `state` / `runtime` 三个分区；
  `call-command` 与 `commands` 放这里（依赖 `extended-command` 的键位与参数表）。

约束：

- 对外**无副作用**：返回 plist，不写缓冲区、不开窗口、不弹提示；frame/session 只作为
  显式上下文参数（不给时退回当前 frame，和 `help-find-symbol` 现有的做法一致）。
- `eikonal.api` 升一版（0.2.0 时是 v9，目标 v10），把三个分区的只读函数导出；插件与 UI 都走 api。
- `C-h` 的 `help-render-topic` 改成「先取 plist，再渲染」；`help-out-*` 只负责排版。
- 聊天层不直接依赖这些函数：沿用已有的 `editor-bridge`（`code/chat/chat.lisp:679-755`），
  由 GUI 在装配时填槽，`eikonal.chat.harness` 只调桥。

为什么放 eikonal 而不是 harness：`platform seam` 描述的是编辑器对象（buffer / document /
command / mode），harness 不该认识这些概念。harness 只提供工具注册、审批、超时、审计。

**对 `.eikon`，主编辑面是 document 命令。** document 是真相、页面是投影，节点身份要保住；
`editor-write` 的字符串替换只是兜底，不该是 `.eikon` 的默认改法。所以 E2 的
`call-command` 白名单要优先收既有的 document 结构命令（改子式、插引用、改块），
而不是把 `editor-write` 当默认改法。

### 4.2 工具面：两族，薄封装

沿用已有的 `editor-*` 命名（`editor-buffers` / `editor-read` / `editor-write`），新增：

| 工具 | 作用 | 分区 | 模式 |
|---|---|---|---|
| `editor-commands` | 列用户命令：名字、显示名、来源、按键、安全级 | commands | read |
| `editor-command` | 描述一条命令：签名、参数、按键、文档、可否 agent 调用 | commands | read |
| `editor-where-is` | 键位反查（`C-x C-f` → `find-file`） | commands | read |
| `editor-call-command` | 以 agent 身份执行一条命令 | commands | act |
| `editor-undo` / `editor-redo` | 撤销/重做最近一次命令 | commands | act |
| `editor-mode` / `editor-modes` | 当前缓冲区的 major/minor 模式与能力 | state | read |
| `editor-selection` | point / 选区 / 活动面板 | state | read |
| `editor-node-at-point` | point 所在的节点、父链、子式路径 | state | read |
| `editor-document` | document 摘要：节点类型计数、对象位置、脏标记；整树需显式参数 | state | read |
| `editor-page` | 把当前 PDF / 页面渲染成一页图片结果 | state | read |
| `editor-build` | 跑构建命令，把首条错误解析成「文件:行:消息」 | commands | act |
| `lisp-describe` | 符号：类型/值/文档/定义位置 | runtime | runtime-read |
| `lisp-arglist` | 函数的 lambda list | runtime | runtime-read |
| `lisp-callers` | 调用方，带 `basis: :xref\|:grep` 置信度 | runtime | runtime-read |
| `lisp-macroexpand` | 宏展开（限一层/全展开可选） | runtime | runtime-read |
| `lisp-class` | 类、父类、槽、方法 | runtime | runtime-read |
| `lisp-system` | 系统/版本/features/已加载系统 | runtime | runtime-read |
| `lisp-compile` | 只接受 `defun/defmethod/defmacro/defgeneric` | runtime | runtime-dev |
| `lisp-eval` | 任意 form（审批 + 模式双闸） | runtime | runtime-dev |
| `lisp-load-system` | ASDF 加载（审批） | runtime | runtime-dev |

约定：

- 输出沿用现有 `editor-*` 的**单字符串契约**（`{"type":"object","properties":{"text":…}}`），
  保证渲染一致；结构化数据留在 platform 模块的返回值里，未来要结构化输出时不用改服务。
  文本类工具都走这个契约；产物图（如 E1c 的 PDF 页）走图片结果通路，不塞进字符串。
- **registry 不自动 spill**：每个工具自己定输出上限；超限的大结果（整树、callers 长列表）
  用 `spillStore` 落盘，owner 记 `(:session-id …)`、source 记
  `(:kind :tool :tool-name … :call-id …)`，回 locator + 取回提示。bash 是现成的参照
  （`shell/tool-bash` 的 spill 路径）。
- 工具名、参数名、错误码是**对外契约**，进评测钉住（§6.1）。
- 没有 provider 就整族不注册（`:when`），不占 schema、不占失败面。

### 4.3 动作空间模式（数据，不是散落的 if）

| 模式 | 工具族 | 用途 |
|---|---|---|
| `:editor-read` | `editor-buffers/read/commands/command/where-is/mode/modes/selection/node-at-point/document/page` | 只读审阅、CI |
| `:editor-act` | `:editor-read` + `editor-write/call-command/undo/redo/build` | **默认**（与现状一致） |
| `:runtime-read` | `:editor-read` + `lisp-*`（只读） | 诊断、问答 |
| `:runtime-dev` | `:editor-act` + `lisp-compile/eval/load-system` | 平台开发，显式开启 |

装配方式：preset 选模式 → 驱动在装树时用 `tool-runtime-restrict` 下发 allow 列表 →
模式名进会话投影（可审计、可复现）。默认保持 `:editor-act`：现状已经暴露
`editor-write`，先收紧会让用户行为倒退；等 Tier B 评测显示写工具被误用，再讨论收紧默认。

### 4.4 命令调用：复用 M-x 的那一行

M-x 的实现是：找到命令 → `read-command-arguments`（按 `climi::*command-parser-table*` 的
`required-args` 逐个读）→ `(execute-frame-command frame (cons command arguments))`。
agent 调用只需要把「读参数」换成「收参数」：

1. `find-command-by-name` 解析名字；检查 `command-visible-p`（内部命令拒绝）与
   `:agent-callable` 元数据。
2. 必填参数从 JSON 取；缺省值取命令声明里的 `:default`；类型按 `parse-command-argument`
   转换（同一函数，不另写一套）。缺参 → 返回缺哪些，不进入任何交互读取。
3. 在 frame 线程上执行：把 `editor-tools.lisp` 的 pending 槽抽成通用的
   `call-on-frame-thread`（一个 thunk、一个结果、一个错误、一个完成标志；同一时刻一个；
   超时给出明确 condition 而不是静默失败）。thunk 由平台服务构造，模型只能提供命令名与
   参数值，不能提供代码；pending 槽仍是 frame 上的单槽，不做队列。
4. 仍用 `(cons command args)` 交给 CLIM 命令处理器——**undo 组、命令历史、钩子全部照旧**。
5. 结果：命令的返回值 + 「有没有可撤销的 undo 组」。不可撤销的命令在元数据里标
   `:undo-group nil`，结果里显式说明。

不做的：

- 不读迷你缓冲。会读输入的交互命令（`query-replace`、`isearch`、`M-x` 本身）列入
  `:agent-callable nil`，调用时给「这条命令需要交互」的明确拒绝。
- 不新建命令注册表、不复制参数解析、不绕过命令处理器。
- 首版只开放一份**显式白名单**，由 E0 的扫描得出（预计 10–15 条），不是按常用度挑：
  候选是「required args 的呈现类型可转换」且「命令体不读迷你缓冲」的命令
  （`set-mode`、`split-window`、`comment-line`、`undo`/`redo`、`toggle-read-only`、
  `save-buffer`…）。`find-file`/`write-file`/`isearch-forward`/`describe-*` 在 body 里读
  输入，**不可 agent 调用**；打开/另存文件要另做平台操作，不走 `call-command`。

**先做一天 spike**：用 5 条代表性命令验证「typed args 的 command tuple 能跑通
`execute-frame-command`，并且产生一个 undo 组」。若不通，退回到「给每条命令加一个
非交互入口函数」，而不是硬改 CLIM。

### 4.5 审计

- 工具调用已由 harness 记录；**不加新事件类型**（cl-harness 的九个粗粒度事件是正确做法）。
- 审批的 ask/outcome 已由 `user-approval` 成对落会话，工具里不要自己再记一份。
- 需要补进 payload 的只有三个字段：`mode`（动作空间）、`safety`（只读/写/破坏）、
  `operation-id`（平台侧生成的单调 id，用于把「调用 → 审批 → undo」串起来）。
- 会话投影里记模式与 preset；同一段对话因此可复现「当时模型能看到什么」。

### 4.6 错误面

沿用 harness 的结构化失败（`code` + message），新增稳定码：

| 码 | 何时 | 文案要给什么 |
|---|---|---|
| `COMMAND_NOT_FOUND` | 名字解析不到 | 最接近的 3 个命令名 |
| `COMMAND_NOT_AGENT_CALLABLE` | 内部命令或需要交互 | 该命令需要什么、建议用哪个工具 |
| `COMMAND_ARGS_MISSING` | 缺必填参数 | 参数名 + 类型 + 默认值 |
| `COMMAND_DENIED` | 审批拒绝 | 拒绝原因、不要重试 |
| `PLATFORM_BUSY` | 已有一次 frame 操作在跑 | 稍后重试；不要并发改同一缓冲区 |
| `RUNTIME_COMPILE_REFUSED` | 非白名单算子/包 | 允许的算子清单、为什么 |

原则（来自 slynkmcp / cl-mcp-server）：默认**不**打 backtrace、**不**列 restart；
只在 `lisp-eval` 失败时给「第一帧有源码位置」的调用链，其余细节由 `lisp-describe`
按需取；失败原文留在会话记录里，不重复塞进工具结果。

---

## 5. 阶段

每阶段四件事：已有、缺口、判据、不做。不达标不进下一阶段。

> **启动门**：本规划的工作包在 0.2.0 发布后才开工。开门的硬条件是 `v0.2.0` 标签 +
> `make release-check` 全绿；status 是否承认发布、T8/K1 是否收口是人工复核项。判定细节与
> 当前快照见 [`image-observation-start-gate.md`](image-observation-start-gate.md)。
> 门未开之前只改文档。

### E0 口径与元数据（2–3 天）

- 已有：工具注册、可见性、审批、文件围栏。
- 缺口：没有成文的词汇表与元数据字段；现有三个 `editor-*` 工具没有登记安全级/模式。
- 做事：写 `docs/platform-contract.md`——模式表、工具表、命令元数据键
  （`:safety` `:undo-group` `:approval` `:agent-callable` `:source`）、错误码表；
  给核心的 91 条用户命令（运行时；源文件里定义 95 处，含未加载的包）做一次分类统计，
  并按**两道筛**挑出
  首批 10–15 条可调用命令：
  ① **运行时自动**：用 `command-required-args` 读 `climi::*command-parser-table*`，
  输出「命令 × 必填 ptype」表；保留 ptype 在 `parse-command-argument` 支持集内的
  （string/integer/mode/member/or/completion）；
  ② **人工**：命令体是否读迷你缓冲（`read-minibuffer-line`，0.2.0 时 28 处）没法静态判定，
  对候选逐条过一遍，结论写进 `:agent-callable` 元数据——不要试图从源码解析自动推断。
- 判据：一页纸能回答「某个工具在哪个模式、要不要审批、能不能撤」；不写产品代码
  （第一道筛的扫描脚本可以是一次性 `dev/` 脚本，不入产品路径）。
- 交付：`docs/platform-contract.md`（2026-10-31 完成）——四档模式、25 个工具（3 已有 + 22 新增）、
  命令元数据、错误码、首批 15 条白名单、91 条命令扫描表（`command-scan-0.2.0.tsv`）。
- 不做：不做全量标注；不给所有命令加元数据。

### E1 查询面服务化（约 5 天）

> 分两步：**E1a 数据层**（抽 `help-data`）、**E1b 点查询**（8 个 `editor-*` 工具）；
> 紧随其后的 **E1c 产物观察**（3 天）在关键路径上，见 §5。

- 已有：C-h 的数据函数、`editor-buffers/read`、api v9 的命令查询。
- 缺口：数据没有 plist 出口；没有 document/选区/模式工具；C-h 与工具各算各的。
- 做事：先把 `help.lisp` 的数据函数抽成 `help-data.lisp`（新增文件，排在 `help.lisp`
  之前），再在其上做 `eikonal.editor` 的 `platform` 模块（`commands` + `state` 两分区）；
  api v10 导出；`help-render-topic` 改为消费同一份 plist；`editor-bridge` 按需加槽
  （命令描述、选区、document 摘要），GUI 在装配时填；注册 8 个 `editor-*` 查询工具，
  先做点查询（selection / node-at-point / mode / dirty）。
- **E1b 已完成（2026-10-31）**：`platform.lisp`（命令/键位/模式/缓冲区/选区/节点/
  文档摘要的 plist 出口）+ `eikonal.api` v10 + `editor-bridge` 的单个 `query` 槽
  （`editor-query`，不按查询种类加槽）；dsh 侧 8 个只读工具（`editor-commands` /
  `editor-command` / `editor-where-is` / `editor-mode(s)` / `editor-selection` /
  `editor-node-at-point` / `editor-document`）。审计 `check-platform-query` 64 项
  （含 10 条命令的显示名/按键/来源同源），`check-package-runtime` 143 项，
  `make check` 全绿。
- **E1a 已完成（2026-10-31）**：`help-data.lisp`（289 行）搬出 18 个数据定义——五个入口
  （`help-command-source-line` / `help-find-symbol` / `help-table-bindings` /
  `help-command-bindings` / `help-mode-buffer`）+ 符号查找助手 + 键位比较/扫描 +
  `help-binding` 结构；`help.lisp` 减 268 行；`eikonal.editor.asd` 在 `help` 前插入
  `help-data`。验证：`make check` 21/0；`check-help` 65/0、`check-command-layer` 37/0、
  `check-editor-tools` 27/0；`make audit` → `CHECK-ALL-OK`。
- 点查询的原语已核实（2026-10-31）：caret 是 document-position
  （`document-position-index/offset`），`document-node-at` 取节点，公式用
  `formula-node-path-at-offset` 取子式路径；注解只有 `document-annotations` 全量，
  取范围内的要线性筛（小文档足够，大文档再谈索引）。
- E1a 的迁移面已核实：五个数据函数都在 `eikonal.editor.base` 包内，搬到同包的新文件
  **不改任何调用点**，只改加载顺序；`help-render-topic` 不直接调它们，消费方是
  `help-out-*` 渲染函数，数据/渲染的分界就落在这一层。
- 桥的扩展点已核实：`make-editor-bridge` 全树只有 3 处引用（`chat.lisp` 的 struct、
  `chat/packages.lisp` 的导出、`gui.lisp` 的装配）；加 4 个查询槽只需动这三处 + 导出新访问器。
- selection / mode 的原语已核实：选区是 pane 的
  `base:view-state-selection`（document range），没有 pane 时就是 NIL；major mode 走
  `base:buffer-mode`，minor 走 `buffer-minor-modes` / `active-minor-modes`。所以
  `editor-selection` 在无 frame 的审计里只能返回「无选区」，有选区的那部分必须 offscreen。
  输出形状随之确定：选区用 `document-range-start` / `document-range-end` 转成两个
  `(index . offset)`，point 用同一个 position 表示——不需要新的 document 协议。
- 同源审计的落法已核实：`dev/audits` 已有共用助手 `audit-support.lisp`——`(check name ok
  [detail])` 打 `@@@ 通过/失败`，`(report-audit :label …)` 打汇总并在失败时返回 NIL；
  脚本必须显式消费它（`(unless (report-audit …) (uiop:quit 1))`），否则
  `check-audit-contract` 这条元审计会判红（0.2.0 已发布，见 gate R16/R35）。登记仍走
  `check-all.sh` 的 `run_audit`。命令/模式/符号三类主题可在 **无 frame** 下跑
  （`help-find-symbol` 对 frame=NIL 回落 `global-table`）；buffers/selection/document
  需要 offscreen frame，按 `check-typeset-surface` 的 `SDL_VIDEODRIVER=offscreen` 形态。
- 判据：**同源审计**——对固定 30 个主题（命令/模式/符号/键位/缓冲区），
  `editor-command` 等工具的字段与 C-h 渲染用的字段逐项相等；`make audit` 全绿（项数按
  届时实际值，不写死）；
  schema 里只多出所选模式的工具。
- 不做：不重排 help 的渲染模板（只换数据来源）；不做 xref/Info。

### E1c 产物观察（约 3 天，E1b 之后）

- 目标：让 agent 看见「编译结果」和「排出来的页面」，而不只是源码。对论文/报告，
  这是运行时收益最高的一项（§3.4），0.2.0 的 typeset/PDF 已让它可做。
- 做事：
  - `editor-page`：把 PDF 的指定页渲染成 PNG，返回**路径**；图片由现有 `read_image`
    提交（复用附件存储与图像能力门禁）。PDF 包按需软取，缺 `eikonal.pdf` 时报错而不是
    让核心依赖它。
  - `editor-build`（可选第 2 步）：跑项目构建命令（LaTeX 默认 `latexmk`，项目配置可覆盖），
    捕获输出、把首条错误解析成「文件:行:消息」。它执行外部进程，接 `:ask` 审批，
    并沿用 shell 的沙箱/超时；若证明与 bash 重复，就砍掉，只留 `editor-page` 与文档里的
    构建配方。
- **E1c 已完成（2026-10-31，page 部分）**：`platform-render-page`（PDF 包软取）+
  `:page` 查询 + `editor-page` 工具。返回 PNG 路径而不是内嵌图片：由现有 `read_image`
  提交附件并做模型图像能力门禁与降采样，工具体不复制一套。审计 `check-platform-page`
  8 项（真实渲染、PNG 签名、项目目录围栏、页号越界、DPI 校验），`check-platform-query` 66 项。
  `editor-build` 暂不做：与 bash 重复，先留构建配方。
- 判据：在真实论文 PDF 上，页图经 `read_image` 能读；页号/DPI 错误有明确错误；
  不改 typeset/PDF 实现；`make audit` 加 page 渲染审计。构建与日志解析（`editor-build`）
  不在本步。
- 不做：不做 PDF 文本解析/搜索；不做 LaTeX 引擎；不自动修编译错误。

### E2 命令即动作（约 6 天）

- 已有：`(cons command args)` 路径、`parse-command-argument`（`extended-command.lisp:472`）、
  `command-required-args`（`:514`）、pending 槽、undo 组。
- 缺口：没有非交互入口、没有白名单、没有审批接线、没有 undo 工具。
- undo 边界已核实：`gui.lisp:917-980` 的
  `execute-frame-command :around ((frame eikonal) command)` 已开 undo 记录、给当前缓冲区
  开 document 命令事务、结束时封口，并跑 `after-command-hook`；报错也封口。所以只要走
  同一个 `(cons command args)` 入口，undo/事务/钩子是白拿的；唯一限制是事务只包
  **当前缓冲区**，跨缓冲区命令仍靠各自实现。
- 做事：抽 `call-on-frame-thread`；`execute-command-with-arguments` 同时被 M-x 与
  `editor-call-command` 调用；白名单取 E0 的扫描结果（10–15 条）+ 元数据
  （文档结构命令优先，见 §4.1）；破坏性命令的审批**不在工具体里手写**：注册一个
  `tools/pre-execute` listener，按命令元数据返回 `:ask`，core 的 `service-ask` 负责
  fail-closed、审计对、重试/取消；`editor-undo`/`editor-redo`。
- 判据：审计证明 M-x 与工具调用**进入同一个函数**（同一份代码路径，不是行为相似）；
  扫描出的白名单全部可调用；关未保存缓冲区被拒；每次调用都能 undo；交互命令给明确拒绝
  （`find-file`/`write-file`/`isearch-forward` 是反例）；
  并发第二次调用得到 `PLATFORM_BUSY` 而不是竞态。
- **E2 已完成（2026-10-31）**：`platform-call-command`（14 条白名单、参数按 ptype
  转换、frame 线程 pending + 15 秒等待）+ `editor-call-command` / `editor-undo` /
  `editor-redo`；审批走 `tools/pre-execute`（首批只有 `revert-buffer` 会问）。
  审计 `check-platform-command` 10 项（真实离屏 frame：undo/comment/set-mode/split/
  delete 可调用，`find-file`/`set-font-size` 被拒，`COMMAND_NOT_FOUND` /
  `COMMAND_ARGS_MISSING`），`check-platform-query` 80 项。
  实测暴露并修掉三处：`com-comment-line`/`com-uncomment-line` 的位置参数（应传
  `:buffer`）、`com-toggle-read-only` 调了未限定的 `toggle-minor-mode`（应为 `base:`）、
  `set-font-size` 调了未实现的 `(setf pane-text-style)`（移出白名单）。
- 不做：不做「所有命令都可调用」；不做参数补全/交互式参数。
- **后续缺口（2026-11-02）**：E2 只落了命令白名单。契约 §2 的四档动作空间**尚未实现**——
  没有模式开关、没有 `tool-runtime-restrict`、指纹里没有模式；`lisp-*` 在所有会话里都可见。
  落地工作包见 [`action-space-modes-plan.md`](action-space-modes-plan.md)。

### E3 宿主运行时只读（约 4 天）

- 已有：同进程、`sb-introspect`/MOP 可用。`sb-introspect` 不是新依赖：
  `help.lisp:222/311` 已在用 `find-definition-source` 与 `function-lambda-list`，
  describe/arglist 有现成先例。
- 缺口：`lisp-*` 工具族；callers 的可靠来源未验证。
- 做事：先做半天 spike 验证 `sb-introspect:find-function-callers` 在真实项目上的可用性；
  不可靠就改 `lisp-callers` 为 `:basis :grep`（源码级），并在结果里写明依据。
  实现 6 个只读工具；provider 用 feature 隔离，非 SBCL 时整族不注册。
- 判据：在 eikonal 自己身上跑 10 个代表性查询，全部 < 2 秒、无错误；结果里能看到
  「定义在哪个文件哪一行」；schema 只在 `:runtime-read` 模式下增长。
- **E3 已完成（2026-10-31）**：`platform-runtime.lisp` 提供六个只读工具
  （describe/arglist/callers/macroexpand/class/system），全部走 SBCL 内省。
  `find-function-callers` 实测可用（`help-command-bindings` 6、`help-find-symbol` 15、
  `current-buffer` 150、`find-command-by-name` 6），不需要退到 `:grep`；
  非 SBCL 时 `platform-runtime-available-p` 为 NIL。审计 `check-platform-runtime`
  15 项、`check-platform-query` 91 项。
  边界：`lisp-macroexpand` 会执行宏展开器（宏本身是代码），契约里仍归 runtime-read，
  且不提供 eval。
- 不做：不做 trace/profile/disassemble（重、收益不确定）；不做目标 image。

### E4a 宿主运行时受限写（约 4 天）

- 已有：审批、超时、文件围栏。
- 缺口：`lisp-compile`/`lisp-eval`/`lisp-load-system` 与注入测试。
- 做事：`lisp-compile` 只接受四种算子 + 包白名单 + 禁用符号。禁用表**按符号身份**，
  不照抄 sibyl 的按名字匹配（它会把用户自己的 `EXIT` 误杀，又漏掉 `uiop:run-program`）：
  `sb-ext:exit`/`quit`/`save-lisp-and-die`、`uiop:run-program`/`launch-program`、
  `bt:make-thread`、`sb-posix:fork`、`delete-package`/`rename-package`。
  `lisp-eval` 双闸（`runtime-dev` 模式 + 审批），`*read-eval* nil`，输出截断；
  `lisp-load-system` 审批；写一套注入用例。
- **E4a 代码完成（2026-10-31）**：`platform-write.lisp` — `lisp-compile`（四种定义
  算子 + 包闸）、`lisp-eval`、`lisp-load-system`；部署闸 `EIKONAL_AGENT_RUNTIME_WRITE`
  （默认关）、按符号身份的禁用表、`read-command-argument` 的 `*read-eval* nil`；
  `lisp-eval`/`lisp-load-system` 由 `tools/pre-execute` 一律问。审计
  `check-platform-write` 11 项（部署闸、算子/包/符号闸、`#.` 读入、load-system），
  `check-platform-query` 98 项（含「无审批人时被拒」）。
  **破坏性演练已做（2026-10-31）**：`check-runtime-recovery.sh` 在一次性进程里把
  `buffer-text` 改成报错（毒化生效），再用全新进程加载并验证 `buffer-text` 正常——
  「弄坏 image 的兜底是重启」得到实测证据。
- 判据：注入用例全拦（`sb-ext:exit`、起线程、巨输出、死循环、跨包改定义）；
  正常任务成功率不降；**有且仅有**一次「eval 把 image 弄坏」的演练，且能靠重启恢复。
- 不做：不承诺 eval 硬超时；不提供 `invoke-restart`；不默认开 `runtime-dev`；
  不做目标 image（§3.2）。符号检查**只防手滑、不防绕过**（`(funcall (intern …))` 一定绕得过），
  所以别把它当沙箱；真正的边界是审批、默认不开、出事重启。

### E5 评测（约 5 天，从 E1 起并行）

见 §6。判据：基线可复现；能用配对符号检验给出一个「有效 / 无效 / 不确定」的判决。

- **E5 Tier A 完成（2026-10-31）**：`check-agent-eval.lisp` 11 个任务（命令清单/键位
  反查/白名单拒绝/缺参/macroexpand/节点/选区/文档摘要/describe/写默认关/对象缓冲区），
  在真实离屏 frame 上断言平台状态与错误码；每次落一份 JSONL
  （`task/tier/pass/fingerprint`，指纹 = SHA-256(api 版本 + 工具表 + 白名单)）。
  Tier B（15 任务 × 3 档 × 3 次、外部 oracle、配对符号检验）**尚未做**：需要可用的
  模型配置与 runner；记录格式与指纹已就位。
- **E5 Tier B 第一条基线（2026-10-31）**：`dev/eval/tier-b.lisp` — 15 任务
  （读 5 / 做 5 / 诊断 5）× 3 次，文件级 oracle，DeepSeek `deepseek-flash`，
  **45/45 通过**，平均 7.9 秒/回合、总 353 秒；JSONL（task/repeat/passed/duration/end/
  fingerprint=SHA-256(model+provider+task 集+prompt)）。这是**天花板基线**——任务对
  deepseek-flash 太简单；第二臂（无工具/弱模型）与配对符号检验还没做。
- **E5 Tier B 第二臂（2026-10-31）**：`TIERB_ARM=no-tools` 从 minimal 树里移掉
  `persistent-bash` 行（模型看不到任何 tool schema），同 15 任务 × 3 次。
  结果 **tools 45/45 vs no-tools 0/45**，McNemar 精确双侧 **p = 5.7e-14**
  （45 个不一致对，全部是「有工具通过、无工具失败」）。
  这把 runner 的判别力钉住了，但**只证明任务需要工具**，还没证明平台工具比
  仅文件强；下一个有意义的臂是「editor-* 工具 vs 仅 bash」。
- **「editor-* vs 仅 bash」首轮 pilot（2026-10-31）**：`dev/eval/tier-b-editor.lisp`
  6 个编辑器问题（显示名/键位/定义文件/可调用性/审批/反查），oracle 是 answer.txt。
  - platform 臂（bash + editor-*）：**5/6**，总耗时约 65 秒；
  - file 臂（仅 bash）：**3/4 已跑完**（E1 失败、E2/E3/E4 通过），E3 用了 321 秒、
    E4 用了 560 秒，E5/E6 在 900 秒总预算内没跑到（exit 124）。
  信号是平台工具在**编辑器问题上更快**（6–20 秒 vs 数分钟），但只有 1 次重复、
  file 臂还超时，**还不是配对检验**；下一轮要把 file 臂的单任务预算收紧、补齐
  3 次重复，再算 McNemar。
- **6 题 × 3 次（60 秒/进程预算，2026-10-31）**：platform **14/18**，file **11/18**；
  不一致对 b=3（platform 过、file 挂）、c=0，McNemar 精确双侧 **p = 0.25**——
  **通过率上没有显著差异**。耗时数字受污染：file 臂多行卡在 ~56 秒（回答已写、
  进程在拆 frame 时挂到 60 秒被杀），不能当作纯答题时间。E4（可调用性）两臂都不稳，
  E1 只有 platform 稳定。结论：小样本下**没有证据说平台工具提高通过率**；速度信号
  存在但测量要修（先解决拆 frame 挂起/合成超时行），再扩大样本。

- 现状：harness **没有** eval/bench 子系统，Tier B 的 runner 要新建；可复用
  `boot/turn`（`create-agent` / `run-turn` / `turn-transcript`，`run-turn` 返回
  session + `turn/end` 数据）、session JSONL（落行）、`llm/token-meter`（token 记账）。
  token 用量来自 assistant stream 的 `:usage` 块，经 token-meter 投影汇总——**不需要**
  新增埋点；pass/停止原因取 `run-turn` 的第二值。
- Tier A 不依赖 runner：直接写成 `dev/audits` 脚本，跟 `make audit` 一起跑。
- 所以 5 天里约 1–2 天是 Tier A 的任务集与判据，3–4 天是 Tier B 的 runner + 指纹 + 对比。

### E6 自举（约 8 天，可选）

- 做事：改动先在**新进程**编译（`compile-file` + 加载到一次性 image）；通过后只把
  `defun/defmethod/defmacro` 级改动载入宿主；结构/类改动一律走「重启 + 新 image」；
  ASDF 覆盖保护（sibyl 的做法）；快照用 maxwell 的「子进程写 .tmp + 原子 rename + lock」；
  保留上一代 image 可回滚。
- 这个「新进程」是**一次性 build**，不是 §3.2 的目标 image：没有会话、没有协议、没有
  连接，只要 exit code 与输出。直接复用现有的 `make check` / `make audit` 与
  `subprocess-local` 即可，**不需要 Slynk**。
- **E6 第一条路径完成（2026-10-31）**：`platform-self.lisp` 的 `lisp-build` 在**一次性
  SBCL 子进程**里 cold build（只允许 `eikonal*` 系统，`force` 可选），当前 image 只通过
  E4a 的 `lisp-load-system`（审批）决定是否装载；不在 image 内 `compile-file`。
  审计 `check-platform-self` 4 项（根定位、构建成功、退出码、非 eikonal 拒绝）；
  破坏性演练（E4a）已证明「弄坏就重启」。
  **闭环演练完成（2026-10-31）**：`check-self-hosting` 在一次性子进程 cold build 后，
  用**文件级 `load`** 把改动装进当前 image，再跑 `make check` 回归，最后还原源文件；
  3 项全过。演练还给出一个负面证据：整系统 `asdf:load-system` 在同一 image 里会
  因命令重复注册报 `COMMAND-ALREADY-PRESENT`——所以装载必须按文件/defun 级，或换新
  image，这与计划里的「不做 in-image 结构重定义」一致。
- 判据：连续 20 次自改，0 次不可恢复；每次都有 before/after 评测行；任意一次能回到上一代。
- 不做：不做 in-image 结构重定义；不做「改坏了自动修好」的自治循环。

---

## 6. 评测

### 6.1 两层，别混

**Tier A：工具面一致性（无模型，进 CI）**

- 用脚本驱动工具调用序列，断言**平台状态**（document 文本、undo 后文本、文件内容、
  错误码、审批结果），不断言模型输出。
- 与 `make audit` 同一条命令跑；每项一个独立 fixture 目录。
- 覆盖：C-h 同源（30 主题）、命令白名单（首批每一条各一次）、拒绝路径（6 条）、
  对象缓冲区写保护、并发 `PLATFORM_BUSY`、注入用例（E4a）。
- 判据：确定性（连跑两次同结果）、< 60 秒、失败能定位到具体字段。

**Tier B：agent 有效性（真模型）**

- 15 任务 × 3 档：读（键位/模式/定义位置）、做（改 5 行、插头、重命名）、
  诊断（失败测试原因、方法分派）。
- 每任务一次性 workspace + 外部 oracle（退出码或 document 断言），oracle 不在 agent
  可改的文件里；agent 的书面答复只作参考，不作判据。
- 每格 3 次重复，记录 pass@1、回合数、token、审批次数、undo 次数、人工干预。
- 判据：同配置两次跑的 pass 集合一致（允许 1 个 flake）；能给出
  「+命令工具 vs 仅文件」的配对结果与三态判决。

### 6.2 指纹

`SHA-256(canonical({action-space, tool-schemas, system-prompt, model, approval-policy}))`。

- canonical：键排序、无时间戳、无路径、无 run-id；同一配置跨进程一致。
- 工具 schema 进指纹是**故意**的：description 改动就是 prompt 改动。
- 记录 hex + 短 id；JSONL 一行一个 run：`run_id / fingerprint / task / tier / passed /
  turns / tokens / tool_calls / approvals / undos / interventions / duration_ms`。

### 6.3 统计

配对设计（同一 trial index 跑 A 再跑 B）+ 配对符号检验：净胜 ≥ 2 → `promote`，
净负 → `reject`，否则 `inconclusive`（继续跑，而不是宣布无效）。
成本与 token 只作参考，不作判据。

### 6.4 反面清单

- 不拿模型自述当通过标准。
- 不用单次结果下结论。
- 不用「工具调用次数变少」当唯一指标（可能只是模型放弃了）。
- 不在 Tier A 里调用真模型（慢、贵、不可复现）。

---

## 7. 安全模型（修正后）

威胁：agent 误操作编辑器（关未保存、删文件、改错缓冲区）；任意代码执行改坏 image；
资源耗尽；把用户数据发出去。

| 层 | 措施 | 状态 |
|---|---|---|
| 暴露 | 动作空间模式；默认 `:editor-act`；`runtime-*` 显式开启 | 新增（薄） |
| 审批 | 无 undo 组的破坏性命令、`lisp-eval`、`lisp-load-system`；无 answerer 即拒 | 复用 |
| 回退 | 命令 undo 组；`editor-undo`；不可撤销的命令显式标注 | 复用 + 新增工具 |
| 文件 | `fs-sandbox` 路径围栏（策略级，非内核边界） | 已有 |
| 资源 | 输出截断、`spill`、并发一次、协作式 deadline | 复用 |
| 代码 | `lisp-compile` 四道闸；`lisp-eval` 双闸 + `*read-eval* nil` | 新增 |
| 自举 | 外部编译 + image 代际 + ASDF 保护 | E6 |
| 审计 | 工具调用 + 审批对 + 模式投影 | 复用 |

**明确不承诺**：

- attached（也就是本项目的常态）下，agent 改坏宿主 image 无法被阻止；只能限制入口、
  记录、快照、重启。
- `fs-sandbox` 不是内核边界：它能挡误操作，挡不住已经在 image 里执行任意代码的 agent。
- `lisp-eval` 的 deadline 是协作式的，不是硬超时。

---

## 8. 与 0.2.0 之后路线的关系

- 0.2.0 已发布，本规划不再是「并行窗口」：E0 起就是当前主线，E5 并行。
- 与 `platform-roadmap.md` 的对应：E0/E1/E1c 是 P0/P1（产物观察并入「自省服务化」）；
  E2/E3 是 P2 的前半（命令 → 宿主运行时只读）；E4a 是 P2 的后半；E6 是 P4（自举）；
  E5 是 §5 度量的实现。目标 image 不在阶段内（§3.2）。
- 0.2.0 之后没有阻塞发布的任务；若 roadmap 插入新的发布项，以它优先，本规划可暂停。

---

## 9. 工作量

| 阶段 | 内容 | 估算 | 累积（关键路径） |
|---|---|---|---|
| E0 | 口径、元数据、命令分类 | 2–3 天 | 0.5 周 |
| E1 | 查询面服务化 + 8 个工具 | 5 天 | 1.5 周 |
| E1c | 产物观察（page + build） | 3 天 | 2.0 周 |
| E2 | 命令调用 + 白名单 + undo | 6 天 | 3.0 周 |
| E3 | 宿主运行时只读 | 4 天 | 4.0 周 |
| E4a | 宿主运行时受限写 | 4 天 | 5.0 周 |
| E5 | 评测（与 E1 起并行） | 5 天 | 不占关键路径 |
| E6 | 自举（可选） | 8 天 | 6.5 周 |

E0–E4a 已能回答「平台认识自己、agent 能用同一套命令操作它、且可撤可审」。
E6 只在 E5 给出正面判决后再开；目标 image 不在本版。

---

## 10. 风险与开放问题

**风险**

1. **命令参数的类型转换**：tuple 本身与 undo/事务已核实（`gui.lisp:917-980`）；
   真正未知的是 JSON 值 → 呈现类型的转换与 `:default` 求值，对少数命令（`mode`、
   `(member …)`、`file`）可能不齐。缓解：E2 第一天用 5 条命令做 spike；不通就退回
   「命令 + 非交互入口函数」。
2. **帧线程成为瓶颈**：同一时刻只允许一次 frame 操作，长命令会阻塞其他 agent 操作。
   缓解：明确 `PLATFORM_BUSY`；白名单优先选短命令；后续再做队列。
3. **help 数据抽取伤到渲染**：2446 行、坐标与装饰耦合。缓解：只搬数据函数，
   渲染不动；同源审计比字段，不比文本。
4. **xref 不可靠**：`sb-introspect` 的 callers 在优化/内联后不准。
   缓解：`basis` 字段明示来源；不可靠时降级为源码级搜索，并在文档里写清楚。
5. **eval 把 image 弄坏**：结构重定义不可逆。缓解：compile 白名单、runtime-dev 默认关、
   image 代际。这是唯一必须在上线前演练一次的故障。
6. **评测集太小**：15 个任务只能证明方向，不能证明泛化。缓解：先钉住 Tier A，
   Tier B 每轮加 3 个真实失败案例。
7. **自省与重定义并发**：工具在聊天线程里读定义，主线程可能正在重定义同一个函数；
   读到的是某一瞬间，不是一致性快照。缓解：结果带 source-location 与时间戳，
   在文档里明确「不承诺跨查询一致」，需要一致时先 `lisp-system` 记一次快照。

**开放问题**

1. platform 模块是否也服务 eikonal 自己的 web/CLI 宿主（不是外部 agent）？倾向是：
   只依赖 document/base，不依赖 frame；frame 相关操作以「宿主适配器」注入。
2. 命令白名单由谁维护：静态表，还是命令自己声明 `:agent-callable`？
   倾向：元数据声明 + 静态白名单兜底，二者不一致时审计报错。
3. `lisp-eval` 到底给不给默认 preset？倾向：不给。`runtime-dev` 是给平台开发者的一次性开关。
4. 自举的「外部编译」用哪个 image：干净 SBCL + 目标系统，还是上一次的 image 代际？
   倾向：干净 SBCL（避免把中毒状态带进验证）。
5. 打开/另存文件走 `call-command` 还是专门操作？倾向专门操作：`find-file`/`write-file`
   在 body 里读路径，不适合命令参数；需要 `editor-open-file` / `editor-save-as` 这类平台操作。

---

## 11. 参考代码映射

只借机制，不借协议：下表里的 MCP server 只作为「机制怎么设计」的证据，它们承载协议
这件事与本规划无关（§3.3）。

| 主题 | 仓库 | 关键文件 | 拿什么 |
|---|---|---|---|
| 错误两层结构 | cl-mcp-server | `src/error-format.lisp`、`src/evaluator.lisp:193-330` | 默认简洁 + 按需细节；信号点抓结构化错误 |
| 会话与 reset 的边界 | cl-mcp-server | `src/session.lisp:76-90` | 反面教材：reset 不是隔离 |
| 暴露上限 | agent-q | `src/tools/registry.lisp:19-44`、`src/llm-integration.lisp:67` | safety 作为可用性上限，暴露与执行两处校验 |
| 复核降档 | agent-q | `src/tools/diff.lisp`、`canonical-specification/features/diff-approval/` | 有人复核的写可以低一档 |
| 纯函数审批 | cl-chariot | `src/permission.lisp:17-42` | 模式 + 名单 + 回调，缺回调即拒 |
| 评测行与 diff | cl-chariot | `src/eval.lisp:41-82, 141-185` | 字段集与最小 diff 语义 |
| 动作空间 | cl-harness | `src/agent/action-space.lisp:24-45` | 三档白名单，规则是数据 |
| 指纹与统计 | cl-harness | `next/src/policy-pack.lisp:1-10`、`next/src/bench.lisp:27-66` | SHA-256 规范化；配对符号检验三态判决 |
| 事件词汇 | cl-harness | `src/agent/event.lisp:26-31`、`src/agent/event-log.lisp:1-7` | 固定粗粒度 + payload，追加式 JSONL |
| 隔离的真实边界 | dsmr-mcp | `docs/threat-model.org`、`docs/modes-and-transports.org:20-76`、`src/project-root.lisp:1-20` | worker 只隔离崩溃；唯一被强制的 agent 边界是文件路径 |
| 错误报告先给定位 | slynkmcp | `src/slynk/debug.ts:1-20` | 第一帧有源码位置；无 invoke-restart 不列 restart |
| 输出契约 | lisp-dev-mcp | `src/core.lisp:40-90` | 分节标题、一次一个 form、值编号 |
| oracle 纪律 | operandi | `evals/suite.lisp:1-30, 150-200`、`evals/security.lisp:1-20` | oracle 外置、退出码判分、对抗语料 |
| 受限重定义 | sibyl | `src/tools/lisp-tools.lisp:676-800`、`src/system/asdf-protection.lisp:1-20` | 四道闸 + 保存旧定义 + ASDF 保护 |
| 标注与 reload 代价 | cl-sm-harness | `.../tool-catalog.lisp:76, 425-440, 875-935` | 四元标注；image 中毒是实测的 |
| image 代际 | maxwell | `src/image.lisp:1-12` | 子进程写 .tmp + 原子 rename + lock |

未克隆（按 README/博客引用，不据此做设计）：`Autolith`、`Nodecode`。

---

## 附录：v1 阶段 → v2 阶段

| v1 | v2 |
|---|---|
| Stage 0 运行时只读 + 协议 + MCP spike | E3（只读）+ E0/E1；「协议」与 MCP 不做（§3.3） |
| Stage 1 平台状态只读 | E1（扩面到命令/选区/document）+ E2（命令） |
| Stage 2 评测骨架 | E5（拆 Tier A / Tier B） |
| Stage 3 写操作 + 命令调用 | E2（命令）+ E4a（eval/compile） |
| Stage 4 hermetic worker | 不在本版（目标 image 未列入，§3.2） |
| Stage 5 attached + 漂移 | 常态就是 attached；漂移提示并入 E4a |
| Stage 6 platform-dev | E6（加外部编译与 image 代际） |
