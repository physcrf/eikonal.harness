#!/usr/bin/env python3
"""audit-native.py --- print the seven observables of the native architecture.

Phase 0 of docs/native-roadmap.md.  The migration's progress is measured by the
seven invariants in docs/native-architecture.md, not by `getf' counts alone.
This script prints one row per invariant with the current number, so a monthly
comparison is a diff of its output.

    python3 tools/audit-native.py            # report only, always 0
    python3 tools/audit-native.py --budget   # ratchet against audit-budget.txt

The report mode has no threshold: a number that looks wrong is a question for
the roadmap, not a build break.  Budget mode is the RH3.5 ratchet: every metric
in tools/audit-budget.txt must not rise above its recorded value, so an
architecture budget can only be lowered.  A missing or unknown key fails too;
otherwise a typo in the budget file would silently disable a check.
"""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKIP_TOP = {"docs", "tools", ".git", ".qlot", "vendor", "_reference",
            ".scratch-home", "_harness-fasl", "__pycache__", "node_modules",
            # Test-support libraries are test code: the scenario kit and the
            # FiveAM helpers are loaded by /tests systems, not by production.
            "test-support"}
DEFSYSTEM = re.compile(r'\(defsystem\s+"([^"]+)"', re.I)

# The native framework itself, now that P3 retired the Cordis adapter: the
# service protocol, typed config, and the host runtime
# (context/registry/loader/events/fiber) that replaced the external Cordis
# framework and its loader.  There is no `native/wire' system: the four wire
# exits keep their codecs in the owning systems (session, tools, llm-deepseek,
# config), so the present count is over the three systems that do exist.
NATIVE_SYSTEMS = ("native/service", "native/config", "native/host")


def production_files() -> list[Path]:
    files = []
    for path in ROOT.rglob("*.lisp"):
        rel = path.relative_to(ROOT)
        if rel.parts[0] in SKIP_TOP or "tests" in rel.parts:
            continue
        files.append(path)
    return sorted(files)


def strip_comments(text: str) -> str:
    """DROP_COMMENTS: remove `;' line comments, `#| |#' blocks, and string bodies.

    The audit counts *code*, not prose.  Before this, a comment that mentioned
    `cordis:' or `save-lisp-and-die' raised the metric, so the numbers measured
    the migration narrative as much as the migration.  String bodies are blanked
    for the same reason (error messages quote old names); newlines are kept so
    line-oriented patterns cannot join across a string boundary.
    """
    out: list[str] = []
    index = 0
    size = len(text)
    block = 0
    in_string = False
    while index < size:
        char = text[index]
        if block:
            if text.startswith("#|", index):
                block += 1
                index += 2
            elif text.startswith("|#", index):
                block -= 1
                index += 2
            else:
                index += 1
            continue
        if in_string:
            if char == "\\":
                index += 2
                continue
            if char == '"':
                in_string = False
            elif char == "\n":
                out.append("\n")
            index += 1
            continue
        if char == '"':
            in_string = True
            index += 1
            continue
        if text.startswith("#|", index):
            block += 1
            index += 2
            continue
        if char == ";":
            newline = text.find("\n", index)
            if newline < 0:
                break
            out.append("\n")
            index = newline + 1
            continue
        out.append(char)
        index += 1
    return "".join(out)


def count(texts: list[str], pattern: str) -> int:
    rx = re.compile(pattern)
    return sum(len(rx.findall(text)) for text in texts)


def count_code(texts: list[str], pattern: str) -> int:
    """COUNT over code only: comments and string bodies are stripped first."""
    return count([strip_comments(text) for text in texts], pattern)


# A symbol reference at the head of a form, with an optional package qualifier:
# `(context-get ...)', `(host:context-get ...)', and the fully-qualified spelling
# all count.  The old patterns required one exact spelling, which is how the
# audit reported 0 while six production sites existed.
QUALIFIED = r"\((?:[A-Za-z0-9.*+!<>=/?_-]+:)?"



BUDGET = ROOT / "tools" / "audit-budget.txt"


def exported_symbols(path: Path) -> int:
    """Symbols in the first `(:export ...)' list of PATH."""
    text = path.read_text(encoding="utf-8", errors="replace")
    match = re.search(r"\(:export\b", text)
    if not match:
        return 0
    depth, index = 1, match.end()
    while index < len(text) and depth:
        if text[index] == "(":
            depth += 1
        elif text[index] == ")":
            depth -= 1
        index += 1
    body = text[match.end():index - 1]
    # The keyword `:export' itself is not an exported symbol.
    return len(re.findall(r"[^\s()]+", body))


