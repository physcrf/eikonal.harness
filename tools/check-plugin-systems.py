#!/usr/bin/env python3
"""check-plugin-systems.py --- V2 命名规则：每个 lifecycle plugin 属于唯一 system。

规则（docs/plugins-slice-plan.md V2）：
1. 每个生产源码里的 `defplugin-class` 必须能找到一个包含它的 ASDF system；
2. 若目录嵌套，取**最长目录前缀**的 system（子包优先于 umbrella）；
3. 同一 system 可以暂时有多个 lifecycle plugin，但报告出来，供 V4 拆分。

默认只报告；`--strict` 在“找不到 system”或“多个同长候选”时退出 1。
"""

import argparse
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP = {"_reference", ".git", "node_modules"}
DEFSYSTEM = re.compile(r'\(defsystem\s+"([^"]+)"', re.I)
DEFPLUGIN_CLASS = re.compile(r'\((?:\w+:)?defplugin-class\s+([^\s()]+)', re.I)


def read(path):
    with open(path, encoding="utf-8", errors="ignore") as stream:
        text = stream.read()
    text = re.sub(r"#\|.*?\|#", "", text, flags=re.S)
    return re.sub(r";.*$", "", text, flags=re.M)


def systems():
    found = []
    for base, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in SKIP]
        for name in files:
            if not name.endswith(".asd"):
                continue
            path = os.path.join(base, name)
            for system in DEFSYSTEM.findall(read(path)):
                if system.endswith("/tests"):
                    continue
                found.append((system, os.path.abspath(base)))
    return found


def containing_system(path, all_systems):
    path = os.path.abspath(path)
    candidates = [(system, directory) for system, directory in all_systems
                  if path == directory or path.startswith(directory + os.sep)]
    if not candidates:
        return None, []
    longest = max(len(directory) for _, directory in candidates)
    best = [system for system, directory in candidates if len(directory) == longest]
    return best[0] if len(best) == 1 else None, best


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--strict", action="store_true")
    args = parser.parse_args()

    all_systems = systems()
    by_system = {}
    missing = []
    ambiguous = []
    for base, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in SKIP and d != "tests"]
        for name in files:
            if not name.endswith(".lisp"):
                continue
            path = os.path.join(base, name)
            for plugin in DEFPLUGIN_CLASS.findall(read(path)):
                if plugin == "...":
                    continue
                system, candidates = containing_system(path, all_systems)
                if system is None and not candidates:
                    missing.append((plugin, os.path.relpath(path, ROOT)))
                elif system is None:
                    ambiguous.append((plugin, os.path.relpath(path, ROOT), candidates))
                else:
                    by_system.setdefault(system, []).append((plugin, os.path.relpath(path, ROOT)))

    print("lifecycle plugin: %d 个，分布在 %d 个 system"
          % (sum(len(v) for v in by_system.values()), len(by_system)))
    for system in sorted(by_system):
        entries = by_system[system]
        if len(entries) > 1:
            print("  %s: %d 个（%s）" % (system, len(entries),
                                        ", ".join(plugin for plugin, _ in entries)))
    for plugin, path in missing:
        print("  ERROR 无 system: %s (%s)" % (plugin, path))
    for plugin, path, candidates in ambiguous:
        print("  ERROR 多个候选: %s (%s) -> %s"
              % (plugin, path, ", ".join(candidates)))
    if args.strict and (missing or ambiguous):
        print("\n=== PLUGIN-SYSTEMS-FAIL ===")
        return 1
    print("\n=== PLUGIN-SYSTEMS-OK ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
