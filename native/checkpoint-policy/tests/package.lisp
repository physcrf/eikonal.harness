;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The module under test is used, because the cases reach the plugin, its
;;;; exported names, and its installer by the names a consumer would read.
;;;; CORDIS, the four mounted services, the agent dispatcher, the LLM adapter
;;;; seam, the cancellation helpers, and the JSON object sentinel are imported,
;;;; because each mounted fixture or each case drives one of them; FIVEAM is used
;;;; for the suite itself.

(defpackage #:eikonal.harness.native.checkpoint-policy/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.checkpoint-policy)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:context-on
                #:fiber-state
                #:fiber-await
                #:fiber-dispose
                #:find-plugin-by-name
                #:plugin-spec-name
                #:plugin-spec-inject
                #:plugin-spec-callback)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:session-id
                #:session-store
                #:session-store-create)
  (:import-from #:eikonal.harness.native.session-persistence
                #:+session-persistence-service-name+
                #:make-session-persistence)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:+tool-aborted-before-dispatch+
                #:tool-runtime
                #:define-content-tool-fixture
                #:tool-runtime-register
                #:tool-runtime-execute)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-events
                #:agent-dispatch-waterfall)
  (:import-from #:eikonal.harness.native.llm
                #:llm-adapter
                #:llm-runtime
                #:adapter-stream
                #:llm-register-adapter
                #:llm-stream)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-abort
                #:make-abort-signal)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:export #:run-tests))