def read_budget(path: Path) -> dict[str, int]:
    budgets: dict[str, int] = {}
    for lineno, line in enumerate(path.read_text(encoding="utf-8").splitlines(), 1):
        text = line.split("#", 1)[0].strip()
        if not text:
            continue
        key, separator, value = text.partition("=")
        if not separator:
            raise SystemExit(f"{path.name}:{lineno} expected key=value")
        budgets[key.strip()] = int(value.strip())
    return budgets


def check_budget(metrics: dict[str, int], budget: Path = BUDGET) -> int:
    if not budget.exists():
        print(f"AUDIT-BUDGET-MISSING: {budget}")
        return 1
    budgets = read_budget(budget)
    failures = []
    for key, limit in sorted(budgets.items()):
        if key not in metrics:
            failures.append(f"unknown budget key: {key}")
        elif metrics[key] > limit:
            failures.append(f"{key}={metrics[key]} exceeds budget={limit}")
    if failures:
        for failure in failures:
            print(failure)
        print(f"AUDIT-BUDGET-FAILED: {len(failures)} finding(s)")
        return 1
    print(f"AUDIT-BUDGET-OK ({len(budgets)} metrics)")
    return 0


def self_test() -> int:
    """Prove the ratchet fails: a budget below the measured value must fire."""
    probe = ROOT / "tools" / "_audit-budget-selftest.txt"
    probe.write_text("getf=1\n", encoding="utf-8")
    try:
        status = check_budget({"getf": 2}, probe)
    finally:
        probe.unlink()
    print("AUDIT-BUDGET-SELFTEST-OK" if status == 1 else "AUDIT-BUDGET-SELFTEST-FAILED")
    return 0 if status == 1 else 1


