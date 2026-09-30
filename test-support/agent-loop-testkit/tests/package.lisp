;;;; package.lisp --- test package
;;;;
;;;; CORDIS is used rather than qualified: every case mints a context, mounts the
;;;; spine, and disposes it.  The neighbour vocabularies are imported by name,
;;;; because what these cases read from each is a handful of entry points: the
;;;; message model, the session log, the prompt assembly, and the projection
;;;; registry.

(defpackage #:dsh.test-support.agent-loop-testkit/tests
  (:use #:cl #:fiveam #:cordis)
  (:import-from #:dsh.llm.llm
                #:create-user-message
                #:message-id)
  (:import-from #:dsh.core.session
                #:event-type
                #:session-create
                #:session-events)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:render-prompt
                #:system-prompt-assemble)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry-state-of)
  (:import-from #:dsh.core.agent
                #:agent-inbox
                #:agent-session
                #:inbox-append
                #:inbox-clear
                #:inbox-next-step
                #:inbox-next-turn
                #:inbox-prepend
                #:inbox-remove
                #:inbox-replace
                #:inbox-splice)
  (:import-from #:dsh.test-support.agent-loop-testkit
                #:agent-loop-test-harness
                #:create-inbox-stub
                #:harness-claim
                #:harness-create
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:unsupported-inbox)
  (:export #:run-tests))
