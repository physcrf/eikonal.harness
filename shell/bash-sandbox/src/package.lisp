;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; source files: `helpers.ts' re-exports the sandbox diagnostics and adds the
;;;; one denial projection, and `index.ts' carries the executor.  Everything this
;;;; module consumes from another seam is imported rather than reached through a
;;;; package prefix, the reading the rest of this checkout settled on.

(defpackage #:eikonal.harness.shell.bash-sandbox
  (:use #:cl)
  (:import-from #:eikonal.harness.shell.shell
                #:+shell-service-name+
                #:shell-resolve
                #:shell-run
                #:shell-start
                #:shell-exec-request-command
                #:shell-exec-request-sandbox-policy
                #:shell-exec-spec-command
                #:shell-exec-spec-workdir
                #:shell-exec-spec-signal
                #:shell-exec-spec-sandbox-policy
                #:shell-run-result-exit-code
                #:shell-run-result-stderr
                #:shell-run-result-sandbox
                #:shell-process-status
                #:shell-process-exit-code
                #:shell-process-sandbox
                #:collected-output-text
                #:shell-sandbox-info-mode
                #:shell-sandbox-info-denied
                #:shell-sandbox-info-enforcement
                #:shell-sandbox-info-runner-failed)
  (:import-from #:eikonal.harness.shell.bash-local
                #:local-bash-executor
                #:bash-local-run-argv
                #:bash-local-start-argv
                #:bash-local-on-process-done
                #:+config-schema+
                #:validate-config)
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:+sandbox-service-name+
                #:sandbox-provider
                #:sandbox-confine
                #:make-sandbox-unavailable-error
                #:is-runner-spawn-failure
                #:classify-runner-failure
                #:matches-signature)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy-default-mode
                #:sandbox-policy-resolve)
  (:import-from #:eikonal.harness.subprocess.subprocess
                #:+subprocess-service-name+
                #:subprocess-executable-not-found-error
                #:subprocess-executable-not-found-error-command)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-reason)
  (:export
   ;; the executor
   #:sandbox-bash-executor
   #:bash-sandbox-executor-mode
   #:bash-sandbox-process-facts
   #:sandbox-provider-of
   #:sandbox-policy-of
   #:confined-policy

   ;; the shell-result projection over the shared diagnostics
   #:classify-denial
   #:is-runner-spawn-failure
   #:classify-runner-failure
   #:matches-signature))
