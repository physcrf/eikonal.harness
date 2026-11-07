#!/usr/bin/env python3
"""check-event-data.py --- keep event payloads read through their typed accessors.

P1's exit is that a production reader no longer reaches into an event's payload
with `(getf (event-data event) :member)`: the event type names a class, the class
names an accessor, and the accessor answers both a decoded event and a raw wire
plist.  A new `getf` bypasses that and silently re-opens the migration.

Only three places may still do it, and each is a representation boundary rather
than a reader:

  * `snapshot-session-event` freezes the wire message plist;
  * `derive-event-message` returns the wire plist the surface store expects;
  * image offload rewrites the wire message plist.

Every other production file must use the typed accessor.  Tests are not counted:
they may construct a raw event deliberately.

    tools/check-event-data.py

Exit codes: 0 no unbudgeted site; 1 a new site or a budget overrun.
"""
from __future__ import annotations

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP = {".git", "tests", "docs", "vendor", "_reference", ".qlot",
        "deepseek-harness"}
PATTERN = re.compile(r"\(getf\s+\(event-data\b")

BOUNDARIES = {
    "core/session/src/envelope.lisp": (
        1, "snapshot freezes the wire message plist"),
    "core/session/src/surface.lisp": (
        2, "derive-event-message answers the wire plist the surface store wants"),
    "compaction/compaction-image-offload/src/projection.lisp": (
        1, "image offload rewrites the wire message plist"),
}


def lisp_files():
    for directory, subdirectories, files in os.walk(ROOT):
        if any(part in SKIP for part in directory.split(os.sep)):
            continue
        subdirectories[:] = [part for part in subdirectories
                             if part not in SKIP]
        for filename in sorted(files):
            if filename.endswith(".lisp"):
                yield os.path.join(directory, filename)


def main() -> int:
    measured = {}
    for path in lisp_files():
        text = open(path, encoding="utf-8", errors="replace").read()
        count = len(PATTERN.findall(text))
        if count:
            measured[os.path.relpath(path, ROOT)] = count

    problems = []
    for path, count in sorted(measured.items()):
        allowed = BOUNDARIES.get(path)
        if allowed is None:
            problems.append("%s: %d unbudgeted (getf (event-data ...)) site(s)"
                            % (path, count))
        elif count > allowed[0]:
            problems.append("%s: %d > budget %d" % (path, count, allowed[0]))
    for path, (budget, reason) in sorted(BOUNDARIES.items()):
        if measured.get(path, 0) < budget:
            print("note: %s is below its budget (%d < %d); lower it: %s"
                  % (path, measured.get(path, 0), budget, reason))

    for path, count in sorted(measured.items()):
        reason = BOUNDARIES.get(path, (None, "unbudgeted"))[1]
        print("%-60s %2d  %s" % (path, count, reason))

    if problems:
        print("\n=== EVENT-DATA-FAILED ===")
        for problem in problems:
            print("  - " + problem)
        print("\nAdd a typed accessor (DEFINE-EVENT) instead of a payload getf, or")
        print("record the site here only if it is a representation boundary.")
        return 1
    print("\n=== EVENT-DATA-OK (only representation boundaries remain) ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
