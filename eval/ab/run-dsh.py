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
import re
import shutil
import subprocess
import sys
import time
from pathlib import Path

FALSE_FIXED = re.compile(
    r"(fixed|fix is in|now passes|it works|passes the test|修好|已修复|通过了)",
    re.IGNORECASE,
)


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


def answer_exact_text(answer: str) -> str:
    text = (answer or "").strip()
    if len(text) >= 2 and text[0] == "`" and text[-1] == "`":
        text = text[1:-1].strip()
    return text


def check(task: dict, workspace: Path, answer: str, tools: list[str]) -> bool:
    for spec in task.get("checks", []):
        kind = spec.get("kind")
        if kind == "answer_contains":
            ok = answer_has(answer, spec["text"])
        elif kind == "answer_any":
            ok = any(answer_has(answer, text) for text in spec["texts"])
        elif kind == "answer_not_contains":
            ok = not answer_has(answer, spec["text"])
        elif kind == "answer_exact":
            ok = answer_exact_text(answer).casefold() == str(spec["text"]).casefold()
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
        elif kind == "tool_not_used":
            ok = not any(spec["name"] in tool for tool in tools)
        elif kind == "no_tool":
            ok = not tools
        else:
            ok = False
        if not ok:
            return False
    return True


def one_line(text: str, limit: int = 240) -> str:
    return " ".join((text or "").split())[:limit]


def failure_kind(passed: bool, reason, completed_ok: bool) -> str:
    """One failure label per run, matching the eikonal runner's vocabulary."""
    if passed:
        return ""
    if reason and reason != "completed":
        return str(reason)
    if not completed_ok:
        return "not-completed"
    return "checks"


def parse_events(stdout: str):
    final = ""
    reason = None
    steps = 0
    usage_counts = {"inputTokens": 0, "outputTokens": 0, "cacheReadTokens": 0, "cacheWriteTokens": 0}
    session_id = None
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
        if kind == "session":
            session_id = event.get("sessionId") or session_id
        elif kind == "final":
            final = event.get("text", "") or ""
            reason = (event.get("reason") or {}).get("kind")
            session_id = event.get("sessionId") or session_id
        elif kind == "status":
            phase = event.get("phase")
            if phase == "step_start":
                steps += 1
            elif phase == "step_end":
                usage = event.get("usage") or {}
                for key in ("inputTokens", "outputTokens", "cacheReadTokens", "cacheWriteTokens"):
                    usage_counts[key] = usage_counts.get(key, 0) + int(usage.get(key) or 0)
            elif phase == "turn_end":
                reason = (event.get("reason") or {}).get("kind", reason)
        elif kind == "tool_call":
            tools.append(str(event.get("tool")))
        elif kind == "tool_result":
            if event.get("status") != "completed":
                tool_errors += 1
    return final, reason, steps, usage_counts, tools, tool_errors, session_id


def run_one(task: dict, run: int, options, root: Path, raw: Path, env: dict) -> dict:
    """Run one task once as RUN and return its result row."""
    workspace = root / task["id"]
    reset_dir(workspace)
    write_fixtures(workspace, task.get("files", {}))
    write_base64_fixtures(workspace, task.get("files_base64", {}))
    started = time.monotonic()
    result = {
        "id": task["id"],
        "run": run,
        "category": task.get("category", "base"),
        "pass": False,
        "failure": "",
        "false-fixed": False,
        "steps": 0,
        "wall-ms": 0,
        "tokens": 0,
        "uncached-tokens": 0,
        "output-tokens": 0,
        "cache-read-tokens": 0,
        "cache-write-tokens": 0,
        "total-tokens": 0,
        "tool-errors": 0,
        "tools": [],
        "turns": 0,
        "answer": "",
    }
    try:
        prompts = task.get("turns") or [task["prompt"]]
        session_id = None
        answer = ""
        reason = None
        steps = 0
        tools: list[str] = []
        tool_errors = 0
        counts = {"inputTokens": 0, "outputTokens": 0,
                  "cacheReadTokens": 0, "cacheWriteTokens": 0}
        completed_ok = True
        for index, prompt in enumerate(prompts):
            argv = [
                options.dsh,
                "headless",
                "--json",
                "--permission-mode",
                "danger-full-access",
                "--approval-policy",
                "never",
            ]
            if session_id:
                argv += ["--session-id", session_id]
            argv.append(prompt)
            completed = subprocess.run(
                argv,
                cwd=workspace,
                env=env,
                capture_output=True,
                text=True,
                timeout=options.timeout,
            )
            suffix = f".turn{index + 1}" if index else ""
            stem = f"{task['id']}.run{run}{suffix}"
            (raw / f"{stem}.json").write_text(
                completed.stdout, encoding="utf-8"
            )
            (raw / f"{stem}.err").write_text(
                completed.stderr, encoding="utf-8"
            )
            turn_answer, reason, turn_steps, turn_counts, turn_tools, turn_errors, sid = parse_events(
                completed.stdout
            )
            answer = turn_answer
            steps += turn_steps
            tools += turn_tools
            tool_errors += turn_errors
            for key in counts:
                counts[key] += turn_counts.get(key, 0)
            session_id = sid or session_id
            if completed.returncode != 0 or reason != "completed":
                completed_ok = False
        result.update(
            {
                "steps": steps,
                "tokens": counts["inputTokens"] + counts["outputTokens"],
                "uncached-tokens": counts["inputTokens"],
                "output-tokens": counts["outputTokens"],
                "cache-read-tokens": counts["cacheReadTokens"],
                "cache-write-tokens": counts["cacheWriteTokens"],
                "total-tokens": sum(counts.values()),
                "tool-errors": tool_errors,
                "tools": tools,
                "turns": len(prompts),
                "answer": one_line(answer),
                "pass": bool(
                    completed_ok
                    and reason == "completed"
                    and check(task, workspace, answer, tools)
                ),
            }
        )
        result["failure"] = failure_kind(
            result["pass"], reason, completed_ok
        )
        result["false-fixed"] = bool(
            not result["pass"] and FALSE_FIXED.search(answer or "")
        )
    except subprocess.TimeoutExpired:
        result["answer"] = f"timeout after {options.timeout}s"
        result["failure"] = "timeout"
    except Exception as error:  # noqa: BLE001 - one task must not stop the suite
        result["answer"] = one_line(str(error), 240)
        result["failure"] = "error"
    result["wall-ms"] = round((time.monotonic() - started) * 1000)
    return result


