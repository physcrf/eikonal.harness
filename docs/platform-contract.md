# 平台契约（E0）

> 状态：跨仓契约（2026-10-31 建立，2026-12-03 复核）。本文固定 eikonal ↔ harness
> 的词汇、工具面、审批与错误码口径；具体注册以两边代码和测试为准。
> §7 的 91 条命令扫描是 v0.2.0 的冻结快照，不是当前命令清单。
> 迁移期的详细规划见 [`history/platform-introspection-plan.md`](history/2026-12-harness-history.tar.gz)
> 与 [`history/action-space-modes-plan.md`](history/2026-12-harness-history.tar.gz)。
> 目的：把「暴露 / 审批 / 回退」三件事的词汇、工具面、命令元数据与错误码固定下来，
> 让 E1–E4 的实现只填内容、不改口径。

---

## 0. 一句话

**命令是行动单位，工具是命令的包装；暴露、审批、回退是三件独立的事。**
安全级只决定模型能看见什么，不决定要不要问人；能不能撤由命令的 undo 组决定。

---

## 1. 词汇

| 词 | 含义 |
|---|---|
| **command** | eikonal 的用户命令（`DEFINE-USER-COMMAND`），键盘、脚本、agent 调同一个 |
| **tool** | harness 工具注册表里的一项，`editor-call-command` 等；包装命令或平台操作 |
| **action-space** | 一个 preset 可见的工具集合；四档见 §2 |
| **safety** | `:read` / `:write` / `:destructive`，只用于暴露分级与提示 |
| **approval** | `:never` / `:ask`，逐次审批；`:ask` 走 `tools/pre-execute` |
| **undo-group** | `t` 表示命令进入 document 事务、产生一个可撤销条目；`nil` 表示不可撤 |
| **agent-callable** | `:yes` / `:no` / `:conditional`；`:conditional` 必须写明前置条件 |
| **operation-id** | 平台侧单调 id，把「调用 → 审批 → 撤销」串在会话记录里 |

安全级与审批是**正交**的：`save-buffer` 是 `:write` 但不需要问；`revert-buffer` 是
`:destructive`，要问。

---

## 2. 动作空间（四档）

| 模式 | 工具族 | 数量 | 用途 |
|---|---|---|---|
| `:editor-read` | `editor-buffers/read/commands/command/where-is/mode/modes/selection/node-at-point/document/page` | 11 | 只读审阅、CI |
| `:editor-act` | `:editor-read` + `editor-edit/call-command/undo/redo` | 15 | **默认** |
| `:runtime-read` | `:editor-read` + `lisp-describe/arglist/callers/macroexpand/class/system/generation` | 18 | 同 image 诊断（只读） |
| `:runtime-dev` | `:editor-act` + `:runtime-read` + `lisp-compile/eval/load-system/load-file/build` | 27 | 平台开发，显式开启 |

四档的工具集是固定的，口径以 `code/chat/harness/harness-tool-registration.lisp`
**实际注册成功**的 27 个名字为准（桥没装时 `editor-*` 根本不注册，`lisp-*` 仍注册）：

- `:runtime-dev` 是 `:editor-act` **与** `:runtime-read` 的并集再加 5 个写工具
  （compile/eval/load-system/load-file/build），即 `runtime-dev ⊃ editor-act` 且
  `runtime-dev ⊃ runtime-read`；不是契约早期写的「`editor-act` + 写工具」。
- `:runtime-read` 是**只读审计档**：它在 `:editor-read` 的 11 个上只加 7 个只读 `lisp-*`，
  **不含** `editor-edit`（缓冲区写）。要「同时改缓冲区 + describe」得用 `:runtime-dev`。
- `editor-write` 已由 `editor-edit` 取代（ED1），档位归属不变（`:editor-act` / `:runtime-dev`）。
- `editor-build` 尚未实现；落地时归 `:editor-act` / `:runtime-dev`，计数相应加一。

规则：

1. 默认 `:editor-act`：`EIKONAL_CHAT_MODE` 未设或为空时的档位；它不是「权限层」，
   只是今天已暴露的编辑器工具面。
2. `:runtime-*` 不默认开；`:runtime-dev` 必须显式选择。模式是**部署级**的：
   一个工作目录一棵树、一次对话一个 agent；改 `EIKONAL_CHAT_MODE` 不会影响已经装好的树，
   要关掉 agent、等树被回收（或显式拆树）之后重新装树。
3. 模式名进会话投影（log-only 事件 `:action-space/selected`，读取端取最后一条），
   评测指纹包含模式。
