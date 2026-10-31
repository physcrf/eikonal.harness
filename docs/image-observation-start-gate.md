# image 观测面：启动门

> 状态：waiting（2026-10-30 23:58）。
> 目的：把「等 0.2.0 完成后再开始」写成可检验的条件，避免提前动工，也避免发布后忘记开工。
> 配套规划：[`platform-introspection-plan.md`](platform-introspection-plan.md)（E0–E1 是第一批工作）。

---

## 0. 一句话

门没开之前，**不改 image 观测面的实现代码**；每轮只做两件事：判定门、更新 §2 快照。

---

## 1. 门（开 = 1 且 2）

| # | 条件 | 怎么验 |
|---|---|---|
| 1 | `v0.2.0` 标签存在 | `git tag -l v0.2.0` 有输出 |
| 2 | 发布门禁通过 | `make release-check` 退出码 0 |

3、4 **不是开门条件，是复核项**（防止「打了标签但内容没完」）：

| # | 复核项 | 不符时怎么办 |
|---|---|---|
| 3 | `status.md` 头部写 0.2.0 已发布 | 照开，在「开工记录」里写明「文档滞后于标签」 |
| 4 | `status.md` §3.1 不再列 T8 旧视图 / K1b-2c，且 backlog 的「剩余大项」不含 T8/K1 | 先人工确认 M0/M1 真的完成（看提交与审计）；确认不了就暂缓一天再开，**不是**无限期等文档改完 |

这样定是为了避免死锁：标签与门禁是事实，文档可能晚几小时更新；但不能反过来在内容没完时
只凭标签就开工——所以 3、4 保留为人工复核，不作为 AND 条件。

---

## 2. 当前快照（R29，2026-10-31）

**最近判定**：条件 1 否（无 `v0.2.0`）→ **门关**，条件 2 无需跑。复核项 3、4 也不符
（status 仍 0.1.9；T8/K1b-2c 仍列）。

- HEAD `56afbb9`（K1c-2b 第 1 步：盒打包原语 + API 导出）；`git describe` =
  `v0.1.9-33-g56afbb9`。
- 在途 41 项：38 个审计 + `dev/check-all.sh` + `CHANGELOG.md` +
  `documentation/tasks/post-T9-backlog.md`。**没有源码改动、没有删除**——T8 的源码删除
  还没开始；API 常量仍是 7。`CHANGELOG.md` 顶部已写好 G0（审计契约）条目但未提交；
  还没有 0.2.0 的发布段——发布收尾在进行，但离 tag 还有 M0/M1。

**0.2.0 侧现状（与门相关）**

- 审计契约登记为 **G0**（0.5 轮）：`check-audit-contract` 已进 `make audit`，静态规则
  对 85 个脚本 **0 违规**；`set -e` 吞退出码的坑已在 R28 修掉
  （`check-all.sh:72` 用 `&& code=0 || code=$?`）。
- **仍开一个绿洞**：三条诊断审计（`check-font-metrics` / `check-glyph-dump` /
  `check-buffer-items`）的错误分支措辞不匹配 `run_audit` 的 grep，且结尾 `quit 0` ——
  测量抛错时门禁仍绿（R27）。
- 剩余里程碑：

| 里程碑 | 剩什么 |
|---|---|
| M0（T8 尾巴） | 删聊天旧窗格、`view/fundamental`、`syntax/fundamental`；旧窗格删除前要一次手工冒烟 |
| M1（K1） | K1b-2c 值式编辑；K1a、K1b-1、K1b-2a/2b 已落地 |
| M2（可并行） | I5 异步解码/剪贴板；L2 连字符/CJK 默认值评估 |

**M0 的删除面（R31 扫描）**：`fundamental-view` / `fundamental-table` /
`syntax/fundamental` 仍被 16 个文件引用——10 个 `code/gui/clim-esa` 源码（含 base、chat）、
3 个在 `view/fundamental` 自身、1 个 `code/api`。删除不是删目录，要先把这些引用改到
typeset surface；这是 M0 的主要工作量，也是门开之前最不确定的一段。

**已修正的规划漂移**（细节见轮次记录）：API 当前 v7、目标 v8（R2）；白名单 10–15
（R13/R14）；产物观察候选改名 E1c（R14）；`execute-frame-command :around` 移到 995
（R15）；启动门改为「1 且 2」（R17）；E1 的审计用 `audit-support` +
`report-audit`（R16）。

- **结论：门关。** 未开始任何 image 观测面代码：
  `eikonal/code/platform/`、`help-data.lisp`、`editor-node-at-point` 均不存在。

---

## 3. 开门后的前三步

按规划 E0/E1，顺序固定：

1. **E0（不写代码）**：写 `docs/platform-contract.md`——动作空间模式表、命令元数据键
   （`:safety` `:undo-group` `:approval` `:agent-callable` `:source`）、错误码表；
   给核心 94 条用户命令分类，挑出首批 10–15 条可调用命令（document 结构命令优先）。
