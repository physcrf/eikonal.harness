;;;; package.lisp --- test package
;;;;
;;;; The fixture mounts the production AgentLoop testkit, the real local
;;;; filesystem backend, the native working-directory service, and the loop
;;;; harness.  The native service is constructed from the instances the compat
;;;; bridge's HOST-SERVICE resolves and mounted with `:provide nil', because it
;;;; publishes nothing back to the tree: its registrations are the projection
;;;; unit and the runtime-context contribution.

(defpackage #:eikonal.harness.native.working-directory/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.working-directory)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:event-type
                #:session-create
                #:session-events
                #:session-header
                #:session-header-cwd
                #:session-id)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.fs
                #:+fs-service-name+)
  (:import-from #:eikonal.harness.native.fs-local
                #:local-file-system
                #:make-local-file-system
                #:make-local-file-system-config)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:render-context-snapshot
                #:system-prompt-assemble)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry-snapshot)
  (:import-from #:eikonal.harness.native.host
                #:host-service)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:harness.claim
                #:harness.create
                #:mount-agent-loop-test-dependencies
                #:mount-agent-loop-test-harness)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
