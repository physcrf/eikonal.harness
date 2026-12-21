#!/usr/bin/env python3
"""check-doc-drift.py --- refuse docs whose paths, counts, or module list drifted.

Six checks, all limited to what the checkout can answer:

  * relative Markdown links resolve to a file or directory;
  * inline-code paths that name a source file (``.lisp``, ``.asd``, ``.py``,
    ``.sh``, ``.md``, ``.sexp``, ``.tsv``) exist, either in this checkout or in
    the sibling ``eikonal/`` checkout the docs cite.
  * ``docs/facts.sexp`` is the generated source for counts and the native module
    list: its ``:native-modules`` must equal ``native/*/`` on disk, its
    system counts must equal the literal ``defsystem`` names in the ``.asd``
    files, and the quoted counts in the live docs (README, docs/README,
    architecture, docs/package-api) must equal the facts;
  * the ``:native-modules`` list quoted by README and docs/architecture must be
    the complete generated list, so a removed or missing module fails.
  * the scenario and A/B task counts quoted by ``eval/README.md`` and
    ``eval/ab/README.md`` must equal the scenario definitions and ``tasks.json``;
  * the history-archive Markdown count quoted by ``docs/README.md`` and
    ``docs/history/README.md`` must equal the archive's members.

History and archives keep their old paths by design and are skipped.  A dated
snapshot outside those directories may opt out the same way by starting with an
HTML comment ``<!-- doc-drift: frozen-snapshot -->`` in its first five lines; the
marker is a declaration that the paths are the record, not a live pointer.  The
gate does not check arbitrary prose facts or line numbers; it checks the claims
that name a live count or the native module list.
"""

import json
import re
import sys
import tarfile
import urllib.parse
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SIBLINGS = ROOT.parent
FACTS = ROOT / "docs" / "facts.sexp"
LIVE_DOCS = {
    ROOT / "README.md",
    ROOT / "docs" / "README.md",
    ROOT / "docs" / "architecture.md",
    ROOT / "docs" / "package-api.md",
}
MODULE_DOCS = {
    ROOT / "README.md",
    ROOT / "docs" / "architecture.md",
}
EVAL_DOCS = {
    ROOT / "eval" / "README.md",
    ROOT / "eval" / "ab" / "README.md",
}
HISTORY_DOCS = {
    ROOT / "docs" / "README.md",
    ROOT / "docs" / "history" / "README.md",
}
HISTORY_ARCHIVE = ROOT / "docs" / "history" / "2026-12-harness-history.tar.gz"

SKIP_PARTS = {"history", "archive", "_harness-fasl", "_warn-probe"}
LINK = re.compile(r"\[[^\]]*\]\(([^)\s]+)(?:\s+\"[^\"]*\")?\)")
SPAN = re.compile(r"`([^`\n]+)`")
FENCE = re.compile(r"^\s*(```+|~~~+)")
SOURCE_SUFFIXES = (
    ".lisp", ".asd", ".py", ".sh", ".md", ".sexp", ".tsv", ".org", ".json",
    ".yml", ".yaml",
)
LINE_SUFFIX = re.compile(r":\d+(?:-\d+)?$")
DEFSYSTEM = re.compile(r'\(defsystem\s+"([^"]+)"', re.I)
ASD_SKIP = {"history", "archive", "_harness-fasl", "_eikonal-fasl", "dist",
            "vendor", "_reference"}

failures = []


COUNT_PATTERNS = (
    (re.compile(r"(\d+)\s*个\s*/tests\s*套件"), "test-systems"),
    (re.compile(r"源系统\s*(\d+)"), "source-systems"),
    (re.compile(r"(\d+)\s*个\s*源系统"), "source-systems"),
    (re.compile(r"测试系统\s*(\d+)"), "test-systems"),
    (re.compile(r"(\d+)\s*个\s*测试系统"), "test-systems"),
    (re.compile(r"源文件\s*(\d[\d,]*)"), "source-files"),
    (re.compile(r"(\d[\d,]*)\s*个\s*源文件"), "source-files"),
    (re.compile(r"测试文件\s*(\d[\d,]*)"), "test-files"),
    (re.compile(r"(\d[\d,]*)\s*个\s*测试文件"), "test-files"),
    (re.compile(r"生产包\s*(\d[\d,]*)"), "packages"),
    (re.compile(r"(\d[\d,]*)\s*个(?:生产)?包"), "packages"),
    (re.compile(r"生产包[^|\n]*\|\s*(\d[\d,]*)\s*\|"), "packages"),
    (re.compile(r"导出符号\s*(\d[\d,]*)"), "exported-symbols"),
    (re.compile(r"(\d[\d,]*)\s*个\s*导出(?:符号)?"), "exported-symbols"),
    (re.compile(r"导出符号[^|\n]*\|\s*(\d[\d,]*)\s*\|"), "exported-symbols"),
    (re.compile(r"native\s*目录\s*(\d+)"), "native-directories"),
)

