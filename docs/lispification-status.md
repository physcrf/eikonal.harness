# harness Lisp 化：现状评估（2026-11-07）

> 这是 `eikonal/documentation/refoundation-roadmap.md` §4 的收尾快照：
> 六片迁移、错误/配置两条横切、以及 RETIRE 删除批次完成之后，仓库处于什么状态、
> 剩余 getf 都是什么性质、下一步还值得做什么。
> 数字口径：`**/*.lisp` 去掉 `tests/`、`docs/`，用
> [`../tools/check-lisp-ification-buckets.py`](../tools/check-lisp-ification-buckets.py)
> 与一段同口径的正则统计复跑（命令见 §5）。

## 0. 一句话

六片迁移全部收口、RETIRE 清零；**168 个生产系统 / 165,949 行**，四桶
**65 KEEP / 103 WRAP / 0 RETIRE**。剩下的 6,845 处 `getf` 里，约九成是
**durable wire codec 或插件/waterfall 协议**，不是忘了对象化；要再降，得开新的
协议切片，而不是继续机械替换。

## 1. 与基线对比

基线是 2026-11-06 的 checkout（inventory §1）。删除批次与对象化同时发生，
所以降幅里有一部分来自删代码，不能全部记在「对象化」头上。

| 指标 | 2026-11-06 | 现在 | 变化 |
|---|---|---|---|
| 生产系统 | 210 | 168 | −42 |
| 生产行数 | 182,430 | 165,949 | −16,481 |
| 四桶 | 65 / 103 / 42 | 65 / 103 / 0 | RETIRE 清零 |
| `getf` | 8,168 | 6,845 | −16.2% |
| plist 字面量 | 3,066 | 2,642 | −13.8% |
| `handler-case` | 635 | 545 | −90 |
| `define-condition` | 814 | 741 | −73 |
| `restart-case` | 2 处（5 条 clause） | 2 处（5 条 clause） | 口径已钉住 |
| lifecycle plugin 类 | 54 | 48 | 删除系统带走 6 个 |

## 2. 六片与横切的出口

| 切片 | 出口 | 守卫/证据 |
|---|---|---|
| 1 tools | 工具结果对象 + wire codec | `check-plist-boundary` 的 core/tools 预算 |
| 2 events | 事件信封 + 回放 codec | core/session 套件、`encode/decode-event` |
| 3 messages | typed message + provider codec | 消息树无 `(getf message …)`（5 棵树） |
| 4 agent-loop | turn/step/tool-call 对象 | agent-loop 2451 checks |
| 5 plugins | 48 个 lifecycle 类 / 47 system | `check-plugin-systems` + 阶段守卫 |
| 6 config/errors | defconfig 7 视图 / 6 schema、错误 code/restart | 4 个切片守卫 |
| 删除 | RETIRE 42 → 0 | 四桶守卫、`retire-candidates.md` |

## 3. 剩余 getf 的归属

总量 6,845。按目录的前几名（生产代码）：

| 目录 | 行数 | getf | 性质 |
|---|---|---|---|
| session | 22,125 | 1,790 | 大头是 `session-format-*` 的版本迁移 codec（约 1,057）与 JSONL 持久化（约 200），都是 durable wire |
| llm | 15,493 | 845 | provider 请求/响应 plist（wire），token-meter 投影状态 |
| core | 20,014 | 574 | tools 执行/决策协议、agent-loop waterfall |
| schedule | 4,067 | 407 | durable schedule 状态 |
| subagent | 9,167 | 369 | 子代理请求/控制协议 |
| fs | 9,684 | 336 | 边界 codec 与工具参数 |
| compaction | 4,911 | 278 | region/selection 的文档化内部 shape |
| context | 2,339 | 276 | agent-instructions 的版本状态/变更记录 |

几个可再对象化的候选（估算，不是承诺）：

- `session-title` 的 provider/request/result（约 25 处）——内存协议，snapshot 仍须是 wire；
- `context/agent-instructions` 的 version/change 记录（约 100 处）——目前是文件头写明的 plist shape；
- `compaction-basic` 的 selection/prepared/options（约 120 处）——同一情况。

其余如 `core/tools` 的 execution、`agent-loop` 的 decision、`schedule`/`token-meter`
的投影状态，改它们等于改 durable 格式或插件协议，必须单开切片，不能顺手做。

## 4. 仍然开放的架构问题

1. **`defconfig` 住在 `settings`**：它生成的是配置视图 + schema，但位置在上层服务包；
   `jobs-local` 想用就得把 settings 拉进一个叶子服务。彻底解法是把宏移到
   `schemastery`（或新 util），但那会动依赖方向，需要单独评估。
