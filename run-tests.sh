#!/usr/bin/env bash
# run-tests.sh --- run every harness `/tests' system.
#
#   ./run-tests.sh                 all of them; exits non-zero if any fails
#   ./run-tests.sh chat-* goal     only systems whose name contains a filter
#   ./run-tests.sh --list          print the selected system names
#
# A `src/*.lisp' that no `.asd' lists is checked first, because such a file is
# never compiled and the suites would pass over it.  A suite that fails is
# reported by name and the run continues, so one red suite does not hide the
# rest; the final `TESTS-SUMMARY' line and the exit status are the answer.
# Compilation output goes to `_harness-fasl/' inside this checkout unless
# HARNESS_FASL_DIR says otherwise.
#
# Environment:
#   HARNESS_FASL_DIR   compilation cache (default: <checkout>/_harness-fasl/)
#   HARNESS_TEST_ONLY  comma-separated filters, same as arguments
#   HARNESS_WORKSPACE  sibling-checkout root (default: parent of this checkout)
#   HOME               the fs-sandbox suite makes its scratch base beside the
#                      temp area, falling back to HOME when the temp area is
#                      `/tmp'.  A sandboxed run whose HOME is read-only fails
#                      that one suite; give the run a writable HOME whose
#                      `.quicklisp/setup.lisp` resolves, e.g.
#                        HOME=$PWD/.scratch-home ./run-tests.sh
#                      Make that setup.lisp a **stub** that LOADs the real
#                      one, not a symlink to the whole Quicklisp tree: the
#                      `**/*.asd' scan would otherwise descend into every
#                      installed distribution and pick up foreign test systems.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)

list=0
filters=()
for arg in "$@"; do
    case "$arg" in
        --list) list=1 ;;
        -h|--help)
            awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
            exit 0
            ;;
        --*)
            echo "run-tests.sh: unknown option: $arg" >&2
            exit 2
            ;;
        *) filters+=("$arg") ;;
    esac
done

if [ "${#filters[@]}" -gt 0 ]; then
    joined=$(IFS=,; printf '%s' "${filters[*]}")
    export HARNESS_TEST_ONLY="${HARNESS_TEST_ONLY:+$HARNESS_TEST_ONLY,}$joined"
fi
if [ "$list" = 1 ]; then
    export HARNESS_TEST_LIST=1
fi

# Preflight: a `src/*.lisp' that no `.asd' lists is never compiled, so the
# suites would pass over a dead copy.  Skipped for `--list', whose stdout is
# meant to be just the names.
if [ "$list" = 0 ] && ! python3 "$here/tools/check-asd-coverage.py"; then
    echo "run-tests.sh: asd coverage failed" >&2
    exit 1
fi

exec sbcl --non-interactive --load "$here/tools/run-tests.lisp"
