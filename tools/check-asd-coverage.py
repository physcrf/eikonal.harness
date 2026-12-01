#!/usr/bin/env python3
"""check-asd-coverage.py --- every `src/*.lisp` must belong to a system.

A source file that no `.asd` lists is not compiled, not tested, and not seen by
any guard: it merely sits in the tree looking authoritative.  Two such files
were found in this checkout after the Schedule and auto-review refactors, one of
them still defining seven names its live successor also defines, so a reader
could easily edit the copy that never runs.

For each production `src` directory this script locates the nearest enclosing
`.asd` and requires the file to appear as a `(:file "...")` component of it.
Tests, docs, `vendor`, `_reference`, and the upstream `deepseek-harness` tree
are skipped; that tree is not this port and has no `.asd` files.

    tools/check-asd-coverage.py

Exit codes: 0 every source file is a component; 1 one or more are not.
"""
from __future__ import annotations

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP = {".git", "tests", "docs", "vendor", "_reference", ".qlot",
        "deepseek-harness"}


def ignored_directory(name):
    """Whether NAME is a metadata directory, including a checkout-local HOME.

    A writable HOME inside the checkout (`.scratch-home`, `.ci-home`) holds a
    whole Quicklisp installation, whose `src/*.lisp` are not this port's
    sources.  `tools/run-tests.lisp` already ignores every dot-directory for the
    same reason; this script must agree with it.
    """
    return name in SKIP or name.startswith(".")


FILE_COMPONENT = re.compile(r':file\s+"([^"]+)"')


def asd_files(directory):
    try:
        names = os.listdir(directory)
    except OSError:
        return []
    return [os.path.join(directory, name) for name in names
            if name.endswith(".asd")]


def nearest_asds(directory):
    """The `.asd` files that govern DIRECTORY, looking upward from it."""
    current = os.path.abspath(directory)
    while True:
        found = asd_files(current)
        if found:
            return found
        parent = os.path.dirname(current)
        if parent == current or not current.startswith(ROOT):
            return []
        current = parent


def components(asds):
    referenced = set()
    for asd in asds:
        text = open(asd, encoding="utf-8", errors="replace").read()
        for component in FILE_COMPONENT.findall(text):
            normalised = component.replace("\\", "/")
            referenced.add(normalised)
            referenced.add(os.path.basename(normalised))
    return referenced


def main() -> int:
    failures = []
    for directory, subdirectories, files in os.walk(ROOT):
        parts = directory.split(os.sep)
        relative_parts = os.path.relpath(directory, ROOT).split(os.sep)
        if "src" not in parts or any(ignored_directory(part)
                                     for part in relative_parts):
            continue
        subdirectories[:] = [part for part in subdirectories
                             if not ignored_directory(part)]
        asds = nearest_asds(directory)
        src_index = len(parts) - 1 - parts[::-1].index("src")
        source_directory = os.path.join(*parts[:src_index + 1])
        referenced = components(asds) if asds else set()
        for filename in sorted(files):
            if not filename.endswith(".lisp"):
                continue
            base = filename[:-len(".lisp")]
            relative = os.path.relpath(
                os.path.join(directory, filename), source_directory)
            relative = relative[:-len(".lisp")].replace("\\", "/")
            if base in referenced or relative in referenced:
                continue
            if not asds:
                detail = "no .asd above it"
            else:
                detail = "not a (:file ...) component of " + ", ".join(
                    os.path.relpath(asd, ROOT) for asd in asds)
            failures.append(f"{os.path.relpath(os.path.join(directory, filename), ROOT)}: {detail}")
    if failures:
        print("=== ASDF-COVERAGE ===")
        for failure in failures:
            print(failure)
        return 1
    print("=== ASDF-COVERAGE-OK ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
