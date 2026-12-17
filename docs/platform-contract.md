# 平台契约（E0）

> 状态：跨仓契约（2026-10-31 建立，2026-12-03 复核）。本文固定 eikonal ↔ harness
> 的词汇、工具面、审批与错误码口径；具体注册以两边代码和测试为准。
> §7 的 91 条命令扫描是 v0.2.0 的冻结快照，不是当前命令清单。

## 0. 一句话

**命令是行动单位，工具是命令的包装；暴露、审批、回退是三件独立的事。**
安全级只决定模型能看见什么，不决定要不要问人；能不能撤由命令的 undo 组决定。

## 1. 词汇

**command**：eikonal 用户命令（`DEFINE-USER-COMMAND`，键盘/脚本/agent 调同一个）；
**tool**：harness 注册表里的工具；**action-space**：preset 可见的工具集合（四档见 §2）；
**safety**：`:read` / `:write` / `:destructive`（只用于暴露分级）；**approval**：
`:never` / `:ask`（`:ask` 走 `tools/pre-execute`）；**undo-group**：`t` 进入 document
事务、产生可撤销条目，`nil` 不可撤；**agent-callable**：`:yes` / `:no` / `:conditional`
（后者必须写明前置条件）；**operation-id**：平台侧单调 id，串起「调用 → 审批 → 撤销」。
安全级与审批**正交**：`save-buffer` 是 `:write` 但不需要问；`revert-buffer` 是
`:destructive`，要问。

## 2. 动作空间（四档）

| 模式 | 工具族 | 数量 | 用途 |
|---|---|---|---|
| `:editor-read` | `editor-buffers/read/commands/command/where-is/mode/modes/selection/node-at-point/document/page` | 11 | 只读审阅、CI |
| `:editor-act` | `:editor-read` + `editor-edit/call-command/undo/redo` | 15 | **默认** |
| `:runtime-read` | `:editor-read` + `lisp-describe/arglist/callers/macroexpand/class/system/generation` | 18 | 同 image 诊断（只读） |
| `:runtime-dev` | `:editor-act` + `:runtime-read` + `lisp-compile/eval/load-system/load-file/build` | 27 | 平台开发，显式开启 |

口径以 `code/chat/harness/harness-tool-registration.lisp` **实际注册成功**的 27 个名字
为准（桥没装时 `editor-*` 根本不注册，`lisp-*` 仍注册）：

- `:runtime-dev` 是 `:editor-act` **与** `:runtime-read` 的并集再加 5 个写工具；
  `runtime-dev ⊃ editor-act` 且 `runtime-dev ⊃ runtime-read`。
- `:runtime-read` 不含 `editor-edit`；要同时改缓冲区 + describe 得用 `:runtime-dev`。
- `editor-write` 已由 `editor-edit` 取代（ED1），档位归属不变；`editor-build` 尚未
  实现，落地时归 `:editor-act` / `:runtime-dev`。

规则：默认 `:editor-act`（`EIKONAL_CHAT_MODE` 未设或为空），它不是权限层；
`:runtime-*` 不默认开，`:runtime-dev` 必须显式选择。模式是**部署级**的：改
`EIKONAL_CHAT_MODE` 不影响已装好的树，要关掉 agent、等树被回收（或显式拆树）后重装。
裁剪用 `tool-runtime-restrict` 的 `:deny`：`deny = 实际注册成功的平台工具名 − 该模式
允许集`；不用 `:allow`（会藏掉 harness 自带的 `bash`/`read`/`write`）；deny 为空
（`:runtime-dev`）就不调用 `restrict`。模式不是沙箱：只裁平台工具面，harness 自带
工具仍在；`lisp-eval` / `lisp-load-system` / `lisp-load-file` 在 `:runtime-dev` 下仍
逐次审批。`EIKONAL_CHAT_MODE` 是闭集四值（大小写不敏感），非法值报错而不是回退默认；
装树时对每个 agent 按 deny 调 `tool-runtime-restrict`；监听抛错让 agent 创建失败
（fail-closed）。模式名进会话投影（log-only 事件 `:action-space/selected`）。

## 3. 工具面约定

- 全部遵循「单字符串渲染 + 结构化数据留在 platform 模块」。文本结果走单字符串契约；
  `editor-page` 返回 **PNG 路径**，图片交给 `read_image`；大结果自带上限，超限用
  `spillStore`（owner=session，source=tool+call-id）。
- `editor-page` / `editor-build` 的 `:when` 依赖 `eikonal.pdf` / 构建配置，缺了就整族
  不注册；`editor-page` 的 PDF 路径被当前项目目录围栏（直接调 `platform-render-page`
  不传 `:root` 时不设围栏，审计用）。状态类工具针对**主编辑面**
  （`editor-page-buffer` 的 surface）；聊天输入框不在桥的范围内。
