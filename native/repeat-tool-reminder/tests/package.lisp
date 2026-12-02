;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The module under test is used, because the cases reach the plugin and its
;;;; refusals by the names a consumer would read.  CORDIS, the session log, the
;;;; agent surface, the tool registry, the llm seam's adapter and message
;;;; builders, the JSON value model, and the shared mounting harness are imported,
;;;; because each fixture mounts or reads one of them; FIVEAM is used for the
;;;; suite itself.

(defpackage #:eikonal.harness.native.repeat-tool-reminder/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.repeat-tool-reminder)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:context-on
                #:fiber-state
                #:fiber-await
                #:fiber-dispose)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-content-tool-fixture
                #:tool-runtime-register
                #:tool-runtime-execute)
  (:import-from #:eikonal.harness.native.session
                #:session-events
                #:event-type
                #:event-data)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session
                #:agent-followup
                #:agent-when-idle)
  (:import-from #:eikonal.harness.native.llm
                #:llm-adapter
                #:adapter-stream
                #:llm-register-adapter
                #:create-user-message
                #:message-content)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:harness.create)
  (:export #:run-tests))
