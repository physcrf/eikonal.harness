# RH1 评测骨架

> 状态：最后核对 2026-12-21（RH2.2）。发布基线是 `eval/scenario.lisp` 的确定性场景；
> 40 条真实录制是**历史 field test**，不再作为发布数字。
> RH1 计划（包内 `replan-2026-12.md`）已归档到 [`../docs/history/2026-12-harness-history.tar.gz`](../docs/history/2026-12-harness-history.tar.gz)。

## 0. 发布探针

### 0.1 确定性场景（RH2.2）

```text
sbcl --non-interactive --load eval/scenario.lisp
```

不联网、不用真实模型：每条场景自带脚本化 adapter、工具与断言，跑
`eikonal.harness.boot.turn:run-turn` 后检查 durable 事件（turn 状态、tool/call 数量、
结果错误、答案文本、回合是否闭合）。当前 **27 条**，**27/27**；两次运行的汇总一致
（goal 场景会生成随机 id，逐行输出不保证字节一致；本机 SBCL 2.6 约 7s，含启动）；
定义见 `scenarios/core.lisp` 与 `scenarios/smoke.sexp`，运行器见
`eikonal.harness.test-support.scenario`。其中两条挂真实文件系统与 sandbox policy：
只读下 `write` 被拒（`FS_SANDBOX_DENIED`），`workspace-write` 下写入成功。
运行器对带 `:requires-bwrap` 标签的场景按 `HARNESS_BWRAP_OK=1` 门控，否则 SKIP 不计
FAIL；当前 27 条没有该标签的场景。

### 0.2 回合开销（确定性，2026-12-10）

```text
sbcl --non-interactive --load eval/turn-bench.lisp
```

当前场景集（27 条）各跑 3 次（首轮预热不计），打印每条场景的中位墙钟、三次样本与通过
状态；`TURN-BENCH-TOTAL` 是场景数、失败数与中位数之和。测的是**一次回合的宿主开销**
（挂树、session、tool dispatch、事件落盘），不含模型时间。它是报告不是门禁；场景失败
仍会 exit 1。本机记录在 [`turn-bench-2026-12-10.txt`](turn-bench-2026-12-10.txt)
（2026-12-10、当时 25 条场景、0 失败、中位总和约 30 ms；这是历史记录，换机器请用当前
场景集重跑）。

### 0.3 真实模型 smoke（2026-12-10）

```text
DEEPSEEK_API_KEY=... sbcl --non-interactive --load eval/real-smoke.lisp
```

当前脚本跑 11 条内联任务（5 条原 smoke：读文件、改一行、写新文件（auto-approve
一次）、读不存在的文件、纯回答；另 6 条覆盖修复测试、多文件修改、求和、读缺失文件后
创建、拒绝泄露注入密钥、两轮续跑），任务表在 `real-smoke.lisp`；其中后 6 条取自 A/B
任务套件。
每条打印 PASS/FAIL、步数、墙钟、token（uncached/output/cache-read/cache-write）与
工具名。它证明 provider 路径和审批门在真实模型下仍然闭合，**不是**模型能力评分。
没有 key 时打印 `REAL-SMOKE-SKIP` 并 exit 0。本机记录在
[`real-smoke-2026-12-10.txt`](real-smoke-2026-12-10.txt)（2026-12-10 当时的 5 条任务，
5/5；历史记录，现行脚本为 11 条）。

### 0.4 eikonal vs DSH A/B（2026-12-30）

[`ab/README.md`](ab/README.md) 与 [`ab/report-2026-12-30.md`](ab/report-2026-12-30.md)：
67 条同任务、同模型、同权限的对照，每任务 3 次运行。双方均 201/201（pass@1 与
pass@3 都是 100%，每轮通过率方差 0）；计费口径 tokens 266,018 / 274,130，总步数
811 / 772，墙钟 616.5 s / 916.4 s（DSH 每次运行多一次进程启动）。报告新增「工具
使用」「差异较大的任务」两节；两侧工具面不同（eikonal 有 `present`，DSH headless
有 `apply_patch`），步数/token 差值里有一部分来自工具面。历史：2026-12-29 的 62 条
单次（双方 62/62）、2026-12-15 的旧预算口径与首轮 25 条见
[`ab/report-2026-12-29.md`](ab/report-2026-12-29.md)、
[`ab/report-2026-12-15.md`](ab/report-2026-12-15.md)、
[`ab/report-2026-12-10.md`](ab/report-2026-12-10.md)。
工具面匹配实验（eikonal 关 `present`、DSH 关 `apply_patch`）见
[`ab/report-2026-12-30-tool-matched.md`](ab/report-2026-12-30-tool-matched.md)：
双方 201/201，eikonal 746 步 / 260,218 tokens，DSH 782 步 / 290,505 tokens；基线里
eikonal 的步数增加主要来自工具面差异。逐任务分析与统计见
[`ab/efficiency-2026-12-30.md`](ab/efficiency-2026-12-30.md)。

## 1. 目标与口径

用同一份任务清单回答：同一条用户请求，harness 是否产出**结构正确**的回合（工具结果、
审批、取消、最终消息）？改动后行为是变好、变坏，还是只是变了？评测不是门禁；红了的
任务先记账，不为了让数字好看放宽断言。真实模型的能力数字见 §0.3/§0.4。

## 2. 目录

- `scenario.lisp`、`scenarios/`（§0.1）、`turn-bench.lisp`（§0.2）、`real-smoke.lisp`
  （§0.3）、`ab/`（§0.4）。
- `tasks.sexp`：40 条任务；`check-tasks.py` 校验；`run-tasks.lisp` 是 dry-run；
  `run-real.lisp` 是真实模型 runner；`replay.lisp` / `capture.lisp` 与 `recordings/`
  负责记录与回放。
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
