#!/usr/bin/env python3
"""check-package-internals.py --- 跨包内部符号（`pkg::sym`）的边界。

`docs/package-api.md` 定的规则：**生产代码不得跨包引用自家代码的内部符号**；
测试可以（它们是白盒的），但数量走棘轮，只降不升；第三方包的内部符号
（`sb-posix::`、`chunga::` 这类）单独允许。

两种模式：

    tools/check-package-internals.py --production   # 生产：除 allowlist 外必须为 0
    tools/check-package-internals.py --tests        # 测试：计数不超过预算
    tools/check-package-internals.py --update       # 按当前测试实测重写预算

实现：按文件里的 `(in-package ...)` 跟踪当前包，抓 `PKG::SYM`，只把
「自家包之间」的引用算违规。自家包 = `eikonal.*`、`cordis`、`schemastery`、
`cordis-loader/*`。
"""

from __future__ import annotations

import argparse
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP = {"docs", ".git", ".qlot", "vendor", "_reference", "tools", ".scratch-home",
        "_harness-fasl"}
ALLOW = os.path.join(ROOT, "tools", "package-internals.allow")
BUDGET = os.path.join(ROOT, "tools", "package-internals.budget")
OWN_PACKAGES = {"CORDIS", "SCHEMASTERY", "CORDIS-LOADER/CONFIG"}

IN_PACKAGE = re.compile(r"\(in-package\s+#?:?([^\s()]+)", re.IGNORECASE)
REFERENCE = re.compile(
    r"\b([A-Za-z][A-Za-z0-9.*+<>=!?/-]*)::([A-Za-z0-9*+<>=!?./-]+)")


def files(include_tests: bool) -> list[str]:
    out = []
    for path in glob.glob(os.path.join(ROOT, "**", "*.lisp"), recursive=True):
        parts = os.path.relpath(path, ROOT).split(os.sep)
        if any(part in SKIP for part in parts):
            continue
        in_tests = "tests" in parts
        if include_tests != in_tests:
            continue
        out.append(path)
    return sorted(out)


def own_package(name: str) -> bool:
    upper = name.upper()
    return upper.startswith("EIKONAL.") or upper in OWN_PACKAGES


def references(path: str):
    """Yield (line, package, symbol, current-package) for cross-package `::`."""
    text = open(path, encoding="utf-8", errors="ignore").read()
    marks = [(match.start(), match.group(1).upper().split(":")[-1])
             for match in IN_PACKAGE.finditer(text)]
    current = None
    for match in REFERENCE.finditer(text):
        package = match.group(1).upper().split(":")[-1]
        for position, name in marks:
            if position < match.start():
                current = name
        if current is None or package == current:
            continue
        if not own_package(package):
            continue
        line = text[:match.start()].count("\n") + 1
        yield line, match.group(0), current


def read_allow() -> dict[tuple[str, str], str]:
    allowed = {}
    if not os.path.exists(ALLOW):
        return allowed
    for line in open(ALLOW, encoding="utf-8"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        entry, _, reason = line.partition("#")
        path, _, token = entry.strip().partition(":")
        if path and token:
            allowed[(path.strip(), token.strip())] = reason.strip()
    return allowed


def read_budget() -> int:
    if not os.path.exists(BUDGET):
        return 10**9
    for line in open(BUDGET, encoding="utf-8"):
        line = line.strip()
        if line.startswith("tests"):
            return int(line.split()[1])
    return 10**9


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser()
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--production", action="store_true")
    group.add_argument("--tests", action="store_true")
    group.add_argument("--update", action="store_true")
    group.add_argument("--report", action="store_true")
    args = parser.parse_args(argv)

    if args.update:
        count = sum(1 for path in files(include_tests=True)
                    for _ in references(path))
        open(BUDGET, "w", encoding="utf-8").write(
            "# tools/package-internals.budget --- 测试里跨包内部引用的棘轮\n"
            "# 只允许下降；--update 只在确实删减后使用。\n"
            f"tests {count}\n")
        print(f"package-internals: 预算已写为 {count}")
        return 0

    if args.tests:
        count = sum(1 for path in files(include_tests=True)
                    for _ in references(path))
        budget = read_budget()
        if count > budget:
            print(f"package-internals: 测试跨包内部引用 {count}，预算 {budget}")
            return 1
        print(f"package-internals: OK（测试跨包内部引用 {count} / 预算 {budget}）")
        return 0

    allowed = read_allow()
    seen = set()
    violations = []
    for path in files(include_tests=False):
        relative = os.path.relpath(path, ROOT)
        for line, token, current in references(path):
            seen.add((relative, token))
            if (relative, token) in allowed:
                continue
            violations.append((relative, line, token, current))

    if args.report:
        for item in violations:
            print("  %s:%d %s (in %s)" % item)
        print(f"package-internals: {len(violations)} 处生产跨包内部引用")
        return 0

    stale = sorted(set(allowed) - seen)
    if violations:
        print(f"package-internals: {len(violations)} 处生产跨包内部引用")
        for path, line, token, current in violations:
            print(f"  {path}:{line} {token} (in {current})")
        print("改成导出符号（pkg:name），或在 tools/package-internals.allow 登记理由。")
        return 1
    if stale:
        print(f"package-internals: allowlist 有 {len(stale)} 条已不再成立")
        for path, token in stale:
            print(f"  {path}: {token}")
        return 1
    print(f"package-internals: OK（生产 0 处跨包内部引用，{len(allowed)} 条已登记）")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
