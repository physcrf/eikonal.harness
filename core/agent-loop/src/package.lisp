;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with a
;;;; subpath outlet for its invariant companion (`./invariant', recorded as not
;;;; ported).  Everything the module publishes is exported, plus the internals the
;;;; test suite drives by name, the way DSH.CORE.TOOLS exports its own layers.
;;;;
;;;; CORDIS stays qualified: what this file reaches for is the framework, and the
;;;; few names below are the neighbour vocabularies the driver reads — the message
;;;; model, the session log's surface readers, the projection seam, and the agent
;;;; contract this module implements.

(defpackage #:dsh.core.agent-loop
  (:use #:cl)
  (:import-from #:dsh.llm.llm
                #:content-block-arguments
                #:content-block-id
                #:content-block-name
                #:content-block-type
                #:content-block-text
                #:create-system-message
                #:create-tool-result-message
                #:create-user-message
                #:message-content
                #:message-id
                #:message-source
                #:message-source-kind
                #:message-source-plugin)
  (:import-from #:dsh.core.session
                #:event-data
                #:event-seq
                #:event-source-event-seqs
                #:event-type
                #:is-replacement-surface-event
                #:make-replace-surface-op
                #:session-append
                #:session-at
                #:session-events
                #:session-id
                #:session-surface
                #:surface-manager-nodes)
  (:import-from #:dsh.session.session-projection
                #:make-projection-definition
                #:session-projection-registry-state-of)
  (:import-from #:dsh.core.agent
                #:agent-dispatch-emit
                #:inbox
                #:inbox-append
                #:inbox-clear
                #:inbox-next-step
                #:inbox-next-turn
                #:inbox-prepend
                #:inbox-remove
                #:inbox-replace
                #:inbox-splice)
  (:export
   ;; constants.lisp --- the scheduler default
   #:+default-max-parallel-tool-calls+

   ;; runtime-context.lisp --- the two loop-owned surface messages
   #:make-system-prompt-projection
   #:system-prompt-projection
   #:system-prompt-projection-project
   #:make-runtime-context-projection
   #:runtime-context-projection
   #:runtime-context-projection-project

   ;; inbox.lisp --- the durable pending-work projection and facade
   #:+inbox-projection-definition+
   #:make-react-loop-inbox
   #:react-loop-inbox
   #:inbox-current
   #:inbox-claim
   #:inbox-has-pending-p

   ;; assistant-stream.lisp --- one attempt's framing and accumulation
   #:make-assistant-stream-attempt
   #:assistant-stream-attempt
   #:attempt-id
   #:attempt-turn
   #:attempt-step
   #:attempt-ended-p
   #:attempt-start
   #:attempt-push
   #:attempt-settle
   #:attempt-abandon
   #:attempt-stream
   #:attempt-blocks
   #:attempt-interrupted-blocks
   #:attempt-usage
   #:attempt-finish
   #:attempt-replay-state

   ;; tool-calls.lisp --- one assistant step's scheduler
   #:execute-tool-calls))