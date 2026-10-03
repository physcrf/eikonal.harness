;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The module under test is used, because the cases reach the plugin and its
;;;; refusals by the names a consumer would read.  CORDIS, the session log, the
;;;; agent surface, the tool registry, the llm seam's adapter and message
;;;; builders, the JSON value model, and the shared mounting harness are imported,
;;;; because each fixture mounts or reads one of them; FIVEAM is used for the
;;;; suite itself.

(defpackage #:dsh.guard.repeat-tool-reminder/tests
  (:use #:cl #:fiveam #:dsh.guard.repeat-tool-reminder)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:context-on
                #:fiber-state
                #:fiber-await
                #:fiber-dispose)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:define-content-tool-fixture
                #:tool-runtime-register
                #:tool-runtime-execute)
  (:import-from #:dsh.core.session
                #:session-events
                #:event-type
                #:event-data)
  (:import-from #:dsh.core.agent
                #:agent-session
                #:agent-followup
                #:agent-when-idle)
  (:import-from #:dsh.llm.llm
                #:llm-adapter
                #:adapter-stream
                #:llm-register-adapter
                #:create-user-message
                #:message-content)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-stringify)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal)
  (:import-from #:dsh.test-support.agent-loop-testkit
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness
                #:harness-create)
  (:export #:run-tests))
