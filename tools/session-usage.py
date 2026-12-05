#!/usr/bin/env python3
"""session-usage.py --- token/step summary of harness session logs.

Reads one or more session JSONL files (plain or `.zstd`) and prints, per session:
steps, provider usage buckets, wall time, and per-turn totals.  The numbers come
from the `:usage` recorded on every `assistant/message` event, so a session with
no usage (scripted adapter, old log) reports N/A rather than a fake zero.

This is the measuring stick for "is eikonal getting faster/cheaper than DSH on
the same task": run the task once in each, point this at both session files, and
compare steps + output tokens + wall time.

    python3 tools/session-usage.py ~/.dsh/sessions/**/session.v4.jsonl.zstd
    python3 tools/session-usage.py --json eikonal.jsonl.zstd dsh.jsonl.zstd
    python3 tools/session-usage.py --last-turn eikonal.jsonl.zstd

Only reads; never writes.
"""

from __future__ import annotations

import argparse
import glob
import json
import os
import subprocess
import sys
from collections import OrderedDict

BUCKETS = (
    ("input-tokens", "inputTokens", "输入(未命中缓存)"),
    ("output-tokens", "outputTokens", "输出"),
    ("cache-read-tokens", "cacheReadTokens", "缓存读"),
    ("cache-write-tokens", "cacheWriteTokens", "缓存写"),
)


def read_text(path: str) -> str:
    if path.endswith(".zstd") or path.endswith(".zst"):
        proc = subprocess.run(["zstd", "-dc", path], capture_output=True, check=False)
        if proc.returncode != 0:
            raise RuntimeError(
                f"zstd failed for {path}: {proc.stderr.decode('utf-8', 'replace')[:200]}"
            )
        return proc.stdout.decode("utf-8", "replace")
    with open(path, "r", encoding="utf-8", errors="replace") as handle:
        return handle.read()


def usage_of(data: dict) -> dict | None:
    usage = data.get("usage")
    if isinstance(usage, dict):
        return usage
    return None


def bucket(usage: dict, kebab: str, camel: str) -> int:
    value = usage.get(kebab)
    if value is None:
        value = usage.get(camel)
    return int(value or 0)


def analyze(path: str) -> dict:
    events = []
    for line in read_text(path).splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            events.append(json.loads(line))
        except json.JSONDecodeError:
            continue

    session = next((e for e in events if e.get("type") == "session"), {})
    totals = {name: 0 for name, _, _ in BUCKETS}
    steps = 0
    times = []
    turns: "OrderedDict[int, dict]" = OrderedDict()
    prompt_tokens = []

    for event in events:
        kind = event.get("type")
        if kind == "assistant/message":
            usage = usage_of(event.get("data") or {})
            if not usage:
                continue
            steps += 1
            for name, camel, _ in BUCKETS:
                totals[name] += bucket(usage, name, camel)
            if event.get("time"):
                times.append(event["time"])
            turn = (event.get("data") or {}).get("turn")
            entry = turns.setdefault(turn, {"steps": 0, **{n: 0 for n, _, _ in BUCKETS}})
            entry["steps"] += 1
            for name, camel, _ in BUCKETS:
                entry[name] += bucket(usage, name, camel)
            total = usage.get("total-tokens", usage.get("totalTokens"))
            if total:
                output = bucket(usage, "output-tokens", "outputTokens")
                prompt_tokens.append(max(0, int(total) - output))

    duration = (times[-1] - times[0]) / 1000.0 if len(times) >= 2 else 0.0
    return {
        "path": path,
        "session": session.get("id"),
        "cwd": session.get("cwd"),
        "steps": steps,
        "duration_seconds": round(duration, 1),
        "tokens": totals,
        "turns": {str(k): v for k, v in turns.items()},
        "prompt_tokens_last": prompt_tokens[-1] if prompt_tokens else None,
        "prompt_tokens_max": max(prompt_tokens) if prompt_tokens else None,
    }


def fmt_int(value: int) -> str:
    return f"{value:,}"


def print_report(result: dict, last_turn: bool) -> None:
    print(f"== {result['path']}")
    print(f"   session={result['session']}  cwd={result['cwd']}")
    if not result["steps"]:
        print("   no usage recorded (scripted adapter or pre-usage log)")
        return
    print(
        f"   steps={result['steps']}  wall={result['duration_seconds']}s  "
        f"last-prompt={fmt_int(result['prompt_tokens_last'] or 0)}  "
        f"max-prompt={fmt_int(result['prompt_tokens_max'] or 0)}"
    )
    for name, _, label in BUCKETS:
        print(f"   {label:<16} {fmt_int(result['tokens'][name])}")
    total = sum(result["tokens"].values())
    print(f"   {'合计':<16} {fmt_int(total)}")
    if last_turn:
        turn = list(result["turns"].items())[-1][1]
        print(
            f"   last-turn steps={turn['steps']} "
            f"input={fmt_int(turn['input-tokens'])} "
            f"output={fmt_int(turn['output-tokens'])} "
            f"cache-read={fmt_int(turn['cache-read-tokens'])}"
        )


def expand(paths: list[str]) -> list[str]:
    found: list[str] = []
    for pattern in paths:
        matches = glob.glob(os.path.expanduser(pattern), recursive=True)
        found.extend(matches or [pattern])
    return found


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("paths", nargs="+", help="session JSONL(.zstd) files or globs")
    parser.add_argument("--json", action="store_true", help="machine-readable output")
    parser.add_argument("--last-turn", action="store_true", help="also print the last turn")
    args = parser.parse_args(argv)

    results = [analyze(path) for path in expand(args.paths)]
    if args.json:
        json.dump(results, sys.stdout, ensure_ascii=False, indent=2)
        sys.stdout.write("\n")
    else:
        for result in results:
            print_report(result, args.last_turn)
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
