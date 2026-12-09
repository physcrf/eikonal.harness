#!/usr/bin/env python3
"""Generate the two ASDF umbrella files of the harness checkout.

    eikonal.harness.asd        the headless core: every source system that does
                               not serve an out-of-process client
    eikonal.harness.host.asd   the host layer: the systems that exist to serve a
                               browser client, a desktop launcher, or a CLI

Why generate them
-----------------
The umbrellas used to be hand-written lists of names.  By 2026-10-20 the main
one still claimed "122 systems" while the checkout defined 205, pulled seven
`/tests` systems into the default build (so `(ql:quickload "eikonal.harness")`
compiled FiveAM), and omitted twenty-three source systems.  A list that must be
edited by hand every time a system is added drifts exactly like that.

This script is the fix: the tree is the source of truth.  Run it after adding or
removing a system, or use --check in CI to refuse a stale umbrella.

    python3 tools/generate-umbrellas.py
    python3 tools/generate-umbrellas.py --check

Only the first `defsystem` in a file is taken: every system directory defines
its source system there and its `/tests` system (and any alias) after it.
"""

import argparse
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MAIN = os.path.join(ROOT, "eikonal.harness.asd")
HOST = os.path.join(ROOT, "eikonal.harness.host.asd")

# Systems that exist to serve an out-of-process client.  The rule is "does this
# system only make sense to a browser client, a desktop launcher, or a CLI?",
# not the directory it happens to sit in: computer-use and browser-use are tools
# the model calls, so they stay in the core; session-query and workspace only
# serve the web client's projections, so they are here.
HOST_SYSTEMS = {
    # HTTP / client controllers
    # process entry points
    # web-UI plugin and configuration surface
    # desktop integration
    # client preferences and speech input
    # web-client projections and services
    "eikonal.harness.native.session-query",
    "eikonal.harness.boot.delivery",
    "eikonal.harness.native.workspace",
}

VENDOR_AREAS = {"cosmokit"}

# Systems that exist only to build test suites.  They are not part of either
# runtime umbrella: a test system names them itself, and a production system
# must never depend on one.  Loading them from the core umbrella is what used to
# pull FiveAM (and the host-only `native.workspace') into
# `(asdf:load-system "eikonal.harness")', contradicting the umbrella's own
# "no tests" contract.  A test-support library that a production system needs is
# a production library and does not belong in this set.
TEST_ONLY_SYSTEMS = {
    "eikonal.harness.test-support",
    "eikonal.harness.test-support.scenario",
    "eikonal.harness.util.test-support",
}

AREA_TITLES = {
    "vendor": "vendor: cosmokit",
    "acp": "agent client protocol",
    "api": "host HTTP controllers",
    "apps": "process entry points",
    "attachment": "attachments",
    "boot": "boot, profiles, and drivers",
    "compaction": "compaction",
    "computer-use": "computer use",
    "context": "context injection",
    "cosmokit": "vendor: cosmokit",
    "credentials": "credentials and identity",
    "deliverables": "deliverables",
    "experimental": "experimental",
    "extensions": "extensions",
    "feedback": "feedback",
    "fs": "filesystem",
    "goal": "goals",
    "guard": "guards",
    "host": "desktop host",
    "identity": "credentials and identity",
    "interaction": "human interaction",
    "jobs": "jobs",
    "llm": "model access",
    "lsp": "editors and language servers",
    "mcp": "MCP",
    "plan": "plan mode",
    "preset": "agent presets",
    "ptc-runtime": "PTC runtimes",
    "sandbox": "sandbox",
    "schedule": "schedule",
    "sdk": "SDK wire protocol",
    "session": "sessions",
    "session-query": "session search and export",
    "settings": "settings",
    "shell": "shells and bash tools",
    "skill": "skills",
    "spill": "spill",
    "ssh": "SSH",
    "storage": "storage",
    "subagent": "delegation",
    "subprocess": "subprocesses",
    "telemetry": "telemetry",
    "terminal": "terminals",
    "test-support": "test support",
    "todo": "todo",
    "util": "utilities (port-owned)",
    "web": "web access",
    "workflow": "workflow",
    "workspace": "workspace services",
}

DEFSYSTEM_RE = re.compile(r'\((?:asdf:)?defsystem\s+["\']?([^"\'\s()]+)', re.IGNORECASE)


def source_systems():
    """Map system name -> path, taking only the first defsystem of each file."""
    systems = {}
    for path in glob.glob(os.path.join(ROOT, "**", "*.asd"), recursive=True):
        relative = os.path.relpath(path, ROOT)
        parts = relative.split(os.sep)
        if any(part.startswith(".") for part in parts[:-1]):
            continue
        if parts[0] == "_reference":
            continue
        if os.sep + "deepseek-harness" + os.sep in path:
            continue
        with open(path, encoding="utf-8", errors="replace") as handle:
            match = DEFSYSTEM_RE.search(handle.read())
        if not match:
            continue
        name = match.group(1)
        if name in ("eikonal.harness", "eikonal.harness.host") or name.endswith("/tests") or name.endswith(".tests"):
            continue
        systems[name] = path
    return systems


