#!/usr/bin/env python3
"""check-restarts.py --- restart 词汇表与代码的一致性检查（切片 6）。

`docs/condition-outcome.md` §5 把 image 内的 restart 名与跨界的 recovery 名
钉成一张表。本脚本从生产源码里提取每个 `restart-case` 的 clause 名，要求：

  1. 至少 N 条 restart（N = 5，roadmap §7 的出口）；
  2. 代码里的名字集合 == 文档表里的名字集合（多一个 = 没有 recovery 映射的
     私有恢复点；少一个 = 文档承诺了代码没有的恢复选择）；
  3. 没有重名。

判据按 **restart 条目（clause）** 计：一个 `restart-case` 可以带多条 clause，
形式数量不是恢复选择的数量。当前 5 条分布在 2 个 `restart-case` 里。

退出码：0 一致；1 有差异。
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DOC = ROOT / "docs" / "condition-outcome.md"
SKIP = {"tests", "docs", ".git", ".qlot", "vendor", "_reference"}
MIN_RESTARTS = 5
DOC_ROW = re.compile(r"^\|\s*`([a-z][a-z0-9-]*)`\s*\|\s*`:[a-z][a-z0-9-]*`\s*\|")


def skip_string(text: str, index: int) -> int:
    index += 1
    while index < len(text):
        if text[index] == "\\":
            index += 2
            continue
        if text[index] == '"':
            return index + 1
        index += 1
    return index


def skip_comment(text: str, index: int) -> int:
    newline = text.find("\n", index)
    return len(text) if newline < 0 else newline + 1


def form_end(text: str, index: int) -> int:
    """INDEX points at '('; answer the matching ')' (or len on imbalance)."""
    depth = 0
    while index < len(text):
        char = text[index]
        if char == '"':
            index = skip_string(text, index)
            continue
        if char == ";":
            index = skip_comment(text, index)
            continue
        if char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                return index
        index += 1
    return index


def top_level_forms(text: str, start: int, end: int):
    """Yield (start, end) for each form directly inside (START .. END)."""
    index = start + 1
    while index < end:
        char = text[index]
        if char in " \t\n\r":
            index += 1
            continue
        if char == ";":
            index = skip_comment(text, index)
            continue
        if char == '"':
            index = skip_string(text, index)
            continue
        if char == "(":
            form_close = form_end(text, index)
            yield index, form_close
            index = form_close + 1
        else:
            index += 1


def documented_restarts():
    names = []
    for line in DOC.read_text(encoding="utf-8").splitlines():
        match = DOC_ROW.match(line)
        if match:
            names.append(match.group(1))
    return names


def source_files():
    for path in ROOT.rglob("*.lisp"):
        if any(part in SKIP for part in path.relative_to(ROOT).parts):
            continue
        yield path


def main() -> int:
    sites = []
    for path in source_files():
        text = path.read_text(encoding="utf-8", errors="replace")
        for match in re.finditer(r"\(restart-case\b", text):
            start = match.start()
            end = form_end(text, start)
            clauses = []
            for offset, (form_start, form_close) in enumerate(
                    top_level_forms(text, start, end)):
                if offset == 0:
                    continue  # the protected form
                name = re.match(r"\(\s*([^\s()]+)", text[form_start:form_close])
                clauses.append(name.group(1) if name else "?")
            line = text[:start].count("\n") + 1
            sites.append((str(path.relative_to(ROOT)), line, clauses))

    actual = [name for _, _, clauses in sites for name in clauses]
    documented = documented_restarts()
    problems = []

    if len(actual) < MIN_RESTARTS:
        problems.append("restart 条目 %d < %d" % (len(actual), MIN_RESTARTS))
    duplicates = sorted({name for name in actual if actual.count(name) > 1})
    if duplicates:
        problems.append("重名 restart: " + ", ".join(duplicates))
    missing = sorted(set(documented) - set(actual))
    if missing:
        problems.append("文档有、代码没有: " + ", ".join(missing))
    undocumented = sorted(set(actual) - set(documented))
    if undocumented:
        problems.append("代码有、文档没有: " + ", ".join(undocumented))

    for path, line, clauses in sites:
        print("%s:%d  %s" % (path, line, ", ".join(clauses)))
    print("restart 条目 %d 条，分布在 %d 个 restart-case 里；文档表 %d 条"
          % (len(actual), len(sites), len(documented)))
    for problem in problems:
        print("  - " + problem)

    if problems:
        print("\n=== RESTARTS-FAIL ===")
        return 1
    print("\n=== RESTARTS-OK ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
