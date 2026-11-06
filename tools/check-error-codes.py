#!/usr/bin/env python3
"""check-error-codes.py --- 错误投影的静态审计（切片 6 C0）。

只做两件可机器核对的事，不解析完整的 Lisp：

1. 每个直接继承 `harness.error` 的生产 condition 是否带 `:code`（在
   `:default-initargs` 里）或显式的 `:no-outcome`；
2. slice-owned 目录（`settings/`、`schemastery/`、`core/tools/`）里裸
   `(error "…")` 的数量。

默认只报告（退出 0）。`--strict` 时，缺失 code 的 condition 让脚本退出 1。
基线数字写在文件末尾，改动时同时改这一处。
"""

import argparse
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BARE_SLICE_DIRS = ("settings/", "schemastery/", "core/tools/")
BASELINE_CONDITIONS_WITHOUT_CODE = 17  # 17 个是带 code 的子类所继承的抽象基类
BASELINE_BARE_ERRORS = 5


def production_files():
    for path in glob.glob(os.path.join(ROOT, "**", "*.lisp"), recursive=True):
        if os.sep + "tests" + os.sep in path:
            continue
        yield path


def balanced_form(text, start):
    """TEXT[start] 是 '('；返回配平后的结束下标（含）。"""
    depth = 0
    index = start
    in_string = False
    while index < len(text):
        char = text[index]
        if in_string:
            if char == "\\":
                index += 2
                continue
            if char == '"':
                in_string = False
        elif char == '"':
            in_string = True
        elif char == ";":
            newline = text.find("\n", index)
            index = len(text) if newline < 0 else newline
            continue
        elif char == "(":
            depth += 1
        elif char == ")":
            depth -= 1
            if depth == 0:
                return index
        index += 1
    return len(text)


def condition_forms(text):
    for match in re.finditer(r"\(define-condition\s+([^\s()]+)\s*\(", text):
        start = match.start()
        end = balanced_form(text, start)
        yield match.group(1), text[start:end + 1]


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--strict", action="store_true", help="缺 code 时退出 1")
    args = parser.parse_args()

    missing = []
    bare = {}
    for path in production_files():
        text = open(path, encoding="utf-8", errors="ignore").read()
        for name, form in condition_forms(text):
            supers = form[: form.find(")")] if ")" in form else form
            if "harness.error" not in supers and "harness.errors" not in supers:
                continue
            if ":code" not in form and ":no-outcome" not in form:
                missing.append((os.path.relpath(path, ROOT), name))
        for prefix in BARE_SLICE_DIRS:
            if os.path.relpath(path, ROOT).startswith(prefix):
                count = len(re.findall(r'\(error\s+"', text))
                if count:
                    bare[os.path.relpath(path, ROOT)] = count

    print("直接继承 harness.error 的 condition：缺 code/no-outcome %d 个" % len(missing))
    for path, name in missing:
        print("  - %s: %s" % (path, name))
    total_bare = sum(bare.values())
    print("slice-owned 目录的裸 (error \"…\")：%d 处 / %d 个文件" % (total_bare, len(bare)))
    for path in sorted(bare):
        print("  - %s: %d" % (path, bare[path]))

    if args.strict and len(missing) > BASELINE_CONDITIONS_WITHOUT_CODE:
        print("\n=== ERROR-CODES-FAIL ===")
        return 1
    if len(missing) != BASELINE_CONDITIONS_WITHOUT_CODE:
        print("\n基线变化：更新 BASELINE_CONDITIONS_WITHOUT_CODE")
    print("\n=== ERROR-CODES-REPORT ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
