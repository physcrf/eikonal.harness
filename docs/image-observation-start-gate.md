# image 观测面：启动门

> 状态：**completed（2026-10-31）**；E0–E6 已落地，本文是历史 runbook。
> 目的：把「等 0.2.0 完成后再开始」写成可检验的条件；门已开，本文件转为开工 runbook。
> 当前平台面与工具面以代码和 [`platform-introspection-plan.md`](platform-introspection-plan.md) 的结果为准。
> 配套规划：[`platform-introspection-plan.md`](platform-introspection-plan.md)（E0 → E1a → E1b → E1c 是第一批）。

---

## 0. 一句话

门已开：按 §3 的顺序做 E0 → E1a → E1b → E1c；每完成一步，把证据追加到「开工记录」。

---

## 1. 门（2026-10-31 已开）

| # | 条件 | 怎么验 |
|---|---|---|
| 1 | `v0.2.0` 标签存在 | `git tag -l v0.2.0` 有输出 |
| 2 | 发布门禁通过 | `make release-check` 退出码 0 |

**判定**：1 有标签、2 以发布提交为准（`4ba049f 发布 0.2.0`，本轮未重跑整套 release-check）；
3、4 复核通过（见 §2）。门开。

3、4 **不是开门条件，是复核项**（防止「打了标签但内容没完」）：

| # | 复核项 | 不符时怎么办 |
|---|---|---|
| 3 | `status.md` 头部写 0.2.0 已发布 | 照开，在「开工记录」里写明「文档滞后于标签」 |
| 4 | `status.md` §3.1 不再列 T8 旧视图 / K1b-2c，且 backlog 的「剩余大项」不含 T8/K1 | 先人工确认 M0/M1 真的完成（看提交与审计）；确认不了就暂缓一天再开，**不是**无限期等文档改完 |

这样定是为了避免死锁：标签与门禁是事实，文档可能晚几小时更新；但不能反过来在内容没完时
只凭标签就开工——所以 3、4 保留为人工复核，不作为 AND 条件。

---

## 2. 当前快照（门开，2026-10-31）

- `v0.2.0` 已打；HEAD `bd60ec0`（文档：status 切到 0.2.0 基线），工作树干净。
- `documentation/status.md` 头部写 **0.2.0 已发布**；发布说明
  `documentation/releases/0.2.0.md`。
- 复核项 4 通过：T8/M0 完成（`view/fundamental`、`syntax/fundamental`、旧聊天窗格、
  视图胶水都已删），K1 公式写路径已落地；`status.md` 的「剩余大项」不再列 T8/K1。

**按 v0.2.0 复核的代码事实**（规划已同步）：

| 事实 | 值 |
|---|---|
| 运行时 API | **v9**（v8 删 fundamental 渲染器、v9 删视图胶水）；规划目标 v10 |
| 审计项数 | **80**（0.2.0 时 78；E1b/E1c 加了 `platform-query`、`platform-page`） |
| 用户命令 | **91** 条（运行时核心；源文件定义 95 处，含未加载的包）；`read-minibuffer-line` 28 处 |
| help 数据函数 | `help-command-source-line:248`、`help-find-symbol:486`、`help-table-bindings:716`、`help-command-bindings:773`、`help-mode-buffer:957`；`help-render-topic:1366` |
| 编辑器桥 | `chat.lisp:684`（struct）；`gui.lisp:811-836`（装配） |
| undo 边界 | `gui.lisp:917-980` |
| 命令参数 | `parse-command-argument:472`、`command-required-args:514` |

- 0.2.0 遗留、不影响开工：`check-font-metrics` / `check-glyph-dump` 的错误分支仍打
  `@@@ 出错` + `quit 0`，`run_audit` 匹配不到，测量抛错时门禁仍绿（R27）。
- 未开始任何 image 观测面代码。

---

## 3. 开工顺序

按规划 E0 → E1a → E1b → E1c，顺序固定：

1. **E0（不写产品代码）**：写 `docs/platform-contract.md`——动作空间模式表、命令元数据键
   （`:safety` `:undo-group` `:approval` `:agent-callable` `:source`）、错误码表；
   给核心 **91** 条用户命令分类，用运行时 `command-required-args` 扫描 + 人工过交互性，
   挑出首批 10–15 条可调用命令（document 结构命令优先）。
2. **E1a（数据层）**：抽 `help-data.lisp`——`help-command-source-line:248`、
   `help-find-symbol:486`、`help-table-bindings:716`、`help-command-bindings:773`、
   `help-mode-buffer:957`，连同私有助手（`help-symbol-satisfies-p` /
   `help-parse-qualified-name` / `help-packages`）；`help-render-topic` 改为消费 plist。
   加载顺序：`extended-command`（asd:116）→ `help-data` → `help`（asd:120）→
   `help-commands`（asd:123）。
3. **E1b（点查询）**：`editor-selection` / `editor-node-at-point` / `editor-mode(s)` /
   `editor-document`（默认摘要），加 30 主题同源审计；`make audit`（80 项）全绿。
