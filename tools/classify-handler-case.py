#!/usr/bin/env python3
"""classify-handler-case.py --- inventory the checkout's handler sites.

Phase 0 of docs/native-roadmap.md.  The 2026-11 decision to stop global
lispification left ~560 `handler-case' forms in production code and no record of
which are boundaries (keep) and which are recoverable failures (convert to
condition + restart).  This script produces that record.

    python3 tools/classify-handler-case.py            # write docs/handler-case-inventory.{md,tsv}
    python3 tools/classify-handler-case.py --list     # print the TSV, write nothing

The classification is heuristic.  It reads masked source (comments, strings and
character literals blanked) so paren matching is sound, then buckets each site:

    restart    the handler invokes a restart, or the form is a handler-bind
    resignal   the handler re-signals, or handles type/program errors
    codec      the handler projects a value (outcome / plist / wire / build)
    isolation  the handler logs and continues
    cleanup    the handler cleans up/rolls back, then continues or rethrows
    test       a test double
    review     everything else; a human has to look

A reviewed site can be annotated in `tools/handler-case-annotations.tsv`; the
annotation wins over the heuristic for a `review' site and moves it to the
bucket a human assigned (`isolation', `cleanup', `codec', `resignal', `test').
The file is the P4 triage record, not a way to silence a new site: its rules are
file + owner (+ a body regex) and every rule states why.

Only `restart' is directly schedulable without review; the others are input to the
P4 pass, not a verdict.  The script never fails the build.
"""
from __future__ import annotations

import argparse
import re
import sys
from collections import Counter, defaultdict
from dataclasses import dataclass
from fnmatch import fnmatch
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ANNOTATIONS = ROOT / "tools" / "handler-case-annotations.tsv"
SKIP_TOP = {"docs", "tools", ".git", ".qlot", "vendor", "_reference",
            ".scratch-home", "_harness-fasl", "__pycache__", "node_modules"}

OCCURRENCE = re.compile(r"\((handler-case|handler-bind)\b", re.I)
DEF_HEAD = re.compile(r"\((def[a-z-]+)\s+([^\s()\[\]]+)", re.I)
KEYWORDS = re.compile(r"(?<![:#\w-])((?::[a-z][\w-]*)|([a-z][\w-]*:[\w-]+))", re.I)

CASE_TYPES = {"type-error", "program-error", "simple-error", "simple-condition",
              "error", "warning", "serious-condition", "control-error"}
PROTOCOL = re.compile(
    r"\(invoke-restart|\(find-restart|\(restart-case|\(retry-|\(resume-"
    r"|\(continue-|\(signal |\(cerror ", re.I)