2. **E1a（数据层）**：抽 `help-data.lisp`——`help-command-source-line:248`、
   `help-find-symbol:490`、`help-table-bindings:720`、`help-command-bindings:777`、
   `help-mode-buffer:961`，连同私有助手（`help-symbol-satisfies-p` /
   `help-parse-qualified-name` / `help-packages`）；`help-render-topic` 改为消费 plist。
   加载顺序：`extended-command` → `help-data` → `help` → `help-commands`。
3. **E1b（点查询）**：`editor-selection` / `editor-node-at-point` / `editor-mode(s)` /
   `editor-document`（默认摘要），加 30 主题同源审计；`make audit` 全绿。

判据与「不做」见规划 §5 的 E0/E1；`editor-document` 整树必须显式要求，理由见 §3.4。

**开门时先复核这五项**（0.2.0 的 T8/T9 会改到规划依赖的点；本轮已发现第一项漂移）：

| 复核项 | 为什么 | 怎么查 |
|---|---|---|
| API 版本 | 规划原写 v5，今天已是 **v7**（v6 typeset 盒协议、v7 `VIEW`→`LINE-CACHE-VIEW`） | `grep +runtime-api-version+ code/package/manifest.lisp`；目标版本按「当前 + 1」，不要写死 |
| `help.lisp` 行号 | 五个数据函数的行号会随 T8/T9 漂移 | 按函数名定位，不按行号 |
| `editor-bridge` / `editor-tools` | T8 删旧聊天窗格与 fundamental view，可能动到桥与 frame 派发 | 重读 `chat.lisp:679-780`、`editor-tools.lisp` |
| 审计数量 | `make audit` 项数会变（写规划时 82） | 实跑，按实际数字改判据 |
| `register-editor-tools` | 聊天后端可能在 T8 里改注册时机 | 重读 `eikonal/code/chat/harness/harness.lisp` |

---

## 4. 每轮检查

每轮只跑 §1 的四条判定，并更新 §2 的日期、HEAD、剩余项。门开后：

1. 把本文件状态改成 `open`，记下开门日期与 HEAD；
2. 按 §3 开工，每完成一步把证据（审计项数、命令）追加到本文件末尾的「开工记录」；
3. 规划里的 E0/E1 完成前，不做 E2/E3。

## 5. 不做什么

- 门未开时不动 `eikonal/code/`、`eikonal.harness/` 的任何实现代码（文档可以改）。
- 不把「准备」扩成 E2/E3——那是开门后的工作。
- 不因为本文件给 0.2.0 加任务；0.2.0 的范围只由 `plan-2026-11.md` 决定。

---

## 轮次记录

