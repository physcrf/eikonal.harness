;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; source file.  Everything this module consumes from another seam is imported
;;;; rather than reached through a package prefix — the reading the rest of this
;;;; checkout settled on: this is a consumer of those vocabularies and not an
;;;; extension of them.

(defpackage #:eikonal.harness.shell.bash-local
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.shell.shell
                #:+shell-settings-namespace+
                #:shell-executor
                #:shell-resolve
                #:shell-run
                #:shell-start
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
                #:shell-process
                #:shell-process-status
                #:shell-process-exit-code
                #:shell-process-signal
                #:shell-process-done
                #:shell-process-read-output
                #:shell-process-kill)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+
                #:subprocess-runtime
                #:subprocess-spawn
                #:subprocess-handle-done
                #:subprocess-handle-wait-for-exit
                #:subprocess-handle-terminate
                #:subprocess-handle-collected
                #:subprocess-collected-stdout
                #:subprocess-collected-stderr
                #:subprocess-output-reader-read-from)
  (:import-from #:eikonal.harness.util.timeout
                #:clamp-timeout
                #:make-deadline
                #:deadline-signal
                #:deadline-dispose
                #:timeout-of
                #:abort-signal-aborted-p)
  (:import-from #:eikonal.harness.settings.settings
                #:defconfig
                #:settings
                #:settings-install-section)
  (:export
   ;; the executor
   #:local-bash-executor
   #:bash-local-executor-source
   #:bash-local-run-argv
   #:bash-local-start-argv
   #:bash-local-on-process-done
   #:bash-local-spawn-spec
   #:make-bash-shell-process
   #:bash-shell-process-executor
   #:bash-shell-process-handle
   #:bash-shell-process-spec
   #:bash-shell-process-stdout-reader
   #:bash-shell-process-stderr-reader
   #:bash-shell-process-stdout-offset
   #:bash-shell-process-stderr-offset
   #:bash-shell-process-provider-failure-note
   #:bash-shell-process-thread
   #:bash-local-current-directory
   #:merge-env
   #:final-output

   ;; the environment overrides and the config
   #:+env-overrides+
   #:+default-grace-ms+
   #:+default-max-spill-bytes+
   #:+config-schema+
   #:validate-config
   #:assert-positive-finite
   #:assert-serviceable-bash-config

   ;; failures
   #:bash-local-error
   #:bash-local-error-code
   #:invalid-config-number-error
   #:invalid-config-number-error-name
   #:dropped-collect-stream-error))
