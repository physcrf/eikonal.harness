#!/usr/bin/env bash
# smoke-image.sh --- prove a saved image boots the standard tree without compiling.
#
#   tools/smoke-image.sh [--image PATH] [--no-build]
#
# Builds the production image (unless --no-build), writes a minimal configuration
# in a scratch directory, starts the image against it, and checks that the audit
# reports zero inactive rows.  When strace is installed the image is started a
# second time under it and the trace must contain no .asd or .fasl access, which
# is the observable form of "startup does not invoke ASDF or compile".
#
# The printed SMOKE-IMAGE-OK line carries the wall-clock start in milliseconds so
# the number can be compared with the source-boot path.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
checkout=$(cd "$here/.." && pwd)
image=$checkout/build/eikonal-harness
build=1

while [ "$#" -gt 0 ]; do
    case "$1" in
        --image)
            [ "$#" -ge 2 ] || { echo "smoke-image.sh: --image needs a value" >&2; exit 2; }
            image=$2
            shift
            ;;
        --no-build) build=0 ;;
        -h|--help)
            awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
            exit 0
            ;;
        *)
            echo "smoke-image.sh: unknown option: $1" >&2
            exit 2
            ;;
    esac
    shift
done

if [ "$build" = 1 ]; then
    "$here/build-image.sh" --prod >/tmp/smoke-image-build.log 2>&1 || {
        cat /tmp/smoke-image-build.log >&2
        echo "SMOKE-IMAGE-FAILED build" >&2
        exit 1
    }
fi

scratch=$(mktemp -d "${TMPDIR:-/tmp}/dsh-image-smoke.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

mkdir -p "$scratch/workspace" "$scratch/home"
cat > "$scratch/config.lisp" <<EOF
(:workspace "$scratch/workspace"
 :home "$scratch/home"
 :permission-mode "workspace-write")
EOF

start=$(date +%s%N)
set +e
output=$("$image" --config "$scratch/config.lisp" 2>&1)
status=$?
set -e
end=$(date +%s%N)
elapsed_ms=$(( (end - start) / 1000000 ))

set +e
help=$("$image" --help 2>&1)
help_status=$?
version=$("$image" --version 2>&1)
version_status=$?
set -e

if [ "$help_status" -ne 0 ] || ! printf '%s' "$help" | grep -q -- '--config PATH'; then
    echo "SMOKE-IMAGE-FAILED --help" >&2
    exit 1
fi
if [ "$version_status" -ne 0 ] || ! printf '%s' "$version" | grep -q 'eikonal-harness'; then
    echo "SMOKE-IMAGE-FAILED --version" >&2
    exit 1
fi

printf '%s\n' "$output"
if [ "$status" -ne 0 ]; then
    echo "SMOKE-IMAGE-FAILED status=$status" >&2
    exit 1
fi
case "$output" in
    *"0 inactive"*) ;;
    *) echo "SMOKE-IMAGE-FAILED no '0 inactive' in the audit" >&2; exit 1 ;;
esac
case "$output" in
    *"inactive=0"*) ;;
    *) echo "SMOKE-IMAGE-FAILED no 'inactive=0' summary" >&2; exit 1 ;;
esac

compilation_free=unchecked
if command -v strace >/dev/null 2>&1; then
    trace=$scratch/trace
    strace -f -e trace=openat,open,write -o "$trace" \
        "$image" --config "$scratch/config.lisp" >/dev/null 2>&1
    if grep -E '\.(asd|fasl)' "$trace" >/dev/null 2>&1; then
        echo "SMOKE-IMAGE-FAILED startup accessed an .asd or .fasl:" >&2
        grep -E '\.(asd|fasl)' "$trace" >&2 | head -20
        exit 1
    fi
    compilation_free=verified
fi

printf 'SMOKE-IMAGE-OK image=%s start_ms=%d compilation_free=%s\n' \
       "$image" "$elapsed_ms" "$compilation_free"
