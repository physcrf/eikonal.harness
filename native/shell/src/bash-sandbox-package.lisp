;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; source files: `helpers.ts' re-exports the sandbox diagnostics and adds the
;;;; one denial projection, and `index.ts' carries the executor.
;;;;
;;;; The native shell seam is imported from rather than reached through a package
;;;; prefix: this module implements its three execution generics and its capability
;;;; getter directly, and it reads the request, spec, result, process, and captured
;;;; output vocabulary those generics carry.  It does not inherit the seam's
;;;; SHELL-EXECUTOR class: that class is a native service, and this module's own
;;;; class is the service the composition mounts, so it implements the protocol
;;;; the way SANDBOX-LOCAL implements SANDBOX-CONFINE without inheriting the
;;;; sandbox seam's provider.
;;;;
;;;; The sandbox seam is owned by EIKONAL.HARNESS.NATIVE.SANDBOX, so its protocol
;;;; names are imported, not re-authored; the composition provides a provider under
;;;; +SANDBOX-SERVICE-NAME+, and this executor calls the one SANDBOX-CONFINE generic
;;;; every provider implements.  The sandbox-policy seam is the native
;;;; EIKONAL.HARNESS.NATIVE.SANDBOX-POLICY service, and this executor spawns
;;;; through the one SUBPROCESS-SPAWN generic; its typed executable-lookup refusal
;;;; is the condition the runner-failure classifier reads.
;;;;
;;;; The local spawn mechanics are copied here from `shell/bash-local' rather than
;;;; inherited, because the source executor extends that module's Cordis service
;;;; class and a native service may not.  The file headers of CONFIG.LISP,
;;;; PROCESS.LISP, and INDEX.LISP record what moved and why.

(defpackage #:eikonal.harness.native.bash-sandbox
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.native.shell
                ;; the protocol this module implements
                #:shell-resolve
                #:shell-run
                #:shell-start
                #:shell-sandbox-mode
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
                ;; the foreground outcome
                #:shell-run-result-exit-code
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
                #:shell-process-kill)
  (:import-from #:eikonal.harness.native.sandbox
                #:sandbox-confine
                #:make-sandbox-unavailable-error
                #:is-runner-spawn-failure
                #:classify-runner-failure
                #:matches-signature)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:sandbox-policy-default-mode
                #:sandbox-policy-resolve)
  (:import-from #:eikonal.harness.native.subprocess
                #:subprocess-spawn
                #:subprocess-handle-done
                #:subprocess-handle-wait-for-exit
                #:subprocess-handle-terminate
                #:subprocess-handle-collected
                #:subprocess-collected-stdout
                #:subprocess-collected-stderr
                #:subprocess-output-reader-read-from
                #:subprocess-executable-not-found-error
                #:subprocess-executable-not-found-error-command)
  (:import-from #:eikonal.harness.util.timeout
                #:clamp-timeout
                #:make-deadline
                #:deadline-signal
                #:deadline-dispose
                #:timeout-of
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export
   ;; the executor
   #:sandbox-bash-executor
   #:make-sandbox-bash-executor
   #:bash-sandbox-executor-mode
   #:bash-sandbox-process-facts
   #:sandbox-provider-of
   #:sandbox-policy-of
   #:confined-policy
   #:bash-sandbox-current-directory

   ;; the shell-result projection over the shared diagnostics
   #:classify-denial
   #:is-runner-spawn-failure
   #:classify-runner-failure
   #:matches-signature

   ;; the resolved configuration, for a fixture that constructs the service
   #:bash-sandbox-executor-config
   #:make-bash-sandbox-executor-config
   #:bash-sandbox-executor-config-cwd
   #:bash-sandbox-executor-config-timeout-ms
   #:bash-sandbox-executor-config-max-timeout-ms
   #:bash-sandbox-executor-config-max-output-bytes
   #:bash-sandbox-executor-config-max-spill-bytes
   #:bash-sandbox-executor-config-grace-ms
   #:resolve-configuration))
