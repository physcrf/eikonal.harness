;;;; package.lisp --- test package

(defpackage #:eikonal.harness.session.working-directory/tests
  (:use #:cl #:fiveam #:eikonal.harness.session.working-directory)
  (:import-from #:eikonal.harness.core.session
                #:+session-format-version+
                #:event-type
                #:session-create
                #:session-events
                #:session-header
                #:session-header-cwd
                #:session-id)
  (:import-from #:eikonal.harness.core.agent
                #:agent-session)
  (:import-from #:eikonal.harness.fs.fs-local
                #:local-file-system)
  (:import-from #:eikonal.harness.core.system-prompt
                #:+system-prompt-service-name+
                #:render-context-snapshot
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry-snapshot)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:harness-claim
                #:harness-create
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
