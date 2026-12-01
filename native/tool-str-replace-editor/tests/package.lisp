;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture has to
;;;; stand in for a service the module consumes, through that service's own
;;;; package: the tool registry, the prompt registry, the filesystem seam and its
;;;; local backend, the observation policy, the sandbox and sandbox-policy seams,
;;;; the session store, and the agent vocabulary.

(defpackage #:eikonal.harness.native.tool-str-replace-editor/tests
  (:use #:cl #:fiveam #:cordis)
  (:import-from #:eikonal.harness.native.tool-str-replace-editor
                #:tool-str-replace-editor-service
                #:make-tool-str-replace-editor-service
                #:+tool-str-replace-editor-inject+
                #:+tool-name+
                #:+config-schema+
                #:check-config
                #:register-str-replace-editor
                #:present-editor-call
                #:+default-description+
                #:tool-str-replace-editor-error
                #:invalid-path-error
                #:relative-path-error
                #:required-parameter-error
                #:empty-parameter-error
                #:invalid-view-range-shape-error
                #:view-range-first-out-of-bounds-error
                #:view-range-second-out-of-bounds-error
                #:view-range-reversed-error
                #:view-range-for-directory-error
                #:file-already-exists-error
                #:replace-new-str-null-error
                #:invalid-insert-line-error
                #:sandbox-policy-missing-composition-error
                #:invalid-max-output-chars-error
                #:empty-description-error)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:tool-runtime
                #:tool-runtime-schemas
                #:tool-runtime-get
                #:tool-runtime-execute)
  (:import-from #:eikonal.harness.core.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.core.session
                #:+session-format-version+
                #:session-create)
  (:import-from #:eikonal.harness.fs.fs
                #:+fs-service-name+
                #:file-system
                #:file-system-sandbox-mode
                #:file-system-stat
                #:file-system-list-dir
                #:file-system-write-text
                #:fs-target-target-key
                #:fs-target-display-path
                #:fs-dir-entry-name
                #:fs-dir-entry-type
                #:fs-dir-entry-target
                #:make-fs-error
                #:+fs-sandbox-denied-code+)
  (:import-from #:eikonal.harness.fs.fs-local
                #:local-file-system)
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:sandbox-denial-marker)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy)
  (:import-from #:eikonal.harness.core.system-prompt
                #:system-prompt)
  (:import-from #:eikonal.harness.native.session-projection
                #:session-projection-registry)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export #:run-tests))
