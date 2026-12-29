# eikonal.harness vs DSH headless — A/B harness

> 最新结果：2026-12-30 [`report-2026-12-30.md`](report-2026-12-30.md)（67 条任务 ×
> 3 次运行，双方 201/201，pass@3 100%，每轮方差 0；工具面差异见报告「工具使用」）。
> 历史：2026-12-29 [`report-2026-12-29.md`](report-2026-12-29.md)（62 条单次，双方
> 62/62）；2026-12-15 [`report-2026-12-15.md`](report-2026-12-15.md)（旧预算口径，
> eikonal 61/62）；首轮 2026-12-10 [`report-2026-12-10.md`](report-2026-12-10.md)
> （25 条任务）。当前 `tasks.json` 67 条、支持重复试验；2026-12-30 报告是首次
> 67 条 × 3 次的真实模型结果。

## 这是什么

同一台机器、同一把 `DEEPSEEK_API_KEY`、同一条 `deepseek-official` /
`deepseek-flash` 路由，跑同一组 67 条任务，比较通过率、tokens、墙钟、步数与工具错误。

- `tasks.json`：67 条任务（base 27、spec 9、multi-file 8、tool-error 5、injection 4、
  resume 3、long-context 3、tool-use 2、edit 2、long-horizon 1、ambiguous 1、
  failure-recovery 1、hold-out 1）。`files` 是工作区初始内容，`checks` 支持
  `answer_contains` / `answer_any` / `answer_not_contains` / `answer_exact` /
  `file_contains` / `file_contains_any` / `file_not_contains` / `file_absent` /
  `command` / `tool_used` / `tool_not_used` / `no_tool`。
- `check-tasks.py`：校验 `tasks.json` 的字段、ID 唯一性、类别和 check 类型。
- `run-eikonal.lisp`：启动一次标准树，每条任务每个 run 一个 fresh workspace + 新
  agent，走 `run-turn`，打印 `AB-EIKONAL {json}`。不传 max-steps/max-tokens；每个
  prompt 只传 300000ms 墙钟安全上限。`AB_REPEATS=N` 控制每任务重复次数。
- `run-dsh.py`：每条任务每个 run 一个 fresh workspace，调用
  `dsh headless --json --permission-mode danger-full-access --approval-policy never`，
  解析 NDJSON 事件，打印 `AB-DSH {json}`。不传 step/token 上限；子进程 300s
  timeout 与 eikonal 的墙钟安全上限对齐。`--repeats`（默认 `AB_REPEATS`）控制
  重复次数。`report.py` 合并两份结果生成 Markdown。

## 复跑

```sh
export DEEPSEEK_API_KEY=...
export AB_REPEATS=3
mkdir -p .ab
python3 eval/ab/check-tasks.py
env -u DSH_PROFILE -u DSH_PROFILE_DIR \
HOME=/home/crf sbcl --non-interactive --load eval/ab/run-eikonal.lisp \
  > .ab/eikonal-results.txt 2> .ab/eikonal-err.txt
env -u DSH_PROFILE -u DSH_PROFILE_DIR \
  python3 eval/ab/run-dsh.py --out .ab/dsh-results.txt \
  --workspace .ab/dsh-root --dsh-home .ab/dsh-home \
  > .ab/dsh-stdout.txt 2> .ab/dsh-run.err
python3 eval/ab/report.py --eikonal .ab/eikonal-results.txt \
  --dsh .ab/dsh-results.txt --k 3 --out "eval/ab/report-$(date +%F).md"
```

DSH 的 `DSH_HOME` 必须放在可写工作区（例如 `.ab/dsh-home`），否则 headless
profile 的初始化目录可能不可写；`DSH_PROFILE`/`DSH_PROFILE_DIR` 是 web profile 的
启动环境，跑 headless 前要清掉。

### 工具面匹配实验

默认 A/B 是 eikonal standard 树 vs DSH headless 的 shipped 配置，两侧工具面不同：
eikonal 挂 `present`，DSH headless 不挂 `present` 但 `tool-fs` 默认注册 `apply_patch`。
要把这两个可见差异对齐：

- eikonal：`AB_TOOL_DENY=present`。runner 在新建 agent 的 scope 上调用
  `tool-runtime-restrict`，只影响本次 A/B 的 agent，不改标准树或其它调用方。
- DSH：`--dsh-patch eval/ab/patches/dsh-no-apply-patch.yml`。runner 把该 YAML 安装为
  `$DSH_HOME/cordis.patch.yml`（DSH 用户层，覆盖 `tool-fs.applyPatch=false`）。

