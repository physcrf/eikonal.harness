;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; source file (`index.ts'): the three tool definitions, the completion
;;;; delivery, the prompt section, and the native service that registers them.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix — this module consumes those vocabularies rather than extending them.
;;;; It reads the job registry and its snapshot vocabulary, the tool schema
;;;; compiler and registry, the prompt registry and its placement table, the live
;;;; agents a notice is delivered to, the llm seam's harness error and message
;;;; builders, the output-retention byte budgets, and the JSON object readers.
;;;;
;;;; The native service protocol is USEd rather than imported: the module defines
;;;; one service, and ACTIVATE/DEACTIVATE are the two generic functions it
;;;; specializes on.

(defpackage #:eikonal.harness.native.tool-jobs
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:validation-error)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  (:import-from #:eikonal.harness.util.output-retention
                #:make-text-retainer
                #:text-retainer-push
                #:text-retainer-finish
                #:retained-text-text)
  (:import-from #:eikonal.harness.native.llm
                #:define-harness-error
                #:bound-context-summary
                #:content-block-text
                #:content-block-type
                #:create-user-message
                #:harness.error
                #:harness.error.code
                #:harness.error.message
                #:message-source
                #:message-source-kind)
  (:import-from #:eikonal.harness.native.agent
                #:agent-followup
                #:agent-inbox
                #:agent-inject
                #:agent-session
                #:agent-status)
  (:import-from #:eikonal.harness.native.session
                #:event-type
                #:session-events)
  (:import-from #:eikonal.harness.native.agent
                #:inbox-next-step)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-get-section-order
                #:system-prompt-section)
  (:import-from #:eikonal.harness.native.jobs
                #:+jobs-service-name+
                #:job-registry-attach-controller
                #:job-registry-get
                #:job-registry-kill
                #:job-registry-list
                #:job-registry-on-job-done
                #:job-registry-read
                #:job-registry-peek-output
                #:job-registry-claim-peeked-output
                #:job-registry-wait
                #:job-read-snapshot
                #:job-read-text
                #:job-snapshot-detail
                #:job-snapshot-finished-at
                #:job-snapshot-id
                #:job-snapshot-kind
                #:job-snapshot-label
                #:job-snapshot-output-limit-bytes
                #:job-snapshot-reported
                #:job-snapshot-started-at
                #:job-snapshot-status)
  (:export
   ;; the module's own names
   #:+tool-jobs-name+
   #:+tool-jobs-inject+
   #:tool-jobs-config
   #:make-tool-jobs-config
   #:tool-jobs-config-wait-timeout-ms
   #:tool-jobs-config-max-wait-timeout-ms
   #:tool-jobs-config-completion-delivery
   #:tool-jobs-config-max-consecutive-wakes
   #:tool-jobs-config-inline-output-bytes
   #:+default-wait-timeout+
   #:+default-max-wait-timeout+
   #:+default-max-consecutive-wakes+
   #:+public-job-statuses+

   ;; the deployment policy and the entry point
   #:resolve-tool-jobs-config
   #:register-tool-jobs

   ;; the exported projections
   #:status-line
   #:public-job
   #:fit-with-suffix
   #:fit-completion-notice
   #:validate-job-id
   #:present-job-call

   ;; the native service
   #:tool-jobs-service #:make-tool-jobs-service
   #:tool-jobs-service-context #:tool-jobs-service-services
   #:tool-jobs-service-configuration

   ;; the refusals this module authors itself
   #:tool-jobs-error
   #:tool-jobs-error-code
   #:invalid-job-id-error)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-arguments
                #:execution-name
                #:execution-signal))
