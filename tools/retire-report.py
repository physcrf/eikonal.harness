#!/usr/bin/env python3
"""retire-report.py --- RETIRE 删除候选的可复跑清单。

四桶清单是分类真源；本脚本只把 RETIRE 的 37 个系统按删除候选分组，
给出行数、伞归属、生产依赖（谁 depends-on 它）和最后改动日期，供删除批次
排序。不判定「能不能删」——那需要产品判断；它只把事实摆出来。

    tools/retire-report.py            # 人读表格
    tools/retire-report.py --markdown # 可直接贴进文档
"""
from __future__ import annotations

import glob
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUCKETS = os.path.join(ROOT, "tools", "lisp-ification-buckets.sexp")
UMBRELLAS = ("eikonal.harness.asd", "eikonal.harness.host.asd")

GROUPS = (
    ("experimental", ("experimental/",), "上游旁路功能，eikonal 不装挂"),
    ("plugin-market", ("boot/plugin-manager/", "boot/plugin-compatibility/",
                       "boot/config-editor/", "boot/hmr/", "boot/cmdline/",
                       "util/plugin-detail/", "util/plugin-market-index/"),
     "面向 npm / 外部客户端的插件市场与配置编辑器"),
    ("external-clients", ("api/", "apps/cli/", "acp/acp/", "boot/minimal-driver/"),
     "进程外宿主；eikonal 同进程直连"),
)


def system_definitions():
    systems = {}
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
            depends = [re.sub(r"^eikonal\.harness\.?", "", dep)
                       for dep in re.findall(r'"([^"]+)"', dep_match.group(1))]
        systems[name] = {"directory": directory, "depends": depends}
    return systems


def retire_systems():
    text = re.sub(r";.*", "", open(BUCKETS, encoding="utf-8").read())
    match = re.search(r":RETIRE\s*\(", text)
    start = match.end() - 1
    depth = 0
    for index in range(start, len(text)):
        if text[index] == "(":
            depth += 1
        elif text[index] == ")":
            depth -= 1
            if depth == 0:
                return re.findall(r'"([^"]+)"', text[start:index])
    raise SystemExit("buckets: :RETIRE 段不配平")


def loc(directory):
    return sum(len(open(path, encoding="utf-8", errors="ignore").readlines())
               for path in glob.glob(os.path.join(directory, "**", "*.lisp"),
                                     recursive=True)
               if os.sep + "tests" + os.sep not in path)


def umbrella_of(system, systems):
    "Which umbrella bundles SYSTEM: main, host, both, or none."
    directory = systems[system]["directory"]
    names = []
    for path in glob.glob(os.path.join(directory, "*.asd")):
        body = open(path, encoding="utf-8", errors="ignore").read()
        match = re.search(r'\(defsystem\s+"([^"]+)"', body)
        if match:
            names.append(match.group(1))
    labels = []
    for umbrella, label in (("eikonal.harness.asd", "main"),
                            ("eikonal.harness.host.asd", "host")):
        body = open(os.path.join(ROOT, umbrella), encoding="utf-8",
                    errors="ignore").read()
        if any('"%s"' % name in body for name in names):
            labels.append(label)
    return "/".join(labels) or "—"


def last_commit(directory):
    result = subprocess.run(["git", "log", "-1", "--format=%cs", "--", directory],
                            cwd=ROOT, capture_output=True, text=True)
    return result.stdout.strip() or "—"


def group_of(directory):
    relative = os.path.relpath(directory, ROOT) + "/"
    for name, prefixes, _ in GROUPS:
        if any(relative.startswith(prefix) for prefix in prefixes):
            return name
    return "other"


def main():
    markdown = "--markdown" in sys.argv
    systems = system_definitions()
    reverse = {}
    for name, definition in systems.items():
        for dependency in definition["depends"]:
            reverse.setdefault(dependency, []).append(name)
    rows = []
    for system in retire_systems():
        definition = systems[system]
        directory = definition["directory"]
        dependents = sorted(dep for dep in reverse.get(system, [])
                            if dep != system)
        rows.append({
            "system": system,
            "group": group_of(directory),
            "loc": loc(directory),
            "umbrella": umbrella_of(system, systems),
            "dependents": ", ".join(dependents) or "—",
            "date": last_commit(directory),
        })
    rows.sort(key=lambda row: (row["group"], -row["loc"]))
    labels = {name: (name, note) for name, _, note in GROUPS}
    labels["other"] = ("other", "其余 RETIRE")
    for group in [name for name, _, _ in GROUPS] + ["other"]:
        members = [row for row in rows if row["group"] == group]
        if not members:
            continue
        label, note = labels[group]
        total = sum(row["loc"] for row in members)
        print("\n## %s（%d 个 / %d 行）\n" % (label, len(members), total)
              if markdown else "\n== %s：%d 个 / %d 行 — %s" %
              (label, len(members), total, note))
        if markdown:
            print("> %s\n" % note)
            print("| 系统 | 行数 | 伞 | 生产依赖者 | 最后改动 |")
            print("|---|---|---|---|---|")
            for row in members:
                print("| `%s` | %d | %s | %s | %s |" %
                      (row["system"], row["loc"], row["umbrella"],
                       row["dependents"], row["date"]))
        else:
            for row in members:
                print("  %-45s %5d  %-5s users:%s  %s" %
                      (row["system"], row["loc"], row["umbrella"],
                       row["dependents"], row["date"]))
    total = sum(row["loc"] for row in rows)
    print("\n合计 %d 个 / %d 行" % (len(rows), total))
    return 0


if __name__ == "__main__":
    sys.exit(main())
