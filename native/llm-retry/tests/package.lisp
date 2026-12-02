;;;; package.lisp --- test package
;;;;
;;;; The decision-core cases reach the module through its exports.  The plugin
;;;; cases mount a real composition — a session store, the projection registry, and
;;;; the agent registry its injection requires — so they also name those packages'
;;;; own symbols: the session log, the agent class the payload carries, and the
;;;; abort signal a request cancels with.

(defpackage #:eikonal.harness.native.llm-retry/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.llm #:eikonal.harness.native.llm-retry)
  (:import-from #:cordis
                #:context-get
                #:context-on
                #:context-plugin
                #:context-waterfall
                #:fiber-await
                #:fiber-dispose
                #:fiber-state
                #:make-context)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:event-data
                #:event-type
                #:session-append
                #:session-events
                #:session-id
                #:session-store
                #:session-store-create)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-registry)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
