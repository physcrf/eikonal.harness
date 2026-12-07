#!/usr/bin/env python3
"""coverage-report.py --- turn the sb-cover HTML into docs/coverage.txt.

The Lisp side (tools/coverage.lisp) runs the suite and writes
_harness-fasl/coverage-report/.  This script reads cover-index.html and the
per-file pages, keeps the checkout's own sources, and writes a stable text
summary: expression/branch percentages plus the source lines that never ran.
A line that never ran inside a recovery handler is the acceptance evidence
RH2.3 asks for, so those lines are marked explicitly.
"""
from __future__ import annotations

import html
import re
import sys
from datetime import date
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REPORT = ROOT / "_harness-fasl" / "coverage-report"
OUT = ROOT / "docs" / "coverage.txt"
KEEP = ("/native/tools/src/", "/boot/turn/src/")
RECOVERY_HINTS = ("invoke-debugger", "retry-approval", "deny-approval",
                  "continue-tool-call", "abort-tool-call", "retry-tool-call",
                  "request-approval")

def page_source(path: Path) -> str | None:
    text = path.read_text(encoding="utf-8", errors="replace")
    match = re.search(r"Coverage report: ([^<]*)", text)
    return match.group(1).strip() if match else None

def index_rows():
    """Yield (source, expr_covered, expr_total, expr_pct, br_covered, br_total, br_pct, link)."""
    text = (REPORT / "cover-index.html").read_text(encoding="utf-8", errors="replace")
    headings = [(m.start(), m.group(1)) for m in re.finditer(
        r"<tr class='subheading'><td colspan='7'>([^<]+)</td>", text)]
    row = re.compile(
        r"<td class='text-cell'><a href='([^']+)'>([^<]+)</a></td>"
        r"<td>(\d+)</td><td>(\d+)</td><td>\s*([\d.]+)</td>"
        r"<td>(\d+)</td><td>(\d+)</td><td>\s*([\d.]+)</td>")
    for match in row.finditer(text):
        directory = ""
        for position, value in headings:
            if position < match.start():
                directory = value
            else:
                break
        link, name, ec, et, ep, bc, bt, bp = match.groups()
        yield directory + name, int(ec), int(et), float(ep), int(bc), int(bt), float(bp), link

def line_states(page: Path):
    text = page.read_text(encoding="utf-8", errors="replace")
    states = {}
    for match in re.finditer(
            r"line-number'><code>(\d+)</code></div><code>(.*?)</code></div>",
            text, re.S):
        lineno = int(match.group(1))
        body = match.group(2)
        classes = set(re.findall(r"class='state-(\d+)'", body))
        states[lineno] = classes
    return states

def clean(body: str) -> str:
    body = re.sub(r"<span[^>]*>", "", body)
    body = re.sub(r"</span>", "", body)
    return html.unescape(body).strip()

def source_line(path: str, lineno: int) -> str:
    try:
        lines = Path(path).read_text(encoding="utf-8", errors="replace").splitlines()
        return clean(lines[lineno - 1])
    except (OSError, IndexError):
        return ""

def main() -> int:
    if not REPORT.exists():
        print("coverage-report.py: run tools/coverage.lisp first", file=sys.stderr)
        return 1
    rows = []
    for source, ec, et, ep, bc, bt, bp, link in index_rows():
        if not any(part in source for part in KEEP):
            continue
        rows.append((source, ec, et, ep, bc, bt, bp, link))

    out = [f"COVERAGE date={date.today().isoformat()}",
           "suite eikonal.harness.native.tools/tests (sb-cover; compile + run + report)",
           "rows whose percentages are below 100% carry their never-executed source",
           "lines below; a line marked '<-- recovery handler never executed' is a",
           "recovery/approval restart branch the suite never took.",
           "",
           f"{'file':<45} expr {'':>12} branch",
           "-" * 78]
    never = []
    for source, ec, et, ep, bc, bt, bp, link in sorted(rows):
        rel = source.split(str(ROOT) + "/")[-1]
        out.append(f"{rel:<45} {ec:>4}/{et:<4} {ep:>5.1f}% {bc:>4}/{bt:<4} {bp:>5.1f}%")
        if ep == 100.0 and bp == 100.0:
            continue
        states = line_states(REPORT / link)
        for lineno in sorted(states):
            classes = states[lineno]
            if any(c in ("1", "5") for c in classes):
                continue
            if any(c in ("2", "10") for c in classes):
                text = source_line(source, lineno)
                marker = "  <-- recovery handler never executed" \
                    if any(hint in text for hint in RECOVERY_HINTS) else ""
                never.append(f"{rel}:{lineno}  {text}{marker}")

    if never:
        out.extend(["", "never executed lines:", *never])
    else:
        out.extend(["", "never executed lines: (none)"])

    OUT.write_text("\n".join(out) + "\n", encoding="utf-8")
    print(f"COVERAGE-TXT {OUT} ({len(never)} never-executed lines)")
    return 0

if __name__ == "__main__":
    raise SystemExit(main())