# The P4 tranche converted these three boundaries.  The rows are stated here,
# beside the classifier that decides the buckets, because the generated docs are
# the one place a reader looks for "what is left"; a hand-written note in either
# generated file would be overwritten by the next run.
P4_CONVERSIONS = [
    (
        "JSONL durable append",
        "native/session-persistence-jsonl/src/storage.lisp, src/index.lisp",
        "jsonl-append-failed-error, jsonl-disk-full-error, jsonl-append-aborted-error",
        "retry-append, abort-append",
        "%persist-contiguous classifies the failure and offers both; without a "
        "handler the typed failure is re-signalled after %append-lines rolls back",
    ),
    (
        "LLM service boundary",
        "native/llm/src/service.lisp, src/errors.lisp",
        "provider-request-failed (signal-only), llm-service-unavailable-error",
        "retry-model-request, use-fallback-chunks",
        "the terminal :finish error chunk is unchanged; a failed service lookup "
        "is no longer folded into NO_ADAPTER",
    ),
    (
        "host loader",
        "native/host/src/loader.lisp, src/conditions.lisp",
        "entry-mount-failed (signal-only), failure is service-activation-failed",
        "retry-service, skip-service, abort-start",
        "the entry is recorded :failed with its typed entry-error and siblings "
        "keep mounting",
    ),
    (
        "llm-deepseek transport",
        "native/llm-deepseek/src/chat-adapter.lisp, messages-adapter.lisp, errors.lisp",
        "transport-failure family: transport-disconnect-error (TRANSPORT), "
        "transport-timeout-error (TIMEOUT, :idle/:start), "
        "transport-stream-truncated-error (STREAM_CLOSED)",
        "retry-transport-request, use-transport-fallback",
        "the typed condition propagates to the LLM service, which still projects "
        "it into the terminal :finish error chunk",
    ),
    (
        "JSONL reader",
        "native/session-persistence-jsonl/src/format.lisp, generation.lisp, index.lisp, storage.lisp",
        "committed-event-error/session-log-corruption-error now carry :cause; "
        "zstd-torn-prefix-degraded (signal-only) records an unrecoverable torn frame",
        "none (the degradation is a SIGNALled notification plus :torn-recovery on the result)",
        "a corrupt committed row is a typed issue with a cause; an unrecoverable "
        "torn Zstandard prefix keeps the committed frames and records why the "
        "recovered tail is empty",
    ),
    (
        "agent-loop driver containment",
        "native/agent-loop/src/agent.lisp, src/errors.lisp",
        "agent-failure-contained (signal-only) for a failure that escaped a turn "
        "boundary unreported; the step cleanup records instead of swallowing",
        "none (containment is the documented degradation; the notification is observable)",
        "an unhandled failure still converges and is recorded through agent/error "
        "instead of becoming NIL",
    ),
    (
        "subagent drain",
        "native/subagent/src/continuation-activation.lisp",
        "activation-teardown-failed-error aggregate (existing typed condition)",
        "none: dispose-roots reports every branch instead of swallowing non-root failures",
        "all target teardown failures are reported in one typed aggregate",
    ),
    (
        "job event listener containment",
        "native/jobs/src/events.lisp, src/errors.lisp",
        "job-event-listener-failed (signal-only, with :event/:cause)",
        "none (delivery keeps the remaining listeners; the notification is observable)",
        "a listener failure no longer disappears as NIL; it is signalled before the next listener runs",
    ),
    (
        "spill retention",
        "native/spill-policy/src/index.lisp",
        "spill-retention-failed (signal-only, with :cause/:tool-name/:call-id)",
        "retry-retention, use-inline-content (%bound)",
        "the handler chooses retry or the documented inline fallback; without one the failure is logged and inline content stays",
    ),
    (
        "skill discovery skip",
        "native/skill-filesystem/src/index.lisp, src/errors.lisp",
        "skill-file-skipped (signal-only, with :path/:reason/:cause)",
        "none (discovery keeps scanning siblings; the skip is observable)",
        "an invalid file still drops out with its warning, but now has a typed notification",
    ),
    (
        "DeepSeek upload index discard",
        "native/llm-deepseek/src/upload-index.lisp",
        "upload-index-discarded (signal-only, with :path/:cause)",
        "none (a corrupt cache is still discarded; the discard is observable)",
        "the documented empty-index fallback remains, without a silent NIL",
    ),
    (
        "schedule runtime tick containment",
        "native/schedule-runtime/src/runtime.lisp",
        "schedule-runtime-tick-failed (signal-only, with :cause)",
        "none (the background loop retries at the next interval)",
        "a pass-level failure stays observable instead of killing the loop silently",
    ),
]

BOUNDARY = re.compile(
    r"project-|outcome-|to-outcome|to-plist|from-plist|tool-result|encode-|decode-"
    r"|json-|wire|serialize|:is-error|to-wire|from-wire", re.I)
ISOLATION = re.compile(
    r"\((cordis:)?(logger-|log-|warn |format |note-|report-)", re.I)
ASSERTION = re.compile(
    r'\(assert |\(invoke-debugger|\(check-type |\(error[ )\'"]|\(error\)', re.I)


@dataclass
class Site:
    path: str
    line: int
    kind: str
    owner: str
    conditions: list[str]
    bucket: str
    body: str
    annotation: str = ""


def mask(text: str) -> str:
    """TEXT with comments, strings and character literals blanked."""
    out = list(text)
    i, n = 0, len(text)
    while i < n:
        c = text[i]
        if c == ";":
            j = text.find("\n", i)
            j = n if j < 0 else j
            for k in range(i, j):
                out[k] = " "
            i = j
        elif c == '"':
            out[i] = " "
            i += 1
            while i < n:
                if text[i] == "\\":
                    out[i] = " "
                    if i + 1 < n:
                        out[i + 1] = " "
                    i += 2
                elif text[i] == '"':
                    out[i] = " "
                    i += 1
                    break
                else:
                    if text[i] != "\n":
                        out[i] = " "
                    i += 1
        elif text.startswith("#|", i):
            depth = 1
            out[i] = out[i + 1] = " "
            i += 2
            while i < n and depth:
                if text.startswith("#|", i):
                    depth += 1
                    out[i] = out[i + 1] = " "
                    i += 2
                elif text.startswith("|#", i):
                    depth -= 1
                    out[i] = out[i + 1] = " "
                    i += 2
                else:
                    if text[i] != "\n":
                        out[i] = " "
                    i += 1
        elif c == "#" and i + 1 < n and text[i + 1] == "\\":
            out[i] = out[i + 1] = " "
            i += 2
            if i < n:
                out[i] = " "
                i += 1
        elif c == "#" and i + 1 < n and text[i + 1] == "'":
            out[i] = out[i + 1] = " "
            i += 2
        else:
            i += 1
    return "".join(out)


