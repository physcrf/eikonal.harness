;;;; package.lisp --- package definition
;;;;
;;;; One package for the whole module, because upstream is one npm package with
;;;; subpath exports: `index.ts` re-exports the surface, header, repair, and
;;;; vocabulary modules, and the two consumers that reach past it (`/surface'
;;;; and `/types') do so for types a Common Lisp package does not have.
;;;;
;;;; Everything the module publishes is exported.  The one name that had to move
;;;; is the `Session.seq' reader: upstream can spell it `seq' because its
;;;; `SessionSeq' constructor lives in a different namespace, and CL has one.
;;;;
;;;; The native service protocol is USEd because SESSION-STORE is a
;;;; DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE are specializations.  The
;;;; package is the native port's own: the condition family, the event structures
;;;; and their readers, the keys, and the format constants all live here, so no
;;;; consumer reaches through an older session package.
;;;;
;;;; HOST supplies the event bus, the logger, and CONTEXT-EFFECT alone.  The
;;;; store is a plain native service and no service is resolved through a runtime
;;;; name lookup: the one host capability a caller's registration needs
;;;; is the caller's own context, which arrives as an explicit argument, and the
;;;; scope carrier is built by EIKONAL.HARNESS.CORE.SCOPE.

(defpackage #:eikonal.harness.native.session
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:host
                #:context-effect
                #:context-events
                #:context-logger
                #:events-dispatch
                #:logger-warn)
  (:import-from #:eikonal.harness.util.values
                #:assert-never
                #:deep-equal-json
                #:deep-freeze
                ;; The canonical JSON-value domain type lives with the walker
                ;; that enforces it; this module imports it rather than
                ;; declaring a second, weaker spelling.
                #:json-value
                #:snapshot-json-value)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-null-p
                #:json-object-field)
  (:import-from #:eikonal.harness.util.home-paths
                #:absolute-path-p)
  (:import-from #:eikonal.harness.util.threads
                #:make-recursive-lock
                #:with-recursive-lock)
  (:import-from #:eikonal.harness.native.llm
                #:call-config-equals
                #:decode-message
                #:encode-message
                #:message-content
                #:message-p
                #:message-source)
  (:import-from #:eikonal.harness.core.scope
                #:scope-of
                #:scope-target)
  (:export
   ;; the format version and the two admitted log positions
   #:+session-format-version+
   #:session-seq
   #:session-log-offset

   ;; the empty object, re-exported
   ;; `session/end-seed' carries one, and a caller assembling a request header
   ;; with no adapter defaults states one too, so the keyword a caller writes is
   ;; part of this module's vocabulary rather than something to reach for.
   #:+empty-object+

   ;; reading one event
   #:event
   #:event-type
   #:event-seq
   #:event-time
   #:event-data
   #:event-surface-op
   #:event-source-event-seqs
   #:event-ignorable

   ;; typed events
   #:session-event
   #:session-event-p
   #:raw-session-event
   #:encode-event
   #:decode-event
   #:handle-event
   #:make-turn-start-event
   #:turn-start-event
   #:turn-start-event-turn
   #:turn-start-event-turn-present-p
   #:make-turn-end-event
   #:turn-end-event
   #:turn-end-event-turn
   #:turn-end-event-turn-present-p
   #:turn-end-event-reason
   #:turn-end-event-reason-present-p
   #:make-step-start-event
   #:step-start-event
   #:step-start-event-turn
   #:step-start-event-turn-present-p
   #:step-start-event-step
   #:step-start-event-step-present-p
   #:make-step-end-event
   #:step-end-event
   #:step-end-event-turn
   #:step-end-event-turn-present-p
   #:step-end-event-step
   #:step-end-event-step-present-p
   #:make-assistant-attempt-event
   #:assistant-attempt-event
   #:assistant-attempt-event-turn
   #:assistant-attempt-event-turn-present-p
   #:assistant-attempt-event-step
   #:assistant-attempt-event-step-present-p
   #:assistant-attempt-event-stream
   #:assistant-attempt-event-stream-present-p
   #:make-session-end-seed-event
   #:session-end-seed-event
   #:session-end-seed-event-inherited
   #:session-end-seed-event-inherited-present-p
   #:make-recovery-decision-event
   #:recovery-decision-event
   #:recovery-decision-event-turn
   #:recovery-decision-event-turn-present-p
   #:recovery-decision-event-kind
   #:recovery-decision-event-kind-present-p
   #:recovery-decision-event-decision
   #:recovery-decision-event-decision-present-p
   #:recovery-decision-event-attempt
   #:recovery-decision-event-attempt-present-p
   #:recovery-decision-event-detail
   #:recovery-decision-event-detail-present-p
   #:user-message-event
   #:user-message-event-message
   #:event-message
   #:make-user-message-event
   #:message-envelope-event
   #:message-event-message
   #:message-event-turn
   #:message-event-step
   #:message-event-stream
   #:system-message-event
   #:assistant-message-event
   #:tool-result-event
   #:make-message-envelope-event
   #:tool-call-event
   #:tool-call-event-turn
   #:tool-call-event-step
   #:tool-call-event-call-id
   #:tool-call-event-name
   #:tool-call-event-arguments
   #:make-tool-call-event

   ;; the remaining typed payload views
   #:agent-preset-selected-event-agent-preset
   #:session-title-event-title
   #:working-directory-change-event-cwd
   #:delivery-accepted-event-session-format-version
   #:inbox-spliced-event-inserted
   #:inbox-spliced-event-outcome
   #:inbox-spliced-event-removed-count
   #:inbox-spliced-event-removed-count-present-p
   #:request-header-event-header
   #:approval-policy-event-policy
   #:sandbox-mode-event-mode
   #:todo-write-event #:todo-write-event-todos
   #:model-selection-policy-event-allowed-models

   ;; the surface operation
   #:make-replace-surface-op
   #:replace-surface-op-p
   #:surface-op-start-seq
   #:surface-op-end-seq

   ;; reading one header
   #:session-header-version
   #:session-header-id
   #:session-header-created-at
   #:session-header-cwd
   #:session-header-parent-session
   #:session-header-is-seeded-p
   #:session-header-origin
   #:session-header-delegation-depth
   #:session-header-agent-preset

   ;; the known event vocabulary
   #:+known-session-event-types+
   #:known-session-event-type-p
   #:+message-projection-event-types+
   #:message-projection-event-type-p

   ;; lossless range encoding for stored source sequences
   #:encode-seq-ranges
   #:decode-seq-ranges

   ;; request-header reconstruction
   #:canonical-header
   #:header-equals
   #:fold-request-header

   ;; the ordered surface
   #:surface-eligible-type-p
   #:is-surface-event
   #:is-append-surface-event
   #:is-replacement-surface-event
   #:derive-event-message
   #:validate-session-event-data
   #:validate-surface-metadata
   #:fold-surface
   #:surface-fold-nodes
   #:surface-fold-replacements
   #:surface-fold-projected-messages
   #:surface-fold-replacement-seq
   #:surface-fold-replacement-start
   #:surface-fold-replacement-end
   #:surface-fold-replacement-shadowed-seqs
   #:surface-manager
   #:make-surface-manager
   #:surface-manager-nodes
   #:surface-manager-replace-generation
   #:surface-manager-content-generation
   #:surface-manager-validate-next
   #:surface-manager-derive-event-message

   ;; plugin-owned message projections
   #:projection-list
   #:make-projection-list
   #:projection-list-p
   #:projection-list-add
   #:projection-list-remove
   #:projection-list-find
   #:projection-list-length
   #:projection-list-empty-p
   #:projection-list-values
   #:make-message-projection
   #:message-projection-p
   #:message-projection-type
   #:message-projection-project
   #:projection-context-nodes
   #:projection-context-events
   #:projection-context-base-seq
   #:projection-context-messages

   ;; the event boundary
   #:adopt-session-event
   #:snapshot-session-event

   ;; crash-recovery repair
   #:interrupted-turn-closers
   #:close-unanswered-tool-calls
   #:+tool-not-started+
   #:+tool-outcome-unknown+

   ;; one session
   #:session
   #:session-p
   #:session-create
   #:session-from-restore
   #:inspect-session
   #:inspect-turn
   #:session-id
   #:session-header
   #:session-surface
   #:session-next-seq
   #:session-first-live-seq
   #:session-inherited-event-count
   #:session-append
   #:session-derive-messages
   #:session-derive-message-entries
   #:session-derive-event-message
   #:session-request-header
   #:session-tool-history
   #:tool-history-projection
   #:make-tool-history-projection
   #:tool-history-apply
   #:tool-history-snapshot
   #:session-request-context
   #:session-is-own-seq
   #:session-at
   #:session-events
   #:session-own-events

   ;; ownership of one unpublished session
   #:session-preparation
   #:make-session-preparation
   #:session-preparation-p
   #:session-preparation-session
   #:session-preparation-dispose

   ;; the store
   #:+sessions-service-name+
   #:session-store
   #:make-session-store
   #:session-store-p
   #:session-store-create
   #:session-store-prepare
   #:session-store-enter
   #:session-store-announce
   #:session-store-flush
   #:session-store-get
   #:session-store-list
   #:session-store-fork
   #:session-store-register-message-projection
   #:session-store-message-projections
   #:session-fork-error
   #:session-fork-error-code

   ;; the refusals this module authors itself
   ;; The original throws an undifferentiated `Error' at each of these, so the
   ;; classes are new information rather than a ported shape.  SESSION-ERROR-CODE
   ;; is the stable programmatic tag, on the pattern EIKONAL.HARNESS.UTIL.VALUES and the
   ;; other condition families already set; no caller parses a report.
   #:session-error
   #:session-error-code

   ;; an admitted log position
   #:invalid-log-position-error
   #:invalid-log-position-error-role
   #:invalid-log-position-error-value

   ;; stored source-sequence ranges
   #:seq-ranges-not-array-error
   #:seq-ranges-not-safe-integers-error
   #:seq-ranges-exceeds-limit-error
   #:seq-ranges-reversed-error
   #:seq-ranges-range-exceeds-limit-error
   #:seq-ranges-malformed-entry-error
   #:seq-ranges-not-increasing-error

   ;; the storage header
   #:session-header-not-record-error
   #:session-header-unknown-field-error
   #:session-header-version-error
   #:session-header-version-error-expected
   #:session-header-version-error-actual
   #:session-header-id-error
   #:session-header-id-error-actual
   #:session-header-id-error-expected
   #:session-header-created-at-error
   #:session-header-cwd-type-error
   #:session-header-cwd-path-error
   #:session-header-cwd-path-error-value
   #:session-header-parent-session-error
   #:session-header-is-seeded-error
   #:session-header-origin-error
   #:session-header-delegation-depth-error
   #:session-header-agent-preset-error
   #:session-header-not-serializable-error

   ;; one message's shape
   #:message-missing-id-error
   #:message-missing-id-error-subject
   #:message-role-error
   #:message-role-error-subject
   #:message-role-error-role
   #:message-source-error
   #:message-source-error-subject
   #:message-content-error
   #:message-content-error-subject
   #:message-plugin-source-error
   #:message-plugin-source-error-subject
   #:message-model-source-error
   #:message-model-source-error-subject
   #:message-tool-source-error
   #:message-tool-source-error-subject
   #:message-tool-result-block-error
   #:message-tool-result-block-error-subject
   #:message-tool-call-id-error
   #:message-tool-call-id-error-subject

   ;; the seeded boundary, as an envelope
   #:seed-settlement-fields-error
   #:seed-settlement-fields-error-type
   #:seed-settlement-fields-error-index
   #:seed-adapter-defaults-error
   #:seed-adapter-defaults-error-index
   #:seed-provider-model-error
   #:seed-provider-model-error-index
   #:seed-reasoning-effort-error
   #:seed-reasoning-effort-error-index
   #:seed-reason-error
   #:seed-reason-error-index
   #:seed-starts-series-error
   #:seed-starts-series-error-index
   #:seed-envelope-error
   #:seed-envelope-error-index
   #:session-event-not-serializable-error

   ;; the seeded boundary, as an index
   #:seed-event-serialization-error
   #:seed-event-serialization-error-index
   #:seed-contiguity-error
   #:seed-contiguity-error-index
   #:seed-contiguity-error-actual
   #:seed-contiguity-error-expected
   #:seed-event-invalid-error
   #:seed-event-invalid-error-index
   #:seed-event-invalid-error-cause
   #:seeded-without-seed-error
   #:seeded-without-inherited-count-error
   #:unseeded-inherited-count-error
   #:inherited-count-exceeds-log-error
   #:seed-prefix-mismatch-error
   #:event-payload-not-serializable-error
   #:event-payload-not-serializable-error-type
   #:event-payload-not-serializable-error-part
   #:session-not-published-error
   #:session-not-published-error-id
   #:append-reentered-error

   ;; one event's payload
   #:event-data-not-record-error
   #:event-data-not-record-error-subject
   #:event-header-not-record-error
   #:event-header-not-record-error-subject
   #:header-system-present-error
   #:header-system-present-error-subject
   #:header-empty-tools-error
   #:header-empty-tools-error-subject
   #:header-empty-adapter-defaults-error
   #:header-empty-adapter-defaults-error-subject
   #:tool-result-error-block-error
   #:tool-result-error-block-error-subject

   ;; one event's surface metadata
   #:surface-not-eligible-error
   #:surface-not-eligible-error-type
   #:surface-not-eligible-error-marker
   #:surface-marker-missing-error
   #:surface-marker-missing-error-type
   #:surface-op-replace-invalid-error
   #:surface-op-replace-invalid-error-type
   #:surface-op-invalid-error
   #:surface-op-invalid-error-type
   #:assistant-message-source-stream-error
   #:source-seqs-not-array-error
   #:source-seqs-not-array-error-seq
   #:source-seqs-empty-error
   #:source-seqs-not-safe-integers-error
   #:source-seqs-not-safe-integers-error-type
   #:source-seqs-duplicate-error
   #:source-seqs-not-earlier-error
   #:source-seqs-not-earlier-error-source
   #:source-seqs-not-earlier-error-seq
   #:source-seqs-missing-shadowed-error
   #:source-seqs-missing-shadowed-error-missing

   ;; the surface fold
   #:replace-bounds-not-earlier-error
   #:replace-bounds-not-earlier-error-seq
   #:replace-seq-not-found-error
   #:replace-seq-not-found-error-which
   #:replace-seq-not-found-error-seq
   #:replace-range-reversed-error
   #:replace-range-reversed-error-start
   #:replace-range-reversed-error-start-index
   #:replace-range-reversed-error-end
   #:replace-range-reversed-error-end-index
   #:tool-rewrite-arity-error
   #:tool-rewrite-target-error
   #:tool-rewrite-content-error
   #:system-head-rewrite-error
   #:event-seq-not-contiguous-error
   #:event-seq-not-contiguous-error-actual
   #:event-seq-not-contiguous-error-expected
   #:projection-required-error
   #:projection-required-error-type
   #:projection-removed-error
   #:projection-removed-error-type

   ;; the store
   #:session-not-live-error
   #:session-not-live-error-id
   #:session-exists-error
   #:session-exists-error-id
   #:session-attached-error
   #:session-attached-error-id
   #:session-announced-error
   #:session-announced-error-id
   #:projection-registered-error
   #:projection-registered-error-type))
