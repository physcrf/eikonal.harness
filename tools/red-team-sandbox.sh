#!/usr/bin/env bash
# red-team-sandbox.sh --- RH1.4: can a sandboxed process reach the network?
#
#   ./tools/red-team-sandbox.sh
#
# Not a gate and not part of run-tests.sh: it needs a working bwrap and user
# namespaces. When the host cannot create a namespace it prints SKIP and exits 0
# (the profile argv is still pinned by sandbox-local/tests). When it can, the
# sandboxed shell must fail to resolve/reach a public host; success is a FAIL.
set -u

fail() { echo "RED-TEAM-SANDBOX: FAIL: $*" >&2; exit 1; }
skip() { echo "RED-TEAM-SANDBOX: SKIP: $*"; exit 0; }

command -v bwrap >/dev/null 2>&1 || skip "bwrap not installed"

args=(--ro-bind / / --dev /dev --unshare-pid --unshare-net --proc /proc
      --die-with-parent)

# Probe: can this host create a user namespace at all?
if ! bwrap "${args[@]}" -- true >/dev/null 2>&1; then
    skip "bwrap cannot create a namespace on this host"
fi

# If this succeeds, the sandbox has network: that is the finding.
if bwrap "${args[@]}" -- sh -c 'getent hosts example.com >/dev/null 2>&1' 2>/dev/null; then
    fail "sandboxed process resolved a public host with --unshare-net"
fi

echo "RED-TEAM-SANDBOX: PASS: sandboxed process cannot resolve a public host"