SCENARIO_DEFINE = re.compile(r"^\s*\(define-scenario\b", re.M)
SCENARIO_SEXP = re.compile(r"^\s*\(:id\b", re.M)
EVAL_COUNT_PATTERNS = (
    (re.compile(r"当前\s*\*\*(\d+)\s*条\*\*"), "scenarios"),
    (re.compile(r"当前场景集（(\d+)\s*条）"), "scenarios"),
    (re.compile(r"同一组\s*(\d+)\s*条任务"), "ab-tasks"),
    (re.compile(r"`tasks\.json`[：:]\s*(\d+)\s*条任务"), "ab-tasks"),
)
HISTORY_COUNT_PATTERNS = (
    (re.compile(r"\*\*(\d+)\s*份\*\*\s*历史"), "history-archive"),
    (re.compile(r"(\d+)\s*份原文"), "history-archive"),
)


def fail(path, lineno, message):
    failures.append(f"{path.relative_to(ROOT)}:{lineno} {message}")


def parse_sexp(text):
    """Read the subset of S-expressions used by facts.sexp (lists/atoms)."""
    tokens = []
    index = 0
    while index < len(text):
        character = text[index]
        if character.isspace():
            index += 1
        elif character == ";":
            while index < len(text) and text[index] != "\n":
                index += 1
        elif character in "()":
            tokens.append(character)
            index += 1
        elif character == '"':
            pieces = []
            index += 1
            while index < len(text):
                character = text[index]
                if character == "\\" and index + 1 < len(text):
                    pieces.append(text[index + 1])
                    index += 2
                elif character == '"':
                    index += 1
                    break
                else:
                    pieces.append(character)
                    index += 1
            tokens.append(("string", "".join(pieces)))
        else:
            end = index
            while (end < len(text) and not text[end].isspace()
                   and text[end] not in '()";'):
                end += 1
            tokens.append(("atom", text[index:end]))
            index = end

    def parse_one(position):
        token = tokens[position]
        if token == "(":
            children = []
            position += 1
            while tokens[position] != ")":
                value, position = parse_one(position)
                children.append(value)
            return children, position + 1
        if token == ")":
            raise ValueError("unexpected ')'")
        kind, value = token
        if kind == "string":
            return value, position + 1
        if value.startswith(":"):
            return value, position + 1
        try:
            return int(value), position + 1
        except ValueError:
            return value, position + 1

    value, position = parse_one(0)
    if position != len(tokens):
        raise ValueError("trailing tokens after facts")
    return value


def facts_as_dict(path=FACTS):
    try:
        value = parse_sexp(path.read_text(encoding="utf-8"))
    except (OSError, ValueError, IndexError) as error:
        fail(path, 1, f"cannot read facts: {error}")
        return {}
    if not isinstance(value, list) or len(value) % 2:
        fail(path, 1, "facts.sexp is not a plist")
        return {}
    facts = {}
    for key, entry in zip(value[0::2], value[1::2]):
        if not isinstance(key, str) or not key.startswith(":"):
            fail(path, 1, f"facts.sexp has a non-keyword key: {key!r}")
            return {}
        facts[key[1:].lower()] = entry
    return facts


def native_module_dirs():
    native = ROOT / "native"
    if not native.is_dir():
        return []
    return sorted(path.name for path in native.iterdir() if path.is_dir())


def asd_system_counts():
    """Count literal source/test defsystems the same way report.lisp classifies."""
    names = set()
    for asd in sorted(ROOT.rglob("*.asd")):
        parts = asd.relative_to(ROOT).parts
        if any(part in ASD_SKIP or part.startswith(".") for part in parts):
            continue
        text = asd.read_text(encoding="utf-8", errors="replace")
        names.update(DEFSYSTEM.findall(text))
    tests = {name for name in names
             if name.endswith("/tests") or name.endswith(".tests")}
    return len(names - tests), len(tests)


