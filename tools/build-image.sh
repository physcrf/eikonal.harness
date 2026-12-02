#!/usr/bin/env bash
# build-image.sh --- save the harness as an executable image.
#
#   tools/build-image.sh                 # production image: build/eikonal-harness
#   tools/build-image.sh --dev           # development image with Slynk (when present)
#   tools/build-image.sh --output /tmp/eikonal-harness
#
# The production image reports the standard driver's startup audit and exits 0
# when every row activated.  The development image defaults to the debug policy
# and holds after a successful boot so a Slynk client can attach; pass --once to
# make it behave like the production image for a smoke run.
#
# Building is the only step that uses ASDF.  The saved image starts without
# reading an .asd, loading a system, or compiling anything.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)

kind=prod
output=
compression=nil

usage() {
    awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"
}

while [ "$#" -gt 0 ]; do
    case "$1" in
        --prod) kind=prod ;;
        --dev) kind=dev ;;
        -o|--output)
            [ "$#" -ge 2 ] || { echo "build-image.sh: $1 needs a value" >&2; exit 2; }
            output=$2
            shift
            ;;
        --compression) compression=true ;;
        -h|--help) usage; exit 0 ;;
        *)
            echo "build-image.sh: unknown option: $1" >&2
            usage >&2
            exit 2
            ;;
    esac
    shift
done

export IMAGE_KIND=$kind
export IMAGE_OUTPUT="$output"
export IMAGE_COMPRESSION=$compression

exec sbcl --non-interactive --load "$here/build-image.lisp"
