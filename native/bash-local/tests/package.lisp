;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture has to
;;;; stand in for a service the module consumes, through that service's own
;;;; package: the native shell seam, the native settings seam, the still-legacy
;;;; subprocess seam, and the mount helpers the migrated suites share.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.bash-local/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.bash-local
                #:local-bash-executor
                #:make-local-bash-executor
                #:bash-local-run-argv
                #:bash-local-start-argv
                #:bash-local-executor-config
                #:bash-local-executor-source
                #:bash-local-executor-settings
                #:bash-local-current-directory
                #:merge-env
                #:+env-overrides+
                #:+default-grace-ms+
                #:+default-max-spill-bytes+
                #:+config-schema+
                #:validate-config
                #:resolve-configuration
                #:assert-positive-finite
                #:assert-serviceable-bash-config
                #:bash-shell-process
                #:bash-shell-process-stdout-offset
                #:bash-shell-process-stderr-offset
                #:bash-local-error
                #:bash-local-error-code
                #:invalid-config-number-error
                #:invalid-config-number-error-name
                #:dropped-collect-stream-error)
  (:import-from #:eikonal.harness.native.shell
                #:+shell-service-name+
                #:+shell-settings-namespace+
                #:shell-resolve
                #:shell-run
                #:shell-start
                #:shell-run-result-exit-code
                #:shell-run-result-signal
                #:shell-run-result-timed-out
                #:shell-run-result-aborted
                #:shell-run-result-timeout-ms
                #:shell-run-result-stdout
                #:shell-run-result-stderr
                #:shell-process
                #:shell-process-status
                #:shell-process-exit-code
                #:shell-process-signal
                #:shell-process-done
                #:shell-process-read-output
                #:shell-process-kill
                #:shell-process-read-delta
                #:shell-process-read-lossy
                #:shell-process-read-stdout-spill-path
                #:shell-process-read-stderr-spill-path
                #:collected-output-text
                #:collected-output-truncated
                #:collected-output-spill-path
                #:shell-exec-spec-command
                #:shell-exec-spec-workdir
                #:shell-exec-spec-timeout-ms
                #:shell-exec-spec-stdout-max-bytes
                #:shell-exec-spec-stdin
                #:shell-exec-spec-env
                #:shell-exec-spec-dsh-env
                #:shell-exec-spec-sandbox-policy)
  (:import-from #:eikonal.harness.native.compat
                #:host-service)
  (:import-from #:eikonal.harness.native.settings
                #:settings
                #:settings-stopped-p
                #:settings-update
                #:settings-describe
                #:settings-descriptor-ns
                #:settings-registrations
                #:settings-registration-order
                #:settings-scope-get)
  (:import-from #:eikonal.harness.test-support.shell-testkit
                #:mount-native-shell)
  (:import-from #:eikonal.harness.test-support.subprocess-testkit
                #:mount-native-subprocess
                #:make-native-subprocess)
  (:import-from #:eikonal.harness.test-support.settings-testkit
                #:mount-native-settings)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+
                #:subprocess-runtime
                #:subprocess-spawn
                #:subprocess-handle
                #:subprocess-handle-done
                #:subprocess-handle-terminate
                #:subprocess-output-reader
                #:subprocess-output-reader-read-from)
  (:import-from #:eikonal.harness.native.subprocess-local
                #:local-subprocess-runtime)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
