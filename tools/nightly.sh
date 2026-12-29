#!/usr/bin/env bash
# nightly.sh --- the full RH3.5 probe: suites, scenarios, audits, and bench.
#
#   HOME=/home/you ./tools/nightly.sh
#
# The pre-commit hook only runs the seconds-long gates.  This script is the
# minutes-long half: it runs every probe even when an earlier one fails, so one
# red line cannot hide the rest.  The final NIGHTLY-OK / NIGHTLY-FAILED line and
# the exit status are the answer; the transcript is kept for the record.
#
# Environment:
#   HOME          must be writable and have a working ~/.quicklisp/setup.lisp
#                 (the fs-sandbox and discovery suites depend on it).
#   NIGHTLY_LOG   transcript path (default: <checkout>/nightly.log).
#   NIGHTLY_SKIP  comma-separated step names to skip (e.g. image).
#
# Nothing here is a new judgement: each step is the same command a maintainer
# runs by hand, with the docs that define the expected output:
#   tests      run-tests.sh                 docs/history/2026-12-harness-history.tar.gz (verification-2026-12-07.md)
#   warnings   check-warnings.sh            tools/check-warnings.lisp
#   scenario   eval/scenario.lisp           eval/README.md
#   audit      tools/audit-native.py            docs/native-architecture.md §1.2
#   bench      tools/bench-native.lisp      docs/bench-baseline.md
#   facts      tools/report.lisp --check    docs/facts.sexp
#   usage      tools/usage-report.py --check docs/usage.tsv
#   umbrellas  tools/generate-umbrellas.py  docs/README.md
#   doc-drift  tools/check-doc-drift.py     docs/README.md
#   port-shape tools/check-port-shape.py    docs/history/2026-12-harness-history.tar.gz (lispification-priority.md)
#   asd-coverage tools/check-asd-coverage.py
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
checkout=$(cd "$here/.." && pwd)
log=${NIGHTLY_LOG:-"$checkout/nightly.log"}
skip=${NIGHTLY_SKIP:-}
failures=()

should_run() {
    case ",$skip," in
        *",$1,"*) return 1 ;;
        *) return 0 ;;
    esac
}

run() {
    local name=$1
    shift
    if ! should_run "$name"; then
        printf '=== NIGHTLY %-12s SKIPPED\n' "$name" | tee -a "$log"
        return
    fi
    printf '=== NIGHTLY %-12s start\n' "$name" | tee -a "$log"
    if (cd "$checkout" && "$@") >>"$log" 2>&1; then
        printf '=== NIGHTLY %-12s OK\n' "$name" | tee -a "$log"
    else
        printf '=== NIGHTLY %-12s FAILED\n' "$name" | tee -a "$log"
        failures+=("$name")
    fi
}

: >"$log"
printf 'NIGHTLY %s %s\n' "$(date -Iseconds)" "$checkout" | tee -a "$log"

run tests "$checkout/run-tests.sh"
run warnings "$checkout/check-warnings.sh"
run scenario sbcl --non-interactive --load "$checkout/eval/scenario.lisp"
run audit python3 "$checkout/tools/audit-native.py"
run bench sbcl --non-interactive --load "$checkout/tools/bench-native.lisp"
run facts sbcl --non-interactive --load "$checkout/tools/report.lisp" -- --check
run usage python3 "$checkout/tools/usage-report.py" --check
run umbrellas python3 "$checkout/tools/generate-umbrellas.py" --check
run doc-drift python3 "$checkout/tools/check-doc-drift.py"
run port-shape python3 "$checkout/tools/check-port-shape.py"
run asd-coverage python3 "$checkout/tools/check-asd-coverage.py"

if [ "${#failures[@]}" -gt 0 ]; then
    printf 'NIGHTLY-FAILED: %s (log: %s)\n' "${failures[*]}" "$log" | tee -a "$log"
    exit 1
fi
printf 'NIGHTLY-OK (log: %s)\n' "$log" | tee -a "$log"