def check_facts_systems(facts):
    source, tests = asd_system_counts()
    for key, actual in (("source-systems", source), ("test-systems", tests)):
        claimed = facts.get(key)
        if claimed != actual:
            fail(FACTS, 1,
                 f"{key}={claimed} but .asd scan has {actual}; "
                 "run tools/report.lisp")


def check_facts_modules(facts):
    """The generated native module list must be the directories on disk."""
    modules = native_module_dirs()
    claimed = facts.get("native-modules")
    if not isinstance(claimed, list) or not all(
            isinstance(name, str) for name in claimed):
        fail(FACTS, 1,
             "facts.sexp has no :native-modules list; run tools/report.lisp")
        return
    if sorted(claimed) != modules:
        missing = sorted(set(modules) - set(claimed))
        extra = sorted(set(claimed) - set(modules))
        fail(FACTS, 1,
             f"native-modules stale (missing={missing}, extra={extra}); "
             "run tools/report.lisp")
    count = facts.get("native-directories")
    if count != len(modules):
        fail(FACTS, 1,
             f"native-directories={count} but native/ has {len(modules)} directories")


def check_count_claims(path, text, facts):
    for lineno, line in enumerate(text.splitlines(), 1):
        for pattern, key in COUNT_PATTERNS:
            for match in pattern.finditer(line):
                claimed = int(match.group(1).replace(",", ""))
                expected = facts.get(key)
                if not isinstance(expected, int):
                    fail(path, lineno,
                         f"facts.sexp has no {key} for count claim: {match.group(0)}")
                elif claimed != expected:
                    fail(path, lineno,
                         f"{key} claim {claimed} != facts.sexp {expected}: "
                         f"{match.group(0)}")


def check_declared_counts(path, text, patterns, expected):
    """Compare quoted counts against counts derived from the checkout."""
    for lineno, line in enumerate(text.splitlines(), 1):
        for pattern, key in patterns:
            for match in pattern.finditer(line):
                claimed = int(match.group(1).replace(",", ""))
                actual = expected.get(key)
                if not isinstance(actual, int):
                    fail(path, lineno,
                         f"no generated count for {key}: {match.group(0)}")
                elif claimed != actual:
                    fail(path, lineno,
                         f"{key} claim {claimed} != generated {actual}: "
                         f"{match.group(0)}")


def scenario_count():
    """The scenarios the current runner loads, counted from their source forms."""
    directory = ROOT / "eval" / "scenarios"
    count = 0
    for path in sorted(directory.glob("*.lisp")):
        count += len(SCENARIO_DEFINE.findall(
            path.read_text(encoding="utf-8", errors="replace")))
    for path in sorted(directory.glob("*.sexp")):
        count += len(SCENARIO_SEXP.findall(
            path.read_text(encoding="utf-8", errors="replace")))
    return count


def ab_task_count():
    path = ROOT / "eval" / "ab" / "tasks.json"
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, ValueError) as error:
        fail(path, 1, f"cannot read A/B tasks: {error}")
        return None
    tasks = value.get("tasks") if isinstance(value, dict) else None
    if not isinstance(tasks, list):
        fail(path, 1, "tasks.json has no tasks array")
        return None
    return len(tasks)


def history_markdown_count():
    try:
        with tarfile.open(HISTORY_ARCHIVE, "r:gz") as archive:
            return sum(
                1 for member in archive.getmembers()
                if member.isfile() and member.name.endswith(".md"))
    except (OSError, tarfile.TarError) as error:
        fail(HISTORY_ARCHIVE, 1, f"cannot read history archive: {error}")
        return None


