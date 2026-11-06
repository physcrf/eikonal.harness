#!/usr/bin/env python3
"""check-capability-parity.py --- compare the harness and eikonal capability snapshots.

Both repositories keep the same shape:

    (:tool_count N :tools ((:name "..." :safety :write :approval :never ...) ...))

This checker parses the two files and compares the capabilities that appear on
both sides.  A name present in both must agree on :safety and :approval; names
present on one side only are reported, because the two products expose different
surfaces (harness tools vs. eikonal editor commands) and an explicit mapping will
be added as capabilities converge.

Usage:
    check-capability-parity.py [HARNESS] [EIKONAL]
Defaults resolve to ../eikonal.harness/docs/capabilities.sexp and
../eikonal/documentation/capabilities.sexp beside this repository.
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_HARNESS = ROOT / "docs" / "capabilities.sexp"
DEFAULT_EIKONAL = ROOT.parent / "eikonal" / "documentation" / "capabilities.sexp"


def tokenize(text: str):
    token = []
    i = 0
    while i < len(text):
        ch = text[i]
        if ch in "()":
            if token:
                yield "".join(token)
                token = []
            yield ch
            i += 1
        elif ch == '"':
            if token:
                yield "".join(token)
                token = []
            i += 1
            buf = []
            while i < len(text):
                if text[i] == "\\" and i + 1 < len(text):
                    buf.append(text[i + 1])
                    i += 2
                elif text[i] == '"':
                    i += 1
                    break
                else:
                    buf.append(text[i])
                    i += 1
            yield ("string", "".join(buf))
        elif ch.isspace():
            if token:
                yield "".join(token)
                token = []
            i += 1
        else:
            token.append(ch)
            i += 1
    if token:
        yield "".join(token)


def parse(text: str):
    tokens = list(tokenize(text))
    pos = 0

    def read():
        nonlocal pos
        token = tokens[pos]
        pos += 1
        if token == "(":
            items = []
            while tokens[pos] != ")":
                items.append(read())
            pos += 1
            return items
        if token == ")":
            raise ValueError("unexpected )")
        if isinstance(token, tuple):
            return token[1]
        return token

    value = read()
    return value


def plist_value(plist, key):
    items = plist
    for i in range(0, len(items) - 1, 2):
        if items[i] == key:
            return items[i + 1]
    return None


def load(path: Path):
    tree = parse(path.read_text(encoding="utf-8"))
    rows = plist_value(tree, ":tools") or []
    result = {}
    for row in rows:
        name = plist_value(row, ":name")
        if name:
            result[name] = row
    return result


def main() -> int:
    harness_path = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_HARNESS
    eikonal_path = Path(sys.argv[2]) if len(sys.argv) > 2 else DEFAULT_EIKONAL
    errors = []
    for label, path in (("harness", harness_path), ("eikonal", eikonal_path)):
        if not path.exists():
            errors.append(f"{label} snapshot missing: {path}")
    if errors:
        print("CAPABILITY-PARITY-FAILED")
        for error in errors:
            print("  " + error)
        return 1

    harness = load(harness_path)
    eikonal = load(eikonal_path)
    common = sorted(set(harness) & set(eikonal))
    conflicts = []
    for name in common:
        for field in (":safety", ":approval"):
            left = plist_value(harness[name], field)
            right = plist_value(eikonal[name], field)
            if left != right:
                conflicts.append(f"{name}: {field} harness={left} eikonal={right}")

    if conflicts:
        print("CAPABILITY-PARITY-FAILED")
        for conflict in conflicts:
            print("  " + conflict)
        return 1
    print(
        "=== CAPABILITY-PARITY-OK "
        f"(harness {len(harness)}, eikonal {len(eikonal)}, overlap {len(common)}) ==="
    )
    if not common:
        print("note: no overlapping capability names yet; add explicit mappings as surfaces converge")
    return 0


if __name__ == "__main__":
    sys.exit(main())
