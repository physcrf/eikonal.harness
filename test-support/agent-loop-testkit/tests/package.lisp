;;;; package.lisp --- test package
;;;;
;;;; CORDIS is used rather than qualified: every case mints a context, mounts the
;;;; spine, and disposes it.  The neighbour vocabularies are imported by name,
;;;; because what these cases read from each is a handful of entry points: the
;;;; message model, the session log, the prompt assembly, and the projection
;;;; registry.

(defpackage #:eikonal.harness.test-support.agent-loop-testkit/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:message-id)
  (:import-from #:eikonal.harness.native.session
                #:event-type
                #:session-create
                #:session-events)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:render-prompt
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.native.agent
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
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:agent-loop-test-harness
                #:create-inbox-stub
                #:harness.claim
                #:harness.create
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:unsupported-inbox)
  (:import-from #:eikonal.harness.native.host
                #:make-context
                #:context-fiber
                #:context-get
                #:context-on
                #:fiber-dispose)
  (:export #:run-tests))
