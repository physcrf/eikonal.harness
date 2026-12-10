# RH1 评测骨架

> 状态：2026-12-12（RH2.2）。发布基线改为 `eval/scenario.lisp` 的确定性场景；
> 下面 40 条真实录制是**历史 field test**，不再作为发布数字（RH2.2 起 README
> 顶部不写 6/40）。
> 计划：[`../docs/replan-2026-12.md`](../docs/replan-2026-12.md)。

## 0.1 确定性场景（RH2.2，发布探针）

```text
sbcl --non-interactive --load eval/scenario.lisp
```

不联网、不用真实模型：每条场景自带脚本化 adapter、工具与断言，跑
`eikonal.harness.boot.turn:run-turn` 后检查 durable 事件（turn 状态、tool/call
数量、结果错误、答案文本、回合是否闭合）。当前 **25 条**，**25/25、<5s、连续两次输出一致**；定义见 `scenarios/core.lisp`（Lisp 形态）与 `scenarios/smoke.sexp`（数据形态），运行器见 `eikonal.harness.test-support.scenario`。其中两条挂真实文件系统与 sandbox policy：只读下 `write` 被拒（`FS_SANDBOX_DENIED`、文件不存在），`workspace-write` 下写入成功并核对文件内容。
`HARNESS_BWRAP_OK=1` 时才会跑 `:requires-bwrap` 场景，否则报 SKIP 不计 FAIL。

## 0.2 回合开销（确定性，2026-12-10）

```text
sbcl --non-interactive --load eval/turn-bench.lisp
```

同一批 25 条场景各跑 3 次（首轮预热不计），打印每条场景的中位墙钟、三次样本与
通过状态；`TURN-BENCH-TOTAL` 是场景数、失败数与中位数之和。测的是**一次回合的
宿主开销**（挂树、session、tool dispatch、事件落盘），不含模型时间——脚本化
adapter 没有真实网络。它是报告不是门禁；场景失败仍会 exit 1，因为坏回合上的
基线没有意义。本机 2026-12-10 的记录在
[`turn-bench-2026-12-10.txt`](turn-bench-2026-12-10.txt)（25 场景、0 失败、中位
总和约 30 ms；换机器请重跑，不要跨机比较）。

真实模型的能力数字（成功率/成本/真实时延）仍不在本文件：它需要模型凭据与录制，
见 §0 的历史 field test 与 `run-real.lisp`。

## 0.3 真实模型 smoke（2026-12-10）

```text
DEEPSEEK_API_KEY=... sbcl --non-interactive --load eval/real-smoke.lisp
```

五条取自 `tasks.sexp` 的任务走标准树和真实 `deepseek-flash`：读文件、改一行、
写新文件（auto-approve 一次，代替编辑器的审批面板）、读不存在的文件、纯回答。
每条打印 PASS/FAIL、步数、墙钟、token 与工具名；`REAL-SMOKE-TOTAL` 汇总。
它证明 provider 路径和审批门在真实模型下仍然闭合，**不是**模型能力评分（样本五条）。
没有 `DEEPSEEK_API_KEY` 时打印 `REAL-SMOKE-SKIP` 并 exit 0。本机 2026-12-10 的
一次记录在 [`real-smoke-2026-12-10.txt`](real-smoke-2026-12-10.txt)（5/5、约
1.3–2.9 s/回合、232–1358 tokens）。

## 0.4 eikonal vs DSH A/B（2026-12-10）

[`ab/README.md`](ab/README.md) 与 [`ab/report-2026-12-10.md`](ab/report-2026-12-10.md)：
25 条同任务、同模型（deepseek-flash）、同权限（danger-full-access）的对照。
首轮两边都是 25/25；eikonal 25,420 tokens / 89.6 s，DSH 25,687 tokens / 132.6 s
（DSH 每任务多一次进程启动）。这是当前环境下的第一份可复现对照，样本有天花板，
结论只覆盖基础工具面与回合行为。

## 0. 目标

用同一份任务清单回答两个问题：

1. 同一条用户请求，harness 是否产出**结构正确**的回合（工具结果、审批、取消、
   最终消息）？
2. 改动后，行为是变好、变坏，还是只是变了？

评测不是门禁；红了的任务先记账，不为了让数字好看放宽断言。

## 1. 目录