def area_of(path):
    relative = os.path.relpath(path, ROOT)
    head = relative.split(os.sep)[0]
    return "vendor" if head in VENDOR_AREAS else head


def render(name, description, long_lines, systems, path_for):
    lines = [
        ";;;; " + name + ".asd --- " + description,
        ";;;;",
    ]
    lines += [";;;; " + line if line else ";;;;" for line in long_lines]
    lines += [
        ";;;;",
        ";;;; Generated by tools/generate-umbrellas.py --- do not hand-edit.",
        ";;;; Re-run the script after adding or removing a system; --check refuses",
        ";;;; a stale file.",
        "",
        '(defsystem "' + name + '"',
    ]
    lines.append('  :description "' + description + '"')
    lines.append("  :long-description")
    # A real newline inside a CL string literal is preserved; a backslash-n
    # would read as the single character N.
    lines.append('  "' + "\n".join(long_lines) + '"')
    lines.append('  :version "0.1.0"')
    lines.append('  :license "MIT"')
    lines.append("  :depends-on (")
    current_area = None
    for system in sorted(systems, key=lambda s: (area_of(path_for[s]), s)):
        area = area_of(path_for[system])
        if area != current_area:
            current_area = area
            lines.append("               ;; " + AREA_TITLES.get(area, area))
        lines.append('               "' + system + '"')
    lines.append("               ))")
    return "\n".join(lines) + "\n"


CORE_LONG = [
    "Every headless production system this checkout defines, under one name.",
    "",
    "No tests: each `/tests' system stays its own system, and the three",
    "test-support libraries are excluded here too, so loading this one compiles",
    "production code, starts no suite, and pulls no test framework.  No host",
    "layer either: the systems that serve a browser client, a desktop launcher,",
    "or a CLI live in EIKONAL.HARNESS.HOST (see tools/generate-umbrellas.py for",
    "the rule and the list).",
    "",
    "This system has no components of its own.  Each member keeps its own .asd",
    "beside its sources with its dependencies, version, license, and suite.",
]

HOST_LONG = [
    "The systems that exist to serve an out-of-process client: the web client's",
    "HTTP controllers, projections, and search; the desktop launcher; the plugin",
    "management surface; and the process entry points (CLI, minimal driver).",
    "",
    "None of them is required to run an agent: eikonal boots headless and draws",
    "the GUI itself, so the editor depends on EIKONAL.HARNESS (core) and never on",
    "this system.  A deployment that wants the browser-client services loads",
    "this umbrella instead.",
    "",
    "Like the main umbrella this file carries names only, and no `/tests' system.",
]


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true",
                        help="exit non-zero when a file is out of date")
    options = parser.parse_args(argv)

    systems = source_systems()
    missing = HOST_SYSTEMS - set(systems)
    if missing:
        print("host systems not defined by the tree: " + ", ".join(sorted(missing)),
              file=sys.stderr)
        return 2
    test_only_missing = TEST_ONLY_SYSTEMS - set(systems)
    if test_only_missing:
        print("test-only systems not defined by the tree: "
              + ", ".join(sorted(test_only_missing)), file=sys.stderr)
        return 2
    systems = {name: path for name, path in systems.items()
               if name not in TEST_ONLY_SYSTEMS}

    core = {name: path for name, path in systems.items() if name not in HOST_SYSTEMS}
    host = {name: path for name, path in systems.items() if name in HOST_SYSTEMS}

    outputs = [
        (MAIN, render("eikonal.harness", "the headless core of the harness port",
                      CORE_LONG, core, systems)),
        (HOST, render("eikonal.harness.host", "the harness port's out-of-process host layer",
                      HOST_LONG, host, systems)),
    ]

    stale = False
    for path, text in outputs:
        current = None
        if os.path.exists(path):
            with open(path, encoding="utf-8") as handle:
                current = handle.read()
        if current != text:
            stale = True
            if options.check:
                print("stale: " + os.path.relpath(path, ROOT), file=sys.stderr)
            else:
                with open(path, "w", encoding="utf-8") as handle:
                    handle.write(text)
                print("wrote " + os.path.relpath(path, ROOT))

    if options.check and stale:
        return 1
    print("core systems: %d, host systems: %d, total: %d"
          % (len(core), len(host), len(core) + len(host)))
    return 0


if __name__ == "__main__":
    sys.exit(main())