4. 裁剪用 `tool-runtime-restrict` 的 `:deny`：`deny = 实际注册成功的平台工具名 − 该模式
   允许集`。不用 `:allow`——白名单会把 harness 自带的 `bash`/`read`/`write` 一并藏掉；
   `deny` 为空（`:runtime-dev`）就不调用 `restrict`（空过滤器本身被拒）。
5. 模式不是沙箱：它只裁平台工具面，harness 自带工具仍在；写边界仍是沙箱、审批与文件
   围栏（§1「安全级只决定曝光」）。`lisp-eval` / `lisp-load-system` / `lisp-load-file`
   在 `:runtime-dev` 下仍逐次审批。

> **实现状态（2026-11-02）：已实现。** 选择方式是环境变量 `EIKONAL_CHAT_MODE`：闭集四值
> `editor-read` / `editor-act` / `runtime-read` / `runtime-dev`（大小写不敏感），空或未设
> 是 `editor-act`，**非法值报错而不是回退默认**。模式是**部署级**属性：后端造出来时解析
> 一次，装树时在树根挂 `agent/created` 监听，对每个 agent（主 agent / resume / 子代理）
> 按 `deny = 实际注册成功的平台工具名 − 允许集` 调用 `tool-runtime-restrict`；deny 为空
> （`:runtime-dev`）不调用，空过滤器会被拒。监听抛错让 agent 创建失败（fail-closed），
> 不存在「限制没装上但 agent 照跑」。改 `EIKONAL_CHAT_MODE` 对已经装好的树**不生效**：
> 要关掉 agent、等树被回收（或显式拆树）之后重新装树。
>
> 模式裁的是**暴露面**，不是审批：`:runtime-dev` 下 `lisp-eval` / `lisp-load-system` /
> `lisp-load-file` 仍逐次走审批（安全级 ≠ 审批这条不变）。它也不是沙箱：harness 自带的
> `bash` / `read` / `write` 仍在。会话投影记一条 log-only 事件 `:action-space/selected`
> （读取端取最后一条），Tier A/B 指纹包含模式。实现、审计与遗留见
> [`history/action-space-modes-plan.md`](history/2026-12-harness-history.tar.gz) §5 与文末「结果」。

---

## 3. 工具面

已有（0.2.0 已验证）与新增工具，全部遵循「单字符串渲染 + 结构化数据留在 platform 模块」。

| 工具 | 族 | 模式 | safety | approval | undo | 状态 |
|---|---|---|---|---|---|---|
| `editor-buffers` | 读 | editor-read | :read | :never | nil | 已有 |
| `editor-read` | 读 | editor-read | :read | :never | nil | 已有 |
| `editor-edit` | 写 | editor-act | :write | :never | t（一次调用一个撤销条目） | 已有（ED1；替代 `editor-write`） |
| `editor-commands` | 命令 | editor-read | :read | :never | nil | 已有（v10） |
| `editor-command` | 命令 | editor-read | :read | :never | nil | 已有（v10） |
| `editor-where-is` | 命令 | editor-read | :read | :never | nil | 已有（v10） |
| `editor-mode` / `editor-modes` | 状态 | editor-read | :read | :never | nil | 已有（v10） |
| `editor-selection` | 状态 | editor-read | :read | :never | nil | 已有（v10） |
| `editor-node-at-point` | 状态 | editor-read | :read | :never | nil | 已有（v10） |
| `editor-document` | 状态 | editor-read | :read | :never | nil | 已有（v10） |
| `editor-page` | 产物 | editor-read | :read | :never | nil | 已有（返回 PNG 路径，配 `read_image`） |
| `editor-build` | 产物 | editor-act | :write | :ask | nil | E1c（可选） |
| `editor-call-command` | 命令 | editor-act | 按命令 | 按命令 | 按命令 | 已有（14 条白名单） |
| `editor-undo` / `editor-redo` | 命令 | editor-act | :write | :never | nil | 已有 |
| `lisp-describe` | 运行时 | runtime-read | :read | :never | nil | 已有 |
| `lisp-arglist` | 运行时 | runtime-read | :read | :never | nil | 已有 |
| `lisp-callers` | 运行时 | runtime-read | :read | :never | nil | 已有 |
| `lisp-macroexpand` | 运行时 | runtime-read | :read | :never | nil | 已有 |
| `lisp-class` | 运行时 | runtime-read | :read | :never | nil | 已有 |
| `lisp-system` | 运行时 | runtime-read | :read | :never | nil | 已有 |
| `lisp-compile` | 运行时 | runtime-dev | :write | :never（部署闸） | nil | 已有（默认关） |
| `lisp-eval` | 运行时 | runtime-dev | :destructive | :ask | nil | 已有（默认关） |
| `lisp-load-system` | 运行时 | runtime-dev | :destructive | :ask | nil | 已有（默认关） |
| `lisp-build` | 自举 | runtime-dev | :write | :never | nil | 已有（子进程 cold build） |
| `lisp-load-file` | 运行时 | runtime-dev | :destructive | :ask | nil | 新增（只装顶层全是定义的文件；类/命令表改动仍要重启） |
| `lisp-generation` | 自举 | runtime-read | :read | :never | nil | 新增（image 代际查询） |

