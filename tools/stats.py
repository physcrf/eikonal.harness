#!/usr/bin/env python3
"""stats.py --- print the current size metrics of the checkout.

No budgets, no thresholds, no exit status: this is the one place the numbers a
document quotes can be regenerated from.  Run it before writing a size claim in
a doc, and cite the date printed with the numbers.

The production scope matches the retired bucket script: every `.lisp` outside
`tests/`, `docs/`, `tools/`, the fasl cache, the scratch HOME and the upstream
reference tree.
"""
from __future__ import annotations

import os
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# Only a top-level directory is skipped: `tools/' is this checkout's script
# directory, while `core/tools/' is a production system and must be counted.
SKIP_TOP = {"docs", "tools", ".git", ".qlot", "vendor", "_reference",
            ".scratch-home", "_harness-fasl", "__pycache__", "node_modules"}
DEFSYSTEM = re.compile(r'\(defsystem\s+"([^"]+)"', re.I)
COUNTERS = (
    ("getf", re.compile(r"\(getf ")),
    ("plist", re.compile(r"\(list :[a-z]")),
    ("json-object-field", re.compile(r"\(json-object-field ")),
)


def production_files() -> list[Path]:
    files = []
    for path in ROOT.rglob("*.lisp"):
        rel = path.relative_to(ROOT)
        if rel.parts[0] in SKIP_TOP or "tests" in rel.parts:
            continue
        files.append(path)
    return sorted(files)


def system_names() -> tuple[list[str], list[str]]:
    source, tests = [], []
    for asd in sorted(ROOT.rglob("*.asd")):
        rel = asd.relative_to(ROOT)
        if rel.parts[0] in SKIP_TOP:
            continue
        text = asd.read_text(encoding="utf-8", errors="replace")
        for name in DEFSYSTEM.findall(text):
            if name in ("eikonal.harness", "eikonal.harness.host"):
                continue
            # RH1 merged most suites into `.tests` systems; count both
            # spellings as tests, or they inflate the source-system number.
            (tests if (name.endswith("/tests") or name.endswith(".tests"))
             else source).append(name)
    return source, tests


def main() -> int:
    files = production_files()
    texts = [p.read_text(encoding="utf-8", errors="ignore") for p in files]
    lines = sum(t.count("\n") for t in texts)
    source_systems, test_systems = system_names()

    print(f"date          {subprocess.run(['date', '+%Y-%m-%d'], capture_output=True, text=True).stdout.strip()}")
    print(f"systems       {len(source_systems)} source / {len(test_systems)} tests")
    print(f"prod files    {len(files)}")
    print(f"prod lines    {lines:,}")
    for label, pattern in COUNTERS:
        print(f"{label:<13} {sum(len(pattern.findall(t)) for t in texts):,}")
    ported = [p for p, t in zip(files, texts) if "Port of" in t]
    print(f"port-of       {len(ported)}/{len(files)} ({100 * len(ported) // len(files)}%)")

    # The protocol-surface counts the deepening roadmap tracks: how much of the
    # inner seam is still a plist, and how much of the framework a reader must
    # learn.  Printed, never judged.
    protocol = (
        ("exec getf", re.compile(r"\(getf exec ")),
        ("decision getf", re.compile(r"\(getf decision ")),
        ("handler-bind", re.compile(r"\(handler-bind\b")),
        ("restart-case", re.compile(r"\(restart-case\b")),
        ("define-service", re.compile(r"\((?:[\w.-]+:)?(?:define-service|defservice)\b")),
        ("defplugin-class", re.compile(r"\((?:\w+:)?defplugin-class\b")),
    )
    print("-- protocol surface --")
    for label, pattern in protocol:
        print(f"{label:<13} {sum(len(pattern.findall(t)) for t in texts)}")

    sized = sorted(((t.count("\n"), p.relative_to(ROOT)) for p, t in zip(files, texts)),
                   reverse=True)
    big = [row for row in sized if row[0] > 800]
    print(f"files >800    {len(big)}")
    for count, rel in big[:5]:
        print(f"  {count:5d}  {rel}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
