;;;; package.lisp --- test package

(defpackage #:dsh.session.working-directory/tests
  (:use #:cl #:fiveam #:dsh.session.working-directory)
  (:import-from #:dsh.core.session
                #:+session-format-version+
                #:event-type
                #:session-create
                #:session-events
                #:session-header
                #:session-header-cwd
                #:session-id)
  (:import-from #:dsh.core.agent
                #:agent-session)
  (:import-from #:dsh.fs.fs-local
                #:local-file-system)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:render-context-snapshot
                #:system-prompt-assemble)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry-snapshot)
  (:import-from #:dsh.test-support.agent-loop-testkit
                #:harness-claim
                #:harness-create
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness)
  (:import-from #:dsh.util.json
                #:json-object-field)
  (:import-from #:dsh.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