约定：

- 文本结果走单字符串契约；`editor-page` 返回 **PNG 路径**，图片本身交给 `read_image` 提交——复用附件存储与图像能力门禁，不在工具体里复制一份。
- 大结果自带上限；超限用 `spillStore`（owner=session，source=tool+call-id）。
- `editor-page` / `editor-build` 的 `:when` 依赖 `eikonal.pdf` / 构建配置，缺了就整族不注册。
- `editor-page` 的 PDF 路径被**当前项目目录**围栏（`platform-page-root`：主编辑区缓冲区的
  目录）；直接调用 `platform-render-page` 不传 `:root` 时不设围栏（审计用）。
- 状态类工具（`editor-selection` / `editor-node-at-point` / `editor-document`）针对**主编辑面**
  （`editor-page-buffer` 的 surface）；聊天输入框不在桥的范围内，与 `editor-buffers`
  排除输入框的做法一致。
- **查询面带 `:revision`**：`editor-buffers` 每行带 `r<revision>`；`editor-read` 的缓冲区
  plist 与 `editor-document` 的摘要带 `:revision`（`document-revision`）。agent 把它原样
  传给 `editor-edit` 的 `expect_revision`，编辑后用返回值里的新 revision 继续，不必每一步
  重读全文。

`editor-edit`（替代 `editor-write`）的参数与语义：

- `buffer`：缓冲区名/路径（省略 = 当前编辑区页面）；`expect_revision`：必填，frame 线程
  在动手前再比一次，不符报 `DOCUMENT_CHANGED` 且一个字符都不改。
- `ops`：`replace` / `insert` / `delete` 用 `[index, offset]` document 坐标，
  `replace_text` 保留 OLD→NEW 便捷路径（`occurrence` 缺省 1）。ops 按**调用前快照**解释、
  从后往前应用，因此坐标不需要自己追踪位移。
- 一次调用 = 一个 document 事务 = 一个撤销条目；目标缓冲区自己的事务
  （`commit-on-error nil`），失败整批回滚，非当前缓冲区也有撤销条目。
- 拒绝码：`DOCUMENT_CHANGED` / `INVALID_RANGE` / `OBJECT_IN_RANGE`（跨对象 item 或
  跨 tree 节点）/ `READ_ONLY_BUFFER` / `BUFFER_NOT_FOUND` / `PLATFORM_BUSY` /
  `EDIT_TOO_LARGE` / `NO_FRAME`。

---

## 4. 命令元数据

元数据按命令**符号**登记（不是按名字字符串），缺省 fail-closed：

| 键 | 取值 | 缺省 |
|---|---|---|
| `:safety` | `:read` / `:write` / `:destructive` | `:write` |
| `:approval` | `:never` / `:ask` | `:ask` |
| `:undo-group` | `t` / `nil` | `nil` |
| `:agent-callable` | `:yes` / `:no` / `:conditional` | `:no` |
| `:condition` | 字符串 | 仅 `:conditional` 用，写前置条件 |
| `:source` | 文件/包 | 由 `command-source` 自动填 |

规则：

1. **默认不可调用。** 只有显式登记为 `:yes`/`:conditional` 的命令能进 `call-command`。
2. 内部命令（`command-visibility` = `:internal`）永远 `:no`。
3. 元数据与白名单不一致时，审计报红（`check-command-contract`，E2 加）。
4. `:safety` 只用于暴露分级；`call-command` 的审批只看 `:approval`。

---

## 5. 首批白名单（14 条）

扫描自 v0.2.0 核心 `eikonal.editor` 的 91 条运行时用户命令（当时九个同级包未加载）；全部满足「required args 可转换」且「命令体不读
迷你缓冲」。`source` 见附录表。