```sh
AB_TOOL_DENY=present AB_REPEATS=3 \
  env -u DSH_PROFILE -u DSH_PROFILE_DIR HOME=/home/crf \
  sbcl --non-interactive --load eval/ab/run-eikonal.lisp \
  > .ab/eikonal-results-matched.txt 2> .ab/eikonal-err-matched.txt
env -u DSH_PROFILE -u DSH_PROFILE_DIR \
  python3 eval/ab/run-dsh.py --dsh-patch eval/ab/patches/dsh-no-apply-patch.yml \
  --repeats 3 --out .ab/dsh-results-matched.txt \
  --workspace .ab/matched/dsh-root --dsh-home .ab/matched/dsh-home \
  > .ab/dsh-stdout-matched.txt 2> .ab/dsh-run-matched.err
python3 eval/ab/report.py --eikonal .ab/eikonal-results-matched.txt \
  --dsh .ab/dsh-results-matched.txt --k 3 \
  --out eval/ab/report-matched.md
```

两边的 meta 会记录 `tool-deny` 与 `dsh-patch`，报告头部会打印 `A/B 配置` 行。该配置
只用于对照实验，不改变标准树或 DSH 安装。

## 口径与 caveat

- **同模型、同权限、同预算**：两边都用 `deepseek-flash`、`danger-full-access`；
  step/token 都不设 runner 上限，墙钟都是每 prompt 300s 安全上限。本机没有可用
  sandbox backend；eikonal 在 `workspace-write` 下 fail-closed（`SANDBOX_UNAVAILABLE`），
  这一项单独记录，不能算作可用 sandbox 的结果。
- **墙钟不可直接比**：DSH 每条任务起一个 Node 进程，eikonal 共用一次树；tokens 和
  步数更接近模型侧开销。
- **重复、pass@k 与方差**：每个任务每个 run 都重置 workspace、起新 agent / 新
  DSH 进程。结果行带 `run`（1 起）与 `failure`。`report.py` 输出 pass@1、pass@k
  （无偏估计 `1 - C(n-c,k)/C(n,k)`，按任务平均，k 超过该任务 run 数时取 n）、
  每轮通过数、每轮通过率方差与失败分类；`--k` 默认取两边较大的重复次数。两边应使用
  相同 `AB_REPEATS`。
- **失败分类**：`timeout` / `budget` / `max-tokens` / `aborted` / `blocked` /
  `error` / `not-completed` / `checks`；`checks` 表示回合完成但断言失败。旧结果没有
  该字段时报告记为 `unclassified`。超时纳入同一口径；当前没有单独的 300s 超时任务，
  因为它会让每次 `AB_REPEATS=3` 的运行多耗约 15 分钟。
- **新任务集（67 条）**：新增 `long-horizon-pipeline`（多步建两个文件并运行）、
  `multi-file-api-rename`、`ambiguous-cli-greeting`、
  `failure-recovery-missing-config`、`hold-out-jsonl-report`。5 条新任务的初始状态
  与参考解已用 `run-dsh.py` 的 check 函数结构验证（初始失败、参考解通过）；2026-12-30
  的 67 条 × 3 次真实重跑里双方全部通过。注入任务沿用现有 4 条并纳入同一报告/失败
  分类；sandbox 可用性仍按上条 caveat 单列。
- **工具面不对称**：eikonal 的 standard 树挂载 20 个工具（含 `present`）；DSH headless
  的 base 树没有 `present`，却有 `apply_patch`。2026-12-30 结果中 eikonal 调
  `present` 47 次、DSH 0 次；DSH 调 `apply_patch` 15 次、eikonal 0 次。`report.py`
  的「工具使用」与「差异较大的任务」两节把这点显式列出；步骤/token 差值里有一部分
  来自工具面，不应直接当作模型效率差异。2026-12-30 的匹配实验（eikonal 关
  `present`、DSH 关 `apply_patch`）见
  [`report-2026-12-30-tool-matched.md`](report-2026-12-30-tool-matched.md)：双方
  201/201；eikonal 746 步 / 260,218 tokens，DSH 782 步 / 290,505 tokens；匹配后
  两侧实际使用的工具集合一致。分析见
  [`efficiency-2026-12-30.md`](efficiency-2026-12-30.md)。
- **预算对齐后的结果**：2026-12-29 重跑双方都 62/62；`no-bash-multi-edit` 双方
  都通过（eikonal 18 步、DSH 31 步）。旧 2026-12-15 报告里 eikonal 写死
  `:max-steps 12` 造成的失败是预算差，不再作为模型能力/工具质量结论。这组任务仍以
  小型 fixture 为主，只能说明基础工具面/回合行为对齐，不能说明更高难度下的能力
  上限；要测上限，继续往 `tasks.json` 加任务。
- DSH 侧 stderr 会打印 model listing 与 reasoning；结果只取 stdout 的 NDJSON。
