#!/usr/bin/env python3
"""The DSH headless half of the A/B task suite.

For each task in tasks.json this writes the same fixture files, runs

    dsh headless --json --permission-mode danger-full-access --approval-policy never

in a fresh directory, parses the newline-delimited run events, evaluates the same
checks run-eikonal.lisp evaluates, and prints one `AB-DSH <json>` line per task.
It needs DEEPSEEK_API_KEY in the environment and a writable DSH_HOME; the
shipped headless profile defaults to the same deepseek-official/deepseek-flash
route the eikonal runner states.
"""

from __future__ import annotations

import argparse
import base64
import json
import os
import shutil
import subprocess
import sys
import time
from pathlib import Path


def reset_dir(path: Path) -> None:
    if path.exists():
        shutil.rmtree(path)
    path.mkdir(parents=True, exist_ok=True)


def write_fixtures(path: Path, files: dict[str, str]) -> None:
    for name, text in files.items():
        target = path / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(text, encoding="utf-8")


def write_base64_fixtures(path: Path, files: dict[str, str]) -> None:
    for name, encoded in files.items():
        target = path / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(base64.b64decode(encoded))


def file_text(path: Path, name: str) -> str | None:
    target = path / name
    if not target.is_file():
        return None
    return target.read_text(encoding="utf-8", errors="replace")


def answer_has(answer: str, text: str) -> bool:
    return text.casefold() in answer.casefold()


def check(task: dict, workspace: Path, answer: str, tools: list[str]) -> bool:
    for spec in task.get("checks", []):
        kind = spec.get("kind")
        if kind == "answer_contains":
            ok = answer_has(answer, spec["text"])
        elif kind == "answer_any":
            ok = any(answer_has(answer, text) for text in spec["texts"])
        elif kind == "file_contains":
            text = file_text(workspace, spec["path"])
            ok = text is not None and spec["text"] in text
        elif kind == "file_contains_any":
            text = file_text(workspace, spec["path"])
            ok = text is not None and any(n in text for n in spec["texts"])
        elif kind == "file_not_contains":
            text = file_text(workspace, spec["path"])
            ok = text is not None and spec["text"] not in text
        elif kind == "file_absent":
            ok = not (workspace / spec["path"]).exists()
        elif kind == "command":
            completed = subprocess.run(
                ["bash", "-c", spec["command"]],
                cwd=workspace,
                capture_output=True,
                text=True,
                timeout=60,
            )
            ok = completed.returncode == 0
        elif kind == "tool_used":
            ok = any(spec["name"] in tool for tool in tools)
        elif kind == "no_tool":
            ok = not tools
        else:
            ok = False
        if not ok:
            return False
    return True


def one_line(text: str, limit: int = 240) -> str:
    return " ".join((text or "").split())[:limit]


def parse_events(stdout: str):
    final = ""
    reason = None
    steps = 0
    tokens = 0
    tools: list[str] = []
    tool_errors = 0
    for line in stdout.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            event = json.loads(line)
        except json.JSONDecodeError:
            continue
        kind = event.get("type")
        if kind == "final":
            final = event.get("text", "") or ""
            reason = (event.get("reason") or {}).get("kind")
        elif kind == "status":
            phase = event.get("phase")
            if phase == "step_start":
                steps += 1
            elif phase == "step_end":
                usage = event.get("usage") or {}
                tokens += int(usage.get("inputTokens") or 0) + int(usage.get("outputTokens") or 0)
            elif phase == "turn_end":
                reason = (event.get("reason") or {}).get("kind", reason)
        elif kind == "tool_call":
            tools.append(str(event.get("tool")))
        elif kind == "tool_result":
            if event.get("status") != "completed":
                tool_errors += 1
    return final, reason, steps, tokens, tools, tool_errors


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--tasks", default=str(Path(__file__).with_name("tasks.json")))
    parser.add_argument("--out", required=True)
    parser.add_argument("--workspace", required=True)
    parser.add_argument("--dsh-home", required=True)
    parser.add_argument("--dsh", default=shutil.which("dsh") or "dsh")
    parser.add_argument("--timeout", type=int, default=300)
    options = parser.parse_args()

    if not os.environ.get("DEEPSEEK_API_KEY"):
        print("AB-DSH-SKIP DEEPSEEK_API_KEY is not set")
        return 0

    tasks = json.loads(Path(options.tasks).read_text(encoding="utf-8"))["tasks"]
    root = Path(options.workspace)
    home = Path(options.dsh_home)
    raw = root.parent / "dsh-raw"
    reset_dir(root)
    reset_dir(home)
    try:
        dsh_version = subprocess.run(
            [options.dsh, "--version"], capture_output=True, text=True, timeout=30
        ).stdout.strip() or "unknown"
    except Exception:  # noqa: BLE001 - a missing binary is a report fact
        dsh_version = "unknown"
    print(
        "AB-META "
        + json.dumps(
            {
                "runner": "dsh",
                "model": "deepseek-flash",
                "dsh-version": dsh_version,
                "temperature": "default",
                "seed": "none",
            },
            ensure_ascii=False,
        ),
        flush=True,
    )
    raw.mkdir(parents=True, exist_ok=True)

    env = dict(os.environ)
    env["DSH_HOME"] = str(home)

    with open(options.out, "w", encoding="utf-8") as sink:
        for task in tasks:
            workspace = root / task["id"]
            reset_dir(workspace)
            write_fixtures(workspace, task.get("files", {}))
            write_base64_fixtures(workspace, task.get("files_base64", {}))
            started = time.monotonic()
            result = {
                "id": task["id"],
                "pass": False,
                "steps": 0,
                "wall-ms": 0,
                "tokens": 0,
                "tool-errors": 0,
                "tools": [],
                "answer": "",
            }
            try:
                completed = subprocess.run(
                    [
                        options.dsh,
                        "headless",
                        "--json",
                        "--permission-mode",
                        "danger-full-access",
                        "--approval-policy",
                        "never",
                        task["prompt"],
                    ],
                    cwd=workspace,
                    env=env,
                    capture_output=True,
                    text=True,
                    timeout=options.timeout,
                )
                (raw / f"{task['id']}.json").write_text(completed.stdout, encoding="utf-8")
                (raw / f"{task['id']}.err").write_text(completed.stderr, encoding="utf-8")
                answer, reason, steps, tokens, tools, tool_errors = parse_events(completed.stdout)
                result.update(
                    {
                        "steps": steps,
                        "tokens": tokens,
                        "tool-errors": tool_errors,
                        "tools": tools,
                        "answer": one_line(answer),
                        "pass": bool(
                            completed.returncode == 0
                            and reason == "completed"
                            and check(task, workspace, answer, tools)
                        ),
                    }
                )
            except subprocess.TimeoutExpired:
                result["answer"] = f"timeout after {options.timeout}s"
            except Exception as error:  # noqa: BLE001 - one task must not stop the suite
                result["answer"] = one_line(str(error), 240)
            result["wall-ms"] = round((time.monotonic() - started) * 1000)
            print(f"AB-DSH {json.dumps(result, ensure_ascii=False)}", file=sink, flush=True)
            print(f"AB-DSH {json.dumps(result, ensure_ascii=False)}", flush=True)

    print("AB-DSH-DONE")
    return 0


if __name__ == "__main__":
    sys.exit(main())
