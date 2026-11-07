#!/usr/bin/env python3
"""check-restarts.py --- restart 词汇表与代码的一致性检查（切片 6）。

`docs/condition-outcome.md` §5 把 image 内的 restart 名与跨界的 recovery 名
钉成一张表。本脚本从生产源码里提取每个 `restart-case` 的 clause 名，要求：

  1. 至少 N 条 restart（N = 5，roadmap §7 的出口）；
  2. 代码里的名字集合 == 文档表里的名字集合（多一个 = 没有 recovery 映射的
     私有恢复点；少一个 = 文档承诺了代码没有的恢复选择）；
  3. 没有重名；
  4. 至少一个**生产** `handler-bind` 挂在 `tool-call-failed` 或
     `tool-approval-refused` 上——否则 restart 只有测试在用，接缝永远不被验证
     （2026-11-07 评估：生产 handler-bind 为 0；P1 已把 registry 的 recovery
     policy 改成真正的 handler）。

判据按 **restart 条目（clause）** 计：一个 `restart-case` 可以带多条 clause，
形式数量不是恢复选择的数量。当前 5 条分布在 2 个 `restart-case` 里。

退出码：0 一致；1 有差异。
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
EIKONAL = ROOT.parent / "eikonal"
DOC = ROOT / "docs" / "condition-outcome.md"
SKIP = {"tests", "docs", ".git", ".qlot", "vendor", "_reference"}
MIN_RESTARTS = 5
DOC_ROW = re.compile(r"^\|\s*`([a-z][a-z0-9-]*)`\s*\|\s*`:[a-z][a-z0-9-]*`\s*\|")
CONDITION_HANDLER = re.compile(
    r"\(handler-bind\s*\(\s*\(\s*"
    r"(?:[A-Za-z0-9._-]+:+)?(tool-call-failed|tool-approval-refused)\b")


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


def code_spans(text: str):
    """(START . END) spans of strings and comments, so prose is not counted as code."""
    spans = []
    index = 0
    while index < len(text):
        char = text[index]
        if char == '"':
            end = skip_string(text, index)
            spans.append((index, end))
            index = end
        elif char == ";":
            end = skip_comment(text, index)
            spans.append((index, end))
            index = end
        else:
            index += 1
    return spans


def in_spans(index: int, spans) -> bool:
    return any(start <= index < end for start, end in spans)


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


def sibling_handler_sites(root):
    """The handler-bind sites in ROOT, or NIL when ROOT is not checked out."""
    if not root.exists():
        return None
    found = []
    for path in root.rglob("*.lisp"):
        if any(part in SKIP for part in path.relative_to(root).parts):
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        spans = code_spans(text)
        for match in CONDITION_HANDLER.finditer(text):
            if not in_spans(match.start(), spans):
                found.append((str(path.relative_to(root)),
                              text[:match.start()].count("\n") + 1,
                              match.group(1)))
    return found


def main() -> int:
    sites = []
    handlers = []
    for path in source_files():
        text = path.read_text(encoding="utf-8", errors="replace")
        spans = code_spans(text)
        for match in CONDITION_HANDLER.finditer(text):
            if not in_spans(match.start(), spans):
                handlers.append((str(path.relative_to(ROOT)),
                                 text[:match.start()].count("\n") + 1,
                                 match.group(1)))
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
    if not handlers:
        problems.append("没有生产 handler-bind 挂 tool-call-failed/tool-approval-refused；"
                        "restart 只有测试在用")
    eikonal_handlers = sibling_handler_sites(EIKONAL)
    if eikonal_handlers is not None and not eikonal_handlers:
        problems.append("eikonal 侧没有生产 handler-bind 挂 "
                        "tool-call-failed/tool-approval-refused")

    for path, line, clauses in sites:
        print("%s:%d  %s" % (path, line, ", ".join(clauses)))
    for path, line, condition in handlers:
        print("%s:%d  handler-bind %s" % (path, line, condition))
    if eikonal_handlers is None:
        print("eikonal checkout absent; cross-repo handler not checked")
    else:
        for path, line, condition in eikonal_handlers:
            print("eikonal/%s:%d  handler-bind %s" % (path, line, condition))
    print("restart 条目 %d 条，分布在 %d 个 restart-case 里；文档表 %d 条；"
          "生产 handler-bind %d 处（eikonal %s）"
          % (len(actual), len(sites), len(documented), len(handlers),
             "absent" if eikonal_handlers is None else len(eikonal_handlers)))
    for problem in problems:
        print("  - " + problem)

    if problems:
        print("\n=== RESTARTS-FAIL ===")
        return 1
    print("\n=== RESTARTS-OK ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
