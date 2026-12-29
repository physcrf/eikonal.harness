;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture has to
;;;; stand in for a service the module consumes, through that service's own
;;;; package: the tool registry, the prompt registry, the agent registry, the
;;;; session store, the shell seam and its local executor, the sandbox and
;;;; sandbox-policy seams, the approval seam, and — for background cases — the
;;;; process-local job registry and the local subprocess provider.

(defpackage #:eikonal.harness.native.tool-bash/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.util.test-support #:signals-p #:signalled-with)
  (:import-from #:eikonal.harness.native.config #:config-type-error)
  (:import-from #:eikonal.harness.native.tool-bash
                #:make-tool-bash-service
                #:tool-bash-service
                #:+tool-bash-inject+
                #:+tool-name+
                #:tool-bash-config
                #:make-tool-bash-config
                #:tool-bash-config-enable-run-in-background
                #:bash-description
                #:render-result
                #:render-process-read
                #:process-outcome
                #:process-job
                #:validate-bash-args
                #:resolve-workdir
                #:canonical-bash-result
                #:bash-tool-definition
                #:register-bash
                #:tool-bash-error
                #:invalid-command-error
                #:invalid-description-error
                #:invalid-timeout-error
                #:sandbox-policy-missing-error
                #:run-in-background-disabled-error
                #:jobs-unavailable-error
                #:escalation-unavailable-error)
  (:import-from #:eikonal.harness.native.shell
                #:+shell-service-name+
                #:+dsh-env-prefix+
                #:shell-executor
                #:shell-sandbox-mode
                #:shell-resolve
                #:shell-run
                #:shell-start
                #:shell-exec-request-command
                #:shell-exec-request-workdir
                #:shell-exec-request-timeout-ms
                #:shell-exec-request-signal
                #:shell-exec-request-env
                #:shell-exec-request-stdin
                #:shell-exec-request-stdout-max-bytes
                #:shell-exec-request-dsh-env
                #:shell-exec-request-sandbox-policy
                #:shell-exec-spec-command
                #:shell-exec-spec-workdir
                #:shell-exec-spec-timeout-ms
                #:shell-exec-spec-sandbox-policy
                #:shell-process
                #:shell-process-status
                #:shell-process-exit-code
                #:shell-process-signal
                #:shell-process-done
                #:shell-process-read-output
                #:shell-process-kill
                #:parse-exit-status)
  (:import-from #:eikonal.harness.native.shell-env
                #:+shell-env-service-name+
                #:shell-env-registry-collect)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:tool-runtime-register
                #:tool-runtime-schemas
                #:tool-runtime-get
                #:tool-runtime-execute
                #:define-tool
                #:+tool-aborted+
                #:+tool-aborted-before-dispatch+)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-section
                #:system-prompt-assemble
                #:system-prompt-get-section-order)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-ctx
                #:agent-session
                #:agent-registry
                #:agent-registry-register)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:+sessions-service-name+
                #:session-create
                #:session-append
                #:session-store
                #:session-store-create
                #:session-header
                #:session-header-cwd
                #:session-id)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-of
                #:scope-ctx)
  (:import-from #:eikonal.harness.native.sandbox
                #:+escalation-targets+)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy)
  (:import-from #:eikonal.harness.native.user-approval
                #:+approval-service-name+
                #:make-approval-service)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry)
  (:import-from #:eikonal.harness.native.bash-local
                #:local-bash-executor
                #:make-local-bash-executor
                #:make-bash-local-config)
  (:import-from #:eikonal.harness.native.subprocess
                #:+subprocess-service-name+)
  (:import-from #:eikonal.harness.native.jobs
                #:+jobs-service-name+
                #:job-registry-attach-controller
                #:job-hooks-cancel
                #:job-hooks-done
                #:job-hooks-read-output
                #:make-job-completion
                #:job-completion-settle
                #:job-completion-await)
  (:import-from #:eikonal.harness.native.jobs-local
                #:make-local-job-registry
                #:make-jobs-local-config)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:abort-signal-listen)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  (:export #:run-tests))
