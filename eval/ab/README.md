# eikonal.harness vs DSH headless — A/B harness

> 2026-12-10 首轮结果：[`report-2026-12-10.md`](report-2026-12-10.md)。

## 这是什么

同一台机器、同一把 `DEEPSEEK_API_KEY`、同一条 `deepseek-official` /
`deepseek-flash` 路由，跑同一组 25 条任务，比较通过率、tokens、墙钟、步数与工具错误。

- `tasks.json`：18 条基础任务 + 7 条较硬任务（修 Python、修 JSON、跨文件改名、
  CSV 求和、作用域约束、grep 计数、批量改名）。每条的 `files` 是工作区初始内容，
  `checks` 支持 `answer_contains` / `answer_any` / `file_contains` /
  `file_contains_any` / `file_not_contains` / `file_absent` / `no_tool` /
  `command`（命令退出 0）。
- `run-eikonal.lisp`：启动一次标准树，每条任务一个 fresh workspace + 新 agent，
  走 `run-turn`；打印 `AB-EIKONAL {json}`。
- `run-dsh.py`：每条任务一个 fresh workspace，调用
  `dsh headless --json --permission-mode danger-full-access --approval-policy never`；
  解析 NDJSON 事件（final/turn_end/step_end usage/tool_call/tool_result），
  打印 `AB-DSH {json}`。
- `report.py`：合并两份结果，生成 Markdown。

## 复跑

```sh
export DEEPSEEK_API_KEY=...
mkdir -p .ab
HOME=/home/crf sbcl --non-interactive --load eval/ab/run-eikonal.lisp \
  > .ab/eikonal-results.txt 2> .ab/eikonal-err.txt
python3 eval/ab/run-dsh.py --out .ab/dsh-results.txt \
  --workspace .ab/dsh-root --dsh-home .ab/dsh-home \
  > .ab/dsh-stdout.txt 2> .ab/dsh-run.err
python3 eval/ab/report.py --eikonal .ab/eikonal-results.txt \
  --dsh .ab/dsh-results.txt --out eval/ab/report-2026-12-10.md
```

## 口径与 caveat

- **同模型**：eikonal 显式 `deepseek-flash`；DSH shipped headless 默认也是
  `deepseek-official` / `deepseek-flash`。
- **同权限**：两边都用 `danger-full-access`。本机没有可用 sandbox backend；
  eikonal 在 `workspace-write` 下 fail-closed（`SANDBOX_UNAVAILABLE`），DSH headless
  的 bash 仍会跑。第一次 eikonal workspace-write 也通过了 25/25（退化成只用
  read/write/edit），但记录了 17 次 sandbox 拒绝，因此不作为对照数字。
- **墙钟不可直接比**：DSH 每条任务起一个 Node 进程，eikonal 共用一次树。
  中位/总墙钟都包含这个成本；tokens 和步数更接近模型侧开销。
- **样本有天花板**：25/25 对两边都不难，只能说明基础工具面/回合行为对齐，
  不能说明更高难度下的能力上限。要测上限，继续往 `tasks.json` 加任务。
- DSH 侧 stderr 会打印 model listing 与 reasoning；结果只取 stdout 的 NDJSON。
