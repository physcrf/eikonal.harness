#!/usr/bin/env python3
"""check-port-shape.py --- keep the RH3.0 triage list honest.

`tools/port-shape-list.txt` is the review record of which tests are contracts
(wire / behavior) and which are port shape (upstream).  A list that silently
falls behind the tree would let a suite be refactored without triage, so this
gate answers four questions:

  * every listed path exists;
  * no path appears twice, and every section is one of the four classes;
  * every `.lisp` under an already-triaged suite is listed exactly once (adding
    a test file to that suite means triaging it);
  * `tools/port-shape-notes.tsv` agrees with the list (one row per file, same
    class), so the rationale cannot drift from the normative list.

The wire class also names the 8 frozen fixtures in `fixtures/wire/` and their
replay tool; the gate checks they are all present.

    python3 tools/check-port-shape.py
"""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LIST = ROOT / "tools" / "port-shape-list.txt"
NOTES = ROOT / "tools" / "port-shape-notes.tsv"
FIXTURES = ROOT / "fixtures" / "wire"
REPLAY = "tools/wire-fixtures.lisp"
CLASSES = ("wire", "behavior", "upstream", "glue")

failures = []


def fail(message):
    failures.append(message)


def parse_list():
    entries = {name: [] for name in CLASSES}
    current = None
    for lineno, line in enumerate(LIST.read_text(encoding="utf-8").splitlines(), 1):
        text = line.strip()
        if not text or text.startswith("#"):
            continue
        if text.startswith("[") and text.endswith("]"):
            current = text[1:-1]
            if current not in entries:
                fail(f"{LIST.name}:{lineno} unknown class section: {current}")
                current = None
            continue
        if current is None:
            fail(f"{LIST.name}:{lineno} path outside a section: {text}")
        else:
            entries[current].append(text)
    return entries


def parse_notes():
    notes = {}
    lines = NOTES.read_text(encoding="utf-8").splitlines()
    for lineno, line in enumerate(lines, 1):
        if lineno == 1 or not line.strip():
            continue
        parts = line.split("\t")
        if len(parts) != 4:
            fail(f"{NOTES.name}:{lineno} expected 4 tab-separated fields")
            continue
        path, kind, _rationale, _detail = parts
        if path in notes:
            fail(f"{NOTES.name}:{lineno} duplicate row: {path}")
        notes[path] = kind
    return notes


def triaged_suites(entries):
    suites = set()
    for paths in entries.values():
        for path in paths:
            parts = Path(path).parts
            if "tests" in parts:
                index = parts.index("tests")
                suites.add(parts[: index + 1])
    return suites


def check_coverage(entries, suites):
    listed = {path for paths in entries.values() for path in paths}
    for suite in sorted(suites):
        directory = ROOT.joinpath(*suite)
        if not directory.is_dir():
            fail(f"triaged suite is missing: {'/'.join(suite)}")
            continue
        for path in sorted(directory.rglob("*.lisp")):
            relative = path.relative_to(ROOT).as_posix()
            if relative not in listed:
                fail(f"untriaged test file: {relative}")


def check_notes(entries, notes):
    listed = {}
    for kind, paths in entries.items():
        for path in paths:
            if path in listed:
                fail(f"duplicate path across sections: {path}")
            listed[path] = kind
    # The replay tool has no per-file rationale: it is the wire record itself.
    for path, kind in sorted(listed.items()):
        if path == REPLAY:
            continue
        if not (ROOT / path).exists():
            fail(f"listed path does not exist: {path}")
        if path not in notes:
            fail(f"no rationale row for: {path}")
        elif notes[path] != kind:
            fail(f"class mismatch for {path}: list={kind} notes={notes[path]}")
    for path in sorted(set(notes) - set(listed)):
        fail(f"rationale row has no list entry: {path}")


def check_wire_contract(entries):
    if REPLAY not in entries["wire"]:
        fail(f"wire section must list {REPLAY}")
    fixtures = sorted(FIXTURES.glob("*.json"))
    if len(fixtures) != 8:
        fail(f"expected 8 frozen wire fixtures, found {len(fixtures)}")


def main():
    if not LIST.exists():
        print(f"PORT-SHAPE-FAILED: missing {LIST}")
        return 1
    entries = parse_list()
    notes = parse_notes()
    check_notes(entries, notes)
    check_coverage(entries, triaged_suites(entries))
    check_wire_contract(entries)
    if failures:
        for finding in failures:
            print(finding)
        print(f"PORT-SHAPE-FAILED: {len(failures)} finding(s)")
        return 1
    total = sum(len(paths) for paths in entries.values())
    print("PORT-SHAPE-OK: " + ", ".join(f"{kind} {len(entries[kind])}" for kind in CLASSES)
          + f" ({total} entries)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
