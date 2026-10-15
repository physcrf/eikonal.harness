;;;; package.lisp --- package definition
;;;;
;;;; Upstream is one npm package: its root exports the driver and re-exports the
;;;; structured runtime's tool name and instruction beside it.  A Common Lisp
;;;; package has no subpath exports, so everything this module publishes is
;;;; exported from here.
;;;;
;;;; The imports are exactly the seams this driver drives: the subagent seam's
;;;; child-composition helpers, the agent factory and registry a child is
;;;; published through, the session read it settles from, the tool and prompt
;;;; registries the structured runtime attaches to, the message vocabulary its one
;;;; prompt is written in, and the abort signal type its cancellation arrives on.
;;;; Every one of them is imported rather than reached for through its home
;;;; package, the way the seam itself does it.

(defpackage #:dsh.subagent.subagent-in-process-driver
  (:use #:cl)
  (:import-from #:dsh.subagent.subagent
                #:assert-subagent-max-depth
                #:resolve-child-depth
                #:capture-delegated-policy-overrides
                #:append-delegated-policy-overrides
                #:apply-child-composition
                #:make-child-composition
                #:child-session-meta
                #:resolve-child-agent-options
                #:final-assistant-output
                #:make-subagent-result
                #:make-subagent-run)
  (:import-from #:dsh.core.agent
                #:+agents-service-name+
                #:agent-registry-create
                #:agent
                #:agent-id
                #:agent-ctx
                #:agent-session
                #:agent-followup
                #:agent-when-idle
                #:agent-cancel
                #:fold-consumed-work
                #:consumed-work-end)
  (:import-from #:dsh.core.session
                #:session-events
                #:session-append
                #:session-log-offset
                #:event-data)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime-register
                #:tool-runtime-guard
                #:validate-json-schema-value
                #:tool-args-error)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-section
                #:system-prompt-get-section-order)
  (:import-from #:dsh.llm.llm
                #:create-user-message)
  (:import-from #:dsh.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-listen)
  (:import-from #:dsh.jobs.jobs
                #:make-job-completion
                #:job-completion-settle
                #:job-completion-fail)
  (:import-from #:dsh.util.crypto
                #:random-uuid)
  (:export
   ;; index.lisp
   #:start-in-process-run
   ;; structured.lisp
   #:+structured-output-tool+
   #:+structured-output-instruction+
   #:attach-structured-runtime
   #:to-stop-reason
   #:read-result))
