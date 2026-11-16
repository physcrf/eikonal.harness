#!/usr/bin/env python3
"""check-lisp-ification-buckets.py --- 四桶分类与目录树的一致性检查。

`tools/lisp-ification-buckets.sexp` 是唯一真源；本检查保证它和 `.asd` 目录树不漂：

  1. 每个有源码的系统恰好属于 KEEP / PORTED / RETIRE 之一；
  2. PENDING-REVIEW 的每一项都已分桶（它是跨桶的待核标记，不是第四个桶）；
  3. :SYSTEMS 的声明值等于实际系统数。

用法：

    tools/check-lisp-ification-buckets.py            # 只检查，失败退出 1
    tools/check-lisp-ification-buckets.py --loc      # 顺带打印各桶行数
    tools/check-lisp-ification-buckets.py --list     # 打印分桶清单

改动分类后直接改 `.sexp`，不要在本脚本里加特例。
"""

import argparse
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUCKETS = os.path.join(ROOT, "tools", "lisp-ification-buckets.sexp")
# PORTED is the 2026-11-16 rename of WRAP: port-kept systems whose public API
# and wire contract stay fixed; internal objectification stops where the six
# slices left it. It is a regression bucket, not a migration work queue.
BUCKET_NAMES = ("KEEP", "PORTED", "RETIRE")


def system_definitions():
    """有源码的生产 ASDF 系统：名字 -> 目录与声明的 :depends-on。

    /tests、两个伞、宿主 .asd 都不在这里：它们不是分桶对象，测试依赖 RETIRE
    系统是合法的（冻结只约束生产代码）。"""
    seen = {}
    for asd in glob.glob(os.path.join(ROOT, "**", "*.asd"), recursive=True):
        if os.sep + "tests" + os.sep in asd or asd.endswith(".host.asd"):
            continue
        directory = os.path.dirname(asd)
        if directory == ROOT:
            continue
        text = open(asd, encoding="utf-8", errors="ignore").read()
        match = re.search(r'\(defsystem\s+"([^"]+)"', text)
        if not match or match.group(1).endswith("/tests"):
            continue
        name = re.sub(r"^eikonal\.harness\.?", "", match.group(1))
        depends = []
        dep_match = re.search(r":depends-on\s*\(([^)]*)\)", text)
        if dep_match:
            depends = [
                re.sub(r"^eikonal\.harness\.?", "", dependency)
                for dependency in re.findall(r'"([^"]+)"', dep_match.group(1))
            ]
        seen[name] = {"directory": directory, "depends": depends}
    return seen


def harness_systems():
    """有源码的 ASDF 系统：目录下有 .asd、不是 /tests、不是两个伞。"""
    return {name: definition["directory"] for name, definition in system_definitions().items()}


def parse_buckets():
    text = open(BUCKETS, encoding="utf-8").read()
    text = re.sub(r";.*", "", text)
    result = {}
    for name in BUCKET_NAMES + ("PENDING-REVIEW",):
        match = re.search(r":%s\s*\(" % re.escape(name), text)
        if not match:
            sys.exit("buckets: 缺少 :%s 段" % name)
        # 从该段的左括号开始做括号配平，避免把后续段吃进来。
        start = match.end() - 1
        depth = 0
        for index in range(start, len(text)):
            if text[index] == "(":
                depth += 1
            elif text[index] == ")":
                depth -= 1
                if depth == 0:
                    result[name] = re.findall(r'"([^"]+)"', text[start:index])
                    break
        else:
            sys.exit("buckets: :%s 段的括号不配平" % name)
    declared = re.search(r":SYSTEMS\s+(\d+)", text)
    result["_SYSTEMS"] = int(declared.group(1)) if declared else None
    retire_loc = re.search(r":RETIRE-LOC\s+(\d+)", text)
    result["_RETIRE_LOC"] = int(retire_loc.group(1)) if retire_loc else None
    return result


def loc_of(directory):
    return sum(
        len(open(path, encoding="utf-8", errors="ignore").readlines())
        for path in glob.glob(os.path.join(directory, "**", "*.lisp"), recursive=True)
        if os.sep + "tests" + os.sep not in path
    )


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--loc", action="store_true", help="打印各桶源码行数")
    parser.add_argument("--list", action="store_true", help="打印分桶清单")
    args = parser.parse_args()

    definitions = system_definitions()
    systems = {name: definition["directory"] for name, definition in definitions.items()}
    buckets = parse_buckets()
    problems = []

    if buckets["_SYSTEMS"] is not None and buckets["_SYSTEMS"] != len(systems):
        problems.append(
            ":SYSTEMS 声明 %d，实际 %d" % (buckets["_SYSTEMS"], len(systems))
        )

    owner = {}
    for name in BUCKET_NAMES:
        for system in buckets[name]:
            if system in owner:
                problems.append("%s 同时属于 %s 与 %s" % (system, owner[system], name))
            owner[system] = name
            if system not in systems:
                problems.append("%s 属于 %s，但目录树里没有这个系统" % (system, name))

    unclassified = sorted(set(systems) - set(owner))
    for system in unclassified:
        problems.append("%s 未分类" % system)

    for system in buckets["PENDING-REVIEW"]:
        if system not in owner:
            problems.append("PENDING-REVIEW 的 %s 未分类" % system)

    for name in BUCKET_NAMES:
        members = buckets[name]
        line = "%-7s %3d 个系统" % (name, len(members))
        if args.loc:
            line += " %8d 行（不含测试）" % sum(loc_of(systems[s]) for s in members if s in systems)
        print(line)
    print("PENDING %3d 个待核（不占桶）" % len(buckets["PENDING-REVIEW"]))

    # 冻结 RETIRE：切片期间不改它、不新增依赖，行数只减不增。
    retire = set(buckets["RETIRE"])
    retire_loc = sum(
        loc_of(systems[system]) for system in retire if system in systems
    )
    budget = buckets["_RETIRE_LOC"]
    print(
        "RETIRE 冻结 %6d 行 / 预算 %s"
        % (retire_loc, budget if budget is not None else "（未声明）")
    )
    if budget is None:
        problems.append(":RETIRE-LOC 未声明，无法校验冻结预算")
    elif retire_loc > budget:
        problems.append(
            "RETIRE 行数 %d 超过冻结预算 %d" % (retire_loc, budget)
        )
    for name, definition in definitions.items():
        if name in retire:
            continue
        if name not in buckets["KEEP"] and name not in buckets["PORTED"]:
            continue
        for dependency in definition["depends"]:
            if dependency in retire:
                problems.append(
                    "%s:depends-on 了 RETIRE 系统 %s" % (name, dependency)
                )

    if args.list:
        for name in BUCKET_NAMES:
            print("\n[%s]" % name)
            for system in sorted(buckets[name]):
                print("  " + system)

    if problems:
        print("\n=== 四桶分类不一致 ===")
        for problem in problems:
            print("  - " + problem)
        return 1
    print("\n=== BUCKETS-OK ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
