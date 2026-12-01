;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.auto-review
  (:use #:cl)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-abort
                #:make-abort-signal
                #:fuse-abort-signals)
  (:import-from #:eikonal.harness.core.tools
                #:+run-code-name+
                #:+tool-runtime-service-name+)
  (:import-from #:eikonal.harness.native.llm
                #:llm-stream
                #:message-content
                #:message-source)
  (:import-from #:eikonal.harness.interaction.user-approval
                #:+approval-service-name+
                #:approval-service-override-of)
  (:import-from #:eikonal.harness.interaction.permission-presets
                #:+permission-presets-service-name+
                #:+auto-preset+
                #:permission-preset-service-current
                #:permission-preset-service-set
                #:permission-preset-service-register-auto)
  (:import-from #:eikonal.harness.session.working-directory
                #:+working-directory-service-name+
                #:working-directory-service-ensure)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-object-p
                #:json-parse
                #:json-stringify)
  (:import-from #:eikonal.harness.core.session
                #:session-header
                #:session-header-origin
                #:+sessions-service-name+
                #:session-id
                #:session-store-list
                #:session-events
                #:session-request-header
                #:session-at
                #:fold-surface
                #:session-header-parent-session
                #:session-is-own-seq
                #:event-type
                #:event-seq
                #:event-data
                #:event-message
                #:message-event-step
                #:message-event-turn
                #:step-start-event-step
                #:step-start-event-turn
                #:tool-call-event-arguments
                #:tool-call-event-call-id
                #:tool-call-event-name
                #:tool-call-event-step
                #:tool-call-event-turn
                #:event-message)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:export
   #:+review-policy+
   #:review-user-text
   #:auto-review-decision
   #:auto-review-decision-risk
   #:auto-review-decision-decision
   #:auto-review-decision-reason
   #:parse-decision
   #:top-level-member-count
   #:+auto-review-denied-code+
   #:+auto-review-denied-error-name+
   #:auto-review-denial
   #:browser-prompt-p
   #:project-instruction-p
   #:checkpoint-p
   #:direct-parent-instruction-p
   #:review-creation-prompts
   #:review-creation-prompts-own
   #:review-creation-prompts-all
   #:creation-prompts
   #:text-role
   #:filtered-user-entries
   #:review-snapshot
   #:review-messages
   #:review-request
   #:read-review-decision
   #:classify-risk
   #:review-exec
   #:review-denied
   #:review-ask-user
   #:review-failed
   #:+auto-review-failed-error-name+
   #:+auto-review-failed-code+
   #:experimental-auto-review)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent
                #:execution-arguments
                #:execution-call-id
                #:execution-name
                #:execution-parent
                #:execution-root-call-id
                #:execution-signal))
