;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture stands in
;;;; for a service it consumes, through that service's own package: the tool
;;;; registry, the prompt registry, the filesystem seam and its local backend, the
;;;; observation policy, the sandbox and sandbox-policy seams, the approval seam,
;;;; the attachment seam, the session projection registry, the agent and session
;;;; stores, and the llm runtime the image gate resolves through.

(defpackage #:eikonal.harness.native.tool-fs/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.util.test-support #:signals-p #:signalled-with)
  (:import-from #:eikonal.harness.native.tool-fs
                #:make-tool-fs-service
                #:tool-fs-service
                #:+tool-fs-inject+
                #:resolve-tool-fs-config
                #:make-tool-fs-config
                #:plan-patch
                #:commit-patch
                #:patch-tool-error
                #:patch-tool-error-code
                #:register-tool-fs
                #:+read-limit+
                #:+stream-min-size+
                #:+read-max-line-length+
                #:+read-max-bytes+
                #:build-window
                #:format-read-output
                #:lang-from-path
                #:read-meta-from-meta
                #:register-read-tool
                #:parse-write-args
                #:format-write-output
                #:register-write-tool
                #:parse-edit-args
                #:format-edit-output
                #:register-edit-tool
                #:sniff-image-media-type
                #:image-media-type-for-path
                #:image-ref-from-value
                #:format-image-read-output
                #:register-read-image-tool
                #:+diff-context+
                #:compute-hunk-diffs
                #:diffs-from-meta
                #:remediate-fs-error
                #:make-fs-sandbox-controller
                #:fs-sandbox-controller-escalation-modes
                #:session-cwd
                #:session-resolve-options
                #:resolve-regular-read-target
                #:tool-fs-error
                #:tool-fs-error-code
                #:invalid-tool-fs-config-error
                #:invalid-tool-fs-argument-error
                #:invalid-image-read-error
                #:sandbox-policy-missing-composition-error
                #:sandbox-escalation-unavailable-error)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx)
  (:import-from #:eikonal.harness.native.working-directory
                #:+working-directory-service-name+
                #:make-working-directory-service
                #:working-directory-service
                #:working-directory-service-set)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:tool-runtime-register
                #:tool-runtime-schemas
                #:tool-runtime-get
                #:tool-runtime-execute
                #:tool-runtime-execution-mode
                #:define-tool
                #:define-content-tool-fixture
                #:+tool-aborted-before-dispatch+)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-section
                #:system-prompt-assemble
                #:system-prompt-get-section-order
                #:render-prompt)
  (:import-from #:eikonal.harness.native.agent
                #:+agents-service-name+
                #:agent
                #:agent-id
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:session-create
                #:session-header
                #:session-append)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:eikonal.harness.native.fs
                #:+fs-service-name+
                #:file-system
                #:file-system-sandbox-mode
                #:file-system-stat
                #:file-system-read-text
                #:file-system-stream-text
                #:file-system-write-text
                #:file-system-edit-text
                #:fs-target-display-path
                #:fs-info-version
                #:make-fs-error
                #:+fs-sandbox-denied-code+
                #:+fs-not-found-code+
                #:+fs-stale-version-code+
                #:+fs-not-observed-code+)
  (:import-from #:eikonal.harness.native.fs-local
                #:local-file-system
                #:make-local-file-system
                #:make-local-file-system-config)
  (:import-from #:eikonal.harness.native.sandbox
                #:sandbox-denial-marker)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy)
  (:import-from #:eikonal.harness.native.user-approval
                #:+approval-service-name+
                #:make-approval-service)
  (:import-from #:eikonal.harness.native.attachment
                #:+attachments-service-name+
                #:attachment-store
                #:attachment-store-image-limits
                #:attachment-store-validate-image
                #:attachment-store-save-image
                #:image-attachment-limits-max-image-bytes
                #:image-attachment-limits-max-images-per-message
                #:image-attachment-limits-max-message-image-bytes
                #:image-attachment-limits-max-image-pixels
                #:image-attachment-limits-max-image-dimension
                #:image-attachment-limits-media-types
                #:save-image-attachment-data
                #:save-image-attachment-media-type
                #:save-image-attachment-name
                #:image-attachment-ref-attachment-id
                #:image-attachment-ref-media-type
                #:image-attachment-ref-bytes
                #:image-attachment-ref-width
                #:image-attachment-ref-height
                #:image-attachment-ref-name
                #:image-attachment-ref-original-dimensions
                #:stored-image-attachment-ref
                #:stored-image-attachment-data
                #:attachment-error)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:session-projection-registry)
  (:import-from #:eikonal.harness.native.llm
                #:llm
                #:llm-runtime
                #:llm-adapter
                #:adapter-list-models
                #:adapter-resolve-model
                #:llm-register-adapter
                #:harness.error.code
                #:harness.error.message
                #:harness.error.cause)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-object-p
                #:json-stringify)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))
