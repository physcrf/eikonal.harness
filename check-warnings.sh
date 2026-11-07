#!/usr/bin/env bash
# check-warnings.sh --- build both umbrellas and fail on a project warning.
#
#   ./check-warnings.sh          clean build (matches a fresh CI checkout)
#   ./check-warnings.sh --reuse  keep the cache for a quicker local rerun
#
# Vendored third-party systems (`cordis', `schemastery', and companions) are
# reported but do not fail; the report ends with a `WARNINGS-OK' or
# `WARNINGS-FAILED' line and the exit status.
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)

for arg in "$@"; do
    case "$arg" in
        --reuse) export HARNESS_WARN_REUSE=1 ;;
        -h|--help)
            awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
            exit 0
            ;;
        *)
            echo "check-warnings.sh: unknown option: $arg" >&2
            exit 2
            ;;
    esac
done

exec sbcl --non-interactive --load "$here/tools/check-warnings.lisp"
