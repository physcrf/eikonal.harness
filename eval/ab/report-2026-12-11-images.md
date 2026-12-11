# eikonal.harness vs DSH headless — 2026-12-11

Same machine, same `DEEPSEEK_API_KEY`, both sides on the shipped
`deepseek-official` / `deepseek-flash` route, same 2 fixtures and checks.
Eikonal runs one standard tree and a fresh agent per task; DSH runs one
`dsh headless --json` process per task.  DSH's wall time therefore includes
a process boot per task, and eikonal's does not — compare tokens and per-task
results, not just the wall sum.

Both sides ran with `danger-full-access`: this host has no usable sandbox
backend, and eikonal under `workspace-write` fails closed
(`SANDBOX_UNAVAILABLE`) while DSH headless's bash still runs.  That is a real
behavioral difference, not a benchmark setting.

运行版本：harness `58a0f0c`；DSH `0.2.2-rc.5`；模型 `deepseek-flash`；temperature=default；seed=none。
本次是单次运行；图片任务（`image-color` / `image-compare`）与文本任务同表。

| 指标 | eikonal.harness | DSH headless |
| :--- | ---: | ---: |
| 通过 | **2/2** | **2/2** |
| 总 tokens（in+out） | 1,834 | 2,485 |
| 中位 tokens/任务 | 917 | 1242.5 |
| 总墙钟 | 4.3s | 9.3s |
| 中位墙钟/任务 | 2.15s | 4.67s |
| 总步数 | 4 | 4 |
| 工具错误 | 0 | 0 |

| 任务 | eikonal | DSH | eikonal steps/tokens/ms | DSH steps/tokens/ms |
| :--- | :---: | :---: | ---: | ---: |
| image-color | PASS | PASS | 2/712/2300 | 2/1021/4402 |
| image-compare | PASS | PASS | 2/1122/2010 | 2/1464/4938 |

## 读法

- 成功率相同（2/2）说明这组任务在当前模型下对两边都没有难度上限；
  它**不能**区分更高的能力上限，只说明基础工具面/回合行为对齐。
- DSH 的 tokens 更少，eikonal 的墙钟更短（后者主要来自一次树构建 vs 每任务
  一次 Node 进程启动）；跨机器或跨版本不要直接比数字。
- 原始结果：`.ab/eikonal-results.txt`、`.ab/dsh-results.txt`（未提交）。
