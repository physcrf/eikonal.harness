;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose
;;;; `src/index.ts' carries the policy, the protocol, the classification, the
;;;; assembly, and the gate.  The native service protocol is USEd because
;;;; AUTO-REVIEW-SERVICE is a DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE
;;;; are specializations.
;;;;
;;;; Six neighbour vocabularies are imported rather than used, the way the
;;;; sibling native modules import what they read: the module consumes the tool
;;;; execution vocabulary, the LLM stream seam, the approval and permission
;;;; preset services, the working-directory seam, the Session log, and the live
;;;; agent registry.  CORDIS stays qualified at the three lifecycle sites
;;;; (listener, effect, root/fiber reads), and no body resolves a service through
;;;; `cordis:context-get'.

(defpackage #:eikonal.harness.native.auto-review
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-abort
                #:make-abort-signal
                #:fuse-abort-signals)
  (:import-from #:eikonal.harness.native.tools
                #:+run-code-name+)
  (:import-from #:eikonal.harness.native.llm
                #:llm-stream
                #:message-content
                #:message-source)
  (:import-from #:eikonal.harness.native.user-approval
                #:+approval-service-name+
                #:approval-service-override-of)
  (:import-from #:eikonal.harness.native.permission-presets
                #:+permission-presets-service-name+
                #:+auto-preset+
                #:permission-preset-service-current
                #:permission-preset-service-set
                #:permission-preset-service-register-auto)
  (:import-from #:eikonal.harness.native.working-directory
                #:+working-directory-service-name+
                #:working-directory-service-ensure)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-object-p
                #:json-parse
                #:json-stringify)
  (:import-from #:eikonal.harness.native.session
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
                #:tool-call-event-turn)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-arguments
                #:execution-call-id
                #:execution-name
                #:execution-parent
                #:execution-root-call-id
                #:execution-signal)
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

   ;; the native service and its constructor arguments
   #:auto-review-service
   #:make-auto-review-service
   #:auto-review-service-context
   #:auto-review-service-llm
   #:auto-review-service-presets
   #:auto-review-service-approval
   #:auto-review-service-sessions
   #:auto-review-service-working-directory
   #:auto-review-service-disposers))
