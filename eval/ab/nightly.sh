#!/usr/bin/env bash
# nightly.sh --- one command to re-run the A/B baseline and write a dated report.
#
#   DEEPSEEK_API_KEY=... [AB_REPEATS=3] eval/ab/nightly.sh [date-stamp]
#
# Results land under .ab/, the report under eval/ab/report-<stamp>.md.  AB_REPEATS
# (default 1) is shared by both runners and carried into the report's pass@k and
# variance.  Task failures are data, not a gate: this script exits non-zero only
# when a runner could not produce results (missing key, crashed process, bad
# report input).
set -euo pipefail

here=$(cd "$(dirname "$0")/../.." && pwd)
cd "$here"
if [ -z "${DEEPSEEK_API_KEY:-}" ]; then
  echo "nightly: DEEPSEEK_API_KEY is not set" >&2
  exit 2
fi
stamp=${1:-$(date +%Y%m%d)}
out=.ab
mkdir -p "$out"
python3 eval/ab/check-tasks.py

sbcl --non-interactive --load eval/ab/run-eikonal.lisp \
  > "$out/eikonal-results-$stamp.txt" 2> "$out/eikonal-err-$stamp.txt"
python3 eval/ab/run-dsh.py --out "$out/dsh-results-$stamp.txt" \
  --workspace "$out/dsh-root" --dsh-home "$out/dsh-home" \
  > "$out/dsh-stdout-$stamp.txt" 2> "$out/dsh-run-$stamp.err"
python3 eval/ab/report.py \
  --eikonal "$out/eikonal-results-$stamp.txt" \
  --dsh "$out/dsh-results-$stamp.txt" \
  --out "eval/ab/report-$stamp.md"
echo "nightly: report -> eval/ab/report-$stamp.md"
