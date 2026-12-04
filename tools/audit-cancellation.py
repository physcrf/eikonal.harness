#!/usr/bin/env python3
"""audit-cancellation.py --- where the cancellation token is observed (C2).

Report-only: counts ABORT-SIGNAL checks per top-level tree.  A count is not a
coverage proof; it shows which layers carry the cooperative token and whether a
new layer forgot it entirely.
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
PATTERNS = {
    "aborted-p": "abort-signal-aborted-p",
    "abort": "abort-signal-abort",
    "listen": "abort-signal-listen",
    "fuse": "fuse-abort-signals",
}


def layer(path: pathlib.Path) -> str:
    parts = path.relative_to(ROOT).parts
    if parts[0] in {"native", "util", "context", "tools", "boot", "core", "session",
                    "fs", "config"}:
        if parts[0] == "native" and len(parts) > 1:
            return f"native/{parts[1]}"
        return parts[0]
    return parts[0]


def main() -> int:
    rows: dict[str, dict[str, int]] = {}
    for path in ROOT.rglob("*.lisp"):
        if "tests" in path.parts or "test" in path.parts:
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        counts = {name: len(re.findall(pattern, text))
                  for name, pattern in PATTERNS.items()}
        if not any(counts.values()):
            continue
        row = rows.setdefault(layer(path), {name: 0 for name in PATTERNS})
        for name, count in counts.items():
            row[name] += count
    print(f"layers with cancellation checks: {len(rows)}")
    for name, counts in sorted(rows.items()):
        total = sum(counts.values())
        print(f"  {name:32} {total:4}  "
              + " ".join(f"{key}={value}" for key, value in counts.items()))
    return 0


if __name__ == "__main__":
    sys.exit(main())
