#!/usr/bin/env bash
# ci-test.sh --- run the full suite, retrying only the known PTY flake.
#
# The full run is the evidence probe, not a merge gate.  It answers "are the
# ported semantics still true"; the author decides what ships (see
# eikonal/documentation/no-gates.md §1).  The one retry is scoped to the
# documented terminal flake: if any other suite failed, or if the retry also
# fails, the script exits non-zero with the original status.  The probe must
# not turn a real failure into a green run.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
checkout=$(cd "$here/.." && pwd)
log=${CI_TEST_LOG:-"$checkout/ci-tests.log"}

# Do not override TMPDIR here: three discovery suites (agent-instructions,
# skill-filesystem, spill-local) compute their roots from the temporary
# directory and fail when it points inside the checkout.  fs-sandbox needs a
# writable /tmp; that is an environment requirement, documented in run-tests.sh,
# not something this wrapper can fix for every suite at once.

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
    # The P5 hot paths carry per-case budgets (relative to the recorded
    # baseline); a revert or an accidental quadratic fails here, not silently in
    # a benchmark document nobody reruns.
    if ! sbcl --non-interactive --load "$checkout/tools/bench-native.lisp"; then
        echo "CI-TESTS-FAILED benchmarks"
        exit 1
    fi
    # Project warnings: an empty-cache build of both umbrellas, refusing any
    # project WARNING and any load-time warning (style warnings are reported but
    # do not fail).  This is where the dynamic-binding and definition-order
    # defects the suites cannot see are caught.
    if ! "$checkout/check-warnings.sh"; then
        echo "CI-TESTS-FAILED project warnings"
        exit 1
    fi
    # Documentation drift: every relative link and every backticked source path
    # in the current docs must still resolve.  history/ and archive/ are exempt.
    if ! python3 "$checkout/tools/check-doc-drift.py"; then
        echo "CI-TESTS-FAILED doc drift"
        exit 1
    fi
    # The deployment budget: build the prod image, start it against a minimal
    # configuration, and refuse a startup or size regression.  This is the only
    # step that compiles the whole tree into an executable; CI_SKIP_IMAGE=1 is
    # the documented escape hatch for a constrained machine.
    if ! "$checkout/tools/gate-image.sh"; then
        echo "CI-TESTS-FAILED image gate"
        exit 1
    fi
    echo "CI-TESTS-OK"
    exit 0
fi

failed=$(grep -a '^FAILED ' "$log" | awk '{print $2}' | sort -u || true)
if [ "$failed" = "eikonal.harness.native.terminal-bash/tests" ]; then
    echo "CI-TESTS-RETRY known PTY flake: $failed"
    "$checkout/run-tests.sh" terminal-bash
    exit $?
fi

echo "CI-TESTS-FAILED"
exit "$status"
