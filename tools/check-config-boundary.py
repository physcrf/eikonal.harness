#!/usr/bin/env python3
"""check-config-boundary.py --- 切片 6 的 config/schema 边界检查。

切片 6 的出口之一是「内部无 schema 对象」。可机器核对的部分是：**配置消费者
不读 descriptor 的 schema**。schema 对象只允许出现在 settings / schemastery
的校验与文档边界；消费者通过 defconfig 生成的 typed view 或访问器读字段。

脚本扫描生产 .lisp（不含 tests），在 `settings/` 与 `schemastery/` 之外禁止
出现 `settings-descriptor-schema`，并报告命中位置。

退出码：0 无越界；1 有消费者读了 schema。
"""
from __future__ import annotations

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OWNERS = ("settings", "schemastery")
SKIP = {"tests", "docs", ".git", ".qlot", "vendor", "_reference"}
FORBIDDEN = "settings-descriptor-schema"


def main() -> int:
    hits = []
    for path in ROOT.rglob("*.lisp"):
        relative = path.relative_to(ROOT)
        if any(part in SKIP for part in relative.parts):
            continue
        if relative.parts[0] in OWNERS:
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        for number, line in enumerate(text.splitlines(), 1):
            if FORBIDDEN in line and not line.lstrip().startswith(";"):
                hits.append("%s:%d" % (relative, number))

    if hits:
        print("配置消费者读了 descriptor schema：")
        for hit in hits:
            print("  - " + hit)
        print("\n=== CONFIG-BOUNDARY-FAIL ===")
        return 1
    print("配置消费者读 descriptor schema：0 处（settings/schemastery 之外）")
    print("\n=== CONFIG-BOUNDARY-OK ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