def match_close(m: str, open_index: int) -> int:
    """Index of the paren closing the one at OPEN_INDEX, or -1."""
    depth = 0
    for i in range(open_index, len(m)):
        if m[i] == "(":
            depth += 1
        elif m[i] == ")":
            depth -= 1
            if depth == 0:
                return i
    return -1


def def_spans(m: str) -> list[tuple[int, int, str]]:
    spans = []
    for mo in DEF_HEAD.finditer(m):
        start = mo.start()
        end = match_close(m, start)
        if end > start:
            spans.append((start, end, mo.group(2)))
    return spans


def owner_of(spans: list[tuple[int, int, str]], pos: int) -> str:
    best = None
    for start, end, name in spans:
        if start <= pos <= end and (best is None or start >= best[0]):
            best = (start, end, name)
    return best[2] if best else "(top-level)"


def read_forms(m: str, start: int, end: int) -> list[tuple[int, int]]:
    """Form spans (atoms and lists) inside the paren span [START, END]."""
    forms = []
    i = start + 1
    while i < end:
        c = m[i]
        if c in " \t\r\n":
            i += 1
        elif c == "(":
            close = match_close(m, i)
            if close < 0 or close > end:
                break
            forms.append((i, close))
            i = close + 1
        elif c in "`)',#":
            i += 1
        elif c == ")":
            break
        else:
            j = i
            while j < end and m[j] not in "() \t\r\n":
                j += 1
            forms.append((i, j - 1))
            i = j
    return forms


def clause_bodies(m: str, form_start: int, form_end: int) -> str:
    """The handler bodies after the condition spec, for classification."""
    forms = read_forms(m, form_start, form_end)
    parts = []
    for start, end in forms[2:]:
        inner = read_forms(m, start, end)
        if len(inner) > 2:
            parts.append(m[inner[2][0]:end + 1])
    return " ".join(parts)


def names_in(text: str) -> list[str]:
    return [n for n in re.findall(r"[A-Za-z][\w.-]*", text)
            if n.lower() not in ("or", "and")]


def conditions_of(m: str, form_start: int, form_end: int, kind: str) -> list[str]:
    """Condition types the form names."""
    forms = read_forms(m, form_start, form_end)
    if kind.lower() == "handler-bind":
        if len(forms) < 2:
            return []
        bindings = read_forms(m, forms[1][0], forms[1][1])
        types: list[str] = []
        for start, end in bindings:
            inner = read_forms(m, start, end)
            if inner:
                types.extend(names_in(m[inner[0][0]:inner[0][1] + 1]))
        return sorted(set(types))
    types = []
    for start, end in forms[2:]:
        head = read_forms(m, start, end)
        if not head:
            continue
        text = m[head[0][0]:head[0][1] + 1]
        if text.startswith(":"):
            continue  # :no-error
        types.extend(names_in(text))
    return sorted(set(types))


def classify(kind: str, conditions: list[str], body: str) -> str:
    if kind.lower() == "handler-bind":
        return "restart"
    if PROTOCOL.search(body):
        return "restart"
    if BOUNDARY.search(body):
        return "codec"
    lowered = {c.lower() for c in conditions}
    if lowered and lowered <= CASE_TYPES and ASSERTION.search(body):
        return "resignal"
    if ISOLATION.search(body):
        return "isolation"
    return "review"


@dataclass
class Annotation:
    file: str
    owner: str
    match: str
    bucket: str
    reason: str


ANNOTATION_BUCKETS = {"isolation", "cleanup", "codec", "resignal", "test"}


def load_annotations() -> list[Annotation]:
    """The reviewed allowlist, or [] when the checkout has none.

    Columns: file glob, owner glob, body regex, bucket, reason.  `#` starts a
    comment line.  A malformed row is reported and skipped, because the script
    is an inventory, not a build gate.
    """
    if not ANNOTATIONS.exists():
        return []
    rules = []
    for number, line in enumerate(ANNOTATIONS.read_text(encoding="utf-8").splitlines(), 1):
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        parts = line.split("\t")
        if len(parts) != 5:
            print(f"classify-handler-case: {ANNOTATIONS.name}:{number}: expected 5 columns",
                  file=sys.stderr)
            continue
        file, owner, match, bucket, reason = parts
        if bucket not in ANNOTATION_BUCKETS:
            print(f"classify-handler-case: {ANNOTATIONS.name}:{number}: unknown bucket {bucket!r}",
                  file=sys.stderr)
            continue
        rules.append(Annotation(file, owner, match or ".*", bucket, reason))
    return rules


