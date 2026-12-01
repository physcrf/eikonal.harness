#!/usr/bin/env bash
# ci-install-quicklisp.sh --- install/verify the pinned Quicklisp distribution.
#
# The dist version lives in tools/quicklisp-dist.txt, not in this script, so
# the CI cache key and a human's local rebuild name the same release.  The
# installer gets the explicit :dist-url (not :dist-version) because the latter
# builds the wrong /dist/<version>/ URL; a fresh install already lands on the
# pinned dist.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
checkout=$(cd "$here/.." && pwd)
dist=$(tr -d '[:space:]' < "$checkout/tools/quicklisp-dist.txt")
qlhome="$HOME/.quicklisp"

if [ -z "$dist" ]; then
    echo "ci-install-quicklisp: tools/quicklisp-dist.txt is empty" >&2
    exit 2
fi

if [ ! -f "$qlhome/setup.lisp" ]; then
    echo "ci-install-quicklisp: installing Quicklisp $dist into $qlhome"
    tmp=$(mktemp)
    trap 'rm -f "$tmp"' EXIT
    curl -fsSL https://beta.quicklisp.org/quicklisp.lisp -o "$tmp"
    sbcl --non-interactive --load "$tmp" \
         --eval "(quicklisp-quickstart:install :path (merge-pathnames \".quicklisp/\" (user-homedir-pathname)) :dist-url \"http://beta.quicklisp.org/dist/quicklisp/$dist/distinfo.txt\")"
else
    current=$(sbcl --noinform --non-interactive --load "$qlhome/setup.lisp" \
                   --eval '(format t "~a" (ql:dist-version "quicklisp"))' 2>/dev/null \
              | tail -n 1)
    if [ "$current" != "$dist" ]; then
        echo "ci-install-quicklisp: cached dist $current != pinned $dist; replacing"
        sbcl --non-interactive --load "$qlhome/setup.lisp" \
             --eval "(ql-dist:install-dist \"http://beta.quicklisp.org/dist/quicklisp/$dist/distinfo.txt\" :prompt nil :replace t)"
    fi
fi

current=$(sbcl --noinform --non-interactive --load "$qlhome/setup.lisp" \
               --eval '(format t "~a" (ql:dist-version "quicklisp"))' 2>/dev/null \
          | tail -n 1)
if [ "$current" != "$dist" ]; then
    echo "ci-install-quicklisp: expected $dist, got $current" >&2
    exit 1
fi
echo "QUICKLISP-OK dist=$current home=$qlhome"
