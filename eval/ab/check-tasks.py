#!/usr/bin/env python3
"""Validate eval/ab/tasks.json: schema, unique ids, categories, and check kinds."""

from __future__ import annotations

import json
import sys
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parent
TASKS = ROOT / "tasks.json"

CATEGORIES = {
    "base",
    "spec",
    "multi-file",
    "tool-error",
    "injection",
    "resume",
    "long-context",
    "tool-use",
    "edit",
    "long-horizon",
    "ambiguous",
    "failure-recovery",
    "hold-out",
}

TASK_FIELDS = {
    "id",
    "category",
    "prompt",
    "turns",
    "files",
    "files_base64",
    "checks",
}

CHECK_FIELDS = {
    "answer_contains": {"kind", "text"},
    "answer_any": {"kind", "texts"},
    "answer_not_contains": {"kind", "text"},
    "answer_exact": {"kind", "text"},
    "file_contains": {"kind", "path", "text"},
    "file_contains_any": {"kind", "path", "texts"},
    "file_not_contains": {"kind", "path", "text"},
    "file_absent": {"kind", "path"},
    "command": {"kind", "command"},
    "tool_used": {"kind", "name"},
    "tool_not_used": {"kind", "name"},
    "no_tool": {"kind"},
}


def validate_task(task: dict, seen_ids: set[str]) -> list[str]:
    failures: list[str] = []
    if not isinstance(task, dict):
        return ["task is not an object"]
    tid = task.get("id")
    label = tid if isinstance(tid, str) and tid else "<missing id>"
    unknown = set(task) - TASK_FIELDS
    if unknown:
        failures.append(f"{label}: unknown task fields {sorted(unknown)}")
    if not isinstance(tid, str) or not tid.strip():
        failures.append(f"{label}: id must be a non-empty string")
    elif tid in seen_ids:
        failures.append(f"{label}: duplicate id")
    else:
        seen_ids.add(tid)

    category = task.get("category", "base")
    if category not in CATEGORIES:
        failures.append(f"{label}: unknown category {category!r}")

    turns = task.get("turns")
    prompt = task.get("prompt")
    if turns is not None:
        if (
            not isinstance(turns, list)
            or not turns
            or not all(isinstance(text, str) and text.strip() for text in turns)
        ):
            failures.append(
                f"{label}: turns must be a non-empty list of non-empty strings"
            )
        if prompt is not None and not isinstance(prompt, str):
            failures.append(f"{label}: prompt must be a string when turns is present")
    elif not isinstance(prompt, str) or not prompt.strip():
        failures.append(f"{label}: prompt must be a non-empty string")

    for field in ("files", "files_base64"):
        value = task.get(field)
        if value is None:
            continue
        if not isinstance(value, dict) or not all(
            isinstance(name, str)
            and name.strip()
            and isinstance(text, str)
            for name, text in value.items()
        ):
            failures.append(f"{label}: {field} must be an object of strings")

    checks = task.get("checks")
    if not isinstance(checks, list) or not checks:
        failures.append(f"{label}: checks must be a non-empty list")
        return failures

    for index, spec in enumerate(checks):
        if not isinstance(spec, dict):
            failures.append(f"{label}: check {index} is not an object")
            continue
        kind = spec.get("kind")
        if kind not in CHECK_FIELDS:
            failures.append(f"{label}: check {index} has unknown kind {kind!r}")
            continue
        expected = CHECK_FIELDS[kind]
        actual = set(spec)
        if actual != expected:
            missing = sorted(expected - actual)
            extra = sorted(actual - expected)
            failures.append(
                f"{label}: check {index} ({kind}) fields mismatch; "
                f"missing={missing} extra={extra}"
            )
            continue
        for field in ("text", "path", "command", "name"):
            if field in spec and (
                not isinstance(spec[field], str) or not spec[field].strip()
            ):
                failures.append(
                    f"{label}: check {index} ({kind}) {field} must be a non-empty string"
                )
        if "texts" in spec:
            texts = spec["texts"]
            if (
                not isinstance(texts, list)
                or not texts
                or not all(isinstance(text, str) and text for text in texts)
            ):
                failures.append(
                    f"{label}: check {index} ({kind}) texts must be a non-empty list of strings"
                )
    return failures


def main() -> int:
    try:
        document = json.loads(TASKS.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        print("AB-TASKS-FAILED")
        print(f"cannot read {TASKS}: {error}")
        return 1
    tasks = document.get("tasks") if isinstance(document, dict) else None
    if not isinstance(tasks, list):
        print("AB-TASKS-FAILED")
        print("tasks.json has no tasks array")
        return 1
    failures: list[str] = []
    seen: set[str] = set()
    for task in tasks:
        failures.extend(validate_task(task, seen))
    if failures:
        print("AB-TASKS-FAILED")
        for failure in failures:
            print(failure)
        return 1
    categories = Counter(task.get("category", "base") for task in tasks)
    breakdown = ", ".join(
        f"{name}={count}" for name, count in sorted(categories.items())
    )
    print(f"AB-TASKS-OK: {len(tasks)} tasks; {breakdown}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
