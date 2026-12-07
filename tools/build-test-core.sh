#!/bin/sh
# build-test-core.sh --- load every test system and save `_harness-fasl/test.core`.
#
#   tools/build-test-core.sh
#   time tools/run-tests-core.sh eikonal.harness.util.json.tests
#
# RH2.5: the core is the isolation boundary; each suite runs in a fresh process
# from it.  Rebuild after changing a test system, then compare the run time with
# tools/run-tests-isolated.sh (which pays the ASDF load cost per suite).
set -eu
cd "$(dirname "$0")/.."
start=$(date +%s)
sbcl --non-interactive --load tools/build-test-core.lisp
end=$(date +%s)
core=_harness-fasl/test.core
printf 'TEST-CORE built=%ss size=%s\n' "$((end - start))" "$(du -h "$core" | cut -f1)"
