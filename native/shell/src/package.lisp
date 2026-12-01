;;;; package.lisp --- package definition for the native bash execution seam
;;;;
;;;; Port of EIKONAL.HARNESS.SHELL.SHELL.  The package is the native port's own,
;;;; and the native service protocol is USEd because SHELL-EXECUTOR is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.
;;;;
;;;; Three families are imported rather than re-authored, because their identity
;;;; is what makes the transition work:
;;;;
;;;;   +SHELL-SERVICE-NAME+ is imported, not redefined
;;;;     It is the key a consumer resolves the service by.  The adapter's
;;;;     `:provide' alist maps the native service onto this exact symbol, so both
;;;;     sides must name one key.
;;;;
;;;;   +SHELL-SETTINGS-NAMESPACE+ is imported, not redefined
;;;;     The settings namespace is shared by both provider families, and a
;;;;     second string would still be EQUAL; keeping the legacy object means a
;;;;     settings document resolves the same way under both spellings.
;;;;
;;;;   SHELL-ERROR and UNIMPLEMENTED-OPERATION-ERROR are imported, not re-authored
;;;;     The legacy providers (BASH-LOCAL, BASH-SANDBOX) still signal the legacy
;;;;     conditions, and native consumers catch them with the names this package
;;;;     exports.  Two packages spelling the same condition would be two classes,
;;;;     and no handler would catch the other one.
;;;;
;;;; The vocabulary readers, the exit-status parser, and the protocol generics
;;;; are copied and re-homed: they are plain functions and generics this package
;;;; owns.  The bridge at the end of INDEX.LISP specializes both the native and
;;;; the legacy spelling on each other's classes, so either package's consumers
;;;; can call through the object the tree provides.
;;;;
;;;; The managed-environment prefix is imported from the subprocess seam that
;;;; owns it and re-exported, because this seam re-exports it so a bash consumer
;;;; keeps one import root.

(defpackage #:eikonal.harness.native.shell
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.shell.shell
                ;; the key a consumer resolves the service by
                #:+shell-service-name+
                ;; the settings namespace both provider families share
                #:+shell-settings-namespace+
                ;; the refusal family the legacy providers still signal
                #:shell-error
                #:shell-error-code
                #:unimplemented-operation-error
                #:unimplemented-operation-error-object-class
                #:unimplemented-operation-error-operation)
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
