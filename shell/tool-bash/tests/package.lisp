;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture has to
;;;; stand in for a service the module consumes, through that service's own
;;;; package: the tool registry, the prompt registry, the agent registry, the
;;;; session store, the shell seam and its local executor, the sandbox and
;;;; sandbox-policy seams, the approval seam, and — for background cases — the
;;;; process-local job registry and the local subprocess provider.

(defpackage #:dsh.shell.tool-bash/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.shell.tool-bash
                #:tool-bash
                #:+tool-name+
                #:+config-schema+
                #:check-config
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
  (:import-from #:dsh.shell.shell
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
  (:import-from #:dsh.shell.shell-env
                #:+shell-env-service-name+
                #:shell-env-registry-collect)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:tool-runtime-register
                #:tool-runtime-schemas
                #:tool-runtime-get
                #:tool-runtime-execute
                #:define-tool
                #:+tool-aborted+
                #:+tool-aborted-before-dispatch+)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-section
                #:system-prompt-assemble
                #:system-prompt-get-section-order)
  (:import-from #:dsh.core.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-ctx
                #:agent-session
                #:agent-registry
                #:agent-registry-register)
  (:import-from #:dsh.core.session
                #:+session-format-version+
                #:+sessions-service-name+
                #:session-create
                #:session-append
                #:session-store
                #:session-store-create
                #:session-header
                #:session-header-cwd
                #:session-id)
  (:import-from #:dsh.core.scope
                #:create-scope
                #:scope-of
                #:scope-ctx)
  (:import-from #:dsh.sandbox.sandbox
                #:+escalation-targets+)
  (:import-from #:dsh.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy)
  (:import-from #:dsh.interaction.user-approval
                #:+approval-service-name+
                #:approval-service)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry)
  (:import-from #:dsh.shell.bash-local
                #:local-bash-executor)
  (:import-from #:dsh.subprocess.subprocess
                #:+subprocess-service-name+)
  (:import-from #:dsh.subprocess.subprocess-local
                #:local-subprocess-runtime
                #:local-subprocess-runtime-internals)
  (:import-from #:dsh.jobs.jobs
                #:+jobs-service-name+
                #:job-registry-attach-controller
                #:job-hooks-cancel
                #:job-hooks-done
                #:job-hooks-read-output
                #:make-job-completion
                #:job-completion-settle
                #:job-completion-await)
  (:import-from #:dsh.jobs.jobs-local
                #:local-job-registry)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal
                #:abort-signal-abort
                #:abort-signal-aborted-p
                #:abort-signal-reason
                #:abort-signal-listen)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-object-field)
  (:export #:run-tests))