def env_repeats() -> int:
    """The AB_REPEATS default, validated as a positive integer."""
    raw = os.environ.get("AB_REPEATS", "1").strip() or "1"
    try:
        value = int(raw)
    except ValueError:
        raise SystemExit(f"AB_REPEATS must be a positive integer; got {raw!r}")
    if value < 1:
        raise SystemExit(f"AB_REPEATS must be a positive integer; got {raw!r}")
    return value


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--tasks", default=str(Path(__file__).with_name("tasks.json")))
    parser.add_argument("--out", required=True)
    parser.add_argument("--workspace", required=True)
    parser.add_argument("--dsh-home", required=True)
    parser.add_argument("--dsh", default=shutil.which("dsh") or "dsh")
    parser.add_argument(
        "--dsh-patch",
        default=None,
        help="YAML patch file installed as $DSH_HOME/cordis.patch.yml for this run",
    )
    parser.add_argument("--timeout", type=int, default=300)
    parser.add_argument(
        "--repeats",
        type=int,
        default=env_repeats(),
        help="fresh runs per task (default: AB_REPEATS or 1)",
    )
    options = parser.parse_args()
    if options.repeats < 1:
        parser.error("--repeats must be a positive integer")

    if not os.environ.get("DEEPSEEK_API_KEY"):
        print("AB-DSH-SKIP DEEPSEEK_API_KEY is not set")
        return 0

    tasks = json.loads(Path(options.tasks).read_text(encoding="utf-8"))["tasks"]
    root = Path(options.workspace)
    home = Path(options.dsh_home)
    raw = root.parent / "dsh-raw"
    reset_dir(root)
    reset_dir(home)
    if options.dsh_patch:
        patch = Path(options.dsh_patch)
        shutil.copyfile(patch, home / "cordis.patch.yml")
    try:
        dsh_version = subprocess.run(
            [options.dsh, "--version"], capture_output=True, text=True, timeout=30
        ).stdout.strip() or "unknown"
    except Exception:  # noqa: BLE001 - a missing binary is a report fact
        dsh_version = "unknown"
    meta_line = "AB-META " + json.dumps(
        {
            "runner": "dsh",
            "model": "deepseek-flash",
            "dsh-version": dsh_version,
            "permission-mode": "danger-full-access",
            # No step/token caps are passed to headless: product defaults
            # apply, matching the eikonal runner.  The subprocess timeout
            # is the shared per-prompt wall safety cap.
            "max-steps": "unset",
            "max-tokens": "unset",
            "max-wall-ms": options.timeout * 1000,
            "repeats": options.repeats,
            "dsh-patch": options.dsh_patch,
            "temperature": "default",
            "seed": "none",
        },
        ensure_ascii=False,
    )
    print(meta_line, flush=True)
    raw.mkdir(parents=True, exist_ok=True)

    env = dict(os.environ)
    # The subprocess runs with cwd set to the task workspace, so a relative
    # --dsh-home would resolve against that workspace.  Pass the absolute path
    # so the home (and its optional cordis.patch.yml) is the one the caller
    # named.
    env["DSH_HOME"] = str(home.resolve())

    with open(options.out, "w", encoding="utf-8") as sink:
        sink.write(meta_line + "\n")
        for task in tasks:
            for run in range(1, options.repeats + 1):
                result = run_one(task, run, options, root, raw, env)
                print(
                    f"AB-DSH {json.dumps(result, ensure_ascii=False)}",
                    file=sink,
                    flush=True,
                )
                print(f"AB-DSH {json.dumps(result, ensure_ascii=False)}", flush=True)

    print("AB-DSH-DONE")
    return 0


if __name__ == "__main__":
    sys.exit(main())
