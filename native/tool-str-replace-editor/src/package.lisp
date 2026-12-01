;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with one
;;;; runtime source file.
;;;;
;;;; Everything this module consumes from another seam is imported rather than
;;;; reached through a package prefix — the reading the rest of this checkout
;;;; settled on.  The tool registry lends the definition builder and the
;;;; registration call; the filesystem seam the provider, its target and metadata
;;;; readers, every primitive, and the typed error; the sandbox seam the denial
;;;; marker; the sandbox-policy seam the per-call policy resolver; the agent
;;;; vocabulary the caller's session the policy is resolved for; and the two
;;;; string-path helpers stand in for `node:path'.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE/DEACTIVATE are specializations.  CORDIS stays qualified: the
;;;; service still owns a registration context, and the `fs/observed' /
;;;; `fs/*-intent' event channels are the surrounding tree's, not a service
;;;; lookup.

(defpackage #:eikonal.harness.native.tool-str-replace-editor
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.fs.fs
                #:+fs-service-name+
                #:file-system
                #:file-system-sandbox-mode
                #:file-system-resolve
                #:file-system-stat
                #:file-system-read-text
                #:file-system-write-text
                #:file-system-list-dir
                #:fs-target-target-key
                #:fs-target-display-path
                #:fs-info-version
                #:fs-info-type
                #:fs-dir-entry-name
                #:fs-dir-entry-type
                #:fs-dir-entry-target
                #:fs-write-outcome-version
                #:fs-error
                #:make-fs-error
                #:+fs-not-found-code+
                #:+fs-not-regular-file-code+
                #:+fs-edit-not-found-code+
                #:+fs-ambiguous-edit-code+
                #:+fs-sandbox-denied-code+)
  (:import-from #:eikonal.harness.llm.llm
                #:harness.error.code)
  (:import-from #:eikonal.harness.sandbox.sandbox
                #:sandbox-denial-marker)
  (:import-from #:eikonal.harness.sandbox.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy-resolve)
  (:import-from #:eikonal.harness.core.agent
                #:agent
                #:agent-session)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:import-from #:eikonal.harness.util.json
                #:json-null-p
                #:json-object-field)
  (:export
   ;; the native service and its configuration
   #:tool-str-replace-editor-service
   #:make-tool-str-replace-editor-service
   #:tool-str-replace-editor-service-context
   #:tool-str-replace-editor-service-services
   #:tool-str-replace-editor-service-configuration
   #:tool-str-replace-editor-service-disposers
   #:+tool-str-replace-editor-inject+
   #:+tool-name+
   #:+config-schema+
   #:check-config
   #:resolve-tool-str-replace-editor-config
   #:register-str-replace-editor

   ;; the model-facing description
   #:+default-description+

   ;; the model-facing rendering
   #:present-editor-call

   ;; the tool body's helpers
   #:resolve-target
   #:view-path
   #:create-file
   #:replace-in-file
   #:insert-in-file
   #:format-file-view
   #:list-directory
   #:editor-tool-definition

   ;; failures
   #:tool-str-replace-editor-error
   #:tool-str-replace-editor-error-code
   #:invalid-path-error
   #:relative-path-error
   #:relative-path-error-path
   #:required-parameter-error
   #:required-parameter-error-parameter
   #:required-parameter-error-command
   #:empty-parameter-error
   #:empty-parameter-error-parameter
   #:empty-parameter-error-command
   #:invalid-view-range-shape-error
   #:view-range-first-out-of-bounds-error
   #:view-range-first-out-of-bounds-error-range-text
   #:view-range-first-out-of-bounds-error-element
   #:view-range-first-out-of-bounds-error-lines
   #:view-range-second-out-of-bounds-error
   #:view-range-second-out-of-bounds-error-range-text
   #:view-range-second-out-of-bounds-error-element
   #:view-range-second-out-of-bounds-error-lines
   #:view-range-reversed-error
   #:view-range-reversed-error-range-text
   #:view-range-reversed-error-second
   #:view-range-reversed-error-first
   #:view-range-for-directory-error
   #:file-already-exists-error
   #:file-already-exists-error-path
   #:replace-new-str-null-error
   #:invalid-insert-line-error
   #:invalid-insert-line-error-value
   #:invalid-insert-line-error-lines
   #:sandbox-policy-missing-composition-error
   #:invalid-max-output-chars-error
   #:empty-description-error)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent
                #:execution-from-plist
                #:execution-signal
                #:execution-to-plist))
