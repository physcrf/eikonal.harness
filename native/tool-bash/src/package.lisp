;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with three
;;;; source files: `index.ts' carries the plugin and the model-facing tool,
;;;; `background.ts' the generic-task adaptation of a process handle, and
;;;; `render.ts' the model-facing rendering.  `index.ts' re-exports the other two,
;;;; so the module is one namespace.
;;;;
;;;; Everything this module consumes from another seam is imported rather than
;;;; reached through a package prefix — the reading the rest of this checkout
;;;; settled on.  The tool registry lends the definition builder and the
;;;; registration call; the shell seam the executor, the managed-environment
;;;; prefix, the exit-status parser, and every shape of a run; the sandbox seam the
;;;; escalation vocabulary and its approval choreography; the sandbox-policy seam
;;;; the per-call policy resolver; the job seam the registry a background call
;;;; registers with; the shell-env registry the trusted `DSH_*' snapshot; the agent
;;;; and session vocabularies the caller's cwd; the prompt registry the guidance
;;;; section; and the approval seam the adapter the escalation choreography needs.
;;;;
;;;; The native service protocol is USEd rather than imported: the module defines
;;;; one service, and ACTIVATE/DEACTIVATE are the two generic functions it
;;;; specializes on.

(defpackage #:eikonal.harness.native.tool-bash
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-boolean
    #:schema-default
    #:schema-object
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-definition-plist
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
                #:session-header
                #:session-header-cwd)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-section
                #:system-prompt-get-section-order)
  (:import-from #:eikonal.harness.native.shell
                #:+shell-service-name+
                #:+dsh-env-prefix+
                #:shell-executor
                #:shell-sandbox-mode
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
                #:collected-output-text
                #:collected-output-truncated
                #:collected-output-spill-path
                #:shell-sandbox-info-mode
                #:shell-sandbox-info-denied
                #:shell-sandbox-info-enforcement
                #:shell-sandbox-info-runner-failed
                #:shell-process
                #:shell-process-status
                #:shell-process-exit-code
                #:shell-process-signal
                #:shell-process-sandbox
                #:shell-process-done
                #:shell-process-read-output
                #:shell-process-kill
                #:shell-process-read-delta
                #:shell-process-read-lossy
                #:shell-process-read-stdout-spill-path
                #:shell-process-read-stderr-spill-path
                #:parse-exit-status
                #:parsed-exit-status-body
                #:parsed-exit-status-exit-code
                #:parsed-exit-status-signal)
  (:import-from #:eikonal.harness.native.shell-env
                #:+shell-env-service-name+
                #:shell-env-registry-collect)
  (:import-from #:eikonal.harness.native.sandbox
                #:+escalation-targets+
                #:validate-escalation-args
                #:sandbox-denial-marker
                #:escalation-hint-marker
                #:escalation-approver
                #:escalation-approver-request
                #:approve-escalation)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy-resolve)
  (:import-from #:eikonal.harness.native.user-approval
                #:+approval-service-name+
                #:approval-service-request)
  (:import-from #:eikonal.harness.native.jobs
                #:+jobs-service-name+
                #:job-registry-start
                #:make-job-completion
                #:job-completion-settle)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-aborted-p
                #:abort-signal-abort)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:import-from #:eikonal.harness.util.json
                #:json-null-p
                #:json-object-field)
  (:export
   ;; the native service and its configuration
   #:tool-bash-service
   #:make-tool-bash-service
   #:tool-bash-service-context
   #:tool-bash-service-services
   #:tool-bash-service-configuration
   #:tool-bash-service-disposers
   #:+tool-bash-inject+
   #:+tool-name+
   #:+config-schema+
   #:check-config

   ;; the model-facing description
   #:bash-description

   ;; the model-facing rendering
   #:render-result
   #:render-process-read

   ;; the generic-task adaptation of a process handle
   #:process-outcome
   #:process-job

   ;; the tool body's helpers
   #:validate-bash-args
   #:resolve-workdir
   #:canonical-bash-result
   #:bash-tool
   #:bash-tool-definition
   #:register-bash

   ;; failures
   #:tool-bash-error
   #:tool-bash-error-code
   #:invalid-command-error
   #:invalid-description-error
   #:invalid-timeout-error
   #:invalid-timeout-error-value
   #:sandbox-policy-missing-error
   #:run-in-background-disabled-error
   #:jobs-unavailable-error
   #:escalation-unavailable-error)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-call-id
                #:execution-signal
                #:execution-to-plist))
