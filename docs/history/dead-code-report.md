# 死代码扫描（2026-11-07）

> 2026-12-01：本文所述静态门禁 / 预算已撤销（见 [lispification-status.md](lispification-status.md) §11），以下内容作为迁移期历史记录。

> 工具：[`../tools/dead-code-scan.py`](../tools/dead-code-scan.py)，可复跑：
> `python3 tools/dead-code-scan.py`（摘要）或 `--all`（全部候选）。
> 范围：`eikonal.harness` + `eikonal` 两仓的生产 `.lisp`，口径见 §1。

## 0. 一句话

静态初筛给出 **590 个导出符号、110 个私有定义**在仓内没有引用。**导出符号绝大多数是
数据模型 accessor，属于有意保留的公开 API，不按“仓内没人调”删**；本轮实际删除的是
两组有明确上下文的死代码：app-boot 的 compatibility 集群（415 行）与 9 个只出现在
定义处的私有 helper。

## 1. 口径

- 定义只取顶层 `defun` / `defmacro` / `defgeneric`；
- 先剥掉注释与字符串，再按 token 计数，避免“只出现在文档/注释里”被当成引用；
- token 保留 `.` 与 `%`，因为本仓有 `eikonal.harness.home-path` 这类带点的函数名和
  `%helper` 这类私有名；
- 导出表从 `package.lisp` 的 `:export` 读；测试也算引用；
- 候选判据：未导出名计数 ≤ 1（只有定义），导出名计数 ≤ 2（定义 + 导出）。

## 2. 实际删除

### 2.1 app-boot compatibility 集群（415 行）

`compatibility-preflight` 与 `profile-compatibility` 的唯一消费者
（`plugin-manager` / `plugin-compatibility`）已在 RETIRE 批次删除；两文件、对应测试、
`.asd` component 与 5 个导出随之移除。app-boot 套件 305 checks 0 失败。

### 2.2 九个私有 helper（60 行）

经 `rg` 确认整个工作区只有定义处一行、且未导出，删除后相关套件全绿：

| helper | 文件 |
|---|---|
| `%clock-matches-p` | `schedule/schedule/src/wall.lisp` |
| `%date-walk` / `%day-epoch` | `schedule/schedule/src/cron.lisp` |
| `%has-field-p` | `goal/goal/src/fold.lisp` |
| `%json-ref` | `boot/app-boot/src/config-schema.lisp` |
| `%sse-line-end` | `llm/llm-deepseek/src/sse.lisp` |
| `%suffix-p` | `fs/fs-patch/src/parse.lisp` |
| `%legacy-layout` | `session/session-persistence-jsonl/src/index.lisp` |
| `%every-count` | `llm/token-meter/src/turn-usage.lisp` |

验证：schedule 392、goal 233、app-boot 305、llm-deepseek 622、fs-patch 43、
session-persistence-jsonl 738、token-meter 70 checks，全部 0 失败。

### 2.3 未挂到任何 `.asd` 的源文件（2026-11-07，P0-3）

`tools/check-asd-coverage.py` 遍历每个 `src/` 下文件，要求它是某个 `.asd` 的
`(:file ...)`。首跑发现四个，合计 716 行：

| 文件 | 行数 | 为什么是死的 |
|---|---|---|
| `experimental/auto-review/src/review.lisp` | 256 | `classification` / `decision` 的早期复制品，7 个同名函数 |
| `schedule/tool-schedule/src/schema.lisp` | 99 | 旧 v1 参数表，已被 `wire.lisp` 取代 |
| `schedule/tool-schedule/src/tools.lisp` | 185 | 旧 v1 工具注册，已被 `host-tools.lisp` 取代 |
| `schedule/tool-schedule/src/validate.lisp` | 176 | 旧 v1 校验，已被 `runtime.lisp` 取代 |

四个文件都不在任何 `.asd` 的 component 里，也未被测试或文档引用；删除后
`check-asd-coverage.py` 与阶段守卫全绿。检查已接入
`tools/check-lispification-stage.py`，此后新增孤立文件会直接变红。

## 3. 为什么没有删导出候选

590 个导出候选集中在数据模型 accessor：

- attachment / credentials / spill / storage 的 record 读函数；
- preset registry 的 composition / document accessor；
- session 的 projection 视图函数；
- cordis-loader 的 entry/loader 谓词。

这些是 port 的公开词汇，消费方可能是跨仓的 eikonal 或未来的插件作者；仓内没有调用
不等于 API 可以消失。要删应当走“废弃 → 迁移 → 删除”的 API 流程，而不是按扫描结果
批量清理。

## 4. 剩余候选

110 个私有候选里，多数需要确认“是否被宏展开或 `find-symbol` 动态调用”：

- 名字看起来像 parser/文案 helper 的（`%parse-flow-plain`、`%normalize-punctuation`、
  `%trim-leading` 等）可逐个复核；
- 带数据流语义的（`%legacy-constructor-missing-p`、`%source-symbol-tokens`）先确认
  eikonal 侧是否有动态引用；
- 建议每轮只删经过 `rg` 确认“全工作区仅定义一处”的项，并跑对应套件。

## 5. 附带的跨仓清理

eikonal 的 `dev/check-workspace.lisp` 里还列着已删除的
`subagent-codex/tests` 与 `subagent-acp/tests`；移除后审计从 10 项变为 8 项
（少的是这两个“不应加载”的断言），`WORKSPACE-OK` 仍通过。
