;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The module under test is used, because the cases reach the plugin, its owned
;;;; code constant, and its wrapper by the names a consumer would read.  CORDIS,
;;;; the tool registry, the prompt registry, the harness error base, the wire
;;;; object reader, and the timeout seam are imported, because each fixture mounts
;;;; or reads one of them; FIVEAM is used for the suite itself.

(defpackage #:eikonal.harness.guard.timeout-policy/tests
  (:use #:cl #:fiveam #:eikonal.harness.guard.timeout-policy)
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
                #:+tool-aborted+
                #:tool-runtime
                #:define-content-tool-fixture
                #:tool-runtime-register
                #:tool-runtime-get
                #:tool-runtime-execute)
  (:import-from #:eikonal.harness.core.system-prompt
                #:system-prompt)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:abort-signal-abort
                #:make-abort-signal)
  (:import-from #:eikonal.harness.llm.llm
                #:harness.error)
  (:export #:run-tests)
  (:import-from #:eikonal.harness.core.tools
                #:execution-signal))
