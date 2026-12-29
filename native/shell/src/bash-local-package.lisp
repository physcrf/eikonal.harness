;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; source file.  Everything
;;;; this module consumes from another seam is imported rather than reached
;;;; through a package prefix — the reading the rest of this checkout settled on:
;;;; this is a consumer of those vocabularies and not an extension of them.
;;;;
;;;; The native shell seam is imported from rather than reached through a package
;;;; prefix: this module implements its three execution generics directly, and it
;;;; reads the request, spec, result, process, and captured output vocabulary
;;;; those generics carry.  It does not inherit the seam's SHELL-EXECUTOR class:
;;;; that class is a native service, and this module's own class is the service
;;;; the composition mounts, so it implements the protocol the way SANDBOX-LOCAL
;;;; implements SANDBOX-CONFINE without inheriting the sandbox seam's provider.
;;;;
;;;; The subprocess seam and the settings seam are imported for the same reason.
;;;; The subprocess seam is the native service that owns the one
;;;; SUBPROCESS-SPAWN generic and the collect vocabulary every provider answers;
;;;; the settings seam is already native, and SETTINGS-REGISTER / SETTINGS-SCOPE-GET
;;;; are the operations the live `bash' section layers over the composition entry.
;;;;
;;;; EIKONAL.HARNESS.NATIVE.SERVICE is USEd because this module defines one service
;;;; whose ACTIVATE/DEACTIVATE are specializations.

(defpackage #:eikonal.harness.native.bash-local
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:config-schema->schema
    #:defconfig)
  (:import-from #:eikonal.harness.native.shell
                ;; the protocol this module implements
                #:shell-resolve
                #:shell-run
                #:shell-start
                #:shell-sandbox-mode
                ;; the settings namespace the live section is stored under
                #:+shell-settings-namespace+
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
                ;; a captured output stream
                #:collected-output-text
                #:collected-output-truncated
                #:collected-output-spill-path
                ;; the foreground outcome
                #:shell-run-result-exit-code
                #:shell-run-result-signal
                #:shell-run-result-timed-out
                #:shell-run-result-aborted
                #:shell-run-result-timeout-ms
                #:shell-run-result-stdout
                #:shell-run-result-stderr
                ;; a background process
                #:shell-process
                #:shell-process-status
                #:shell-process-exit-code
                #:shell-process-signal
                #:shell-process-done
                #:shell-process-read-output
                #:shell-process-kill)
  (:import-from #:eikonal.harness.native.subprocess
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
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:import-from #:eikonal.harness.native.settings
                #:settings-register
                #:settings-registrations
                #:settings-registration-order
                #:settings-scope-get
                #:settings-stopped-p)
  (:export
   ;; the executor and its constructor arguments
   #:local-bash-executor
   #:make-local-bash-executor
   #:bash-local-executor-subprocess
   #:bash-local-executor-configuration
   #:bash-local-executor-settings
   #:bash-local-executor-context
   #:bash-local-executor-resolved-configuration
   #:bash-local-executor-settings-section
   #:bash-local-executor-source
   #:bash-local-executor-config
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
   #:bash-local-config
   #:make-bash-local-config
   #:bash-local-config-cwd
   #:bash-local-config-timeout-ms
   #:bash-local-config-max-timeout-ms
   #:bash-local-config-max-output-bytes
   #:bash-local-config-max-spill-bytes
   #:bash-local-config-grace-ms
   #:resolve-configuration
   #:assert-positive-finite
   #:assert-serviceable-bash-config

   ;; failures
   #:bash-local-error
   #:bash-local-error-code
   #:invalid-config-number-error
   #:invalid-config-number-error-name
   #:dropped-collect-stream-error))
