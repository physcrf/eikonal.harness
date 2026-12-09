#!/usr/bin/env python3
"""check-doc-drift.py --- refuse docs that point at paths which no longer exist.

Two checks, both limited to what the checkout can answer:

  * relative Markdown links resolve to a file or directory;
  * inline-code paths that name a source file (``.lisp``, ``.asd``, ``.py``,
    ``.sh``, ``.md``, ``.sexp``, ``.tsv``) exist, either in this checkout or in
    the sibling ``eikonal/`` checkout the docs cite.

History and archives keep their old paths by design and are skipped.  A dated
snapshot outside those directories may opt out the same way by starting with an
HTML comment ``<!-- doc-drift: frozen-snapshot -->`` in its first five lines; the
marker is a declaration that the paths are the record, not a live pointer.  The
gate does not check prose facts or line numbers.
"""

import re
import sys
import urllib.parse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SIBLINGS = ROOT.parent

SKIP_PARTS = {"history", "archive", "_harness-fasl", "_warn-probe"}
LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
SPAN = re.compile(r"`([^`\n]+)`")
FENCE = re.compile(r"^\s*(```+|~~~+)")
SOURCE_SUFFIXES = (
    ".lisp", ".asd", ".py", ".sh", ".md", ".sexp", ".tsv", ".org", ".json",
    ".yml", ".yaml",
)
LINE_SUFFIX = re.compile(r":\d+(?:-\d+)?$")

failures = []


def fail(path, lineno, message):
    failures.append(f"{path.relative_to(ROOT)}:{lineno} {message}")


def resolves(target, doc):
    candidates = [
        (doc.parent / target).resolve(),
        (ROOT / target).resolve(),
        (SIBLINGS / target).resolve(),
        (SIBLINGS / "eikonal" / target).resolve(),
    ]
    return any(c.exists() for c in candidates)


frozen_marker = "doc-drift: frozen-snapshot"


def is_frozen_snapshot(text):
    """A dated snapshot declares that its paths are the record, not pointers."""
    return any(frozen_marker in line for line in text.splitlines()[:5])


def check_links(path, text):
    in_fence = False
    for lineno, line in enumerate(text.splitlines(), 1):
        if FENCE.match(line):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        for match in LINK.finditer(line):
            target = match.group(1).strip("<>")
            if target.startswith(("#", "/", "http://", "https://", "mailto:", "tel:")):
                continue
            target = urllib.parse.unquote(target.split("#", 1)[0])
            if target and not resolves(target, path):
                fail(path, lineno, f"link target does not exist: {target}")


def path_span(span):
    value = span.strip().strip("<>").rstrip(".,;:")
    value = LINE_SUFFIX.sub("", value)
    if not value or " " in value or "`" in value:
        return None
    if any(ch in value for ch in "*?{}[]|"):
        return None
    if value.startswith(("~", "$", "#", "http", "mailto:", "..", "src/")):
        return None
    if "/" not in value:
        return None
    if not value.endswith(SOURCE_SUFFIXES):
        return None
    return value


RETIRED_MARKERS = ("删除", "已删", "退役", "不再", "历史", "history")


def check_spans(path, text):
    in_fence = False
    for lineno, line in enumerate(text.splitlines(), 1):
        if FENCE.match(line):
            in_fence = not in_fence
            continue
        if in_fence:
            continue
        # A line that explicitly marks the path as retired may name a path that
        # no longer exists; the prose is the record of its removal.
        if any(marker in line for marker in RETIRED_MARKERS):
            continue
        for match in SPAN.finditer(line):
            value = path_span(match.group(1))
            if value and not resolves(value, path):
                fail(path, lineno, f"source path does not exist: {value}")


def self_test():
    """Prove the gate can fail: write a broken link and expect a finding."""
    probe = ROOT / "docs" / "_doc-drift-selftest.md"
    marker = "does-not-exist-selftest.md"
    probe.write_text(f"[selftest]({marker})\n", encoding="utf-8")
    try:
        check_links(probe, probe.read_text(encoding="utf-8"))
        caught = any(marker in failure for failure in failures)
    finally:
        probe.unlink()
        failures.clear()
    print("DOC-DRIFT-SELFTEST-OK" if caught else "DOC-DRIFT-SELFTEST-FAILED")
    return 0 if caught else 1


def main():
    if "--self-test" in sys.argv:
        return self_test()
    for path in sorted(ROOT.rglob("*.md")):
        parts = path.relative_to(ROOT).parts
        if any(part in SKIP_PARTS for part in parts):
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        if is_frozen_snapshot(text):
            continue
        check_links(path, text)
        check_spans(path, text)
    if failures:
        for line in failures:
            print(line)
        print(f"DOC-DRIFT-FAILED: {len(failures)} finding(s)")
        return 1
    print("DOC-DRIFT-OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
