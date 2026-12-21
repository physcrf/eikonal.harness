# eikonal.harness vs DSH headless — A/B harness

> 最新结果：2026-12-15 [`report-2026-12-15.md`](report-2026-12-15.md)（62 条任务，
> eikonal 61/62，DSH 62/62）。首轮：2026-12-10
> [`report-2026-12-10.md`](report-2026-12-10.md)（25 条任务）。

## 这是什么

同一台机器、同一把 `DEEPSEEK_API_KEY`、同一条 `deepseek-official` /
`deepseek-flash` 路由，跑同一组 62 条任务，比较通过率、tokens、墙钟、步数与工具错误。

- `tasks.json`：62 条任务（base 27、spec 9、multi-file 7、tool-error 5、injection 4、
  resume 3、long-context 3、tool-use 2、edit 2）。`files` 是工作区初始内容，`checks` 支持
  `answer_contains` / `answer_any` / `file_contains` / `file_contains_any` /
  `file_not_contains` / `file_absent` / `no_tool` / `command`。
- `run-eikonal.lisp`：启动一次标准树，每条任务一个 fresh workspace + 新 agent，走
  `run-turn`，打印 `AB-EIKONAL {json}`。
- `run-dsh.py`：每条任务一个 fresh workspace，调用
  `dsh headless --json --permission-mode danger-full-access --approval-policy never`，
  解析 NDJSON 事件，打印 `AB-DSH {json}`。`report.py` 合并两份结果生成 Markdown。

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
  --dsh .ab/dsh-results.txt --out "eval/ab/report-$(date +%F).md"
```

## 口径与 caveat

- **同模型、同权限**：两边都用 `deepseek-flash` 与 `danger-full-access`。本机没有可用
  sandbox backend；eikonal 在 `workspace-write` 下 fail-closed（`SANDBOX_UNAVAILABLE`）。
- **墙钟不可直接比**：DSH 每条任务起一个 Node 进程，eikonal 共用一次树；tokens 和
  步数更接近模型侧开销。
- **样本有天花板**：最新一轮 eikonal 61/62、DSH 62/62。唯一失败是 eikonal 的
  `no-bash-multi-edit`，报告判定为 harness/预算侧，不能只读成模型能力差别。这组任务
  仍以小型 fixture 为主，只能说明基础工具面/回合行为对齐，不能说明更高难度下的能力
  上限；要测上限，继续往 `tasks.json` 加任务。
- DSH 侧 stderr 会打印 model listing 与 reasoning；结果只取 stdout 的 NDJSON。
