#!/usr/bin/env bash
# ci-test.sh --- run the full suite, retrying only the known PTY flake.
#
# The full run is the gate.  The one retry is scoped to the documented
# terminal flake: if any other suite failed, or if the retry also fails, the
# script exits non-zero with the original status.  CI must not turn a real
# failure into a green run.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
checkout=$(cd "$here/.." && pwd)
log=${CI_TEST_LOG:-"$checkout/ci-tests.log"}

# The fs-sandbox suite makes its scratch base beside the temp area; a sandboxed
# run whose /tmp is read-only fails 29 checks that have nothing to do with the
# code.  Give the wrapper a writable TMPDIR inside the checkout, which is where
# every other scratch path already lives.
mkdir -p "$checkout/.scratch-home/tmp"
export TMPDIR="${TMPDIR:-$checkout/.scratch-home/tmp}"

set +e
"$checkout/run-tests.sh" 2>&1 | tee "$log"
status=${PIPESTATUS[0]}
set -e

if [ "$status" -eq 0 ]; then
    # Wire fixtures are the byte contract the suites do not read: the event and
    # tool-result exits must still encode to the frozen text.
    if ! sbcl --non-interactive --load "$checkout/tools/wire-fixtures.lisp"; then
        echo "CI-TESTS-FAILED wire fixtures"
        exit 1
    fi
    echo "CI-TESTS-OK"
    exit 0
fi

failed=$(grep -a '^FAILED ' "$log" | awk '{print $2}' | sort -u || true)
if [ "$failed" = "eikonal.harness.terminal.terminal-bash/tests" ]; then
    echo "CI-TESTS-RETRY known PTY flake: $failed"
    "$checkout/run-tests.sh" terminal-bash
    exit $?
fi

echo "CI-TESTS-FAILED"
exit "$status"
