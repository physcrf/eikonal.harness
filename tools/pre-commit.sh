#!/usr/bin/env bash
# pre-commit.sh --- the seconds-long RH3.5 gates, shared by git and lefthook.
#
#   ./tools/pre-commit.sh
#
# Install the git hook once with ./tools/install-hooks.sh.  The checks here are
# deliberately the cheap ones: documentation and generated files must be
# consistent before a commit, while the suites and behavioral probes belong to
# tools/nightly.sh.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
checkout=$(cd "$here/.." && pwd)
status=0

check() {
    local name=$1
    shift
    if (cd "$checkout" && "$@" >/dev/null 2>&1); then
        printf 'ok   %s\n' "$name"
    else
        printf 'FAIL %s\n' "$name"
        (cd "$checkout" && "$@") || true
        status=1
    fi
}

check doc-drift python3 tools/check-doc-drift.py
check umbrellas python3 tools/generate-umbrellas.py --check
check asd-coverage python3 tools/check-asd-coverage.py
check port-shape python3 tools/check-port-shape.py

if [ "$status" -ne 0 ]; then
    echo "PRE-COMMIT-FAILED: fix the checks above (tools/nightly.sh runs the full probe)"
    exit 1
fi
echo "PRE-COMMIT-OK"
