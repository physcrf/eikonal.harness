#!/usr/bin/env python3
"""check-error-projection.py --- error families against their projection record.

`tools/error-projection.sexp` names each refusal family, the direct superclass
its base must keep, and whether `%ERROR-INFO` projects an `(:NAME :CODE)` plist
for it.  This script checks the durable half of that record:

  1. every family base exists and keeps the declared root;
  2. a family marked INFO "no" is not a HARNESS.ERROR descendant (and vice versa);
  3. every concrete condition in a family carries `:code`, `:no-outcome`, or a
     constructor that supplies `:code`.

The point is not to unify the roots.  TOOLS-ERROR, the plan-mode family, the
guard family, and the jobs families deliberately stay outside HARNESS.ERROR so
the durable tool-result does not grow an `:info` member upstream never wrote.
The table keeps that decision from drifting into a third error shape.

Exit codes: 0 the record and the code agree; 1 a family or a code is missing.
"""
from __future__ import annotations

import glob
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TABLE = os.path.join(ROOT, "tools", "error-projection.sexp")
FAMILY = re.compile(
    r'\(:NAME\s+"([^"]+)"\s+:ROOT\s+"([^"]+)"\s+:INFO\s+"(yes|no)"\s+:OUTCOME\s+"([^"]+)"\)')
CONDITION = re.compile(
    r'\((?:define-condition|define-harness-error)\s+([^\s()]+)\s*\(\s*([^\s()]+)')


def balanced_form(text: str, start: int) -> int:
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


def unqualified(name: str) -> str:
    return name.split(":")[-1]


def read_families():
    text = open(TABLE, encoding="utf-8").read()
    families = []
    for match in FAMILY.finditer(text):
        families.append({
            "name": match.group(1),
            "root": match.group(2),
            "info": match.group(3),
            "outcome": match.group(4),
        })
    if not families:
        sys.exit("error-projection: no :FAMILIES entry found")
    return families


def read_conditions():
    forms = {}
    corpus = []
    for path in glob.glob(os.path.join(ROOT, "**", "*.lisp"), recursive=True):
        if os.sep + "tests" + os.sep in path:
            continue
        text = open(path, encoding="utf-8", errors="ignore").read()
        corpus.append(text)
        relative = os.path.relpath(path, ROOT)
        for match in CONDITION.finditer(text):
            end = balanced_form(text, match.start())
            name = unqualified(match.group(1))
            superclass = unqualified(match.group(2))
            forms[name] = {
                "super": superclass,
                "form": text[match.start():end + 1],
                "path": relative,
            }
    return forms, "\n".join(corpus)


def descendants(forms, family: str):
    answer = []
    changed = True
    while changed:
        changed = False
        for name, entry in forms.items():
            if name == family or name in answer:
                continue
            if entry["super"] == family or entry["super"] in answer:
                answer.append(name)
                changed = True
    return answer


def has_code(name: str, entry, corpus: str) -> bool:
    form = entry["form"]
    if ":code" in form or ":no-outcome" in form or ":abstract" in form:
        return True
    markers = ("make-" + name,
               "make-condition '" + name,
               "(error '" + name)
    for marker in markers:
        position = corpus.find(marker)
        while position >= 0:
            if ":code" in corpus[position:position + 2000]:
                return True
            position = corpus.find(marker, position + 1)
    return False


def main() -> int:
    families = read_families()
    forms, corpus = read_conditions()
    problems = []
    print("%-28s %-16s %-5s %6s %7s" % ("family", "root", "info", "conds", "missing"))
    for family in families:
        name = family["name"]
        entry = forms.get(name)
        if entry is None:
            problems.append("family %s: base condition not found" % name)
            continue
        if name != family["root"] and entry["super"] != family["root"]:
            problems.append(
                "family %s: direct superclass is %s, expected %s"
                % (name, entry["super"], family["root"]))
        is_harness_error = (name == "harness.error"
                            or entry["super"] == "harness.error"
                            or _is_descendant(forms, name, "harness.error"))
        if family["info"] == "yes" and not is_harness_error:
            problems.append("family %s: INFO yes but it is not under harness.error" % name)
        if family["info"] == "no" and is_harness_error:
            problems.append("family %s: INFO no but it inherits harness.error" % name)
        members = descendants(forms, name)
        missing = []
        if not members and not has_code(name, entry, corpus):
            missing.append(name)
        for member in members:
            # A base whose children are the concrete refusals inherits their code
            # projection; only a leaf must state one.
            if descendants(forms, member):
                continue
            if not has_code(member, forms[member], corpus):
                missing.append(member)
        for member in missing:
            problems.append(
                "family %s: %s has no :code, :no-outcome, or constructor code (%s)"
                % (name, member, forms[member]["path"]))
        print("%-28s %-16s %-5s %6d %7d"
              % (name, family["root"], family["info"], len(members), len(missing)))

    if problems:
        print("\n=== ERROR-PROJECTION-FAIL ===")
        for problem in problems:
            print("  - " + problem)
        return 1
    print("\n=== ERROR-PROJECTION-OK ===")
    return 0


def _is_descendant(forms, name: str, ancestor: str) -> bool:
    seen = set()
    current = name
    while current in forms and current not in seen:
        seen.add(current)
        superclass = forms[current]["super"]
        if superclass == ancestor:
            return True
        current = superclass
    return False


if __name__ == "__main__":
    sys.exit(main())
