;;;; package.lisp --- package definition for the test suite

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.bash-sandbox/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.bash-sandbox
                #:make-sandbox-bash-executor
                #:bash-sandbox-current-directory
                #:sandbox-provider-of
                #:sandbox-policy-of
                #:classify-denial)
  (:import-from #:eikonal.harness.native.shell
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
  (:import-from #:eikonal.harness.native.compat
                #:host-service)
  (:import-from #:eikonal.harness.test-support.shell-testkit
                #:mount-native-shell)
  (:import-from #:eikonal.harness.test-support.subprocess-testkit
                #:make-native-subprocess)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+)
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:+sandbox-service-name+
                #:+sandbox-unavailable-code+
                #:sandbox-provider
                #:sandbox-confine
                #:make-sandbox-unavailable-error
                #:sandbox-unavailable-error)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error.code)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
