#!/usr/bin/env python3
"""check-plist-boundary.py --- 迁移切片的 plist 棘轮。

`docs/plist-boundary.md` 定的规则是「内部对象，边界 codec」。本脚本不解析 Lisp，
只对**迁移切片拥有的路径**做两个可数的代理指标：

  getf          读 plist 的次数（`(getf `）
  plist-literal 就地构造 plist 的次数（`(list :kw`）

每个路径前缀在 `tools/plist-boundary.budget` 里有一份预算，等于切片开工时的实测值。
只允许下降：任何一项超过预算就失败。切片出口的「getf 减半」因此是可见的、可复跑的。

预算只管迁移切片；其余目录只打印、不判定——它们是 Keep 桶，本来就有合法的 plist 用途
（JSON 对象读取、协议栈、schema 投影）。

用法：

    tools/check-plist-boundary.py             # 判定（超预算退出 1）
    tools/check-plist-boundary.py --report    # 只打印，不判定
    tools/check-plist-boundary.py --update    # 按当前实测重写预算（只在删减后允许）
"""

import argparse
import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BUDGET = os.path.join(ROOT, "tools", "plist-boundary.budget")

# 迁移切片拥有的路径前缀 → 切片名。增删前缀等于改契约，走 docs/plist-boundary.md。
SLICES = [
    ("core/tools/", "1-tools"),
    # The tool suites a slice migrates, named narrowly: web-fetch-http and the
    # other providers beside them are KEEP and keep their legal plist reads.
    ("web/tool-web/", "1-tools"),
    ("fs/tool-fs/", "1-tools"),
    ("shell/tool-bash/", "1-tools"),
    ("core/session/", "2-events"),
    ("session/", "2-events"),
    ("llm/", "3-messages"),
    ("core/agent-loop/", "4-agent-loop"),
    ("core/agent/", "4-agent-loop"),
    ("cordis/", "5-plugins"),
    ("boot/", "5-plugins"),
    ("settings/", "6-config-errors"),
    ("schemastery/", "6-config-errors"),
]

GETF = re.compile(r"\(getf ")
PLIST = re.compile(r"\(list :[a-z]")
BOUNDARY = re.compile(r"\(json-object-field\b")


def strip_code(text):
    """TEXT with comments and string literals blanked out, newlines kept.

    The old count included a `(getf ` written in a comment or a docstring; the
    ratchet is supposed to measure code, and a comment cannot be "migrated".
    """
    out = list(text)
    index = 0
    while index < len(text):
        char = text[index]
        if char == ";":
            newline = text.find("\n", index)
            end = len(text) if newline < 0 else newline
        elif text.startswith("#|", index):
            depth = 1
            end = index + 2
            while end < len(text) and depth:
                if text.startswith("#|", end):
                    depth += 1
                    end += 2
                elif text.startswith("|#", end):
                    depth -= 1
                    end += 2
                else:
                    end += 1
        elif char == '"':
            end = index + 1
            while end < len(text):
                if text[end] == "\\":
                    end += 2
                    continue
                if text[end] == '"':
                    end += 1
                    break
                end += 1
        else:
            index += 1
            continue
        for position in range(index, end):
            if out[position] != "\n":
                out[position] = " "
        index = end
    return "".join(out)


def measure(prefix, counts):
    for path in glob.glob(os.path.join(ROOT, prefix, "**", "*.lisp"), recursive=True):
        if os.sep + "tests" + os.sep in path:
            continue
        text = strip_code(open(path, encoding="utf-8", errors="ignore").read())
        counts["getf"] += len(GETF.findall(text))
        counts["plist"] += len(PLIST.findall(text))
        counts["boundary"] += len(BOUNDARY.findall(text))
    return counts


def read_budget():
    if not os.path.exists(BUDGET):
        return {}
    budget = {}
    for line in open(BUDGET, encoding="utf-8"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        parts = line.split()
        prefix, getf, plist = parts[:3]
        boundary = int(parts[3]) if len(parts) > 3 else None
        budget[prefix] = {"getf": int(getf), "plist": int(plist),
                          "boundary": boundary}
    return budget


def write_budget(rows):
    lines = [
        "# tools/plist-boundary.budget --- 迁移切片的 plist 棘轮预算",
        "#",
        "# 每行：路径前缀  当前 getf 数  当前 plist 构造数  当前 json-object-field 数",
        "# getf/plist 只数代码（注释与字符串已剔除）；json-object-field 是同一查找的",
        "# 换名，计入棘轮。只允许下降；--update 只在确实删减后使用。",
        "",
    ]
    for prefix, counts in sorted(rows.items()):
        lines.append("%-16s %5d %5d %5d" % (prefix, counts["getf"],
                                          counts["plist"], counts["boundary"]))
    open(BUDGET, "w", encoding="utf-8").write("\n".join(lines) + "\n")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--report", action="store_true", help="只打印，不判定")
    parser.add_argument("--update", action="store_true", help="按当前实测重写预算")
    args = parser.parse_args()

    budget = read_budget()
    current = {}
    for prefix, _slice in SLICES:
        current[prefix] = measure(prefix, {"getf": 0, "plist": 0, "boundary": 0})

    if args.update:
        write_budget(current)
        print("已按当前实测重写 %s" % os.path.relpath(BUDGET, ROOT))
        return 0

    failures = []
    print("%-16s %-10s %6s %6s %9s" % ("路径前缀", "切片", "getf", "plist", "boundary"))
    for prefix, slice_name in SLICES:
        now = current[prefix]
        base = budget.get(prefix, {"getf": now["getf"], "plist": now["plist"],
                                   "boundary": now["boundary"]})
        base_boundary = base.get("boundary")
        if base_boundary is None:
            base_boundary = now["boundary"]
        delta_g = now["getf"] - base["getf"]
        delta_p = now["plist"] - base["plist"]
        delta_b = now["boundary"] - base_boundary
        print(
            "%-16s %-10s %6d %6d %9d  %s"
            % (
                prefix,
                slice_name,
                now["getf"],
                now["plist"],
                now["boundary"],
                "超预算 +%d/+%d/+%d" % (delta_g, delta_p, delta_b)
                if (delta_g > 0 or delta_p > 0 or delta_b > 0) else "ok",
            )
        )
        if delta_g > 0 or delta_p > 0 or delta_b > 0:
            failures.append((prefix, delta_g, delta_p, delta_b))

    if args.report:
        return 0
    if failures:
        print("\n=== plist 边界超预算 ===")
        for prefix, delta_g, delta_p, delta_b in failures:
            print("  - %s: getf %+d, plist %+d, boundary %+d"
                  % (prefix, delta_g, delta_p, delta_b))
        print("减掉回退，或者（只在确实删减后）跑 --update 重设基线。")
        return 1
    print("\n=== PLIST-BOUNDARY-OK ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
