#!/usr/bin/env python3
"""check-capability-manifest.py --- validate the harness capability snapshot.

The manifest is produced by ``tools/export-capabilities.lisp`` from a booted
standard tree.  This checker keeps it structurally honest without booting:

- the file exists and states a positive :tool_count;
- exactly that many :name rows exist;
- names are unique and non-empty;
- every row carries :description and :parameters.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "docs" / "capabilities.sexp"
COUNT = re.compile(r":tool_count\s+(\d+)")
NAME = re.compile(r'\(:name\s+"([^"]+)"')
DESCRIPTION = re.compile(r":description\s+\"")
PARAMETERS = re.compile(r":parameters\s+")
SAFETY = re.compile(r":safety\s+(:\w+)")
APPROVAL = re.compile(r":approval\s+(:\w+)")
SAFETY_CLASSES = {":read", ":write", ":execute", ":network"}
APPROVAL_CLASSES = {":deployment"}


def main() -> int:
    if not MANIFEST.exists():
        print("CAPABILITY-MANIFEST-MISSING", MANIFEST)
        return 1
    text = MANIFEST.read_text(encoding="utf-8")
    count_match = COUNT.search(text)
    if not count_match:
        print("CAPABILITY-MANIFEST-NO-COUNT")
        return 1
    expected = int(count_match.group(1))
    names = NAME.findall(text)
    errors = []
    if expected <= 0:
        errors.append(f"tool_count is {expected}, expected > 0")
    if len(names) != expected:
        errors.append(f"tool_count {expected} but {len(names)} :name rows")
    if len(set(names)) != len(names):
        duplicates = sorted({name for name in names if names.count(name) > 1})
        errors.append("duplicate tool names: " + ", ".join(duplicates))
    if not all(name.strip() for name in names):
        errors.append("empty tool name")
    safeties = SAFETY.findall(text)
    approvals = APPROVAL.findall(text)
    if len(safeties) != expected:
        errors.append(f"tool_count {expected} but {len(safeties)} :safety rows")
    if len(approvals) != expected:
        errors.append(f"tool_count {expected} but {len(approvals)} :approval rows")
    unknown_safety = sorted(set(safeties) - SAFETY_CLASSES)
    if unknown_safety:
        errors.append("unknown safety classes: " + ", ".join(unknown_safety))
    unknown_approval = sorted(set(approvals) - APPROVAL_CLASSES)
    if unknown_approval:
        errors.append("unknown approval classes: " + ", ".join(unknown_approval))
    # Each row should carry both members; a row starts at (:name.
    rows = text.split("(:name ")[1:]
    for row in rows:
        if not DESCRIPTION.search(row):
            errors.append("row without :description")
            break
        if not PARAMETERS.search(row):
            errors.append("row without :parameters")
            break
    if errors:
        print("CAPABILITY-MANIFEST-FAILED")
        for error in errors:
            print("  " + error)
        return 1
    print(f"=== CAPABILITY-MANIFEST-OK ({expected} tools) ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
