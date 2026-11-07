#!/usr/bin/env python3
"""check-exported-signatures.py --- 导出的函数签名不得出现裸 plist（P1 剩余）。

`docs/plist-boundary.md` §4.1 留的那一条：静态棘轮只数 `getf`/plist 字面量，
管不住「导出的 API 直接收一个 plist」。这个检查补上：

    (defun make-thing (plist) ...)        ; 导出 → 失败
    (defun driver-config-from-plist (plist) ...)  ; 编解码器 → 允许

规则：

1. 只检查 **defun / defmacro**，且函数名在当前 `in-package` 包里是外部符号；
2. lambda list 里出现名为 `PLIST`（或 `&rest plist`）的参数即违规；
3. 函数名本身承担 plist 编解码时允许：包含 `PLIST`，或以 `-FROM-WIRE` /
   `-TO-WIRE` / `-FROM-PLIST` / `-TO-PLIST` 结尾。

为了不引 Lisp 依赖，脚本自带一个小型读取器（字符串、`;`/`#|` 注释、quote、
`#:symbol`、`#+`/`#-` 特性表达式、`|escaped|` 符号）；它只求「把顶层 form
读成嵌套列表」，不解释语义。

用法：

    tools/check-exported-signatures.py            # 判定
    tools/check-exported-signatures.py --report   # 只打印违规
"""

from __future__ import annotations

import argparse
import glob
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP = {"tests", "docs", ".git", ".qlot", "vendor", "_reference", "tools"}
ALLOW = os.path.join(ROOT, "tools", "exported-signatures.allow")


class Reader:
    """A tolerant s-expression reader; returns nested Python lists and atoms."""

    def __init__(self, text: str) -> None:
        self.text = text
        self.index = 0

    def eof(self) -> bool:
        return self.index >= len(self.text)

    def skip_space(self) -> None:
        text = self.text
        while self.index < len(text):
            char = text[self.index]
            if char.isspace():
                self.index += 1
            elif char == ";":
                newline = text.find("\n", self.index)
                self.index = len(text) if newline < 0 else newline
            elif text.startswith("#|", self.index):
                depth = 1
                self.index += 2
                while self.index < len(text) and depth:
                    if text.startswith("#|", self.index):
                        depth += 1
                        self.index += 2
                    elif text.startswith("|#", self.index):
                        depth -= 1
                        self.index += 2
                    else:
                        self.index += 1
            else:
                return

    def read(self):
        self.skip_space()
        if self.eof():
            return None
        char = self.text[self.index]
        if char in "([":
            return self.read_list(")" if char == "(" else "]")
        if char in ")]":
            self.index += 1
            return None
        if char == '"':
            return self.read_string()
        if char == "'":
            self.index += 1
            return ["QUOTE", self.read()]
        if char == "`":
            self.index += 1
            return ["QUASIQUOTE", self.read()]
        if char == ",":
            self.index += 1
            if not self.eof() and self.text[self.index] == "@":
                self.index += 1
                return ["UNQUOTE-SPLICING", self.read()]
            return ["UNQUOTE", self.read()]
        if char == "#":
            return self.read_dispatch()
        if char == "|":
            return self.read_escaped_symbol()
        return self.read_atom()

    def read_list(self, closing: str):
        self.index += 1
        items = []
        while True:
            self.skip_space()
            if self.eof():
                return items
            if self.text[self.index] == closing:
                self.index += 1
                return items
            item = self.read()
            if item is not None:
                items.append(item)

    def read_string(self) -> str:
        self.index += 1
        chars = []
        while not self.eof():
            char = self.text[self.index]
            if char == "\\":
                chars.append(self.text[self.index + 1:self.index + 2])
                self.index += 2
            elif char == '"':
                self.index += 1
                break
            else:
                chars.append(char)
                self.index += 1
        return "".join(chars)

    def read_escaped_symbol(self) -> str:
        self.index += 1
        chars = []
        while not self.eof() and self.text[self.index] != "|":
            if self.text[self.index] == "\\":
                chars.append(self.text[self.index + 1:self.index + 2])
                self.index += 2
            else:
                chars.append(self.text[self.index])
                self.index += 1
        self.index += 1
        return "".join(chars).upper()

    def read_dispatch(self):
        text = self.text
        if text.startswith("#:", self.index):
            self.index += 2
            return self.read_atom().upper()
        if text.startswith("#\\", self.index):
            self.index += 2
            start = self.index
            while not self.eof() and not text[self.index].isspace() \
                    and text[self.index] not in "()":
                self.index += 1
            return ("CHAR", text[start:self.index])
        if text.startswith("#(", self.index):
            self.index += 1
            return self.read_list(")")
        if text.startswith("#+", self.index) or text.startswith("#-", self.index):
            negated = text[self.index + 1] == "-"
            self.index += 2
            feature = self.read()
            form = self.read()
            return ["FEATURE", negated, feature, form]
        if text.startswith("#.", self.index):
            self.index += 2
            return self.read()
        self.index += 1
        return self.read_atom()

    def read_atom(self) -> str:
        text = self.text
        start = self.index
        while not self.eof() and not text[self.index].isspace() \
                and text[self.index] not in "()[]\";'`,":
            self.index += 1
        token = text[start:self.index]
        if token.startswith(":"):
            return token.upper()
        return token.upper()


def read_all(text: str) -> list:
    reader = Reader(text)
    forms = []
    while True:
        reader.skip_space()
        if reader.eof():
            return forms
        form = reader.read()
        if form is not None:
            forms.append(form)


