#!/usr/bin/env bash
# gate-image.sh --- CI gate for the saved image's startup and size budgets.
#
#   tools/gate-image.sh
#
# Builds the production image, starts it against a fresh minimal configuration,
# and asserts the deployment facts docs/image-deployment.md records:
#
#   * exit status 0 with an `inactive=0' audit summary;
#   * startup wall time under CI_IMAGE_MAX_MS (default 2000 ms; measured ~229 ms);
#   * image size under CI_IMAGE_MAX_MIB (default 150 MiB; measured ~81 MiB).
#
# The build and the startup are timed separately and both are reported, because
# the build is a deployment cost while startup is the number the image exists to
# improve.  The gate is deliberately cheap: one build plus one process start.
#
# Environment:
#   CI_SKIP_IMAGE=1     skip the gate (constrained machines); prints CI-IMAGE-SKIPPED
#   CI_IMAGE_REUSE=1    reuse an existing executable image instead of rebuilding
#   CI_IMAGE_PATH=PATH  image to build/check (default <checkout>/build/eikonal-harness)
#   CI_IMAGE_MAX_MS=N   startup budget in milliseconds (default 2000)
#   CI_IMAGE_MAX_MIB=N  image size cap in MiB (default 150)
#
# Exit codes: 0 the image started inside both budgets; 1 a budget, build, audit,
# or process-status check failed.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
checkout=$(cd "$here/.." && pwd)
image=${CI_IMAGE_PATH:-"$checkout/build/eikonal-harness"}
max_ms=${CI_IMAGE_MAX_MS:-2000}
max_mib=${CI_IMAGE_MAX_MIB:-150}
reuse=${CI_IMAGE_REUSE:-0}

case "$image" in
    /*) ;;
    *) image="$checkout/$image" ;;
esac

case "${CI_SKIP_IMAGE:-0}" in
    1|true|TRUE|yes|YES)
        echo "CI-IMAGE-SKIPPED CI_SKIP_IMAGE=${CI_SKIP_IMAGE}"
        exit 0
        ;;
esac

started=$(date +%s%N)
scratch=$(mktemp -d "${TMPDIR:-/tmp}/dsh-image-gate.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

# --- build -----------------------------------------------------------------
build=reused
build_ms=0
if [ "$reuse" = 1 ] && [ -x "$image" ]; then
    :
else
    build_started=$(date +%s%N)
    if ! "$here/build-image.sh" --prod --output "$image" >"$scratch/build.log" 2>&1; then
        cat "$scratch/build.log" >&2
        echo "CI-IMAGE-FAILED build" >&2
        exit 1
    fi
    build_ended=$(date +%s%N)
    build_ms=$(( (build_ended - build_started) / 1000000 ))
    build=built
fi

if [ ! -x "$image" ]; then
    echo "CI-IMAGE-FAILED image is missing or not executable: $image" >&2
    exit 1
fi

# --- minimal configuration and one startup ---------------------------------
mkdir -p "$scratch/workspace" "$scratch/home"
cat > "$scratch/config.lisp" <<EOF
(:workspace "$scratch/workspace"
 :home "$scratch/home"
 :permission-mode "workspace-write")
EOF

start=$(date +%s%N)
if output=$("$image" --config "$scratch/config.lisp" 2>&1); then
    status=0
else
    status=$?
fi
end=$(date +%s%N)
start_ms=$(( (end - start) / 1000000 ))

if [ "$status" -ne 0 ]; then
    printf '%s\n' "$output" >&2
    echo "CI-IMAGE-FAILED status=$status" >&2
    exit 1
fi
case "$output" in
    *"inactive=0"*) ;;
    *)
        printf '%s\n' "$output" >&2
        echo "CI-IMAGE-FAILED no 'inactive=0' summary" >&2
        exit 1
        ;;
esac

# --- size ------------------------------------------------------------------
size_bytes=$(stat -c %s "$image")
max_bytes=$(( max_mib * 1024 * 1024 ))
size_mib=$(awk -v bytes="$size_bytes" 'BEGIN { printf "%.1f", bytes / 1048576 }')

failure=
if [ "$start_ms" -gt "$max_ms" ]; then
    failure="startup ${start_ms}ms exceeds budget ${max_ms}ms"
fi
if [ "$size_bytes" -gt "$max_bytes" ]; then
    failure="${failure:+$failure; }size ${size_mib}MiB exceeds ${max_mib}MiB cap"
fi

if [ -n "$failure" ]; then
    printf '%s\n' "$output" >&2
    echo "CI-IMAGE-FAILED $failure" >&2
    exit 1
fi

ended=$(date +%s%N)
total_ms=$(( (ended - started) / 1000000 ))

printf '%s\n' "$output"
printf 'CI-IMAGE-OK image=%s build=%s build_ms=%d start_ms=%d budget_ms=%d size_bytes=%d size_mib=%s cap_mib=%d total_ms=%d\n' \
       "$image" "$build" "$build_ms" "$start_ms" "$max_ms" \
       "$size_bytes" "$size_mib" "$max_mib" "$total_ms"
