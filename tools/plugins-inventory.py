#!/usr/bin/env python3
"""plugins-inventory.py --- V0 清单：system 是 plugin / service / library。

输入是仓库里的 `.asd` 与 `.lisp`。分类只用一个事实：该系统目录下的生产源码里
是否出现 `defplugin` / `defservice`。两者都没有的是 library；只有 defservice 的
是 service；有 defplugin 的是 plugin。目录下的 `tests/` 不参与判定。

输出 `tools/plugins-inventory.sexp`（机器可读）与 `docs/plugins-inventory.md`
（人读的摘要）。脚本不加载 ASDF，也不判断插件依赖顺序的合法性；那是 V1。
"""

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP = {"_reference", ".git", ".cache", "node_modules"}

DEFSYSTEM = re.compile(r'\(defsystem\s+"([^"]+)"', re.I)
DEFPLUGIN = re.compile(r'\((?:\w+:)?defplugin(?:-class)?\s+([^\s()]+)', re.I)
DEFSERVICE = re.compile(r'\((?:\w+:)?defservice\s+([^\s()]+)', re.I)
DEPENDS = re.compile(r':depends-on\s*\(([^)]*)\)', re.I | re.S)
QUOTED = re.compile(r'"([^"]+)"')


def walk_asd():
    for base, dirs, files in os.walk(ROOT):
        dirs[:] = [d for d in dirs if d not in SKIP]
        for name in files:
            if name.endswith(".asd"):
                yield os.path.join(base, name)


def system_names(text):
    return DEFSYSTEM.findall(text)


def lisp_sources(directory):
    for base, dirs, files in os.walk(directory):
        dirs[:] = [d for d in dirs if d not in SKIP and d != "tests"]
        for name in files:
            if name.endswith(".lisp"):
                yield os.path.join(base, name)


def read(path):
    with open(path, encoding="utf-8", errors="ignore") as stream:
        text = stream.read()
    # Strip line and block comments so a `(defservice foo …)` in prose is not a
    # service definition.
    text = re.sub(r"#\|.*?\|#", "", text, flags=re.S)
    return re.sub(r";.*$", "", text, flags=re.M)


def classify(asd_path, text):
    directory = os.path.dirname(asd_path)
    if os.path.abspath(directory) == os.path.abspath(ROOT):
        # The umbrella bundle has no sources of its own; scanning the repository
        # root would classify every plugin as part of it.
        return ":umbrella", [], [], []
    plugins, services = [], []
    for source in lisp_sources(directory):
        body = read(source)
        plugins.extend(name for name in DEFPLUGIN.findall(body) if name != "...")
        services.extend(name for name in DEFSERVICE.findall(body) if name != "...")
    if plugins:
        kind = ":plugin"
    elif services:
        kind = ":service"
    else:
        kind = ":library"
    deps = []
    match = DEPENDS.search(text)
    if match:
        deps = QUOTED.findall(match.group(1))
    return kind, deps, sorted(set(plugins)), sorted(set(services))


def main():
    entries = []
    test_systems = 0
    for asd in walk_asd():
        text = read(asd)
        names = system_names(text)
        if not names:
            continue
        test_names = [name for name in names if name.endswith("/tests")]
        test_systems += len(test_names)
        primary = [name for name in names if not name.endswith("/tests")]
        for name in primary:
            kind, deps, plugins, services = classify(asd, text)
            entries.append({
                "name": name,
                "kind": kind,
                "path": os.path.relpath(asd, ROOT),
                "depends_on": deps,
                "plugins": plugins,
                "services": services,
            })
    entries.sort(key=lambda entry: entry["name"])
    counts = {
        "systems": len(entries),
        "plugins": sum(1 for e in entries if e["kind"] == ":plugin"),
        "services": sum(1 for e in entries if e["kind"] == ":service"),
        "libraries": sum(1 for e in entries if e["kind"] == ":library"),
        "umbrellas": sum(1 for e in entries if e["kind"] == ":umbrella"),
        "test_systems": test_systems,
    }

    sexp = ["(:generated \"2026-11-16\"",
            " :counts (%s)" % " ".join(":%s %d" % (k, v) for k, v in counts.items()),
            " :systems ("]
    for entry in entries:
        sexp.append("  (:name %s :kind %s :path %s" % (
            '"%s"' % entry["name"], entry["kind"], '"%s"' % entry["path"]))
        sexp.append("   :depends-on (%s)" % " ".join('"%s"' % d for d in entry["depends_on"]))
        if entry["plugins"]:
            sexp.append("   :plugins (%s)" % " ".join('"%s"' % p for p in entry["plugins"]))
        if entry["services"]:
            sexp.append("   :services (%s)" % " ".join('"%s"' % s for s in entry["services"]))
        sexp.append("   )")
    sexp.append("  ))")
    with open(os.path.join(ROOT, "tools", "plugins-inventory.sexp"), "w") as stream:
        stream.write("\n".join(sexp) + "\n")

    lines = ["# 插件清单 V0（system → plugin / service / library）", "",
             "> 生成：`tools/plugins-inventory.py`（2026-11-16）。不加载 ASDF；分类只按",
             "> 生产源码里是否出现 `defplugin` / `defservice`。", "",
             "## 计数", "",
             "| 类别 | 数量 |", "|---|---|"]
    for key, label in (("systems", "system"), ("plugins", "plugin"),
                       ("services", "service"), ("libraries", "library"),
                       ("umbrellas", "umbrella"), ("test_systems", "test system")):
        lines.append("| %s | %d |" % (label, counts[key]))
    lines += ["", "## 实现清单", "", "| system | 类别 | 目录 | 插件名 | 服务名 |",
              "|---|---|---|---|---|"]
    for entry in entries:
        lines.append("| `%s` | %s | `%s` | %s | %s |" % (
            entry["name"], entry["kind"].lstrip(":"), entry["path"],
            ", ".join(entry["plugins"]) or "—", ", ".join(entry["services"]) or "—"))
    lines += ["", "## 说明", "",
              "- `plugin`：生产源码至少有一个 `defplugin`；`service`：只有 `defservice`；",
              "  两者都没有的是 `library`。",
              "- 目录下的 `tests/` 不参与分类；`/tests` system 单独计数。",
              "- 这个清单是切片 5 V0 的输入，不是 `defplugin` 重写的完成证明；",
              "  依赖顺序、scope 归属和热替换规则留给 V1。"]
    with open(os.path.join(ROOT, "docs", "plugins-inventory.md"), "w") as stream:
        stream.write("\n".join(lines) + "\n")

    print("systems=%d plugins=%d services=%d libraries=%d umbrellas=%d tests=%d" % (
        counts["systems"], counts["plugins"], counts["services"],
        counts["libraries"], counts["umbrellas"], counts["test_systems"]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
