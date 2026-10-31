;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.experimental.auto-review
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:json-object-p
                #:json-parse
                #:json-stringify)
  (:import-from #:eikonal.harness.core.session
                #:session-header
                #:session-header-origin
                #:session-events
                #:session-request-header
                #:session-at
                #:fold-surface
                #:session-header-parent-session
                #:session-is-own-seq
                #:event-type
                #:event-seq
                #:event-data)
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
   #:review-request))
