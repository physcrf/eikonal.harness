#!/usr/bin/env python3
"""Merge the two A/B result files into one Markdown table and summary."""

from __future__ import annotations

import argparse
import datetime
import json
import math
import statistics
from pathlib import Path

PREFIXES = {"eikonal": "AB-EIKONAL ", "dsh": "AB-DSH "}

FAILURE_ORDER = (
    "timeout",
    "budget",
    "max-tokens",
    "aborted",
    "blocked",
    "error",
    "not-completed",
    "checks",
    "unclassified",
)


def load(path: Path, prefix: str) -> list[dict]:
    rows = []
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith(prefix):
            rows.append(json.loads(line[len(prefix):]))
    return rows


def load_meta(path: Path) -> dict:
    for line in path.read_text(encoding="utf-8").splitlines():
        if line.startswith("AB-META "):
            return json.loads(line[len("AB-META "):])
    return {}


def normalize_rows(rows: list[dict]) -> list[dict]:
    """Give legacy single-run rows the new run/failure shape."""
    normalized = []
    for row in rows:
        item = dict(row)
        item.setdefault("run", 1)
        item.setdefault("category", "base")
        if "failure" not in item:
            item["failure"] = "" if item.get("pass") else "unclassified"
        normalized.append(item)
    return normalized


def group_rows(rows: list[dict]):
    order: list[str] = []
    groups: dict[str, list[dict]] = {}
    for row in rows:
        tid = row["id"]
        if tid not in groups:
            groups[tid] = []
            order.append(tid)
        groups[tid].append(row)
    for group in groups.values():
        group.sort(key=lambda row: row.get("run", 1))
    return order, groups


def observed_repeats(rows: list[dict], meta: dict) -> int:
    value = meta.get("repeats")
    if isinstance(value, int) and value > 0:
        return value
    _, groups = group_rows(rows)
    return max((len(group) for group in groups.values()), default=1)


def pass_at_k(n: int, c: int, k: int) -> float:
    """Unbiased pass@k estimate from n runs with c passes."""
    if n <= 0:
        return 0.0
    k = max(1, min(k, n))
    if n - c < k:
        return 1.0
    return 1.0 - math.comb(n - c, k) / math.comb(n, k)


def mean(values: list[float]) -> float:
    return statistics.fmean(values) if values else 0.0


def summary(rows: list[dict], k: int) -> dict:
    runs = len(rows)
    passed = sum(1 for row in rows if row.get("pass"))
    failed = runs - passed
    false_fixed = sum(1 for row in rows if row.get("false-fixed"))
    _, groups = group_rows(rows)
    pass_k = mean([
        pass_at_k(
            len(group),
            sum(1 for row in group if row.get("pass")),
            k,
        )
        for group in groups.values()
    ])
    run_rows: dict[int, list[dict]] = {}
    for row in rows:
        run_rows.setdefault(row.get("run", 1), []).append(row)
    run_pass_counts = [
        (
            run,
            sum(1 for row in run_rows[run] if row.get("pass")),
            len(run_rows[run]),
        )
        for run in sorted(run_rows)
    ]
    run_rates = [
        (passed_run / total if total else 0.0)
        for _, passed_run, total in run_pass_counts
    ]
    variance = statistics.pvariance(run_rates) if len(run_rates) > 1 else 0.0
    return {
        "runs": runs,
        "tasks": len(groups),
        "passed": passed,
        "failed": failed,
        "pass-rate": passed / runs if runs else 0.0,
        "pass-at-k": pass_k,
        "pass-at-k-value": k,
        "run-pass-counts": run_pass_counts,
        "run-rate-variance": variance,
        "run-rate-stddev": math.sqrt(variance),
        "false-fixed": false_fixed,
        "false-fixed-rate": false_fixed / failed if failed else 0.0,
        "tokens": sum(row.get("tokens", 0) for row in rows),
        "uncached": sum(row.get("uncached-tokens", 0) for row in rows),
        "output": sum(row.get("output-tokens", 0) for row in rows),
        "cache-read": sum(row.get("cache-read-tokens", 0) for row in rows),
        "cache-write": sum(row.get("cache-write-tokens", 0) for row in rows),
        "total-tokens": sum(
            row.get("total-tokens", row.get("tokens", 0)) for row in rows
        ),
        "wall": sum(row.get("wall-ms", 0) for row in rows),
        "median-wall": statistics.median(
            row.get("wall-ms", 0) for row in rows
        ) if rows else 0,
        "median-tokens": statistics.median(
            row.get("tokens", 0) for row in rows
        ) if rows else 0,
        "steps": sum(row.get("steps", 0) for row in rows),
        "tool-errors": sum(row.get("tool-errors", 0) for row in rows),
        "mean-tokens": mean([row.get("tokens", 0) for row in rows]),
        "mean-uncached": mean([row.get("uncached-tokens", 0) for row in rows]),
        "mean-output": mean([row.get("output-tokens", 0) for row in rows]),
        "mean-cache-read": mean([row.get("cache-read-tokens", 0) for row in rows]),
        "mean-steps": mean([row.get("steps", 0) for row in rows]),
        "mean-wall": mean([row.get("wall-ms", 0) for row in rows]),
    }


