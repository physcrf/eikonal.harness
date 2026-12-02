;;;; package.lisp --- package definition for the native bash execution seam
;;;;
;;;; The package is the native port's own, and the native service protocol is
;;;; USEd because SHELL-EXECUTOR is a DEFINE-SERVICE class whose ACTIVATE and
;;;; DEACTIVATE are specializations.
;;;;
;;;; Every name in the seam is now authored here: +SHELL-SERVICE-NAME+,
;;;; +SHELL-SETTINGS-NAMESPACE+, SHELL-ERROR and UNIMPLEMENTED-OPERATION-ERROR,
;;;; the vocabulary readers, the exit-status parser, the process class and
;;;; accessors, and the four protocol generics.  The retired
;;;; EIKONAL.HARNESS.SHELL.SHELL package is no longer a dependency, so there is
;;;; one spelling of the key a consumer resolves, the condition a provider
;;;; signals, and the operations every provider implements.
;;;;
;;;; The managed-environment prefix is imported from the subprocess seam that
;;;; owns it and re-exported, because this seam re-exports it so a bash consumer
;;;; keeps one import root.

(defpackage #:eikonal.harness.native.shell
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+dsh-env-prefix+)
  (:export
   ;; the settings namespace and the service key
   #:+shell-settings-namespace+
   #:+shell-service-name+

   ;; the native service and its constructor arguments
   #:shell-executor
   #:make-shell-executor
   #:shell-executor-disposers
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
