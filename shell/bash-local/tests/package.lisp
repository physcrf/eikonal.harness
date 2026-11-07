;;;; package.lisp --- package definition for the test suite

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.shell.bash-local/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.shell.bash-local
                #:local-bash-executor
                #:bash-local-run-argv
                #:bash-local-start-argv
                #:bash-local-config-timeout-ms
                #:bash-local-executor-config
                #:bash-local-current-directory
                #:merge-env
                #:+env-overrides+
                #:+default-grace-ms+
                #:+default-max-spill-bytes+
                #:+config-schema+
                #:validate-config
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
  (:import-from #:eikonal.harness.shell.shell
                #:+shell-service-name+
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
                #:shell-run-result-sandbox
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
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+
                #:subprocess-runtime
                #:subprocess-spawn
                #:subprocess-handle
                #:subprocess-handle-done
                #:subprocess-handle-terminate
                #:subprocess-output-reader
                #:subprocess-output-reader-read-from)
  (:import-from #:eikonal.harness.subprocess.subprocess-local
                #:local-subprocess-runtime
                #:local-subprocess-runtime-internals)
  (:import-from #:eikonal.harness.settings.settings
                #:settings
                #:settings-provider-writable-p
                #:settings-provider-load
                #:settings-provider-persist
                #:settings-update
                #:settings-describe
                #:settings-descriptor-ns)
  (:import-from #:eikonal.harness.shell.shell
                #:+shell-settings-namespace+)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