| 轮 | 时间 | 门 | 本轮做了什么 |
|---|---|---|---|
| R1 | 2026-10-30 23:58 | 关 | 建本文件；确认无 `v0.2.0`；未开工 |
| R2 | 2026-10-30 23:58 | 关 | 修规划漂移：API v5/v6 → 当前 v7、目标 v8；审计 82 → 83；复核 help/bridge 未漂 |
| R3 | 2026-10-31 00:00 | 关 | 修两处引用漂移（`gui.lisp` 桥 873-898、`core/tools` 1427/1474-1506）；确认在途 API diff 是盒构造器，不碰命令面 |
| R4 | 2026-10-31 00:01 | 关 | 核实 E1b 点查询原语（`document-node-at` / `formula-node-path-at-offset` / 注解需全量筛）；在途审计改动从 surface 换到 parity |
| R5 | 2026-10-31 00:02 | 关 | 核实 E1a 迁移面（同包、零调用点改动）与桥扩展点（`make-editor-bridge` 仅 3 处）；在途审计增加 `check-package-runtime` |
| R6 | 2026-10-31 00:03 | 关 | 核实同源审计落法：`dev/audits` 脚本形态 + `run_audit`；命令/模式/符号可无 frame，buffers/selection 需 offscreen |
| R7 | 2026-10-31 00:04 | 关 | 核实 E2 的 undo 边界：`execute-frame-command :around ((frame eikonal) …)` 已开事务/undo 组/钩子（`gui.lisp:992-1057`）；E2 最大未知缩到「JSON → 呈现类型」 |
| R8 | 2026-10-31 00:05 | 关 | 扫描命令白名单：`find-file`/`write-file`/`isearch-forward`/`describe-*` 在 body 里读迷你缓冲，**不可** agent 调用；首批实际 10–15 条，打开/另存需专门操作 |
| R9 | 2026-10-31 00:06 | 关 | 核实 selection/mode 原语（`view-state-selection` / `buffer-mode`）；确认 `sb-introspect` 已在 help.lisp 使用，E3 只剩 callers 要 spike |
| R10 | 2026-10-31 00:07 | 关 | 核实 E2 审批接线：`tools/pre-execute` 返回 `:ask` 即由 core 的 `service-ask` 走 approval seam（fail-closed/审计对/重试），不必在工具体里手写 |
| R11 | 2026-10-31 00:08 | 关 | 核实大输出：registry **不**自动 spill，工具自带上限；超限走 `spillStore`（owner=session、source=tool+call-id），bash 是参照 |
| R12 | 2026-10-31 00:09 | 关 | 核实 E5：harness 无 eval/bench 子系统；Tier B 要新建 runner（复用 `boot/turn` + session JSONL + `llm/token-meter`），Tier A 直接走 `dev/audits` |
| R13 | 2026-10-31 00:10 | 关 | 命令白名单的筛法改为「运行时 `command-required-args` 自动 + 人工过交互性」；从源码解析 ptype 噪声太大，不做 |
| R14 | 2026-10-31 00:11 | 关 | 一致性清理：产物观察候选改名 E1c（E1b 是点查询），白名单数字统一为 10–15 |
| R15 | 2026-10-31 00:12 | 关 | 复验代码锚点：`execute-frame-command :around` 随提交从 992 移到 **995**，已改规划；桥 873-898、`register-editor-tools:857`、api 命令导出 313 未动 |
| R16 | 2026-10-31 | 关 | 在途新增 `check-audit-contract` 元审计 + `audit-support.lisp`；E1 同源审计改为 `check`/`report-audit` + 显式失败退出 |
| R17 | 2026-10-31 | 关 | 把门改写为「1 且 2」；3/4 降为复核项，避免「标签已打、文档没更」把开工无限期卡住 |
| R18 | 2026-10-31 | 关 | 静态复算新元审计：85 个审计里 3 个缺失败退出（buffer-items/font-metrics/glyph-dump），会卡 0.2.0 的 release-check |
| R19 | 2026-10-31 | 关 | 确认 `audit-contract` 已登记（`check-all.sh:81`）、三条旧审计也在跑（146/151/152）：`make audit` 现在必红，0.2.0 前必须处理 |
| R20 | 2026-10-31 | 关 | 三条是诊断型转储、无断言；建议用文件头 `audit-kind: diagnostic` 标记豁免，而不是硬改成假检查 |
| R21 | 2026-10-31 | 关 | 静态 QA 整套审计：除那 3 条外无其他契约阻塞；「未定义 check」「缺失文件」「孤儿审计」都是误报（flet 局部 check、`dev/check-*.lisp`、包脚本引用） |
| R22 | 2026-10-31 | 关 | 审计契约登记为 G0（0.5 轮）；`run_audit` 已兼看输出；发现 `set -e` 下 `out=$(…)` 会吞掉退出码分支，建议 `|| code=$?` |
| R23 | 2026-10-31 | 关 | 收口 E1b 的输出形状：选区 = `document-range-start/end` 两个 `(index . offset)`，point 同一表示，不加新协议 |
| R24 | 2026-10-31 | 关 | E4a 的禁用符号改为按符号身份（sibyl 的 name-based 会误杀/漏 `uiop:run-program`）；并写明静态检查只防手滑、不防 `intern` 绕过 |
| R25 | 2026-10-31 | 关 | 规划一致性回读：修 E0「不写代码」与「要跑扫描」的矛盾、§5 启动门描述过时；把 E2 undo、E3 sb-introspect 两条核实从 E1 挪回各自小节 |
| R26 | 2026-10-31 | 关 | 核实 E5 复用面：`run-turn` 返回 session + `turn/end`；token 用量在 assistant stream 的 `:usage` 块，token-meter 汇总，无需新埋点 |
| R27 | 2026-10-31 | 关 | 三条诊断审计已补 `(uiop:quit 0)`，静态契约 85/0；但错误分支措辞不匹配 `run_audit` 的失败 grep，测量出错时仍会绿——建议统一成 `@@@ 失败` + `quit 1` |
| R28 | 2026-10-31 | 关 | R22 的 `set -e` 已修（`check-all.sh:72` 用 `&& code=0 \|\| code=$?`）；R27 的绿洞仍在（`check-font-metrics` 仍 `@@@ 出错` + `quit 0`） |
| R29 | 2026-10-31 | 关 | 压缩快照：R18–R27 的逐条细节收进轮次记录，§2 只留当前状态（门、在途、0.2.0 侧、漂移） |
| R30 | 2026-10-31 | 关 | 发布收尾信号：CHANGELOG 顶部已有 G0 条目（未提交），但无 0.2.0 发布段；M0/M1 仍未动 |
| R31 | 2026-10-31 | 关 | 扫 M0 的删除面：16 个文件仍引用 fundamental（10 gui 源码 + 3 自身 + 2 chat + 1 api），不是删目录那么简单 |

## 开工记录

（门开后追加：日期、HEAD、E0/E1 的完成证据。）

- 暂无。
