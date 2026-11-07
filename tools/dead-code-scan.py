#!/usr/bin/env python3
"""dead-code-scan.py --- a conservative static pass for unreferenced definitions.

The scan is textual and deliberately conservative about what it *reports*, not
about what may be deleted:

  * definitions are top-level DEFUN / DEFMACRO / DEFGENERIC in production files;
  * comments and string literals are stripped before counting, so a name that
    survives only in prose is not a reference;
  * tokens keep dots and `%`, because this port has dotted function names
    (`eikonal.harness.home-path`) and private helpers (`%foo`).

A definition whose token count is 1 (its own definition) for an unexported name,
or 2 (definition plus package export) for an exported name, is a *candidate*.
Candidates are not automatically dead: exported data-model accessors are public
API even when nothing in this checkout reads them, and a macro or `find-symbol`
can reach a name without a textual reference.  Review before deleting.

    tools/dead-code-scan.py            # summary plus first 20 per class
    tools/dead-code-scan.py --all      # every candidate, grouped
"""
from __future__ import annotations

import glob
import os
import re
import sys
from collections import Counter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WORKSPACE = os.path.dirname(ROOT)
ROOTS = (ROOT, os.path.join(WORKSPACE, "eikonal"))
SKIP_PARTS = {"tests", "docs", ".git", ".qlot", "vendor", "_reference"}


def strip_code(text):
    "TEXT with comments and string literals removed, in one pass."
    out = []
    index = 0
    while index < len(text):
        char = text[index]
        if char == ";":
            newline = text.find("\n", index)
            index = len(text) if newline < 0 else newline
            continue
        if text.startswith("#|", index):
            depth = 1
            index += 2
            while index < len(text) and depth:
                if text.startswith("#|", index):
                    depth += 1
                    index += 2
                elif text.startswith("|#", index):
                    depth -= 1
                    index += 2
                else:
                    index += 1
            continue
        if char == '"':
            index += 1
            while index < len(text):
                if text[index] == "\\":
                    index += 2
                    continue
                if text[index] == '"':
                    index += 1
                    break
                index += 1
            continue
        out.append(char)
        index += 1
    return "".join(out)


def lisp_files():
    for root in ROOTS:
        for path in glob.glob(os.path.join(root, "**", "*.lisp"), recursive=True):
            if any(part in SKIP_PARTS for part in path.split(os.sep)):
                continue
            yield path


def main():
    args = set(sys.argv[1:])
    definitions = {}
    texts = []
    for path in lisp_files():
        text = strip_code(open(path, encoding="utf-8", errors="ignore").read())
        texts.append(text.lower())
        for match in re.finditer(r"^\(def(un|macro|generic)\s+([^\s()]+)", text, re.M):
            definitions.setdefault(match.group(2), []).append(
                (os.path.relpath(path, WORKSPACE),
                 text[: match.start()].count("\n") + 1, match.group(1)))
    exports = set()
    for path in glob.glob(os.path.join(ROOT, "**", "package.lisp"), recursive=True):
        text = strip_code(open(path, encoding="utf-8", errors="ignore").read())
        for match in re.finditer(r":export\b([^)]*)\)", text, re.S):
            exports.update(re.findall(r"#:([^\s()]+)", match.group(1)))
    counts = Counter(re.findall(r"[a-z0-9*+!?_<>=/.\-%$&]+", "\n".join(texts)))
    exported, internal = [], []
    exported_names = {name.lower() for name in exports}
    for name, places in definitions.items():
        key = name.lower()
        total = counts.get(key, 0)
        if key in exported_names:
            if total <= 2:
                exported.append((name, total, places[0]))
        elif total <= 1:
            internal.append((name, total, places[0]))

    print("definitions: %d, exported names: %d" % (len(definitions), len(exports)))
    print("exported candidates (definition + export only): %d" % len(exported))
    print("internal candidates (definition only):          %d" % len(internal))
    for title, rows in (("EXPORTED", exported), ("INTERNAL", internal)):
        print("\n[%s]" % title)
        for name, total, (path, line, kind) in sorted(rows)[: (None if "--all" in args else 20)]:
            print("  %-45s %s:%d (%s)" % (name, path, line, kind))
    return 0


if __name__ == "__main__":
    sys.exit(main())
