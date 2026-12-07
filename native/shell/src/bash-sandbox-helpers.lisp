;;;; helpers.lisp --- shell-result projection over the shared sandbox diagnostics
;;;;
;;;; Port of `packages/shell/bash-sandbox/src/helpers.ts'.  The original re-exports
;;;; `isRunnerSpawnFailure', `classifyRunnerFailure', and `matchesSignature' from
;;;; the sandbox seam and adds one projection, so the re-exports have no code here
;;;; — they travel through the package's own export list — and this file carries
;;;; the denial projection alone.
;;;;
;;;; One difference from the original:
;;;;
;;;;   A settled run is a plist and its stderr is a collected output
;;;;     `inspect(result.exitCode, result.stderr.text, …)' is read with the shell
;;;;     seam's readers here, so CLASSIFY-DENIAL names the two members it reads
;;;;     rather than taking a `ShellRunResult' shape for granted.

(in-package #:eikonal.harness.native.bash-sandbox)

(defun classify-denial (result signatures)
  "Whether RESULT's failed run matches the active backend's denial dialect.

RESULT is a SHELL-RUN-RESULT plist and SIGNATURES is the vector of case-insensitive
denial substrings the active wrap reported; a clean exit or a signal kill is never a
denial, which is MATCHES-SIGNATURE's own rule."
  (matches-signature (shell-run-result-exit-code result)
                     (collected-output-text (shell-run-result-stderr result))
                     signatures))
