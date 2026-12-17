# RH1 评测骨架

> 状态：最后核对 2026-12-17（RH2.2）。发布基线是 `eval/scenario.lisp` 的确定性场景；
> 40 条真实录制是**历史 field test**，不再作为发布数字。
> RH1 计划（包内 `replan-2026-12.md`）已归档到 [`../docs/history/2026-12-harness-history.tar.gz`](../docs/history/2026-12-harness-history.tar.gz)。

## 0. 发布探针

### 0.1 确定性场景（RH2.2）

```text
sbcl --non-interactive --load eval/scenario.lisp
```

不联网、不用真实模型：每条场景自带脚本化 adapter、工具与断言，跑
`eikonal.harness.boot.turn:run-turn` 后检查 durable 事件（turn 状态、tool/call 数量、
结果错误、答案文本、回合是否闭合）。当前 **25 条**，**25/25、<5s、连续两次输出一致**；
定义见 `scenarios/core.lisp` 与 `scenarios/smoke.sexp`，运行器见
`eikonal.harness.test-support.scenario`。其中两条挂真实文件系统与 sandbox policy：
只读下 `write` 被拒（`FS_SANDBOX_DENIED`），`workspace-write` 下写入成功。
`HARNESS_BWRAP_OK=1` 时才跑 `:requires-bwrap` 场景，否则 SKIP 不计 FAIL。

### 0.2 回合开销（确定性，2026-12-10）

```text
sbcl --non-interactive --load eval/turn-bench.lisp
```

同一批 25 条场景各跑 3 次（首轮预热不计），打印每条场景的中位墙钟、三次样本与通过
状态；`TURN-BENCH-TOTAL` 是场景数、失败数与中位数之和。测的是**一次回合的宿主开销**
（挂树、session、tool dispatch、事件落盘），不含模型时间。它是报告不是门禁；场景失败
仍会 exit 1。本机记录在 [`turn-bench-2026-12-10.txt`](turn-bench-2026-12-10.txt)
（25 场景、0 失败、中位总和约 30 ms；换机器请重跑）。

### 0.3 真实模型 smoke（2026-12-10）

```text
DEEPSEEK_API_KEY=... sbcl --non-interactive --load eval/real-smoke.lisp
```

五条取自 `tasks.sexp` 的任务走标准树和真实 `deepseek-flash`：读文件、改一行、写新文件
（auto-approve 一次）、读不存在的文件、纯回答。每条打印 PASS/FAIL、步数、墙钟、token
与工具名。它证明 provider 路径和审批门在真实模型下仍然闭合，**不是**模型能力评分。
没有 key 时打印 `REAL-SMOKE-SKIP` 并 exit 0。本机记录在
[`real-smoke-2026-12-10.txt`](real-smoke-2026-12-10.txt)（5/5）。

### 0.4 eikonal vs DSH A/B（2026-12-10）

[`ab/README.md`](ab/README.md) 与 [`ab/report-2026-12-10.md`](ab/report-2026-12-10.md)：
25 条同任务、同模型、同权限的对照。首轮两边都是 25/25；eikonal 25,420 tokens /
89.6 s，DSH 25,687 tokens / 132.6 s（DSH 每任务多一次进程启动）。样本有天花板。

## 1. 目标与口径

用同一份任务清单回答：同一条用户请求，harness 是否产出**结构正确**的回合（工具结果、
审批、取消、最终消息）？改动后行为是变好、变坏，还是只是变了？评测不是门禁；红了的
任务先记账，不为了让数字好看放宽断言。真实模型的能力数字见 §0.3/§0.4。

## 2. 目录

- `scenario.lisp`、`scenarios/`（§0.1）、`turn-bench.lisp`（§0.2）、`real-smoke.lisp`
  （§0.3）、`ab/`（§0.4）。
- `tasks.sexp`：40 条任务；`check-tasks.py` 校验；`run-tasks.lisp` 是 dry-run；
  `run-real.lisp` 是真实模型 runner；`replay.lisp` / `capture.lisp` 与 `recordings/`、
  `runs/` 负责记录与回放。
- `baseline-2026-12-07.txt`：40 条真实回放结果（历史）。

## 3. 一条任务与记录

```lisp
(:id :edit-one-line
 :prompt "把 README 的第一行改成 …"
 :allow (:read-file :write-file)
 :expect ((:file-contains "README.md" "…") (:turn-status :complete)))
```

`:allow` 是动作空间允许的工具名，超出即任务失败；`:expect` 是**结构断言**，不是自然
语言评分；任务不依赖真实网络，记录里有 provider 响应。`capture.lisp` 从事件 plist
生成 `recordings/` 下的任务文件并校验 `:event`；`replay.lisp` 按顺序回放并做结构断言。
当前发布探针是 §0.1 的确定性场景；40 条真实录制保留为 §4 的历史 field test。

## 4. 历史 field test（2026-12-07）

40 条全部有真实录制；录制裁剪掉 prompt/密钥。回放结果
`REPLAY run=40 passed=6 failed=31 skipped=3`：31 条 FAIL 是真实行为不符合断言，3 条
context-section 仍未实现。逐条结果见
[`baseline-2026-12-07.txt`](baseline-2026-12-07.txt)。压缩保真基线
（`compression-reduces-tokens-and-preserves-the-latest-turn`）：before tokens 1650 →
after 338，messages 20 → 4，最新回合保留。
