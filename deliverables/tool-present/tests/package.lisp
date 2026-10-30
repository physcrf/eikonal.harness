;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The module under test is used, because the cases reach the plugin, its
;;;; configuration, its tool definition, and its refusals by the names a consumer
;;;; would read.  CORDIS, the tool registry, the prompt registry, the session log,
;;;; the projection registry, the turn-boundary projection, the filesystem seam
;;;; and its local backend, and the scope layer are imported, because each
;;;; fixture mounts one of them; FIVEAM is used for the suite itself.

(defpackage #:eikonal.harness.deliverables.tool-present/tests
  (:use #:cl #:fiveam #:eikonal.harness.deliverables.tool-present)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:context-on
                #:fiber-state
                #:fiber-error
                #:fiber-await
                #:fiber-dispose
                #:find-plugin-by-name
                #:plugin-spec-name
                #:plugin-spec-inject
                #:plugin-spec-callback)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:define-tool
                #:tool-runtime-register
                #:tool-runtime-get
                #:tool-runtime-execute)
  (:import-from #:eikonal.harness.core.system-prompt
                #:system-prompt)
  (:import-from #:eikonal.harness.core.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.session
                #:+session-format-version+
                #:session-create
                #:session-append
                #:session-events
                #:event-type
                #:event-data)
  (:import-from #:eikonal.harness.session.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry
                #:session-projection-registry-register)
  (:import-from #:eikonal.harness.core.agent
                #:agent-registry
                #:+turn-boundary-projection-definition+)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx)
  (:import-from #:eikonal.harness.fs.fs
                #:+fs-service-name+
                #:file-system-stat
                #:file-system-read-bytes)
  (:import-from #:eikonal.harness.fs.fs-local
                #:local-file-system)
  (:import-from #:eikonal.harness.test-support.agent-loop-testkit
                #:create-inbox-stub)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))