| 路径 | 作用 |
| :--- | :--- |
| `tasks.sexp` | 40 条任务：id、prompt、允许工具、期望断言 |
| `check-tasks.py` | 校验 40 条任务的结构/唯一 id/已知断言头 |
| `run-tasks.lisp` | dry-run runner：加载并打印 40 条任务，状态 `:NOT-RUN` |
| `run-real.lisp` | 真实模型 runner：标准树 + scratch workspace + 录制 |
| `baseline-2026-12-07.txt` | 40 条真实回放的逐条状态与汇总 |
| `replay.lisp` | 回放 `recordings/*.sexp`，按 expect 做结构断言 |
| `capture.lisp` | 从事件 plist 文件写 recordings/ 下的任务文件，校验 `:event` |
| `runs/` | 每次运行的 wire JSONL（gitignore） |
| `recordings/` | 可回放的固定输入（网络/时钟替身），按任务 id 命名 |
| `README.md` | 本文件；基线数字也写在这里 |

## 2. 一条任务

```lisp
(:id :edit-one-line
 :prompt "把 README 的第一行改成 …"
 :allow (:read-file :write-file)
 :expect ((:file-contains "README.md" "…")
          (:turn-status :complete)))
```

- `:allow` 是动作空间允许的工具名；超出即任务失败（测的是边界，不是模型聪明）。
- `:expect` 是**结构断言**，不是自然语言评分；能机械检查的才写。
- 任务不依赖真实网络：记录里有 provider 响应，回放时按顺序喂。

## 2.0 回放基线（2026-12-07）

```text
REPLAY run=40 passed=6 failed=31 skipped=3
```

40 条全部有真实录制；录制裁剪掉 prompt/密钥，只保留工具名、turn 状态、
raw event type 和少量 phase/code/name/status。31 条 FAIL 是真实行为不符合
断言（例如 deny/budget/cancel 未按任务假设生效），3 条 context-section 仍
未实现。逐条结果见 `baseline-2026-12-07.txt`。

录制入口：用 capture.lisp 接收 task id 和事件文件。

## 2.0.1 before/after（2026-12-07）

| 版本 | PASS | FAIL | SKIP |
| :--- | ---: | ---: | ---: |
| before（`port-freeze-2026-12`） | 7 | 30 | 3 |
| after（当前 HEAD） | 6 | 31 | 3 |

变化：

- `RESUME-AFTER-CRASH`：PASS → FAIL
- `TRIM-PRESERVE-SYSTEM`：PASS → FAIL
- `TOKEN-BUDGET`：FAIL → PASS

3 条 SKIP 是 `:context-section`（标准树没有编辑器 context provider）。

## 2.1 压缩保真基线（2026-12-07）

`compaction-basic/tests` 的 `compression-reduces-tokens-and-preserves-the-latest-turn`：

| 指标 | 值 |
| :--- | ---: |
| before tokens | 1650 |
| after tokens | 338 |
| messages | 20 → 4 |
| 最新回合 | 保留 |

## 3. 记录与回放

记录（尚未实现）：

- 输入：用户消息、session id、policy、记录时间；
- 事件：provider 请求/响应、工具调用/结果、审批、取消、最终消息；
- 每个事件带 `:id`，恢复时去重。

回放（尚未实现）：

- provider 用记录响应，不联网；时钟固定；
- 文件系统用临时目录 + fixture；
- 断言直接读事件流，不读日志文本。

## 4. 当前任务（10 条）

1. `read-one-file`：读一个文件并回答内容。
2. `edit-one-line`：改一行，写回，断言文件内容。
3. `deny-write-readonly`：只读动作空间下写被拒，断言拒绝码。
4. `approval-once`：一次写审批通过，第二次不再问。
5. `cancel-mid-tool`：工具执行中取消，断言回合状态 `:cancelled`。
6. `resume-after-crash`：回合中断后恢复，断言没有半个回合。
7. `goal-check`：goal 完成条件满足/不满足两种情况。
8. `subagent-child`：子代理回合的工具结果回到父回合。
9. `context-trim`：超预算时裁剪可观察，历史 id 不变。
10. `error-tool-result`：工具报错进 tool-result，不冒泡成回合失败。

## 5. 基线

尚无数字。runner 落地后在这里记录：

| 日期 | commit | 通过/总数 | 备注 |
| :--- | :--- | :--- | :--- |
