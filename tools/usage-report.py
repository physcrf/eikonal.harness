#!/usr/bin/env python3
"""Generate docs/usage.tsv: which source systems serve GUI, CLI, tests, or none.

    python3 tools/usage-report.py            # write docs/usage.tsv
    python3 tools/usage-report.py --check    # exit 1 if the file is stale

The rule is a dependency-closure probe, not a runtime profiler:

- GUI: host/client systems (the same HOST_SYSTEMS set generate-umbrellas.py
  uses) plus their dependency closure.
- CLI: boot.delivery / boot.minimal / boot.standard-driver closure, plus the
  systems an `eval/*.lisp` script loads at run time (`ql:quickload`,
  `asdf:load-system`, `require-system`).  The deterministic scenario probe lives
  there; without this root a system it loads would be mislabelled `none`.
- tests: any ``*/tests`` system that depends on the source system.
- none: none of the above (a deletion candidate).

A system reachable from both GUI and CLI says so; it is not evidence that both
surfaces call it, only that their entry points pull it in.

Parsing (RF1.3, 2026-12-08): a plain `:depends-on( ... )` regex stops at the
first `)` even inside a `;;` comment — `native.subagent`'s comment "(a context
resolves a service name …)" truncated its dependency list, which is how
`util.chunked-list` ended up marked `none`.  The reader now walks the parens with
string/comment awareness, and visits **every** `defsystem` in a file instead of
only the first.
"""

import argparse
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "docs", "usage.tsv")
DEFSYSTEM_RE = re.compile(r'\(defsystem\s+"([^"]+)"', re.I)
DEPENDS_RE = re.compile(r":depends-on\s*\(", re.I)
STRING_RE = re.compile(r'"([^"]+)"')

GUI_ROOTS = {
    # The editor's chat backend depends on the embedding API, so the API and its
    # dependencies are GUI-reachable even though the API itself is a library.
    "eikonal.harness.api",
    "eikonal.harness.host",
    "eikonal.harness.native.open-in-app",
    "eikonal.harness.native.session-query",
    "eikonal.harness.native.workspace",
    "eikonal.harness.experimental.tool-session-query",
}
CLI_ROOTS = {
    "eikonal.harness.boot.delivery",
    "eikonal.harness.boot.minimal",
    "eikonal.harness.boot.standard-driver",
}


def runtime_roots():
    """Systems an `eval/*.lisp` entry point loads, not just compiles against."""
    roots = set()
    pattern = re.compile(r'(?:quickload|load-system|require-system)\s+"([^"]+)"', re.I)
    for path in glob.glob(os.path.join(ROOT, "eval", "*.lisp")):
        with open(path, encoding="utf-8", errors="replace") as handle:
            roots |= set(pattern.findall(handle.read()))
    return {name for name in roots
            if not (name.endswith("/tests") or name.endswith(".tests"))}


def asd_files():
    for path in glob.glob(os.path.join(ROOT, "**", "*.asd"), recursive=True):
        relative = os.path.relpath(path, ROOT)
        parts = relative.split(os.sep)
        if any(part.startswith(".") for part in parts[:-1]):
            continue
        if parts[0] == "_reference" or "deepseek-harness" in parts:
            continue
        yield path


def form_end(text, start):
    """Index just past the parenthesised form whose `(' is at START.

    Strings, `;' line comments and `#| |#' block comments are skipped so a `)'
    inside any of them does not end the form.
    """
    depth = 0
    index = start
    length = len(text)
    in_string = False
    while index < length:
        char = text[index]
        if in_string:
            if char == "\\":
                index += 2
                continue
            if char == '"':
                in_string = False
        elif char == '"':
            in_string = True
        elif char == ";":
            newline = text.find("\n", index)
            index = length if newline < 0 else newline + 1
            continue
        elif char == "#" and text.startswith("#|", index):
            close = text.find("|#", index + 2)
            index = length if close < 0 else close + 2
            continue
        elif char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                return index + 1
        index += 1
    return length


def read_systems(path):
    """Every (NAME, DEPENDS) pair in one `.asd' file, in file order."""
    with open(path, encoding="utf-8", errors="replace") as handle:
        text = handle.read()
    systems = []
    for match in DEFSYSTEM_RE.finditer(text):
        end = form_end(text, match.start())
        body = text[match.end():end]
        dep_match = DEPENDS_RE.search(body)
        deps = []
        if dep_match:
            dep_start = match.end() + dep_match.end() - 1
            deps = STRING_RE.findall(text[dep_start:form_end(text, dep_start)])
        systems.append((match.group(1), deps))
    return systems


def graph():
    edges, names, tests = {}, {}, set()
    for path in asd_files():
        for name, deps in read_systems(path):
            names[name] = path
            edges[name] = deps
            if name.endswith("/tests") or name.endswith(".tests"):
                tests.add(name)
    return edges, names, tests


def closure(edges, roots):
    seen = set()
    stack = list(roots)
    while stack:
        name = stack.pop()
        if name in seen:
            continue
        seen.add(name)
        stack.extend(edges.get(name, ()))
    return seen


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    options = parser.parse_args(argv)

    edges, names, tests = graph()
    gui = closure(edges, GUI_ROOTS)
    cli = closure(edges, CLI_ROOTS | runtime_roots())
    test_use = set()
    for name in tests:
        test_use |= (closure(edges, {name}) - {name})

    rows = []
    for name in sorted(edges):
        if name.endswith("/tests") or name.endswith(".tests") or name in ("eikonal.harness", "eikonal.harness.host"):
            continue
        in_gui = name in gui
        in_cli = name in cli
        in_test = name in test_use
        if not (in_gui or in_cli or in_test):
            disposition = "none"
        elif in_gui and in_cli:
            disposition = "gui+cli"
        elif in_gui:
            disposition = "gui"
        elif in_cli:
            disposition = "cli"
        else:
            disposition = "tests-only"
        rows.append((name, "yes" if in_gui else "no",
                     "yes" if in_cli else "no",
                     "yes" if in_test else "no", disposition))

    lines = ["system\tgui\tcli\ttests\tdisposition"]
    lines += ["\t".join(row) for row in rows]
    content = "\n".join(lines) + "\n"
    current = ""
    if os.path.exists(OUT):
        with open(OUT, encoding="utf-8") as handle:
            current = handle.read()
    if options.check:
        if current != content:
            print("usage.tsv is stale; run python3 tools/usage-report.py", file=sys.stderr)
            return 1
        print("usage.tsv OK (%d systems)" % len(rows))
        return 0
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    with open(OUT, "w", encoding="utf-8") as handle:
        handle.write(content)
    print("wrote %s (%d systems)" % (os.path.relpath(OUT, ROOT), len(rows)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
