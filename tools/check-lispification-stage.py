#!/usr/bin/env python3
"""check-lispification-stage.py --- guard the post-V4 Lispification invariants.

The slice plans freeze several facts once a stage completes.  This script checks
the cheap, durable ones together so a later refactor cannot silently reopen them:

- no function-style ``(defplugin ...)`` / ``(cordis:defplugin ...)`` in source;
- the lifecycle plugin classes still exist and the plugin-system checker passes;
- the slice-3 production boundary has no ``(getf message ...)`` in the llm,
  agent-loop, or agent trees (typed messages are the seam);
- the plist-boundary ratchet passes;
- the slice-6 error-code audit passes (no harness.error subclass without a code);
- the DEFCONFIG leaf system depends only on schemastery and util.json;
- every error family keeps its declared root and :info projection;
- the slice-6 restart vocabulary matches condition-outcome.md §5;
- no config consumer reads a settings descriptor's schema object;
- no docstring is cut short by an unescaped quote (P0-1);
- every `src/*.lisp` is a `(:file ...)` component of an `.asd` (P0-3);
- no unbudgeted `(getf (event-data ...))` remains in production (P1);
- no exported defun/defmacro takes a bare plist except named wire codecs (P1);
- production code does not reach into another own package's internals (P2).

Exit codes: 0 all invariants hold; 1 one or more failed.
"""
from __future__ import annotations

import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SKIP = ("tests", "docs", ".git", ".qlot", "vendor")
FUNCTION_PLUGIN = re.compile(r"^[ \t]*\((?:cordis:)?defplugin[ \t]", re.MULTILINE)
CLASS_PLUGIN = re.compile(r"^[ \t]*\((?:cordis:)?defplugin-class[ \t]", re.MULTILINE)
MESSAGE_GETF = re.compile(r"\(\s*getf\s+message\b")
CONFIG_LEAF = ROOT / "settings" / "config" / "eikonal.harness.settings.config.asd"
CONFIG_LEAF_ALLOWED = {"schemastery", "eikonal.harness.util.json"}
MESSAGE_TREES = ("llm/llm/src", "core/agent-loop/src", "core/agent/src",
                  "boot/turn/src", "guard/repeat-tool-reminder/src")


def lisp_files():
    for path in ROOT.rglob("*.lisp"):
        rel = path.relative_to(ROOT)
        if any(part in SKIP for part in rel.parts):
            continue
        yield path


def main() -> int:
    failures: list[str] = []
    function_plugins = []
    class_plugins = 0
    for path in lisp_files():
        text = path.read_text(encoding="utf-8", errors="replace")
        for match in FUNCTION_PLUGIN.finditer(text):
            line = text[: match.start()].count("\n") + 1
            function_plugins.append(f"{path.relative_to(ROOT)}:{line}")
        class_plugins += len(CLASS_PLUGIN.findall(text))

    if function_plugins:
        failures.append("function-style defplugin remains:\n  " + "\n  ".join(function_plugins[:20]))
    if class_plugins != 48:
        failures.append(f"defplugin-class count is {class_plugins}, expected 48")

    for tree in MESSAGE_TREES:
        for path in (ROOT / tree).rglob("*.lisp"):
            for match in MESSAGE_GETF.finditer(path.read_text(encoding="utf-8", errors="replace")):
                line = path.read_text(encoding="utf-8", errors="replace")[: match.start()].count("\n") + 1
                failures.append(f"{path.relative_to(ROOT)}:{line}: (getf message ...) in a typed-message tree")

    if CONFIG_LEAF.exists():
        leaf_text = CONFIG_LEAF.read_text(encoding="utf-8")
        leaf_deps = re.search(r":depends-on\s*\(([^)]*)\)", leaf_text)
        found = set(re.findall(r'"([^"]+)"', leaf_deps.group(1))) if leaf_deps else set()
        unexpected = found - CONFIG_LEAF_ALLOWED
        if unexpected:
            failures.append(
                "settings.config leaf depends on " + ", ".join(sorted(unexpected)))

    capability = subprocess.run(
        [sys.executable, str(ROOT / "tools" / "check-capability-manifest.py")],
        cwd=ROOT, capture_output=True, text=True)
    if capability.returncode != 0:
        failures.append(f"check-capability-manifest.py failed:\n{capability.stdout}{capability.stderr}")

    eikonal_snapshot = ROOT.parent / "eikonal" / "documentation" / "capabilities.sexp"
    if eikonal_snapshot.exists():
        parity = subprocess.run(
            [sys.executable, str(ROOT / "tools" / "check-capability-parity.py")],
            cwd=ROOT, capture_output=True, text=True)
        if parity.returncode != 0:
            failures.append(f"check-capability-parity.py failed:\n{parity.stdout}{parity.stderr}")

    checks = (("tools/check-plugin-systems.py", ["--strict"]),
              ("tools/check-plist-boundary.py", []),
              ("tools/check-error-codes.py", ["--strict"]),
              ("tools/check-error-projection.py", []),
              ("tools/check-restarts.py", []),
              ("tools/check-config-boundary.py", []),
              ("tools/check-docstrings.py", []),
              ("tools/check-asd-coverage.py", []),
              ("tools/check-event-data.py", []),
              ("tools/check-exported-signatures.py", []),
              ("tools/check-package-internals.py", ["--production"]),
              ("tools/check-package-internals.py", ["--tests"]))
    for script, extra in checks:
        proc = subprocess.run([sys.executable, str(ROOT / script), *extra],
                              cwd=ROOT, capture_output=True, text=True)
        if proc.returncode != 0:
            failures.append(f"{script} failed:\n{proc.stdout}{proc.stderr}")

    if failures:
        print("=== LISPIFICATION-STAGE-FAILED ===")
        for failure in failures:
            print(failure)
        return 1
    print(f"=== LISPIFICATION-STAGE-OK (lifecycle classes: {class_plugins}) ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