def main() -> int:
    if "--self-test" in sys.argv:
        return self_test()
    files = production_files()
    texts = [p.read_text(encoding="utf-8", errors="ignore") for p in files]
    lines = sum(t.count("\n") for t in texts)
    systems = []
    for asd in sorted(ROOT.rglob("*.asd")):
        rel = asd.relative_to(ROOT)
        if rel.parts[0] in SKIP_TOP:
            continue
        for name in DEFSYSTEM.findall(asd.read_text(encoding="utf-8", errors="replace")):
            if (name.endswith("/tests") or name.endswith(".tests")
                    or name in ("eikonal.harness", "eikonal.harness.host")):
                continue
            systems.append(name)

    native_present = [s for s in NATIVE_SYSTEMS if (ROOT / s).is_dir()]
    bench_cases = 0
    bench = ROOT / "tools" / "bench.lisp"
    if bench.exists():
        bench_cases = len(re.findall(r'\(%bench "', bench.read_text(encoding="utf-8")))
    # P5 adds a second, gated suite: ten native hot-path/conversion cases.
    bench_native = ROOT / "tools" / "bench-native.lisp"
    if bench_native.exists():
        bench_cases += len(re.findall(
            r'\(cons "(?:event-dispatch|session-append|tool-lookup|tool-runtime-get'
            r'|jsonl-encode|tool-call-conversion|message-conversion|event-decode)',
            bench_native.read_text(encoding="utf-8")))

    # How many service-bundle rows ("native-context-plugin") the two drivers
    # declare.  A row is written either through the ROW helper or through the
    # source-level DEFHARNESS composition macro; each DEFPRESET contributes its
    # preset row and the generated persona row (two service-bundle rows).  Group
    # containers are not service-bundle rows and are not counted.  The seven
    # invariants are the judgement; this count keeps the composition migration
    # visible.
    native_systems = sorted(p.parent.name
                            for p in ROOT.glob("native/*/eikonal.harness.native.*.asd"))
    native_rows = 0
    for tree in (ROOT / "boot" / "standard-driver" / "src" / "tree.lisp",
                 ROOT / "boot" / "standard-driver" / "src" / "tree-host.lisp",
                 ROOT / "boot" / "standard-driver" / "src" / "tree-agent.lisp",
                 ROOT / "boot" / "minimal" / "src" / "tree.lisp"):
        if tree.exists():
            text = tree.read_text(encoding="utf-8")
            native_rows += len(re.findall(r'\(row\s+"', text))
            native_rows += len(re.findall(r'\(:row\s+"', text))
            native_rows += 2 * len(re.findall(r'^\s*\(defpreset\s+', text, re.M))

    fixtures = list((ROOT / "fixtures" / "wire").glob("*.json"))
    image_entry = count_code(texts, QUALIFIED + r"save-lisp-and-die\b")
    context_get = count_code(texts, QUALIFIED + r"context-get\b")
    native_context_get = count_code(
        [t for p, t in zip(files, texts)
         if p.relative_to(ROOT).parts[:1] == ("native",)],
        QUALIFIED + r"context-get\b")
    define_service = count_code(texts, QUALIFIED + r"define-service\b")
    cordis_refs = count_code(texts, r"cordis:")
    schemastery = count_code(texts, r"schemastery:")
    defplugin_class = count_code(texts, QUALIFIED + r"defplugin-class\b")
    getf = count_code(texts, r"\(getf\b")
    allowlist = set()
    allowlist_file = ROOT / "tools" / "getf-allowlist.txt"
    if allowlist_file.exists():
        for line in allowlist_file.read_text(encoding="utf-8").splitlines():
            text = line.split("#", 1)[0].strip()
            if text:
                allowlist.add(text)
    outside_files = [p for p in files
                     if p.relative_to(ROOT).as_posix() not in allowlist]
    outside_getf = count_code([t for p, t in zip(files, texts)
                               if p.relative_to(ROOT).as_posix() not in allowlist],
                              r"\(getf\b")
    handler_case = count_code(texts, r"\(handler-case\b")
    ignore_errors = count_code(texts, r"\(ignore-errors\b")
    swallowed = count_code(texts, r"\(error \(\) nil\)")
    api_exports = exported_symbols(ROOT / "api" / "src" / "package.lisp")

    inventory = ROOT / "docs" / "handler-case-inventory.tsv"
    restart = resignal = codec = isolation = review = 0
    if inventory.exists():
        for row in inventory.read_text(encoding="utf-8", errors="replace").splitlines()[1:]:
            bucket = row.split("\t")[5] if row.count("\t") >= 6 else ""
            if bucket == "restart":
                restart += 1
            elif bucket == "resignal":
                resignal += 1
            elif bucket == "codec":
                codec += 1
            elif bucket == "isolation":
                isolation += 1
            elif bucket == "review":
                review += 1

    head = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "--short", "HEAD"],
                          capture_output=True, text=True)
    rows = [
        ("source", f"{len(systems)} systems / {len(files)} files / {lines:,} lines"),
        ("HEAD", head.stdout.strip() or "unknown"),
        ("", ""),
        ("I1 wire", f"getf={getf} (allowlist {len(allowlist)} files; "
                    f"outside: {outside_getf} sites / {len(outside_files)} files), "
                    f"wire fixtures={len(fixtures)}"),
        ("I2 failure", f"handler sites: restart={restart} resignal={resignal} "
                       f"codec={codec} isolation={isolation} review={review}"),
        ("I3 services", f"context-get={context_get} "
                        f"(native services={native_context_get}) "
                        f"define-service={define_service} "
                        f"cordis: refs={cordis_refs} "
                        f"defplugin-class={defplugin_class}"),
        ("I4 config", f"schemastery: refs={schemastery}"),
        ("I5 plugins", f"native systems present: {len(native_present)}/{len(NATIVE_SYSTEMS)} "
                       f"({', '.join(native_present) or 'none'}); "
                       f"native/* systems={len(native_systems)}, driver rows={native_rows}"),
        ("I6 image", f"save-lisp-and-die={image_entry}"),
        ("I7 perf", f"bench cases={bench_cases}"),
    ]
    width = max(len(name) for name, _ in rows)
    for name, value in rows:
        print(f"{name.ljust(width)}  {value}")
    print()
    if "--budget" in sys.argv:
        metrics = {
            "getf": getf,
            "source_systems": len(systems),
            "api_exports": api_exports,
            "handler_case": handler_case,
            "ignore_errors": ignore_errors,
            "swallowed_errors": swallowed,
            "context_get": native_context_get,
            "define_service": define_service,
            "review": review,
        }
        return check_budget(metrics)
    print("no budget, no threshold: compare with last month's output")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
