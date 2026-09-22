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

(defpackage #:dsh.core.session
  (:use #:cl)
  (:import-from #:dsh.util.values
                #:assert-never
                #:deep-equal-json
                #:deep-freeze
                #:snapshot-json-value)
  (:import-from #:dsh.util.json
                #:+empty-object+)
  (:import-from #:dsh.util.home-paths
                #:absolute-path-p)
  (:import-from #:dsh.llm.llm
                #:call-config-equals)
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
   #:event-type
   #:event-seq
   #:event-time
   #:event-data
   #:event-surface-op
   #:event-source-event-seqs
   #:event-ignorable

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
   #:+tool-not-started+
   #:+tool-outcome-unknown+

   ;; one session
   #:session
   #:session-p
   #:session-create
   #:session-from-restore
   #:session-id
   #:session-header
   #:session-surface
   #:session-next-seq
   #:session-first-live-seq
   #:session-inherited-event-count
   #:session-append
   #:session-derive-messages
   #:session-derive-event-message
   #:session-request-header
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
   #:session-fork-error-code))
