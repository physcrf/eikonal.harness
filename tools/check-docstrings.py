#!/usr/bin/env python3
"""check-docstrings.py --- refuse a docstring broken by an unescaped quote.

A Common Lisp docstring is an ordinary string literal: an unescaped `"` inside
it ends the string early.  The rest of the intended text is then *reader input*:
words become symbols the compiler warns about and drops, and any quotes among
them re-pair with whichever quote follows, so a parenthesised example such as
``("first turn", "before the first tool call")`` silently splits one docstring
into a short string plus dead code.  The function still runs, which is exactly
why this is dangerous: `(documentation ...)` loses the second half and nobody
notices until a reader trusts it.

The check is structural, not a regex over prose.  It reads each production file
with the same shape the Lisp reader sees and then looks for the fingerprint of a
truncated docstring:

  * a DEFUN-like form whose body contains a string literal before its last
    form, or a bare symbol before its last form --- a function body normally
    ends with its value, so a literal or a symbol *after* something else is the
    leaked remainder of the docstring; and
  * a DEFVAR-like form with more than NAME, VALUE, DOCSTRING (the leaked text
    shows up as extra forms).

Escape the quote as ``\\"`` or build the text with ``~s`` instead.  Files under
TESTS, DOCS, VENDOR, `_reference`, and the upstream `deepseek-harness` tree are
not this port's prose and are skipped.

    tools/check-docstrings.py

Exit codes: 0 no truncated docstring; 1 one or more found.
"""
from __future__ import annotations

import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SKIP = {".git", "tests", "docs", "vendor", "_reference", ".qlot",
        "deepseek-harness"}

DEFUN_LIKE = {"defun", "defmacro", "defgeneric", "defsubst",
              "define-compiler-macro"}
DEFVAR_LIKE = {"defparameter", "defvar", "defconstant"}
PREFIX = {"'", "`", ",", ",@"}


class Token:
    __slots__ = ("kind", "value", "start")

    def __init__(self, kind, value, start):
        self.kind, self.value, self.start = kind, value, start


def tokenize(text):
    """Strings, comments, atoms, and parentheses, with a source offset."""
    tokens = []
    index = 0
    length = len(text)
    while index < length:
        char = text[index]
        if char == ";":
            newline = text.find("\n", index)
            index = length if newline < 0 else newline + 1
        elif char == "#" and text.startswith("#|", index):
            depth = 1
            index += 2
            while index < length and depth:
                if text.startswith("#|", index):
                    depth += 1
                    index += 2
                elif text.startswith("|#", index):
                    depth -= 1
                    index += 2
                else:
                    index += 1
        elif char == '"':
            start = index
            index += 1
            while index < length:
                if text[index] == "\\":
                    index += 2
                    continue
                if text[index] == '"':
                    index += 1
                    break
                index += 1
            tokens.append(Token("string", text[start + 1:index - 1], start))
        elif char == "(":
            tokens.append(Token("open", "(", index))
            index += 1
        elif char == ")":
            tokens.append(Token("close", ")", index))
            index += 1
        elif char.isspace():
            index += 1
        elif char == "#" and text.startswith("#\\", index):
            end = index + 2
            if end < length and text[end] in '()"; ':
                end += 1
            else:
                while end < length and not text[end].isspace() \
                        and text[end] not in '()";':
                    end += 1
            tokens.append(Token("atom", text[index:end], index))
            index = end
        elif char == "#" and text.startswith("#(", index):
            tokens.append(Token("open", "#(", index))
            index += 2
        else:
            end = index
            while end < length and not text[end].isspace() \
                    and text[end] not in '()";':
                end += 1
            tokens.append(Token("atom", text[index:end], index))
            index = end
    return tokens


def parse(tokens):
    position = 0

    def read():
        nonlocal position
        token = tokens[position]
        if token.kind == "open":
            position += 1
            items = []
            while position < len(tokens) and tokens[position].kind != "close":
                items.append(read())
            position += 1
            return ("list", items, token.start)
        position += 1
        return (token.kind, token.value, token.start)

    forms = []
    while position < len(tokens):
        forms.append(read())
    return forms


def attach_prefixes(form):
    """Collapse a quote/backquote prefix into the form it quotes.

    Without this, `(defparameter x '(1 2) "doc")` looks like five elements and
    the DEFVAR arity check reports a false positive.
    """
    if form[0] != "list":
        return form
    items = []
    index = 0
    while index < len(form[1]):
        item = form[1][index]
        if item[0] == "atom" and item[1] in PREFIX:
            index += 1
            if index < len(form[1]):
                items.append(("list", [item, attach_prefixes(form[1][index])],
                              item[2]))
                index += 1
            else:
                items.append(item)
        else:
            items.append(attach_prefixes(item))
            index += 1
    return ("list", items, form[2])


def head_name(form):
    if form[0] != "list" or not form[1]:
        return None
    head = form[1][0]
    if head[0] != "atom":
        return None
    return head[1].split(":")[-1].lower()


def bare_symbol(element):
    """A plain symbol form: not a keyword, literal, reader conditional, or number."""
    if element[0] != "atom":
        return False
    value = element[1]
    if value.startswith(("#", ":", ".")):
        return False
    if value.lower() in ("nil", "t"):
        return False
    return re.fullmatch(r"[+-]?[0-9.]+", value) is None


def check_file(path):
    text = open(path, encoding="utf-8", errors="replace").read()
    findings = []
    try:
        forms = [attach_prefixes(form) for form in parse(tokenize(text))]
    except Exception as error:  # pragma: no cover - malformed source
        return [(1, f"could not parse: {error}")]
    for form in forms:
        name = head_name(form)
        if name is None:
            continue
        items = form[1]
        line = text[:form[2]].count("\n") + 1
        if name in DEFUN_LIKE and len(items) >= 4 and items[3][0] == "string":
            body = items[4:]
            if not body:
                continue
            leaked = [element for element in body[:-1]
                      if element[0] == "string" or bare_symbol(element)]
            if leaked:
                tail = items[3][1].rstrip()[-48:]
                findings.append(
                    (line,
                     f"{name} {items[1][1] if items[1][0] == 'atom' else '?'}: "
                     f"leaked body forms before the last one ({len(leaked)}); "
                     f"docstring ends {tail!r}"))
        if name in DEFVAR_LIKE and len(items) > 4:
            findings.append(
                (line,
                 f"{name} {items[1][1] if items[1][0] == 'atom' else '?'}: "
                 f"{len(items)} elements, expected at most 4"))
    return findings


def main() -> int:
    failures = []
    for directory, subdirectories, files in os.walk(ROOT):
        if any(part in SKIP for part in directory.split(os.sep)):
            continue
        subdirectories[:] = [part for part in subdirectories if part not in SKIP]
        for filename in sorted(files):
            if not filename.endswith(".lisp"):
                continue
            path = os.path.join(directory, filename)
            for line, detail in check_file(path):
                failures.append(f"{os.path.relpath(path, ROOT)}:{line}: {detail}")
    if failures:
        print("=== DOCSTRING-TRUNCATION ===")
        for failure in failures:
            print(failure)
        print("\nEscape the quote as \\\" or spell the value with ~s.")
        return 1
    print("=== DOCSTRINGS-OK ===")
    return 0


if __name__ == "__main__":
    sys.exit(main())
