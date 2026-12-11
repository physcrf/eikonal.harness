#!/usr/bin/env python3
"""Merge the two A/B result files into one Markdown table and summary."""

from __future__ import annotations

import argparse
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
    return {
        "tasks": len(rows),
        "passed": sum(1 for row in rows if row["pass"]),
        "tokens": sum(row["tokens"] for row in rows),
        "wall": sum(row["wall-ms"] for row in rows),
        "median-wall": statistics.median(row["wall-ms"] for row in rows) if rows else 0,
        "median-tokens": statistics.median(row["tokens"] for row in rows) if rows else 0,
        "steps": sum(row["steps"] for row in rows),
        "tool-errors": sum(row["tool-errors"] for row in rows),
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
        "# eikonal.harness vs DSH headless — 2026-12-10",
        "",
        "Same machine, same `DEEPSEEK_API_KEY`, both sides on the shipped",
        "`deepseek-official` / `deepseek-flash` route, same 25 fixtures and checks.",
        "Eikonal runs one standard tree and a fresh agent per task; DSH runs one",
        "`dsh headless --json` process per task.  DSH's wall time therefore includes",
        "a process boot per task, and eikonal's does not — compare tokens and per-task",
        "results, not just the wall sum.",
        "",
        "Both sides ran with `danger-full-access`: this host has no usable sandbox",
        "backend, and eikonal under `workspace-write` refuses to run unconfined",
        "(`SANDBOX_UNAVAILABLE`) while DSH headless's bash still ran.  That is a real",
        "behavioral difference, not a benchmark setting; a first eikonal pass under",
        "`workspace-write` still passed 25/25 by falling back to read/write/edit, but",
        "logged 17 sandbox refusals, so it is not the table below.",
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
        f"| 总 tokens（in+out） | {e['tokens']:,} | {d['tokens']:,} |",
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
    lines += [
        "",
        "## 读法",
        "",
        "- 成功率相同（25/25）说明这组任务在当前模型下对两边都没有难度上限；",
        "  它**不能**区分更高的能力上限，只说明基础工具面/回合行为对齐。",
        "- DSH 的 tokens 更少，eikonal 的墙钟更短（后者主要来自一次树构建 vs 每任务",
        "  一次 Node 进程启动）；跨机器或跨版本不要直接比数字。",
        "- 原始结果：`.ab/eikonal-results.txt`、`.ab/dsh-results.txt`（未提交）。",
        "",
    ]
    Path(options.out).write_text("\n".join(lines), encoding="utf-8")
    print("\n".join(lines))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