def annotated_bucket(site: Site, rules: list[Annotation]) -> Annotation | None:
    """The first annotation matching SITE, or None.

    Annotations only move `review' sites.  A site the heuristic already placed
    in a bucket keeps that bucket, so the file cannot hide a false negative in
    the restart/codec/isolation passes.
    """
    for rule in rules:
        if fnmatch(site.path, rule.file) and fnmatch(site.owner, rule.owner):
            try:
                if re.search(rule.match, site.body):
                    return rule
            except re.error as error:
                print(f"classify-handler-case: bad annotation regex {rule.match!r}: {error}",
                      file=sys.stderr)
    return None


def apply_annotations(sites: list[Site], rules: list[Annotation]) -> int:
    matched = 0
    used = set()
    for site in sites:
        if site.bucket != "review":
            continue
        rule = annotated_bucket(site, rules)
        if rule is not None:
            site.bucket = rule.bucket
            site.annotation = rule.reason
            matched += 1
            used.add(id(rule))
    for index, rule in enumerate(rules):
        if id(rule) not in used:
            print(f"classify-handler-case: unused annotation: {rule.file} :: {rule.owner}"
                  f" :: {rule.match}", file=sys.stderr)
    return matched


def production_files() -> list[Path]:
    files = []
    for path in ROOT.rglob("*.lisp"):
        rel = path.relative_to(ROOT)
        if rel.parts[0] in SKIP_TOP or "tests" in rel.parts:
            continue
        # A root-level `_name.lisp' is an agent's scratch/bench probe, not a
        # production source; counting it made the generated inventory depend on
        # whichever experiments happened to be lying around.
        if len(rel.parts) == 1 and rel.name.startswith("_"):
            continue
        files.append(path)
    return sorted(files)


def scan(path: Path) -> list[Site]:
    text = path.read_text(encoding="utf-8", errors="replace")
    masked = mask(text)
    spans = def_spans(masked)
    sites = []
    for mo in OCCURRENCE.finditer(masked):
        start = mo.start()
        end = match_close(masked, start)
        if end < 0:
            continue
        kind = mo.group(1).lower()
        line = text.count("\n", 0, start) + 1
        conditions = conditions_of(masked, start, end, kind)
        clause_text = clause_bodies(masked, start, end)
        slice_ = text[start:end + 1]
        sites.append(Site(
            path=str(path.relative_to(ROOT)),
            line=line,
            kind=kind,
            owner=owner_of(spans, start),
            conditions=sorted(set(conditions)),
            bucket=classify(kind, conditions, clause_text),
            body=" ".join(slice_.split())[:160].strip(),
        ))
    return sites


