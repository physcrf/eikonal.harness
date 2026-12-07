#!/usr/bin/env python3
"""Validate eval/tasks.sexp: 40 unique tasks, known expect heads, sane fields."""

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
TASKS = ROOT / "eval" / "tasks.sexp"
EXPECT_HEADS = {
    "tool-called", "turn-status", "file-contains", "tool-denied", "approval-count",
    "no-half-turn", "resume-count", "goal-phase", "child-result-in-parent",
    "trim-event", "history-ids-stable", "tool-result", "file-missing",
    "no-tool-effect", "checkpoint-used", "child-count", "child-status",
    "workflow-plan", "context-section", "tool-pairs-preserved",
    "image-offloaded", "system-message-preserved", "provider-error",
    "retry-count", "tool-call-count", "turn-end", "projection-replayed",
    "preset", "plan-mode", "no-tool-called",
}


def main():
    text = TASKS.read_text()
    blocks = re.split(r"\(:id\s+", text)[1:]
    failures = []
    ids = []
    for block in blocks:
        rid = block.split()[0].rstrip(")")
        ids.append(rid)
        for field in (":prompt", ":allow", ":expect"):
            if field not in block:
                failures.append(f"{rid}: missing {field}")
        for head in re.findall(r"\(:([a-z0-9-]+)", block.split(":expect", 1)[-1]):
            if head not in EXPECT_HEADS:
                failures.append(f"{rid}: unknown expect head :{head}")
    if len(ids) != 40:
        failures.append(f"expected 40 tasks, found {len(ids)}")
    if len(set(ids)) != len(ids):
        failures.append("duplicate task ids")
    if failures:
        print("TASKS-FAILED")
        for failure in failures:
            print(failure)
        return 1
    print(f"TASKS-OK: {len(ids)} unique tasks, all expect heads known")
    return 0


if __name__ == "__main__":
    sys.exit(main())
