;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.auto-review/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.auto-review
                #:+review-policy+
                #:review-user-text
                #:parse-decision
                #:top-level-member-count
                #:auto-review-decision-risk
                #:auto-review-decision-decision
                #:make-auto-review-decision
                #:auto-review-decision-reason
                #:auto-review-denial
                #:+auto-review-denied-code+
                #:auto-review-decision-decision
                #:make-auto-review-decision
                #:+auto-review-denied-error-name+
                #:browser-prompt-p
                #:creation-prompts
                #:review-creation-prompts-own
                #:text-role
                #:filtered-user-entries
                #:project-instruction-p
                #:checkpoint-p
                #:direct-parent-instruction-p
                #:review-snapshot
                #:review-messages
                #:read-review-decision
                #:review-exec
                #:classify-risk
                #:+auto-review-denied-code+
                #:auto-review-decision-decision
                #:make-auto-review-decision
                #:+auto-review-failed-code+
                #:auto-review-service
                #:make-auto-review-service
                #:auto-review-service-disposers)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:session-create
                #:session-append
                #:session-events
                #:session-header
                #:event-seq)
  (:import-from #:eikonal.harness.native.agent
                #:agent)
  (:import-from #:eikonal.harness.native.llm
                #:llm-adapter
                #:adapter-stream)
  (:import-from #:eikonal.harness.util.json
                #:json-parse
                #:json-object-field)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:create-assistant-message)
  (:export #:run-tests #:auto-review-suite)
  (:import-from #:eikonal.harness.native.tools
                #:execution-signal)
  (:import-from #:eikonal.harness.native.service
                #:activate
                #:deactivate)
  (:import-from #:eikonal.harness.native.permission-presets
                #:permission-preset-service-register-auto
                #:permission-preset-service-current))