def render(sites: list[Site]) -> tuple[str, str]:
    buckets = Counter(s.bucket for s in sites)
    by_dir = Counter(s.path.split("/")[0] for s in sites)
    per_file = Counter(s.path for s in sites)
    restart_files = defaultdict(int)
    for s in sites:
        if s.bucket == "restart":
            restart_files[s.path] += 1

    lines = [
        "# handler-case 清单（生成物）",
        "",
        "> 由 `python3 tools/classify-handler-case.py` 生成，不要手改。",
        "> 口径：生产 `.lisp`（去掉 `tests/`、`docs/`、`tools/` 与缓存目录）。",
        "> 分类是启发式的，只有 `restart` 桶可直接排期；其余桶是 P4 复核队列，",
        "> 不是结论。复核以 `handler-case-inventory.tsv` 与 "
        "`tools/handler-case-annotations.tsv` 为准。",
        "> 统计单位是 form：注释与字符串里的示例不计，同一行的两个 form 计两次，",
        "> 所以和 `grep -c` 的行数不同。",
        "",
        "## 汇总",
        "",
        "| 桶 | 站点 | 含义 |",
        "|---|---:|---|",
        f"| restart | {buckets.get('restart', 0)} | 调用 restart 或 `handler-bind`：可恢复失败，P4 优先看 |",
        f"| resignal | {buckets.get('resignal', 0)} | 处理体里重抛/包装 condition：断言与重抛的候选 |",
        f"| codec | {buckets.get('codec', 0)} | 处理体构造/解析值：边界投影，保留 `handler-case` |",
        f"| isolation | {buckets.get('isolation', 0)} | 只记日志后继续：有意的隔离，保留 |",
        f"| cleanup | {buckets.get('cleanup', 0)} | 只做清理/回滚后继续或重抛：合法形态 L2 |",
        f"| test | {buckets.get('test', 0)} | 测试替身：不进生产代码 |",
        f"| review | {buckets.get('review', 0)} | 启发式判不出，需人工看 |",
        f"| **合计** | **{len(sites)}** | |",
        "",
        f"其中 `handler-bind` {sum(1 for s in sites if s.kind == 'handler-bind')} 处"
        f"（全部归 restart 桶），`handler-case` {sum(1 for s in sites if s.kind == 'handler-case')} 处；"
        f"人工复核标注 {sum(1 for s in sites if s.annotation)} 处"
        f"（`tools/handler-case-annotations.tsv`）。",
        "",
        "## 按目录",
        "",
        "| 目录 | 站点 |",
        "|---|---:|",
    ]
    for d, n in by_dir.most_common():
        lines.append(f"| `{d}` | {n} |")
    lines += ["", "## restart 桶（P4 的排期对象）", ""]
    if restart_files:
        lines.append("| 文件 | 站点 |")
        lines.append("|---|---:|")
        for f, n in sorted(restart_files.items(), key=lambda kv: -kv[1]):
            lines.append(f"| `{f}` | {n} |")
    else:
        lines.append("（为空）")
    lines += ["", "## 站点最多的文件", "", "| 文件 | 站点 |", "|---|---:|"]
    for f, n in per_file.most_common(15):
        lines.append(f"| `{f}` | {n} |")
    lines += [
        "",
        "## P4 转换记录（2026-12-03）",
        "",
        "以下边界已从裸 `handler-case` 迁到 typed condition/restart；有行为用例的"
        "记在当时的 `test-support/fault-injection/`（后合并进各模块 tests）。表中的"
        "文件路径是 2026-12-03 当时的位置，模块合并后部分路径已移动或删除；当前模块"
        "以 ASDF 为准。协议与判据见 `docs/condition-protocol.md` §6；这里记录的是"
        "**分类结果**，不是计划。",
        "",
        "| 边界 | 文件 | 条件 | restart | 无 handler 时 |",
        "|---|---|---|---|---|",
    ]
    for row in P4_CONVERSIONS:
        lines.append("| " + " | ".join(row) + " |")
    lines += ["", "## 人工复核标注", "",
              "`tools/handler-case-annotations.tsv` 是 P4 的复核记录：`file` + `owner` + "
              "`match`（正文正则）+ `bucket` + `reason`。命中 `review` 的站点按标注移桶；"
              "已由启发式归入其他桶的站点不会被标注改写。未命中的规则会在 stderr 报告，"
              "便于删掉过期条目。", "", "## 完整清单", "",
              "`docs/handler-case-inventory.tsv` 含每个站点的文件、行号、所属 def、"
              "条件类型、桶和正文摘要；复核时以它为准。", ""]

    tsv = ["file\tline\tkind\towner\tconditions\tbucket\tbody\tannotation"]
    for s in sites:
        tsv.append("\t".join([
            s.path, str(s.line), s.kind, s.owner,
            ",".join(s.conditions), s.bucket, s.body.replace("\t", " "),
            s.annotation.replace("\t", " ") or "-",
        ]))
    return "\n".join(lines), "\n".join(tsv) + "\n"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--list", action="store_true", help="print the TSV, write nothing")
    args = parser.parse_args()

    sites = []
    for path in production_files():
        sites.extend(scan(path))
    sites.sort(key=lambda s: (s.path, s.line))
    rules = load_annotations()
    annotated = apply_annotations(sites, rules)

    md, tsv = render(sites)
    if args.list:
        sys.stdout.write(tsv)
        return 0
    (ROOT / "docs" / "handler-case-inventory.md").write_text(md, encoding="utf-8")
    (ROOT / "docs" / "handler-case-inventory.tsv").write_text(tsv, encoding="utf-8")
    counts = Counter(s.bucket for s in sites)
    print(f"sites={len(sites)} " + " ".join(f"{k}={v}" for k, v in sorted(counts.items())))
    print(f"annotations={len(rules)} matched={annotated}")
    print("wrote docs/handler-case-inventory.{md,tsv}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
