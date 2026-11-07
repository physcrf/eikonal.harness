;;;; package.lisp --- package definition for the test suite

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.shell.bash-sandbox/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.shell.bash-sandbox
                #:sandbox-bash-executor
                #:bash-sandbox-executor-mode
                #:bash-sandbox-process-facts
                #:sandbox-provider-of
                #:sandbox-policy-of
                #:classify-denial
                #:is-runner-spawn-failure
                #:classify-runner-failure
                #:matches-signature)
  (:import-from #:eikonal.harness.shell.shell
                #:+shell-service-name+
                #:shell-sandbox-mode
                #:shell-resolve
                #:shell-run
                #:shell-start
                #:shell-run-result-exit-code
                #:shell-run-result-stdout
                #:shell-run-result-stderr
                #:shell-run-result-sandbox
                #:shell-process-status
                #:shell-process-done
                #:shell-process-read-output
                #:shell-process-kill
                #:shell-process-sandbox
                #:shell-process-read-delta
                #:collected-output-text
                #:shell-exec-spec-sandbox-policy
                #:shell-sandbox-info-mode
                #:shell-sandbox-info-denied
                #:shell-sandbox-info-enforcement
                #:shell-sandbox-info-runner-failed)
  (:import-from #:eikonal.harness.shell.bash-local
                #:bash-local-current-directory)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+)
  (:import-from #:eikonal.harness.subprocess.subprocess-local
                #:local-subprocess-runtime-internals)
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:+sandbox-service-name+
                #:+sandbox-unavailable-code+
                #:sandbox-provider
                #:sandbox-confine
                #:make-sandbox-unavailable-error)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy
                #:sandbox-policy-default-mode
                #:sandbox-policy-resolve)
  (:import-from #:eikonal.harness.session.session-projection
                #:session-projection-registry)
  (:import-from #:eikonal.harness.llm.llm
                #:harness.error.code)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