def source_files() -> list[str]:
    files = []
    for path in glob.glob(os.path.join(ROOT, "**", "*.lisp"), recursive=True):
        parts = os.path.relpath(path, ROOT).split(os.sep)
        if any(part in SKIP for part in parts):
            continue
        files.append(path)
    return sorted(files)


def package_exports(forms: list) -> dict[str, set[str]]:
    exports: dict[str, set[str]] = {}
    for form in forms:
        if not isinstance(form, list) or not form:
            continue
        head = form[0]
        if not isinstance(head, str) or head.upper() != "DEFPACKAGE":
            continue
        if len(form) < 2:
            continue
        name = form[1]
        if isinstance(name, list):
            continue
        package = str(name).split(":")[-1].upper()
        for clause in form[2:]:
            if isinstance(clause, list) and clause \
                    and isinstance(clause[0], str) \
                    and clause[0].upper() == ":EXPORT":
                exports.setdefault(package, set()).update(
                    str(item).upper() for item in clause[1:]
                    if isinstance(item, (str,)))
    return exports


def lambda_params(lambda_list) -> list[str]:
    """Plain parameter names in a lambda list, skipping defaults/qualifiers."""
    if not isinstance(lambda_list, list):
        return []
    params = []
    index = 0
    while index < len(lambda_list):
        item = lambda_list[index]
        if isinstance(item, str):
            upper = item.upper()
            if upper in ("&OPTIONAL", "&KEY", "&REST", "&BODY", "&AUX",
                         "&ALLOW-OTHER-KEYS", "&WHOLE", "&ENVIRONMENT"):
                index += 1
                continue
            params.append(upper)
        elif isinstance(item, list) and item:
            head = item[0]
            if isinstance(head, list) and len(head) > 1:
                # &key ((:keyword name) default)
                params.append(str(head[-1]).upper())
            elif isinstance(head, str):
                params.append(head.upper())
        index += 1
    return params


def allowed_name(name: str) -> bool:
    return ("PLIST" in name
            or name.endswith("-FROM-WIRE") or name.endswith("-TO-WIRE")
            or name.endswith("-FROM-PLIST") or name.endswith("-TO-PLIST"))


def read_allowlist() -> dict[tuple[str, str], str]:
    """(relative path, function name) → reason; the list only shrinks."""
    allowed: dict[tuple[str, str], str] = {}
    if not os.path.exists(ALLOW):
        return allowed
    for line in open(ALLOW, encoding="utf-8"):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        entry, _, reason = line.partition("#")
        entry = entry.strip()
        if ":" not in entry:
            continue
        path, name = entry.rsplit(":", 1)
        allowed[(path.strip(), name.strip().upper())] = reason.strip()
    return allowed


def definition(form: list):
    """(kind, name, lambda-list) for a defun/defmacro form, else None."""
    head = form[0]
    if not isinstance(head, str):
        return None
    upper = head.upper()
    if upper not in ("DEFUN", "DEFMACRO"):
        return None
    if len(form) < 3:
        return None
    name = form[1]
    if isinstance(name, list):
        name = name[-1] if name else ""
    return upper, str(name).upper(), form[2]


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--report", action="store_true")
    args = parser.parse_args(argv)

    exports: dict[str, set[str]] = {}
    forms_by_file: dict[str, list] = {}
    for path in source_files():
        with open(path, encoding="utf-8", errors="ignore") as handle:
            forms = read_all(handle.read())
        forms_by_file[path] = forms
        for package, names in package_exports(forms).items():
            exports.setdefault(package, set()).update(names)

    allowed = read_allowlist()
    violations = []
    checked = 0
    for path, forms in forms_by_file.items():
        package = None
        for form in forms:
            if not isinstance(form, list) or not form:
                continue
            head = form[0]
            if not isinstance(head, str):
                continue
            upper = head.upper()
            if upper == "IN-PACKAGE" and len(form) > 1:
                package = str(form[1]).split(":")[-1].upper()
                continue
            definition_form = definition(form)
            if not definition_form or package is None:
                continue
            kind, name, lambda_list = definition_form
            if name not in exports.get(package, set()):
                continue
            checked += 1
            params = lambda_params(lambda_list)
            if "PLIST" in params and not allowed_name(name):
                violations.append((os.path.relpath(path, ROOT), kind, name, params))

    seen = {(path, name) for path, _kind, name, _params in violations}
    stale = sorted(set(allowed) - seen)

    unexpected = [item for item in violations if (item[0], item[2]) not in allowed]
    if args.report:
        for path, kind, name, params in unexpected:
            print("  %s: (%s %s (%s))" % (path, kind.lower(), name,
                                          " ".join(params)))
        print("check-exported-signatures: %d 处未登记，%d 处已登记"
              % (len(unexpected), len(violations) - len(unexpected)))
        return 0
    if unexpected:
        print("check-exported-signatures: %d 处导出签名收裸 plist"
              % len(unexpected))
        for path, kind, name, params in unexpected:
            print("  %s: (%s %s (%s))" % (path, kind.lower(), name,
                                          " ".join(params)))
        print("改签名，或在 tools/exported-signatures.allow 登记理由（只收编，不放宽）。")
        return 1
    if stale:
        print("check-exported-signatures: allowlist 有 %d 条已不再成立" % len(stale))
        for path, name in stale:
            print("  %s: %s" % (path, name))
        print("删掉这些条目（棘轮只降）。")
        return 1
    print("check-exported-signatures: OK (%d 个导出 defun/defmacro，%d 处已登记)"
          % (checked, len(allowed)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
