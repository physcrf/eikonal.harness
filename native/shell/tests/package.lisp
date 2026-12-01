;;;; package.lisp --- package definition for the test suite

(defpackage #:eikonal.harness.native.shell/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.shell
                #:+shell-service-name+
                #:+shell-settings-namespace+
                #:+dsh-env-prefix+
                #:shell-executor
                #:shell-sandbox-mode
                #:shell-resolve
                #:shell-run
                #:shell-start
                #:shell-process
                #:shell-process-done
                #:shell-process-read-output
                #:shell-process-kill
                #:shell-process-status
                #:shell-process-exit-code
                #:shell-process-signal
                #:shell-exec-request-command
                #:shell-exec-request-workdir
                #:shell-exec-request-timeout-ms
                #:shell-exec-request-stdout-max-bytes
                #:shell-exec-request-signal
                #:shell-exec-request-sandbox-policy
                #:shell-exec-spec-command
                #:shell-exec-spec-workdir
                #:shell-exec-spec-timeout-ms
                #:shell-exec-spec-stdout-max-bytes
                #:shell-exec-spec-sandbox-policy
                #:shell-run-result-exit-code
                #:shell-run-result-stdout
                #:shell-run-result-sandbox
                #:collected-output-text
                #:collected-output-truncated
                #:parse-exit-status
                #:parsed-exit-status-body
                #:parsed-exit-status-exit-code
                #:parsed-exit-status-signal
                #:shell-error
                #:shell-error-code
                #:unimplemented-operation-error)
  (:export #:run-tests))