def check_module_lists(path, text, facts):
    """README/architecture must quote the complete :native-modules list."""
    modules = facts.get("native-modules")
    if not isinstance(modules, list) or not all(
            isinstance(name, str) for name in modules):
        fail(path, 1, "facts.sexp has no :native-modules list")
        return
    expected = set(modules)
    found = 0
    for lineno, line in enumerate(text.splitlines(), 1):
        if ":native-modules" not in line:
            continue
        found += 1
        if "：" not in line:
            fail(path, lineno, ":native-modules claim has no module list")
            continue
        tail = line.split("：", 1)[1]
        claimed = {match.group(1) for match in SPAN.finditer(tail)}
        missing = sorted(expected - claimed)
        extra = sorted(claimed - expected)
        if missing:
            fail(path, lineno,
                 f"native module list is missing: {', '.join(missing)}")
        if extra:
            fail(path, lineno,
                 f"native module list names nonexistent modules: {', '.join(extra)}")
    if not found:
        fail(path, 1, "no :native-modules module list found")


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
    results = {}
    modules = []
    try:
        probe.write_text(f"[selftest]({marker})\n", encoding="utf-8")
        check_links(probe, probe.read_text(encoding="utf-8"))
        results["link"] = any(marker in failure for failure in failures)
        failures.clear()

        facts = {"test-systems": 118}
        probe.write_text("测试系统 999\n", encoding="utf-8")
        check_count_claims(probe, probe.read_text(encoding="utf-8"), facts)
        results["count"] = any("test-systems" in failure and "999" in failure
                               for failure in failures)
        failures.clear()

        probe.write_text(
            "| 模块清单 | 清单见 `:native-modules`：`agent`、`bogus` |\n",
            encoding="utf-8")
        check_module_lists(
            probe, probe.read_text(encoding="utf-8"),
            {"native-modules": ["agent", "session"]})
        results["module-list"] = any("bogus" in failure for failure in failures)
        failures.clear()

        modules = native_module_dirs()
        fake = {"native-modules": modules[:-1],
                "native-directories": len(modules) - 1}
        check_facts_modules(fake)
        results["facts-modules"] = any("native-modules" in failure
                                       for failure in failures)
        failures.clear()

        source, tests = asd_system_counts()
        check_facts_systems({"source-systems": source, "test-systems": tests + 1})
        results["facts-systems"] = any("test-systems" in failure
                                       for failure in failures)
        failures.clear()

        probe.write_text("当前 **999 条**，\n", encoding="utf-8")
        check_declared_counts(
            probe, probe.read_text(encoding="utf-8"),
            EVAL_COUNT_PATTERNS, {"scenarios": scenario_count()})
        results["eval-count"] = any("scenarios" in failure for failure in failures)
        failures.clear()

        probe.write_text("**999 份**历史\n", encoding="utf-8")
        check_declared_counts(
            probe, probe.read_text(encoding="utf-8"),
            HISTORY_COUNT_PATTERNS, {"history-archive": history_markdown_count()})
        results["history-count"] = any("history-archive" in failure
                                       for failure in failures)
        failures.clear()
    finally:
        if probe.exists():
            probe.unlink()
        failures.clear()
    caught = all(results.values()) and bool(modules)
    print("DOC-DRIFT-SELFTEST-OK" if caught else "DOC-DRIFT-SELFTEST-FAILED")
    if not caught:
        print("selftest results: " + repr(results))
    return 0 if caught else 1


def main():
    if "--self-test" in sys.argv:
        return self_test()
    facts = facts_as_dict()
    if facts:
        check_facts_modules(facts)
        check_facts_systems(facts)
    eval_expected = {"scenarios": scenario_count(), "ab-tasks": ab_task_count()}
    history_expected = {"history-archive": history_markdown_count()}
    for path in sorted(ROOT.rglob("*.md")):
        parts = path.relative_to(ROOT).parts
        if any(part in SKIP_PARTS for part in parts):
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        if is_frozen_snapshot(text):
            continue
        check_links(path, text)
        check_spans(path, text)
        if path.resolve() in LIVE_DOCS:
            check_count_claims(path, text, facts)
        if path.resolve() in MODULE_DOCS:
            check_module_lists(path, text, facts)
        if path.resolve() in EVAL_DOCS:
            check_declared_counts(
                path, text, EVAL_COUNT_PATTERNS, eval_expected)
    for path in sorted(HISTORY_DOCS):
        if not path.exists():
            continue
        check_declared_counts(
            path, path.read_text(encoding="utf-8"), HISTORY_COUNT_PATTERNS,
            history_expected)
    if failures:
        for line in failures:
            print(line)
        print(f"DOC-DRIFT-FAILED: {len(failures)} finding(s)")
        return 1
    print("DOC-DRIFT-OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