| 命令 | safety | approval | undo | 备注 |
|---|---|---|---|---|
| `undo` | :write | :never | nil | 自身是撤销；重做用 `redo` |
| `redo` | :write | :never | nil | |
| `comment-line` | :write | :never | t | 当前行；命令事务 |
| `uncomment-line` | :write | :never | t | 当前行；命令事务 |
| `toggle-read-only` | :write | :never | nil | 只改缓冲区只读状态 |
| `set-mode` | :write | :never | nil | required arg `mode`，可转换 |
| `split-window` | :write | :never | nil | required arg `keyword`；无输入时取 `:horizontal` |
| `delete-window` | :write | :never | nil | |
| `delete-other-windows` | :write | :never | nil | |
| `toggle-main-document-surface` | :write | :never | nil | surface / line view 切换 |
| `save-buffer` | :write | :never | nil | `:conditional`：缓冲区必须有文件，路径在沙箱内 |
| `revert-buffer` | :destructive | **:ask** | t | 丢弃未保存改动；唯一需要审批的命令 |
| `chat-interrupt` | :write | :never | nil | 打断当前回合 |
| `new-chat` | :write | :never | nil | 旧对话仍落盘，可从登记表恢复 |

`set-font-size` 的参数可转换，但命令体在本移植里会调未实现的
`(setf eikonal.clim:pane-text-style)`，**暂不列入**白名单，等 CLIM 那边补齐。

`save-buffer` 与 `revert-buffer` 都是 **`:conditional`**：缓冲区必须有文件；否则前者会
退回「另存为」并读路径、后者只会提示「没有对应的文件」。

未列入的 77 条一律 `:no`。其中明确因为**读输入**而不可调用的包括：
`find-file`、`write-file`、`open-object`、`dired`、`info-open`、`isearch-forward/backward`、
`query-replace(-regexp)`、`describe-*`、`apropos-*`、`where-is`、
`execute-extended-command`、`help-follow-link-at`、包管理类命令。

因为**参数类型不可转换**而不可调用的：`toggle-minor-mode`（`minor-mode`）、
`describe-chat-message`（`chat-message-presentation`）、`edit-rich-text-attributes`
（`rich-text-run`）。

---

## 6. 错误码

| 码 | 何时 | 文案必须给 |
|---|---|---|
| `COMMAND_NOT_FOUND` | 名字解析不到 | 最接近的 3 个命令名 |
| `COMMAND_NOT_AGENT_CALLABLE` | 内部命令、未进白名单、或读输入 | 原因 + 建议用哪个工具 |
| `COMMAND_ARGS_MISSING` | 缺必填参数 | 参数名 + 类型 + 默认值 |
| `COMMAND_ARGS_UNSUPPORTED` | 参数类型不可转换 | 支持的 ptype 集合 |
| `COMMAND_DENIED` | 审批拒绝 | 拒绝原因；不要重试 |
| `PLATFORM_BUSY` | 已有一次 frame 操作在跑 | 稍后重试；不要并发改同一缓冲区 |
| `RUNTIME_COMPILE_REFUSED` | 非白名单算子/包 | 允许的算子清单 |
| `PAGE_UNAVAILABLE` | 没有 PDF/页面可渲染 | 需要先打开或构建 |

错误结果默认**不带** backtrace、**不列** restart；细节按需用 `lisp-describe` 取。

---

## 7. 扫描与复现

附录表：[`command-scan-0.2.0.tsv`](command-scan-0.2.0.tsv)（91 行，tab 分隔：
`name / required / ptypes / supported / source`）。

复现方式：

```lisp
(load "dev/bootstrap.lisp")
(ql:quickload "eikonal.editor" :silent t)
;; 遍历 eikonal.editor.base::*command-visibility* 里 :user 的命令；
;; 用 command-required-args 取必填参数（climi::*command-parser-table*），
;; eval ptype 后按 string/integer/mode/keyword/member/or/completion 判定可转换；
;; 来源用 command-source。
```

结果：91 条运行时用户命令（只算 `eikonal.editor` 已加载的核心；同级包的命令未加载，当时九个包）；
7 条带必填参数——其中 3 条可转换（`set-mode`、`set-font-size`、`split-window`），
4 条不可转换（见 §5）；其余 **84 条为零必填**。

---

## 8. 决策记录

1. **默认 fail-closed**：未登记命令一律不可调用，宁可让 agent 用文件/文档工具，也不让
   它误触交互命令卡住 frame。
2. **`save-buffer` 条件调用**：文件缓冲区才允许；否则会退回「另存为」并读路径。
3. **`revert-buffer` 是唯一首批需要审批的命令**：它丢弃未保存改动。
4. **`editor-write` 对 `.eikon` 只是兜底**：document 是真相，结构编辑走命令（E2）。
5. **`editor-build` 可选**：若与 bash 重复就砍掉，只留 `editor-page` 与构建配方。
6. **审批不写在工具体里**：`tools/pre-execute` 返回 `:ask`，core 的 `service-ask`
   负责 fail-closed、审计对、重试与取消。