2. **typed event data**：5 个核心事件（`turn/start`、`turn/end`、`step/start`、
   `step/end`、`session/end-seed`）与 message/tool-call 已对象化；生产
   `(getf (event-data event) …)` 从 50 降到 **4**，剩下 4 处全是 snapshot /
   image-offload 边界。10 个次级事件类型也立了类与 accessor。typed accessor
   带 `cons` 回退，未 decode 的 wire plist 仍可读，所以调用点可以逐个迁移。
3. **error 家族的两类例外**：`core/tools` 的 `tools-error`（故意裸 `error`，为了
   upstream `:info` 语义）与 `plan-mode`/`guard`/`jobs` 的关键字 code 家族。
   它们不是「漏迁移」，要不要统一是协议决策。

> 2026-11-07 收尾评估：P0（读者安全 / 警告门禁 / 死代码 / 聚合测试）与 P1（事件数据
> 对象化 / 生产 restart / 语义化边界）已收口，见
> [`eikonal/documentation/refoundation-roadmap.md` §4.6](../../eikonal/documentation/refoundation-roadmap.md)。
> 本节第 2 条由 P1 完成（生产 `getf` 50 → 4，余下 4 处是 snapshot/image-offload
> 边界）；第 1 条（`defconfig` 位置）与第 3 条（error 家族例外）仍未排期。

## 5. 怎么复跑

```sh
# 四桶与行数
python3 tools/check-lisp-ification-buckets.py --loc

# 全部守卫（阶段守卫内含 error/restart/config 边界）
python3 tools/check-lispification-stage.py

# 本文件的指标（同口径）
python3 - <<'PY'
import glob, os, re
skip = {"tests", "docs", ".git", ".qlot", "vendor", "_reference", "tools"}
files = [p for p in glob.glob("**/*.lisp", recursive=True)
         if not any(part in skip for part in p.split(os.sep))]
texts = [open(p, errors="ignore").read() for p in files]
print("files", len(files))
for name, pattern in (("getf", r"\(getf "), ("plist", r"\(list :[a-z]"),
                      ("handler-case", r"\(handler-case\b"),
                      ("condition", r"\(define-condition\b"),
                      ("restart-case", r"\(restart-case\b")):
    print(name, sum(len(re.findall(pattern, t)) for t in texts))
PY
```

## 6. 判据

- 11 个守卫全绿：阶段、四桶、错误 code、restart、config 边界、plist 棘轮、
  plugin-system、伞一致性，以及 2026-11-07 新增的 docstring 截断、
  `src/*.lisp` 的 asd 覆盖、生产 event-data `getf` 边界检查、导出签名裸 plist
  检查、跨包内部引用（生产 / 测试棘轮）；
- 主伞（162 系统）与 host 伞（6 系统）都能 `quickload`；
- `./check-warnings.sh` 从空缓存构建两把伞：项目 `WARNING` 为 0，项目
  `style-warning` 不超过 `tools/warning-budget.sexp` 的棘轮；
- `./run-tests.sh` 遍历全部 167 个 `/tests` system，`TESTS-SUMMARY failed=0`；
- eikonal 的 `dev/check-workspace.lisp` 10 项全过。

## 7. P0 收尾（2026-11-07）

`refoundation-roadmap.md` §4.6 的四项读者安全 / 门禁已落地并复跑：

| 项 | 结果 |
|---|---|
| P0-1 docstring 截断 | 实际 5 处（cron、tool-session-query、jobs-local 也在内）；`tools/check-docstrings.py` 接入阶段守卫 |
| P0-2 编译警告 | 三个已知项目警告修好；`check-warnings.sh` 清缓存构建报 project=0、third-party=20，style 棘轮 27 |
| P0-3 死文件 | 实际 4 个（多出 `tool-schedule/src/schema.lisp`、`tools.lisp`）；`tools/check-asd-coverage.py` 接入阶段守卫 |
| P0-4 全量测试 | `run-tests.sh` + `tools/run-tests.lisp`；实测 167/167（本沙箱用可写 `HOME`） |

## 8. P1 进展（2026-11-07）

| 项 | 结果 |
|---|---|
| typed event data | 5 个核心事件的生产 `getf` 归零；`user/system/assistant/tool-result` 与 `tool/call` 迁到 typed accessor；生产计数 50 → 4，`check-event-data.py` 守住这 4 处边界；`core/session` 1365 checks |
| 生产 restart | registry 的 recovery policy 改成真正的 `handler-bind`（`tool-call-failed`）；eikonal 的 `call-with-approval-retry` 在 `tool-approval-refused` 为 `:unavailable` 时 `retry-approval`；`check-restarts.py` 检查两仓，当前 harness 1 + eikonal 1 |
| 语义边界 | `check-plist-boundary.py` 先剥注释/字符串再计数，并把 `json-object-field` 作为第三条棘轮；`plist-boundary.budget` 按新口径重设。**导出签名检查已落地**：`check-exported-signatures.py` 用小型读取器扫 2742 个导出 defun/defmacro，裸 `plist` 参数 0 处未登记（3 处 wire 解码器进 allowlist，只降不升） |