4. **E1c（产物观察）**：`editor-page` 先行；`editor-build` 第二。

判据与「不做」见规划 §5；`editor-document` 整树必须显式要求，理由见规划 §3.4。

**五项复核已完成**（2026-10-31，按 v0.2.0）：API v9（目标 v10）；help 行号已更新；
桥与 frame 派发位置已重读（`gui.lisp:811-836` / `917-980`）；审计 80 项；`register-editor-tools:857`
与三个 `editor-*` 工具未动。

---

## 4. 开工后

1. 每完成一个工作包，把证据（审计项数、命令、API 版本）追加到文末「开工记录」；
2. 一个工作包没达到判据，不进下一个；
3. E1b 完成前不做 E1c，E1c 完成前不做 E2；E5 从 E1 起可并行。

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
| R32–R34 | 2026-10-31 | 关 | 无状态变化；目标标记 blocked，结束自动轮询 |
| R35 | 2026-10-31 | **开** | `v0.2.0` 已发布（HEAD `bd60ec0`，API v9，T8/M0 完成，K1 落地）；复核：审计 78、命令 91、桥 811-836、undo 边界 917-980 |

## 开工记录

（门开后追加：日期、HEAD、E0/E1 的完成证据。）

| 日期 | 事件 | 证据 |
|---|---|---|
| 2026-10-31 | 门开 | `v0.2.0`；HEAD `bd60ec0`；`status.md` 写 0.2.0 已发布；API v9；审计 78；命令 91 |
| 2026-10-31 | 规划 v3 | 按 0.2.0 复核行号/版本；E1c 入关键路径（`platform-introspection-plan.md`） |
| 2026-10-31 | E0 完成 | `platform-contract.md`：四档模式、25 工具、元数据/错误码、14 条白名单；扫描 91 条核心命令（`command-scan-0.2.0.tsv`） |
| 2026-10-31 | E1a 完成 | `help-data.lisp`（289 行，18 个数据定义）从 `help.lisp` 抽出，`help.lisp` −268 行；asd 在 `help` 前插入。`make check` 21/0、`check-help` 65/0、`check-command-layer` 37/0、`check-editor-tools` 27/0、`make audit` CHECK-ALL-OK |

| 2026-10-31 | E1b 完成 | `platform.lisp` + API v10 + `editor-bridge` 的 `query` 槽；8 个只读工具；`check-platform-query` 64/0、`check-package-runtime` 143/0、`check-help` 65/0；`make check` 全绿 |

| 2026-10-31 | E1c 完成（page） | `platform-render-page` + `:page` + `editor-page`（PNG 路径，配 `read_image`）；`check-platform-page` 8/0、`check-platform-query` 66/0；`editor-build` 暂不做 |

| 2026-10-31 | E2 完成 | `platform-call-command`（14 条白名单）+ `editor-call-command`/`editor-undo`/`editor-redo` + `tools/pre-execute` 审批；`check-platform-command` 10/0（真实离屏 frame）、`check-platform-query` 80/0；修 3 处实测问题 |

| 2026-10-31 | E3 完成 | 六个 `lisp-*` 只读工具走 SBCL 内省；callers 实测可用（6/15/150 条）；`check-platform-runtime` 15/0、`check-platform-query` 91/0 |

| 2026-10-31 | E4a 完成 | `platform-write.lisp` 三个工具 + 部署闸/符号闸/包闸 + 审批；`check-platform-write` 11/0、`check-platform-query` 98/0；破坏性演练 `check-runtime-recovery` 2/0（毒化 → 新进程恢复） |

| 2026-10-31 | E5 Tier A 完成 | `check-agent-eval` 11/11，JSONL（task/tier/pass/fingerprint=SHA-256）；Tier B 未接模型 |

| 2026-10-31 | E6 完成 | `lisp-build` 子进程 cold build + 文件级装载 + `make check` 回归的闭环演练 `check-self-hosting` 3/0；整系统 reload 会 `COMMAND-ALREADY-PRESENT`（负面证据） |

| 2026-10-31 | E5 Tier B 基线 | `dev/eval/tier-b.lisp` 15 任务 × 3 次 = 45 回合，deepseek-flash 45/45 通过（天花板），JSONL 已落 |

| 2026-10-31 | E5 Tier B 第二臂 | no-tools（移除 bash 行）0/45 vs tools 45/45；McNemar p=5.7e-14；证明任务需要工具，未证明平台工具 > 仅文件 |

| 2026-10-31 | editor vs bash pilot | 6 题：platform 5/6（~65s）；file 3/4 完成（E3 321s、E4 560s），E5/E6 900s 超时；平台工具更快，未做配对检验 |

| 2026-10-31 | editor vs bash 6×3 | platform 14/18 vs file 11/18；b=3,c=0，McNemar p=0.25；无显著通过率差异；耗时受拆 frame 挂起污染 |

- 下一步：修拆 frame 挂起与合成超时行，再扩样本。
