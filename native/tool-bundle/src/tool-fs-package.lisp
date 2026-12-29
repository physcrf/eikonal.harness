;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with ten
;;;; source files: `index.ts' carries the plugin and its configuration,
;;;; `read-render.ts' the pure windowing and envelope, `read-target.ts' the shared
;;;; path resolution, `read.ts' / `write.ts' / `edit.ts' / `read-image.ts' the four
;;;; tool definitions, `diff.ts' the result-time hunk projection, `error.ts' the
;;;; guarded-mutation diagnostics, `sandbox.ts' the shared escalation API, and
;;;; `session-cwd.ts' the session workspace resolution.  `index.ts' re-exports the
;;;; rest, so the module is one namespace.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the tool registry lends the definition builder, the registration
;;;; call, the lookup, and the service name; the prompt registry the section
;;;; registration and the centrally allocated placement; the agent and session
;;;; seams the caller's session and its cwd; the filesystem seam the provider, its
;;;; target and metadata readers, every primitive, the outcome readers, and the
;;;; typed error with its code set; the sandbox seam the escalation vocabulary
;;;; and its fail-closed choreography; the sandbox-policy seam the per-call
;;;; resolver; the approval seam the request path the escalation adapter
;;;; forwards to; the attachment seam the store, its limits, and its failure; and
;;;; the llm seam the exact-model resolution the image-capability gate reads.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE/DEACTIVATE are specializations.  HOST stays qualified: the
;;;; service still owns a registration context, and the `fs/observed' /
;;;; `fs/*-intent' event channels are the surrounding tree's, not a service
;;;; lookup.

(defpackage #:eikonal.harness.native.tool-fs
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-null-p
                #:json-object-p
                #:json-object-field)
  (:import-from #:eikonal.harness.native.llm
                #:llm
                #:llm-resolve-model-info
                #:harness.error.code
                #:harness.error.message)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-definition-plist
                #:tool-runtime-get
                #:tool-runtime-register
                #:tool-value->json)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-section
                #:system-prompt-get-section-order)
  (:import-from #:eikonal.harness.native.agent
                #:agent
                #:agent-ctx
                #:agent-options
                #:agent-session)
  (:import-from #:eikonal.harness.native.working-directory
                #:+working-directory-service-name+)
  (:import-from #:eikonal.harness.native.session
                #:session-header
                #:session-header-cwd
                #:session-request-header)
  (:import-from #:eikonal.harness.native.fs
                #:+fs-service-name+
                #:file-system
                #:file-system-sandbox-mode
                #:file-system-resolve
                #:file-system-stat
                #:file-system-read-text
                #:file-system-stream-text
                #:file-system-read-bytes
                #:file-system-write-text
                #:file-system-edit-text
                #:file-system-delete
                #:fs-target-target-key
                #:fs-target-display-path
                #:fs-info-version
                #:fs-info-type
                #:fs-info-size
                #:fs-write-outcome-operation
                #:fs-write-outcome-version
                #:fs-write-outcome-before
                #:fs-write-outcome-after
                #:fs-edit-outcome-version
                #:fs-edit-outcome-before
                #:fs-edit-outcome-after
                #:fs-error
                #:make-fs-error
                #:+fs-not-found-code+
                #:+fs-not-regular-file-code+
                #:+fs-stale-version-code+
                #:+fs-not-observed-code+
                #:+fs-sandbox-denied-code+)
  (:import-from #:eikonal.harness.fs.fs-patch
                #:apply-hunks
                #:parse-patch
                #:patch-parse-error
                #:patch-operation
                #:patch-operation-kind
                #:patch-operation-path
                #:patch-operation-line-number
                #:patch-operation-content
                #:patch-operation-move-to
                #:patch-operation-hunks)
  (:import-from #:eikonal.harness.native.sandbox
                #:+escalation-targets+
                #:validate-escalation-args
                #:approve-escalation
                #:escalation-hint-marker
                #:sandbox-denial-marker
                #:escalation-approver
                #:escalation-approver-request)
  (:import-from #:eikonal.harness.native.sandbox-policy
                #:+sandbox-policy-service-name+
                #:sandbox-policy-resolve)
  (:import-from #:eikonal.harness.native.user-approval
                #:+approval-service-name+
                #:approval-service-request)
  (:import-from #:eikonal.harness.native.attachment
                #:+attachments-service-name+
                #:attachment-store
                #:attachment-store-image-limits
                #:attachment-store-save-image
                #:attachment-store-image-host-path
                #:attachment-error
                #:attachment-error-code
                #:attachment-error-message
                #:image-attachment-limits-max-image-bytes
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
                #:image-attachment-ref-original-dimensions)
  (:export
   ;; the native service and its configuration
   #:tool-fs-service
   #:make-tool-fs-service
   #:tool-fs-service-context
   #:tool-fs-service-services
   #:tool-fs-service-configuration
   #:+tool-fs-inject+
   #:tool-fs-config
   #:make-tool-fs-config
   #:tool-fs-config-read-limit
   #:tool-fs-config-read-max-line-length
   #:tool-fs-config-read-max-bytes
   #:tool-fs-config-read-stream-min-size
   #:tool-fs-config-read
   #:tool-fs-config-read-image
   #:tool-fs-config-write
   #:tool-fs-config-edit
   #:tool-fs-config-apply-patch
   #:resolve-tool-fs-config
   #:register-tool-fs
   #:plan-patch
   #:commit-patch
   #:patch-tool-error
   #:patch-tool-error-code
   #:patch-tool-error-detail

   ;; index.ts --- the read caps
   #:+read-limit+
   #:+stream-min-size+
   #:+read-max-line-length+
   #:+read-max-bytes+

   ;; read-render.ts --- the pure windowing and envelope
   #:build-window
   #:format-read-output
   #:lang-from-path
   #:read-meta-from-meta

   ;; read.ts --- the `read' tool
   #:register-read-tool

   ;; write.ts --- the `write' tool
   #:parse-write-args
   #:format-write-output
   #:register-write-tool

   ;; edit.ts --- the `edit' tool
   #:parse-edit-args
   #:format-edit-output
   #:register-edit-tool

   ;; read-image.ts --- the `read_image' tool
   #:sniff-image-media-type
   #:image-media-type-for-path
   #:image-ref-from-value
   #:format-image-read-output
   #:register-read-image-tool

   ;; diff.ts --- the result-time contextual diff
   #:+diff-context+
   #:compute-hunk-diffs
   #:diffs-from-meta

   ;; error.ts --- the guarded-mutation diagnostics
   #:remediate-fs-error

   ;; sandbox.ts --- the shared escalation API
   #:fs-sandbox-controller
   #:make-fs-sandbox-controller
   #:fs-sandbox-controller-escalation-modes
   #:fs-sandbox-controller-schema-fields
   #:fs-sandbox-controller-resolve-policy
   #:fs-sandbox-controller-map-error

   ;; session-cwd.ts
   #:session-cwd
   #:session-resolve-options
   #:resolve-regular-read-target

   ;; the refusals this package authors itself
   #:tool-fs-error
   #:tool-fs-error-code
   #:invalid-tool-fs-config-error
   #:invalid-tool-fs-config-error-name
   #:invalid-tool-fs-argument-error
   #:invalid-tool-fs-argument-error-message
   #:invalid-image-read-error
   #:invalid-image-read-error-message
   #:sandbox-escalation-unavailable-error
   #:sandbox-policy-missing-composition-error)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent
                #:execution-call-id
                #:execution-from-plist
                #:execution-signal
                #:execution-to-plist))
