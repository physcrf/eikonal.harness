;;;; profiles.lisp --- the bubblewrap profile arguments
;;;;
;;;; Port of the `bwrapProfileArgs' half of
;;;; `packages/sandbox/sandbox-local/src/profiles.ts'.  The file's other builders
;;;; belong to rungs this port does not carry: `landlockProfileArgs' to the Linux
;;;; fallback, `sandbox-exec' and its SBPL profile to darwin, and the runner-side
;;;; grants to win32.  Their shared writable-root derivation is already ported
;;;; (EIKONAL.HARNESS.SANDBOX.SANDBOX:WRITABLE-ROOTS), which is where the mode's meaning lives;
;;;; bwrap, as that file records, keeps its own grant spellings.
;;;;
;;;; One difference from the original:
;;;;
;;;;   A profile is a list, not an array
;;;;     `string[]' is a list here, the shape the rest of this port builds argv
;;;;     fragments in.  The seam's ARGV is a vector of strings, which is the one
;;;;     place the shape is contractual, and INDEX coerces there once.

(in-package #:eikonal.harness.native.sandbox-local)

(defun bwrap-profile-args (policy)
  "The bubblewrap profile arguments for POLICY, before the trailing separator.

POLICY is a resolved policy plist (see EIKONAL.HARNESS.SANDBOX.SANDBOX:SANDBOX-CONFINE): it
carries `:MODE' and the absolute `:WORKSPACE-ROOT'.  The whole host filesystem is
bound read-only, so every mode starts from the same readable world; a mode that
promises writes adds exactly the grant its meaning names — an ephemeral `/tmp' and
a read-write bind of the workspace root.  `:READ-ONLY' adds nothing, and
`:DANGER-FULL-ACCESS' never reaches this builder, because the consuming executor
bypasses the provider for it.

The workspace root is used as the policy spells it: SANDBOX-CONFINE has already
resolved it with CANONICAL-PATH, and bwrap resolves the bind's two sides."
  (let ((args (list "--ro-bind" "/"
                    "/"
                    "--dev" "/dev"
                    "--unshare-pid"
                    ;; RH1.4: the sandboxed modes have no network.  The host's
                    ;; provider call is outside bwrap; a tool that needs network
                    ;; must run under :danger-full-access (explicit permission).
                    "--unshare-net"
                    "--proc" "/proc"
                    "--die-with-parent")))
    (when (eq (getf policy :mode) :workspace-write)
      (let ((root (getf policy :workspace-root)))
        (setf args (append args (list "--tmpfs" "/tmp"
                                      "--bind" root root)))
        ;; 部署额外批准的常驻工作区（eikonal 的 `~/.quicklisp/local-projects'）：
        ;; 和 fs 侧 WRITABLE-ROOTS 同一份策略，不然「写工具能写、bash 不能写」。
        (dolist (extra (getf policy :extra-roots))
          (setf args (append args (list "--bind" extra extra))))))
    args))
