;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with three
;;;; source files: `types.ts' carries the execution shapes, `render.ts' the
;;;; exit-status marker parser, and `index.ts' the service and the settings
;;;; namespace.  `index.ts' re-exports the other two, so the module is one
;;;; namespace.
;;;;
;;;; The subprocess seam's managed-environment prefix is imported and re-exported
;;;; rather than reached through a package prefix, because this seam re-exports
;;;; it so a bash consumer keeps one import root.  EIKONAL.HARNESS.LLM.LLM owns HARNESS.ERROR,
;;;; which the port's fail-closed errors extend, so it is written with its prefix
;;;; where a condition needs it.

(defpackage #:eikonal.harness.shell.shell
  (:use #:cl)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+dsh-env-prefix+)
  (:export
   ;; the settings namespace and the service
   #:+shell-settings-namespace+
   #:+shell-service-name+
   #:shell-executor
   #:shell-sandbox-mode
   #:shell-resolve
   #:shell-run
   #:shell-start

   ;; the managed-environment vocabulary, re-exported
   #:+dsh-env-prefix+

   ;; one caller request and its resolved spec
   #:shell-exec-request-command
   #:shell-exec-request-workdir
   #:shell-exec-request-timeout-ms
   #:shell-exec-request-stdout-max-bytes
   #:shell-exec-request-signal
   #:shell-exec-request-stdin
   #:shell-exec-request-env
   #:shell-exec-request-dsh-env
   #:shell-exec-request-sandbox-policy
   #:shell-exec-spec-command
   #:shell-exec-spec-workdir
   #:shell-exec-spec-timeout-ms
   #:shell-exec-spec-stdout-max-bytes
   #:shell-exec-spec-signal
   #:shell-exec-spec-stdin
   #:shell-exec-spec-env
   #:shell-exec-spec-dsh-env
   #:shell-exec-spec-sandbox-policy

   ;; a captured output stream and a sandbox fact
   #:collected-output-text
   #:collected-output-truncated
   #:collected-output-spill-path
   #:shell-sandbox-info-mode
   #:shell-sandbox-info-denied
   #:shell-sandbox-info-enforcement
   #:shell-sandbox-info-runner-failed

   ;; the foreground outcome
   #:shell-run-result-exit-code
   #:shell-run-result-signal
   #:shell-run-result-timed-out
   #:shell-run-result-aborted
   #:shell-run-result-timeout-ms
   #:shell-run-result-stdout
   #:shell-run-result-stderr
   #:shell-run-result-sandbox

   ;; a background process
   #:shell-process
   #:shell-process-status
   #:shell-process-exit-code
   #:shell-process-signal
   #:shell-process-sandbox
   #:shell-process-done
   #:shell-process-read-output
   #:shell-process-kill
   #:+shell-process-statuses+
   #:shell-process-status-p

   ;; one incremental background read
   #:shell-process-read-delta
   #:shell-process-read-lossy
   #:shell-process-read-stdout-spill-path
   #:shell-process-read-stderr-spill-path

   ;; the exit-status marker parser
   #:parsed-exit-status
   #:parse-exit-status
   #:parsed-exit-status-body
   #:parsed-exit-status-exit-code
   #:parsed-exit-status-signal

   ;; failures
   #:shell-error
   #:shell-error-code
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation))
