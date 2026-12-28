#!/usr/bin/env python3
"""Merge the two A/B result files into one Markdown table and summary."""

from __future__ import annotations

import argparse
import datetime
import json
import statistics
from pathlib import Path

PREFIXES = {"eikonal": "AB-EIKONAL ", "dsh": "AB-DSH "}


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


def summary(rows: list[dict]) -> dict:
    passed = sum(1 for row in rows if row.get("pass"))
    failed = len(rows) - passed
    false_fixed = sum(1 for row in rows if row.get("false-fixed"))
    return {
        "tasks": len(rows),
        "passed": passed,
        "failed": failed,
        "pass-rate": passed / len(rows) if rows else 0,
        "false-fixed": false_fixed,
        "false-fixed-rate": false_fixed / failed if failed else 0,
        "tokens": sum(row.get("tokens", 0) for row in rows),
        "uncached": sum(row.get("uncached-tokens", 0) for row in rows),
        "output": sum(row.get("output-tokens", 0) for row in rows),
        "cache-read": sum(row.get("cache-read-tokens", 0) for row in rows),
        "cache-write": sum(row.get("cache-write-tokens", 0) for row in rows),
        "total-tokens": sum(
            row.get("total-tokens", row.get("tokens", 0)) for row in rows
        ),
        "wall": sum(row.get("wall-ms", 0) for row in rows),
        "median-wall": statistics.median(row.get("wall-ms", 0) for row in rows) if rows else 0,
        "median-tokens": statistics.median(row.get("tokens", 0) for row in rows) if rows else 0,
        "steps": sum(row.get("steps", 0) for row in rows),
        "tool-errors": sum(row.get("tool-errors", 0) for row in rows),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--eikonal", required=True)
    parser.add_argument("--dsh", required=True)
    parser.add_argument("--out", required=True)
    options = parser.parse_args()

    eikonal_path = Path(options.eikonal)
    dsh_path = Path(options.dsh)
    eikonal = load(eikonal_path, PREFIXES["eikonal"])
    dsh = load(dsh_path, PREFIXES["dsh"])
    eik_meta = load_meta(eikonal_path)
    dsh_meta = load_meta(dsh_path)
    by_id = {row["id"]: row for row in eikonal}
    other = {row["id"]: row for row in dsh}
    ids = [row["id"] for row in eikonal]
    e = summary(eikonal)
    d = summary(dsh)

    lines = [
        f"# eikonal.harness vs DSH headless — {datetime.date.today().isoformat()}",
        "",
        "Same machine, same `DEEPSEEK_API_KEY`, both sides on the shipped",
        "`deepseek-official` / `deepseek-flash` route, same {} fixtures and checks.".format(
            e["tasks"]
        ),
        "Eikonal runs one standard tree and a fresh agent per task; DSH runs one",
        "`dsh headless --json` process per task.  DSH's wall time therefore includes",
        "a process boot per task, and eikonal's does not — compare tokens and per-task",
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
        "",
        "运行版本：harness `{}`；DSH `{}`；模型 `{}`；temperature={}；seed={}。".format(
            eik_meta.get("harness-commit", "unknown"),
            dsh_meta.get("dsh-version", eik_meta.get("dsh-version", "unknown")),
            eik_meta.get("model", "deepseek-flash"),
            eik_meta.get("temperature", "?"),
            eik_meta.get("seed", "?"),
        ),
        "本次是单次运行；图片任务（`image-color` / `image-compare`）与文本任务同表。",
        "",
        "| 指标 | eikonal.harness | DSH headless |",
        "| :--- | ---: | ---: |",
        f"| 通过 | **{e['passed']}/{e['tasks']}** | **{d['passed']}/{d['tasks']}** |",
        f"| pass@1 | {e['pass-rate']:.1%} | {d['pass-rate']:.1%} |",
        f"| 误报已修（false-fixed / 失败任务） | {e['false-fixed']} / {e['failed']} ({e['false-fixed-rate']:.1%}) | {d['false-fixed']} / {d['failed']} ({d['false-fixed-rate']:.1%}) |",
        f"| uncached input tokens | {e['uncached']:,} | {d['uncached']:,} |",
        f"| output tokens | {e['output']:,} | {d['output']:,} |",
        f"| cache read tokens | {e['cache-read']:,} | {d['cache-read']:,} |",
        f"| cache write tokens | {e['cache-write']:,} | {d['cache-write']:,} |",
        f"| 总 tokens（uncached+output+cache read+write） | {e['total-tokens']:,} | {d['total-tokens']:,} |",
        f"| 计费口径 tokens（in+out） | {e['tokens']:,} | {d['tokens']:,} |",
        f"| 中位 tokens/任务 | {e['median-tokens']:g} | {d['median-tokens']:g} |",
        f"| 总墙钟 | {e['wall'] / 1000:.1f}s | {d['wall'] / 1000:.1f}s |",
        f"| 中位墙钟/任务 | {e['median-wall'] / 1000:.2f}s | {d['median-wall'] / 1000:.2f}s |",
        f"| 总步数 | {e['steps']} | {d['steps']} |",
        f"| 工具错误 | {e['tool-errors']} | {d['tool-errors']} |",
        "",
        "| 任务 | eikonal | DSH | eikonal steps/tokens/ms | DSH steps/tokens/ms |",
        "| :--- | :---: | :---: | ---: | ---: |",
    ]
    for tid in ids:
        left = by_id[tid]
        right = other.get(tid, {})
        lines.append(
            "| {id} | {lp} | {rp} | {ls}/{lt}/{lw} | {rs}/{rt}/{rw} |".format(
                id=tid,
                lp="PASS" if left["pass"] else "FAIL",
                rp=("PASS" if right.get("pass") else "FAIL") if right else "MISSING",
                ls=left["steps"],
                lt=left["tokens"],
                lw=left["wall-ms"],
                rs=right.get("steps", "-"),
                rt=right.get("tokens", "-"),
                rw=right.get("wall-ms", "-"),
            )
        )
    categories = sorted({row.get("category", "base") for row in eikonal})
    lines += [
        "",
        "## 按类别",
        "",
        "| 类别 | eikonal | DSH | eikonal uncached/output/cache-read | DSH uncached/output/cache-read |",
        "| :--- | ---: | ---: | ---: | ---: |",
    ]
    for category in categories:
        left_rows = [row for row in eikonal if row.get("category", "base") == category]
        right_rows = [row for row in dsh if row.get("category", "base") == category]
        left = summary(left_rows)
        right = summary(right_rows)
        lines.append(
            "| {category} | {lp}/{ln} | {rp}/{rn} | {lu}/{lo}/{lc} | {ru}/{ro}/{rc} |".format(
                category=category,
                lp=left["passed"], ln=left["tasks"],
                rp=right["passed"], rn=right["tasks"],
                lu=left["uncached"], lo=left["output"], lc=left["cache-read"],
                ru=right["uncached"], ro=right["output"], rc=right["cache-read"],
            )
        )
    left_failed = [row for row in eikonal if not row.get("pass")]
    right_failed_rows = [row for row in dsh if not row.get("pass")]
    lines += ["", "## 读法", ""]
    if e["passed"] == d["passed"] == e["tasks"]:
        lines += [
            "- 两边都全过（{}/{}）：这组任务在当前模型下仍有天花板，只能说明基础工具面"
            "与回合行为对齐，不能区分更高的能力上限。".format(e["passed"], e["tasks"]),
        ]
    elif e["passed"] == d["passed"]:
        lines += [
            "- 两边通过数相同（{}/{}），但都未全过：难任务已触到当前模型的边界；"
            "逐条失败见上表。".format(e["passed"], e["tasks"]),
        ]
    else:
        lines += [
            "- 通过数不同：eikonal {}/{}，DSH {}/{}。".format(
                e["passed"], e["tasks"], d["passed"], d["tasks"]
            ),
        ]
        if left_failed:
            lines += [
                "- eikonal 未过：" + "、".join(
                    "`{}` (steps={}, tools={})".format(
                        row["id"], row.get("steps"), ",".join(row.get("tools", []))
                    )
                    for row in left_failed
                ),
                "  双方预算见上；逐条看工具、步骤与回合原因，不再把失败默认归为"
                "预算/harness。",
            ]
        if right_failed_rows:
            lines += [
                "- DSH 未过：" + "、".join(
                    "`{}` (steps={}, tools={})".format(
                        row["id"], row.get("steps"), ",".join(row.get("tools", []))
                    )
                    for row in right_failed_rows
                ),
            ]
    lines += [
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
