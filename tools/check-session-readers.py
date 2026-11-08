#!/usr/bin/env python3
"""check-session-readers.py --- every session reader states its representation.

`SESSION-EVENTS` and `SESSION-AT` answer the wire plist by default and a typed
SESSION-EVENT with `:decode T`.  The object-first migration removes the default:
first every call site says which shape it wants, then the default flips, so the
flip changes no behaviour.  This ratchet counts the call sites that still omit
`:decode`, production and tests separately; both budgets may only go down.

    tools/check-session-readers.py            # judge
    tools/check-session-readers.py --report   # print, do not judge
    tools/check-session-readers.py --update   # rewrite the budget

Exit codes: 0 within budget; 1 a budget grew or is missing.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BUDGET = ROOT / "tools" / "session-readers.budget"
SKIP = {"docs", ".git", ".qlot", "vendor", "_reference", "deepseek-harness"}
CALL = re.compile(r"\((?:[a-z0-9.-]+:)?(session-events|session-at)\b")


def skip_string(text: str, index: int) -> int:
    index += 1
    while index < len(text):
        if text[index] == "\\":
            index += 2
            continue
        if text[index] == '"':
            return index + 1
        index += 1
    return index


def skip_comment(text: str, index: int) -> int:
    newline = text.find("\n", index)
    return len(text) if newline < 0 else newline + 1


def form_end(text: str, index: int) -> int:
    depth = 0
    while index < len(text):
        char = text[index]
        if char == '"':
            index = skip_string(text, index)
            continue
        if char == ";":
            index = skip_comment(text, index)
            continue
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                return index
        index += 1
    return index


def code_spans(text: str):
    spans = []
    index = 0
    while index < len(text):
        char = text[index]
        if char == '"':
            end = skip_string(text, index)
            spans.append((index, end))
            index = end
        elif char == ";":
            end = skip_comment(text, index)
            spans.append((index, end))
            index = end
        else:
            index += 1
    return spans


def in_spans(index: int, spans) -> bool:
    return any(start <= index < end for start, end in spans)


def lisp_files():
    for path in ROOT.rglob("*.lisp"):
        parts = path.relative_to(ROOT).parts
        if any(part in SKIP for part in parts):
            continue
        yield path


def measure():
    """(production, tests) call sites that omit :decode."""
    production = 0
    tests = 0
    for path in lisp_files():
        text = path.read_text(encoding="utf-8", errors="replace")
        spans = code_spans(text)
        for match in CALL.finditer(text):
            if in_spans(match.start(), spans):
                continue
            close = form_end(text, match.start())
            form = text[match.start():close]
            if form.strip() in ("(session-events", "(session-at"):
                # A lambda-list parameter named SESSION-EVENTS, not a call.
                continue
            if ":decode" in form:
                continue
            if "tests" in path.relative_to(ROOT).parts:
                tests += 1
            else:
                production += 1
    return production, tests


def read_budget():
    values = {}
    for line in BUDGET.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        key, _, value = line.partition(" ")
        values[key] = int(value)
    return values


def main() -> int:
    report = "--report" in sys.argv
    update = "--update" in sys.argv
    production, tests = measure()
    print("session readers without :decode: production %d, tests %d"
          % (production, tests))

    if report:
        return 0
    if update:
        BUDGET.write_text(
            "# tools/session-readers.budget --- session reader ratchet\n"
            "#\n"
            "# Every budget may only go down.  When both reach 0, the default can\n"
            "# flip to decoded without changing any call site's behaviour.\n"
            "\n"
            "production %d\n"
            "tests %d\n" % (production, tests),
            encoding="utf-8")
        print("budget written")
        return 0

    budget = read_budget()
    problems = []
    if production > budget["production"]:
        problems.append("production %d > budget %d" % (production, budget["production"]))
    if tests > budget["tests"]:
        problems.append("tests %d > budget %d" % (tests, budget["tests"]))
    if production < budget["production"] or tests < budget["tests"]:
        print("note: below budget; lower it with --update after the drop is real")

    if problems:
        print("\n=== SESSION-READERS-FAILED ===")
        for problem in problems:
            print("  - " + problem)
        print("\nState :DECODE T or :DECODE NIL at every new call site.")
        return 1
    print("\n=== SESSION-READERS-OK ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
