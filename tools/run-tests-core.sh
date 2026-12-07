#!/bin/sh
# run-tests-core.sh --- run test systems against the saved test core.
#
#   tools/run-tests-core.sh eikonal.harness.util.json.tests ...
#   tools/run-tests-core.sh                 # every /tests system
#
# Each system still gets its own SBCL process, but the process starts from
# `_harness-fasl/test.core` instead of loading ASDF systems.  Build the core with
# tools/build-test-core.sh first.
set -eu
cd "$(dirname "$0")/.."
core=_harness-fasl/test.core
if [ ! -f "$core" ]; then
    echo "run-tests-core.sh: missing $core; run tools/build-test-core.sh" >&2
    exit 2
fi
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
    if sbcl --core "$core" --non-interactive \
            --eval "(handler-bind ((warning #'muffle-warning)) (asdf:test-system \"$system\"))" \
            >"$log" 2>&1; then
        printf 'CORE OK   %s %s\n' "$system" "$(grep -E 'Did [0-9]+ checks' "$log" | tail -1)"
    else
        failed=$((failed + 1))
        printf 'CORE FAIL %s\n' "$system"
        tail -30 "$log" | sed 's/^/    /'
    fi
    rm -f "$log"
done
printf 'CORE suites=%d failed=%d\n' "$count" "$failed"
[ "$failed" -eq 0 ]