- **查询面带 `:revision`**：`editor-buffers` 每行带 `r<revision>`；`editor-read` 的
  缓冲区 plist 与 `editor-document` 摘要带 `:revision`。agent 把它原样传给 `editor-edit`
  的 `expect_revision`，编辑后用新 revision 继续。
- `editor-edit`：`buffer` 省略 = 当前编辑区页面；`expect_revision` 必填，frame 线程
  动手前再比一次，不符报 `DOCUMENT_CHANGED` 且一个字符都不改。`ops` 的 `replace` /
  `insert` / `delete` 用 `[index, offset]` document 坐标，`replace_text` 保留 OLD→NEW
  便捷路径；ops 按**调用前快照**解释、从后往前应用。一次调用 = 一个 document 事务 =
  一个撤销条目；失败整批回滚。拒绝码：`DOCUMENT_CHANGED` / `INVALID_RANGE` /
  `OBJECT_IN_RANGE` / `READ_ONLY_BUFFER` / `BUFFER_NOT_FOUND` / `PLATFORM_BUSY` /
  `EDIT_TOO_LARGE` / `NO_FRAME`。
- `lisp-compile` / `lisp-eval` / `lisp-load-system` / `lisp-load-file` 默认关；
  `lisp-build` 是子进程 cold build；`lisp-load-file` 只装顶层全是定义的文件（类/命令表
  改动仍要重启）。

## 4. 命令元数据

元数据按命令**符号**登记（不是按名字字符串），缺省 fail-closed：`:safety`（`:read` /
`:write` / `:destructive`，缺省 `:write`）、`:approval`（`:never` / `:ask`，缺省
`:ask`）、`:undo-group`（`t`/`nil`，缺省 `nil`）、`:agent-callable`（`:yes`/`:no`/
`:conditional`，缺省 `:no`）、`:condition`（仅 `:conditional` 用）、`:source`（自动填）。

规则：默认不可调用（只有显式登记为 `:yes`/`:conditional` 的命令能进 `call-command`）；
内部命令（`command-visibility` = `:internal`）永远 `:no`；元数据与白名单不一致时审计
报红（`check-command-contract`，E2 加）；`:safety` 只用于暴露分级，`call-command` 的
审批只看 `:approval`。

## 5. 首批白名单（14 条）

扫描自 v0.2.0 核心 `eikonal.editor` 的 91 条运行时用户命令；全部满足「required args
可转换」且「命令体不读迷你缓冲」。

| 命令 | safety | approval | undo | 备注 |
|---|---|---|---|---|
| `undo` / `redo` | :write | :never | nil | 自身是撤销；重做用 `redo` |
| `comment-line` / `uncomment-line` | :write | :never | t | 当前行；命令事务 |
| `toggle-read-only` | :write | :never | nil | 只改缓冲区只读状态 |
| `set-mode` | :write | :never | nil | required arg `mode`，可转换 |
| `split-window` | :write | :never | nil | required arg `keyword`；无输入时取 `:horizontal` |
| `delete-window` / `delete-other-windows` | :write | :never | nil | |
| `toggle-main-document-surface` | :write | :never | nil | surface / line view 切换 |
| `save-buffer` | :write | :never | nil | `:conditional`：缓冲区必须有文件，路径在沙箱内 |
| `revert-buffer` | :destructive | **:ask** | t | 丢弃未保存改动；唯一需要审批的命令 |
| `chat-interrupt` | :write | :never | nil | 打断当前回合 |
| `new-chat` | :write | :never | nil | 旧对话仍落盘，可从登记表恢复 |

`set-font-size` 的参数可转换，但命令体会调未实现的 CLIM 函数，暂不列入。
`save-buffer` 与 `revert-buffer` 都是 **`:conditional`**。未列入的 77 条一律 `:no`；
明确因为**读输入**而不可调用的包括 `find-file`、`write-file`、`open-object`、`dired`、
`info-open`、`isearch-forward/backward`、`query-replace(-regexp)`、`describe-*`、
`apropos-*`、`where-is`、`execute-extended-command`、`help-follow-link-at` 及包管理类；
因为**参数类型不可转换**而不可调用的包括 `toggle-minor-mode`、`describe-chat-message`、
`edit-rich-text-attributes`。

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

## 7. 扫描

附录表：[`command-scan-0.2.0.tsv`](command-scan-0.2.0.tsv)（91 行，tab 分隔：
`name / required / ptypes / supported / source`）。结果：91 条运行时用户命令（只算
`eikonal.editor` 核心）；7 条带必填参数——其中 3 条可转换（`set-mode`、
`set-font-size`、`split-window`），4 条不可转换；其余 **84 条为零必填**。审批不写在
工具体里：`tools/pre-execute` 返回 `:ask`，core 的 `service-ask` 负责 fail-closed、
审计对、重试与取消。
