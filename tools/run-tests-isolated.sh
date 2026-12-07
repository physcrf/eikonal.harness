#!/bin/sh
# run-tests-isolated.sh --- run each test system in its own SBCL image.
#
#   tools/run-tests-isolated.sh                      # every test system
#   tools/run-tests-isolated.sh eikonal.harness.native.terminal-bash.tests ...
#
# tools/run-tests.sh loads every suite into one image, so a shared-state or
# ordering fault can make a green suite red only in the full run (RH2 §1.3).
# This script pays the load cost per suite: a red line here is that suite's own,
# and a suite that is green here but red in the shared image points at the
# cross-suite state, not at the test.
set -eu
cd "$(dirname "$0")/.."

if [ "$#" -gt 0 ]; then
    systems="$*"
else
    systems=$(python3 - <<'PY'
import pathlib, re
names=[]
for asd in sorted(pathlib.Path('.').rglob('*.asd')):
    if any(part in {"_harness-fasl", ".git", "vendor", "_reference"} for part in asd.parts):
        continue
    text = asd.read_text(encoding="utf-8", errors="replace")
    for name in re.findall(r'\(defsystem\s+"([^"]+)"', text, re.I):
        if name.endswith("/tests") or name.endswith(".tests"):
            names.append(name)
print(" ".join(sorted(set(names))))
PY
)
fi

failed=0
count=0
for system in $systems; do
    count=$((count + 1))
    log=$(mktemp)
    if sbcl --non-interactive \
            --eval '(load "tools/bootstrap.lisp")' \
            --eval "(handler-bind ((warning #'muffle-warning)) (asdf:test-system \"$system\"))" \
            >"$log" 2>&1; then
        summary=$(grep -o "Did [0-9]* checks" "$log" | tail -1 || true)
        echo "ISOLATED OK   $system ${summary:-}"
    else
        failed=$((failed + 1))
        echo "ISOLATED FAIL $system"
        tail -5 "$log" | sed 's/^/    /'
    fi
    rm -f "$log"
done
echo "ISOLATED suites=$count failed=$failed"
exit $([ "$failed" -eq 0 ] && echo 0 || echo 1)
