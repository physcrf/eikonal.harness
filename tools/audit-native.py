#!/usr/bin/env python3
"""audit-native.py --- print the native invariants of the architecture.

Phase 0 of docs/native-roadmap.md and HN1.7.  The state is measured by the native
invariants in docs/native-architecture.md plus the HN1.7 observables (API
boundary, reload/live, composition), not by `getf' counts alone.  This script
prints one row per observable with the current number, so a monthly comparison
is a diff of its output.

    python3 tools/audit-native.py

There is no threshold and no budget: a number that looks wrong is a question for
the roadmap or a later slice, not a build break.  HN1.7 retired the RH3.5 budget
ratchet; the pre-HN1 counts it tracked no longer match the deliberately grown
API and handler surface.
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


def strip_line_comments(text: str) -> str:
    """Remove `;' comments and `#| |#' blocks, keeping string bodies.

    `strip_comments' blanks strings for the code metrics.  A few observables
    read a quoted value instead (an ASDF `:depends-on' entry), so this variant
    drops only the prose around it.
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
            out.append(char)
            if char == "\\" and index + 1 < size:
                out.append(text[index + 1])
                index += 2
                continue
            if char == '"':
                in_string = False
            index += 1
            continue
        if text.startswith("#|", index):
            block += 1
            index += 2
            continue
        if char == ";":
            newline = text.find("\n", index)
            index = size if newline < 0 else newline
            continue
        if char == '"':
            in_string = True
        out.append(char)
        index += 1
    return "".join(out)


def test_files() -> list[Path]:
    """The test `.lisp' files, for observables that read test names or counts."""
    files = []
    for path in ROOT.rglob("*.lisp"):
        rel = path.relative_to(ROOT)
        if rel.parts[0] in SKIP_TOP or "tests" not in rel.parts:
            continue
        files.append(path)
    return sorted(files)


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
    body = strip_line_comments(text[match.end():index - 1])
    # The keyword `:export' itself is not in the body; comments are stripped so
    # their words cannot inflate the count.
    return len(re.findall(r"[^\s()]+", body))


def main() -> int:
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
    test_texts = [strip_comments(p.read_text(encoding="utf-8", errors="ignore"))
                  for p in test_files()]

    # HN1.7 native-invariant observables.  Each is a count of a shape the
    # invariants name, not a target: compare with the previous run.
    restart_case = count_code(texts, QUALIFIED + r"restart-case\b")
    decision_methods = count_code(texts, r"\(defmethod\s+decide-[a-z0-9-]*-recovery\b")
    turn_recovery_sites = count_code(texts, r":turn/recovery")
    defconfig = count_code(texts, QUALIFIED + r"defconfig\b")
    defharness = count_code(texts, QUALIFIED + r"defharness\b")
    defpreset = count_code(texts, QUALIFIED + r"defpreset\b")
    requires_metadata = count_code(texts, r":requires\b")
    reload_tests = count(test_texts, r"(?i)\(test\s+[^\s()]*reload")
    migrate_state_methods = count_code(texts, r"\(defmethod\s+migrate-state\b")
    reload_smoke = (ROOT / "tools" / "smoke-reload.lisp").exists()
    reload_matrix = ROOT / "docs" / "reload-matrix.md"
    reload_matrix_rows = 0
    if reload_matrix.exists():
        reload_matrix_rows = sum(
            1 for line in reload_matrix.read_text(encoding="utf-8").splitlines()
            if line.startswith("| `"))
    eikonal_boundary = "n/a (no sibling eikonal checkout)"
    eikonal_root = ROOT.parent / "eikonal"
    if eikonal_root.is_dir():
        asd = eikonal_root / "code" / "chat" / "harness" / "eikonal.chat.harness.asd"
        deps_outside = 0
        if asd.exists():
            asd_text = strip_line_comments(
                asd.read_text(encoding="utf-8", errors="ignore"))
            for dep in re.findall(r'"(eikonal\.harness\.[^"]*)"', asd_text):
                if not (dep in ("eikonal.harness.api",
                                "eikonal.harness.api.values")
                        or dep.startswith("eikonal.harness.util.")):
                    deps_outside += 1
        code_outside = 0
        code_files = 0
        for path in (eikonal_root / "code").rglob("*.lisp"):
            rel = path.relative_to(eikonal_root)
            if "tests" in rel.parts:
                continue
            code_files += 1
            code = strip_comments(path.read_text(encoding="utf-8", errors="ignore"))
            code_outside += len(re.findall(
                r"eikonal\.harness\.(?!api\b|util\b)[A-Za-z0-9.*+!<>=/?_-]+", code))
        eikonal_boundary = (f"asd deps outside api/util={deps_outside}, "
                            f"code refs outside api/util={code_outside} "
                            f"(files={code_files})")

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
                       f"codec={codec} isolation={isolation} review={review}; "
                       f"restart-case={restart_case}, "
                       f"decision methods={decision_methods}, "
                       f":turn/recovery sites={turn_recovery_sites}"),
        ("I3 services", f"context-get={context_get} "
                        f"(native services={native_context_get}) "
                        f"define-service={define_service} "
                        f":requires={requires_metadata} "
                        f"cordis: refs={cordis_refs} "
                        f"defplugin-class={defplugin_class}"),
        ("I4 config", f"schemastery: refs={schemastery}; defconfig={defconfig}"),
        ("I5 plugins", f"native systems present: {len(native_present)}/{len(NATIVE_SYSTEMS)} "
                       f"({', '.join(native_present) or 'none'}); "
                       f"native/* systems={len(native_systems)}, driver rows={native_rows}; "
                       f"defharness={defharness}, defpreset={defpreset}"),
        ("I6 image", f"save-lisp-and-die={image_entry}"),
        ("I7 perf", f"bench cases={bench_cases}"),
        ("API boundary", f"api exports={api_exports}; eikonal: {eikonal_boundary}"),
        ("reload/live", f"reload tests={reload_tests}, "
                        f"matrix rows={reload_matrix_rows}, "
                        f"smoke-reload={'present' if reload_smoke else 'missing'}; "
                        f"migrate-state methods={migrate_state_methods}"),
    ]
    width = max(len(name) for name, _ in rows)
    for name, value in rows:
        print(f"{name.ljust(width)}  {value}")
    print()
    print("report only: compare with last month's output")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
