#!/usr/bin/env bash
# install-hooks.sh --- wire tools/pre-commit.sh into this checkout's git hooks.
#
#   ./tools/install-hooks.sh
#
# The hook file is per-checkout (never committed), so a fresh clone runs this
# once.  It refuses to clobber a hook that was not written by this script: the
# existing `prepare-commit-msg' belongs to lefthook, and silently replacing a
# hook is worse than asking the maintainer to look.
set -euo pipefail

here=$(cd "$(dirname "$0")" && pwd)
checkout=$(cd "$here/.." && pwd)
hooks=$(git -C "$checkout" rev-parse --git-path hooks)
hook=$hooks/pre-commit

mkdir -p "$hooks"
if [ -e "$hook" ] && ! grep -q "tools/pre-commit.sh" "$hook"; then
    echo "install-hooks.sh: refusing to replace an unknown $hook" >&2
    echo "inspect it, remove it, and re-run this script" >&2
    exit 1
fi

cat >"$hook" <<'HOOK'
#!/bin/sh
# Installed by tools/install-hooks.sh; the checks live in tools/pre-commit.sh.
root=$(git rev-parse --show-toplevel) || exit 0
exec "$root/tools/pre-commit.sh"
HOOK
chmod +x "$hook"
echo "installed $hook"