def pass_label(rows: list[dict]) -> str:
    if not rows:
        return "MISSING"
    total = len(rows)
    passed = sum(1 for row in rows if row.get("pass"))
    if total == 1:
        return "PASS" if passed else "FAIL"
    return f"{passed}/{total}"


def task_means(rows: list[dict]):
    if not rows:
        return None
    return (
        mean([row.get("steps", 0) for row in rows]),
        mean([row.get("tokens", 0) for row in rows]),
        mean([row.get("wall-ms", 0) for row in rows]),
    )


def fmt_mean(value: float) -> str:
    if abs(value - round(value)) < 1e-9:
        return str(int(round(value)))
    return f"{value:.1f}"


def fmt_means(rows: list[dict]) -> str:
    means = task_means(rows)
    if means is None:
        return "-/-/-"
    return "/".join(fmt_mean(value) for value in means)


def failure_counts(rows: list[dict]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for row in rows:
        if row.get("pass"):
            continue
        label = row.get("failure") or "unclassified"
        counts[label] = counts.get(label, 0) + 1
    return counts


def tool_usage(rows: list[dict]) -> dict[str, int]:
    counts: dict[str, int] = {}
    for row in rows:
        for tool in row.get("tools") or []:
            counts[tool] = counts.get(tool, 0) + 1
    return counts


def run_counts_text(value: dict) -> str:
    return ", ".join(
        f"{run}: {passed}/{total}"
        for run, passed, total in value["run-pass-counts"]
    ) or "-"


def failed_task_ids(order: list[str], groups: dict[str, list[dict]]) -> list[str]:
    return [
        tid for tid in order
        if any(not row.get("pass") for row in groups.get(tid, []))
    ]


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--eikonal", required=True)
    parser.add_argument("--dsh", required=True)
    parser.add_argument("--out", required=True)
    parser.add_argument(
        "--k",
        type=int,
        default=None,
        help="pass@k value (default: the larger observed repeat count)",
    )
    options = parser.parse_args()
    if options.k is not None and options.k < 1:
        parser.error("--k must be a positive integer")

    eikonal_path = Path(options.eikonal)
    dsh_path = Path(options.dsh)
    eikonal = normalize_rows(load(eikonal_path, PREFIXES["eikonal"]))
    dsh = normalize_rows(load(dsh_path, PREFIXES["dsh"]))
    eik_meta = load_meta(eikonal_path)
    dsh_meta = load_meta(dsh_path)
    e_repeats = observed_repeats(eikonal, eik_meta)
    d_repeats = observed_repeats(dsh, dsh_meta)
    k = options.k if options.k is not None else max(1, e_repeats, d_repeats)
    e_order, e_groups = group_rows(eikonal)
    d_order, d_groups = group_rows(dsh)
    ids = e_order + [tid for tid in d_order if tid not in e_groups]
    e = summary(eikonal, k)
    d = summary(dsh, k)

    lines = [
        f"# eikonal.harness vs DSH headless — {datetime.date.today().isoformat()}",
        "",
        "Same machine, same `DEEPSEEK_API_KEY`, both sides on the shipped",
        "`deepseek-official` / `deepseek-flash` route, same {} fixtures and checks.".format(
            e["tasks"]
        ),
        "Eikonal runs one standard tree and a fresh agent per task/run; DSH runs one",
        "`dsh headless --json` process per task/run.  DSH's wall time therefore includes",
        "a process boot per run, and eikonal's does not — compare tokens and per-run",
        "results, not just the wall sum.",
        "",
        "权限：双方以 `danger-full-access` 运行。sandbox 可用性另列：本机没有可用",
        "sandbox backend，eikonal 在 `workspace-write` 下 fail-closed",
        "(`SANDBOX_UNAVAILABLE`) 而 DSH headless 的 bash 仍运行；本轮没有在可用",
        "sandbox 下重跑。",
        "",
        (
            "预算：eikonal max-steps={} / max-tokens={} / max-wall-ms={}；"
            "DSH max-steps={} / max-tokens={} / max-wall-ms={}。"
            "step/token 都不设 runner 上限（产品默认适用）；墙钟是每 prompt 的"
            "安全上限，双方按同一毫秒数对齐。"
        ).format(
            eik_meta.get("max-steps", "unknown"),
            eik_meta.get("max-tokens", "unknown"),
            eik_meta.get("max-wall-ms", "unknown"),
            dsh_meta.get("max-steps", "unknown"),
            dsh_meta.get("max-tokens", "unknown"),
            dsh_meta.get("max-wall-ms", "unknown"),
        ),
        (
            "重复：每任务 eikonal={} 次、DSH={} 次；pass@k 的 k={}。".format(
                e_repeats, d_repeats, k
            )
        ),
        "",
        "运行版本：harness `{}`；DSH `{}`；模型 `{}`；temperature={}；seed={}。".format(
            eik_meta.get("harness-commit", "unknown"),
            dsh_meta.get("dsh-version", eik_meta.get("dsh-version", "unknown")),
            eik_meta.get("model", "deepseek-flash"),
            eik_meta.get("temperature", "?"),
            eik_meta.get("seed", "?"),
        ),
    ]
    config_bits = []
    if eik_meta.get("tool-deny"):
        config_bits.append(
            "eikonal 禁用工具：" + "、".join(eik_meta["tool-deny"])
        )
    if dsh_meta.get("dsh-patch"):
        config_bits.append("DSH 用户层补丁：`{}`".format(dsh_meta["dsh-patch"]))
    if config_bits:
        lines.append("A/B 配置：" + "；".join(config_bits))
    if max(e_repeats, d_repeats) <= 1:
        lines.append(
            "本次是单次运行；要做 pass@k 与方差，用 `AB_REPEATS=3`（或两边的 "
            "`--repeats 3`）重跑。"
        )
    else:
        lines.append(
            "本次做了重复运行；pass@1 是所有 run 的平均通过率，pass@{} 用无偏估计 "
            "`1 - C(n-c,k)/C(n,k)` 按任务平均（k 超过该任务 run 数时取 n）。".format(k)
        )
        if e_repeats != d_repeats:
            lines.append(
                "注意：两边重复次数不同（eikonal={} / DSH={}），pass@k 只能各自解读。".format(
                    e_repeats, d_repeats
                )
            )
    repeated = max(e_repeats, d_repeats) > 1
    lines += [
        "图片任务（`image-color` / `image-compare`）与文本任务同表。",
        "",
        "| 指标 | eikonal.harness | DSH headless |",
        "| :--- | ---: | ---: |",
        f"| 任务数 / 运行次数 | {e['tasks']} / {e['runs']} | {d['tasks']} / {d['runs']} |",
        f"| 通过（按 run） | **{e['passed']}/{e['runs']}** | **{d['passed']}/{d['runs']}** |",
        f"| pass@1 | {e['pass-rate']:.1%} | {d['pass-rate']:.1%} |",
    ]
    if repeated:
        lines += [
            f"| pass@{k} | {e['pass-at-k']:.1%} | {d['pass-at-k']:.1%} |",
            f"| 每轮通过数（run: passed/total） | {run_counts_text(e)} | {run_counts_text(d)} |",
            f"| 每轮通过率方差（总体） | {e['run-rate-variance']:.6f} | {d['run-rate-variance']:.6f} |",
        ]
    lines += [
        f"| 误报已修（false-fixed / 失败 run） | {e['false-fixed']} / {e['failed']} ({e['false-fixed-rate']:.1%}) | {d['false-fixed']} / {d['failed']} ({d['false-fixed-rate']:.1%}) |",
        f"| uncached input tokens（所有 run） | {e['uncached']:,} | {d['uncached']:,} |",
        f"| output tokens（所有 run） | {e['output']:,} | {d['output']:,} |",
        f"| cache read tokens（所有 run） | {e['cache-read']:,} | {d['cache-read']:,} |",
        f"| cache write tokens（所有 run） | {e['cache-write']:,} | {d['cache-write']:,} |",
        f"| 总 tokens（所有 run） | {e['total-tokens']:,} | {d['total-tokens']:,} |",
        f"| 计费口径 tokens（in+out，所有 run） | {e['tokens']:,} | {d['tokens']:,} |",
        f"| 每次运行平均计费 tokens | {fmt_mean(e['mean-tokens'])} | {fmt_mean(d['mean-tokens'])} |",
        f"| 中位 tokens/任务运行 | {e['median-tokens']:g} | {d['median-tokens']:g} |",
        f"| 总墙钟（所有 run） | {e['wall'] / 1000:.1f}s | {d['wall'] / 1000:.1f}s |",
        f"| 中位墙钟/任务运行 | {e['median-wall'] / 1000:.2f}s | {d['median-wall'] / 1000:.2f}s |",
        f"| 总步数（所有 run） | {e['steps']} | {d['steps']} |",
        f"| 每次运行平均步数 | {fmt_mean(e['mean-steps'])} | {fmt_mean(d['mean-steps'])} |",
        f"| 工具错误（所有 run） | {e['tool-errors']} | {d['tool-errors']} |",
        "",
        "| 任务 | eikonal | DSH | eikonal 平均 steps/tokens/ms | DSH 平均 steps/tokens/ms |",
        "| :--- | :---: | :---: | ---: | ---: |",
    ]
    for tid in ids:
        left = e_groups.get(tid, [])
        right = d_groups.get(tid, [])
        lines.append(
            "| {id} | {lp} | {rp} | {lm} | {rm} |".format(
                id=tid,
                lp=pass_label(left),
                rp=pass_label(right),
                lm=fmt_means(left),
                rm=fmt_means(right),
            )
        )

    categories = sorted(
        {row.get("category", "base") for row in eikonal}
        | {row.get("category", "base") for row in dsh}
    )
    lines += [
        "",
        "## 按类别",
        "",
        "| 类别 | eikonal（通过/run） | DSH（通过/run） | eikonal 平均 uncached/output/cache-read（每次运行） | DSH 平均 uncached/output/cache-read（每次运行） |",
        "| :--- | ---: | ---: | ---: | ---: |",
    ]
    for category in categories:
        left_rows = [
            row for row in eikonal if row.get("category", "base") == category
        ]
        right_rows = [
            row for row in dsh if row.get("category", "base") == category
        ]
        left = summary(left_rows, k)
        right = summary(right_rows, k)
        lines.append(
            "| {category} | {lp}/{lr} | {rp}/{rr} | {lu}/{lo}/{lc} | {ru}/{ro}/{rc} |".format(
                category=category,
                lp=left["passed"], lr=left["runs"],
                rp=right["passed"], rr=right["runs"],
                lu=fmt_mean(left["mean-uncached"]),
                lo=fmt_mean(left["mean-output"]),
                lc=fmt_mean(left["mean-cache-read"]),
                ru=fmt_mean(right["mean-uncached"]),
                ro=fmt_mean(right["mean-output"]),
                rc=fmt_mean(right["mean-cache-read"]),
            )
        )

    left_tools = tool_usage(eikonal)
    right_tools = tool_usage(dsh)
    tool_names = sorted(
        set(left_tools) | set(right_tools),
        key=lambda name: (-(left_tools.get(name, 0) + right_tools.get(name, 0)), name),
    )
    lines += ["", "## 工具使用", ""]
    if not tool_names:
        lines.append("结果没有记录工具名。")
    else:
        lines += [
            "| 工具 | eikonal（次数） | DSH（次数） |",
            "| :--- | ---: | ---: |",
        ]
        for name in tool_names:
            lines.append(
                f"| `{name}` | {left_tools.get(name, 0)} | {right_tools.get(name, 0)} |"
            )
        lines += [
            "| **合计** | {} | {} |".format(
                sum(left_tools.values()), sum(right_tools.values())
            ),
            "",
        ]
        one_sided = [
            name for name in tool_names
            if (left_tools.get(name, 0) > 0) != (right_tools.get(name, 0) > 0)
        ]
        if one_sided:
            lines.append(
                "一侧调用、另一侧没有的工具：{}。两侧挂载的工具面并不完全相同；"
                "这部分差异是工具配置与选择，不等同于模型效率差异。".format(
                    "、".join("`{}`".format(name) for name in one_sided)
                )
            )
        else:
            lines.append(
                "本次两侧实际使用的工具集合一致；挂载的完整工具集仍可能不同，"
                "见上方的 A/B 配置与工具面说明。"
            )

    delta_rows = []
    for tid in ids:
        left_rows = e_groups.get(tid, [])
        right_rows = d_groups.get(tid, [])
        if not left_rows or not right_rows:
            continue
        left_means = task_means(left_rows)
        right_means = task_means(right_rows)
        delta_rows.append(
            (
                tid,
                left_means[0] - right_means[0],
                left_means[1] - right_means[1],
                left_means[0],
                right_means[0],
                left_means[1],
                right_means[1],
            )
        )
    lines += [
        "",
        "## 差异较大的任务",
        "",
        "按计费 tokens 差值（eikonal − DSH）的绝对值排序；正数表示 eikonal 更贵。",
        "",
        "| 任务 | 步骤差 | 计费 tokens 差 | eikonal/DSH 步骤 | eikonal/DSH tokens |",
        "| :--- | ---: | ---: | ---: | ---: |",
    ]
    for tid, step_delta, token_delta, lsteps, rsteps, ltokens, rtokens in sorted(
        delta_rows, key=lambda row: -abs(row[2])
    )[:12]:
        lines.append(
            "| {} | {:+.1f} | {:+.0f} | {}/{} | {}/{} |".format(
                tid,
                step_delta,
                token_delta,
                fmt_mean(lsteps),
                fmt_mean(rsteps),
                fmt_mean(ltokens),
                fmt_mean(rtokens),
            )
        )

    left_failures = failure_counts(eikonal)
    right_failures = failure_counts(dsh)
    labels = [
        label for label in FAILURE_ORDER
        if label in left_failures or label in right_failures
    ]
    labels += sorted(
        (set(left_failures) | set(right_failures)) - set(FAILURE_ORDER)
    )
    lines += ["", "## 失败分类", ""]
    if not labels:
        lines.append("两边都没有失败。")
    else:
        lines += [
            "| 失败分类 | eikonal | DSH |",
            "| :--- | ---: | ---: |",
        ]
        for label in labels:
            lines.append(
                f"| {label} | {left_failures.get(label, 0)} | "
                f"{right_failures.get(label, 0)} |"
            )
        lines += [
            "",
            "分类由 runner 写入：`timeout`/`budget`/`max-tokens`/`aborted`/"
            "`blocked`/`error`/`not-completed`/`checks`；旧结果没有该字段时记为 "
            "`unclassified`。",
        ]

    left_failed_ids = failed_task_ids(ids, e_groups)
    right_failed_ids = failed_task_ids(ids, d_groups)
    lines += ["", "## 读法", ""]
    if e["pass-rate"] == 1.0 and d["pass-rate"] == 1.0:
        lines += [
            "- 两边所有 run 都全过（{}/{}）：这组任务在当前模型下仍有天花板，"
            "只能说明基础工具面与回合行为对齐，不能区分更高的能力上限。".format(
                e["passed"], e["runs"]
            ),
        ]
    elif abs(e["pass-rate"] - d["pass-rate"]) < 1e-9:
        lines += [
            "- 两边平均通过率相同（{}/{} 与 {}/{}），但都未全过：难任务已触到当前"
            "模型的边界；逐条失败见上表。".format(
                e["passed"], e["runs"], d["passed"], d["runs"]
            ),
        ]
    else:
        lines += [
            "- 通过率不同：eikonal {}/{}，DSH {}/{}。".format(
                e["passed"], e["runs"], d["passed"], d["runs"]
            ),
        ]
        if left_failed_ids:
            lines += [
                "- eikonal 有失败的任务：" + "、".join(
                    "`{}` ({})".format(
                        tid, pass_label(e_groups.get(tid, []))
                    ) for tid in left_failed_ids
                ),
                "  双方预算见上；逐条看工具、步骤与回合原因，不再把失败默认归为"
                "预算/harness。",
            ]
        if right_failed_ids:
            lines += [
                "- DSH 有失败的任务：" + "、".join(
                    "`{}` ({})".format(
                        tid, pass_label(d_groups.get(tid, []))
                    ) for tid in right_failed_ids
                ),
            ]
    lines += [
        "- 每次运行的通过数、pass@1、pass@k 与方差见上表；`pass@k` 是“至少一次"
        "通过”的概率，k 越大越接近 1，不能单独拿来和 pass@1 比。",
        "- 两侧挂载的工具集可能不同（见「工具使用」）；工具面差异会计入步骤与"
        " tokens，不等同于模型效率差异。",
        "- 失败分类见上表；`checks` 表示回合完成但断言失败，其余标签来自回合结束"
        "原因或 runner 超时/异常。",
        "- eikonal 的墙钟更短（一次树构建 vs DSH 每任务一次 Node 进程启动），"
        "tokens 口径见上表；跨机器或跨版本不要直接比数字。",
        "- 原始结果：`.ab/eikonal-results.txt`、`.ab/dsh-results.txt`（未提交）。",
        "",
    ]
    Path(options.out).write_text("\n".join(lines), encoding="utf-8")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
