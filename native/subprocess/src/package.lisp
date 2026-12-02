;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with three
;;;; source files: `types.ts' carries the vocabulary, `index.ts' the service and
;;;; the environment scrub, and `control.ts' the inherited control channel.
;;;; `index.ts' re-exports `types.ts', so the module is one namespace.
;;;;
;;;; The native service protocol is USEd because SUBPROCESS-RUNTIME is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;; Nothing else is imported.  The cancellation argument a spec may carry is a
;;;; EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL, named in docstrings only: no file here reads
;;;; it, which keeps that dependency off this package — the choice
;;;; EIKONAL.HARNESS.NATIVE.SANDBOX:SANDBOX and EIKONAL.HARNESS.NATIVE.PTC-RUNTIME:PTC-RUNTIME both made for the same
;;;; type.
;;;;
;;;; `dsh-http-proxy' is a dependency upstream for the child-environment proxy
;;;; overlay alone; see the source file header for that deviation.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed: CONTROL.LISP reads and
;;;; clears the inherited control-channel environment variable through it.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.subprocess
  (:use #:cl #:eikonal.harness.native.service)
  (:export
   ;; the environment vocabulary
   #:+dsh-env-prefix+
   #:eikonal.harness.environment-name-p
   #:sensitive-env-name-p
   #:scrubbed-parent-env

   ;; the service and its seam
   #:+subprocess-service-name+
   #:subprocess-runtime
   #:make-subprocess-runtime
   #:subprocess-runtime-disposers
   #:subprocess-resolve-executable
   #:subprocess-terminal-environment
   #:subprocess-spawn
   #:subprocess-spawn-terminal

   ;; one fully specified spawn request
   #:spawn-spec-argv
   #:spawn-spec-cwd
   #:spawn-spec-stdio
   #:spawn-spec-grace-ms
   #:spawn-spec-signal
   #:spawn-spec-env

   ;; the per-stream dispositions
   #:stdio-stdin
   #:stdio-stdout
   #:stdio-stderr
   #:stdio-control
   #:collect-mode-p
   #:collect-max-bytes
   #:collect-spill-max-bytes

   ;; a live process and the members it owes
   #:subprocess-handle
   #:subprocess-handle-stdin
   #:subprocess-handle-stdout
   #:subprocess-handle-stderr
   #:subprocess-handle-control
   #:subprocess-handle-collected
   #:subprocess-handle-done
   #:subprocess-handle-terminate
   #:subprocess-handle-wait-for-exit

   ;; bounded collection and its offset readers
   #:subprocess-collected-stdout
   #:subprocess-collected-stderr
   #:subprocess-output-reader
   #:subprocess-output-reader-read-from

   ;; the terminal-process primitive
   #:+terminal-signals+
   #:terminal-signal-p
   #:spawn-terminal-spec-argv
   #:spawn-terminal-spec-cwd
   #:spawn-terminal-spec-env
   #:spawn-terminal-spec-rows
   #:spawn-terminal-spec-cols
   #:spawn-terminal-spec-terminal-type
   #:spawn-terminal-spec-shell-activity
   #:spawn-terminal-spec-grace-ms
   #:spawn-terminal-spec-signal
   #:subprocess-terminal-handle
   #:subprocess-terminal-pid
   #:subprocess-terminal-output
   #:subprocess-terminal-done
   #:subprocess-terminal-write
   #:subprocess-terminal-resize
   #:subprocess-terminal-inspect-foreground
   #:subprocess-terminal-inspect-activity
   #:subprocess-terminal-signal-foreground
   #:subprocess-terminal-terminate

   ;; the inherited control channel
   #:+subprocess-control-fd+
   #:+subprocess-control-env+
   #:open-inherited-control-channel

   ;; failures
   #:subprocess-error
   #:subprocess-error-code
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation
   #:subprocess-executable-not-found-error
   #:subprocess-executable-not-found-error-command
   #:subprocess-executable-not-found-error-absolute-p
   #:inherited-control-channel-error))
