;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose
;;;; `index.ts' re-exports the handle, the errors, and the storage contract.  A
;;;; Common Lisp package has no subpath exports, and the one consumer that would
;;;; have reached for a subpath — the JSONL backend — is a backend of this seam
;;;; rather than a reader of its internals.
;;;;
;;;; The native service protocol is USEd because the seam is one DEFINE-SERVICE
;;;; class whose five operations are generic functions a backend specializes.
;;;; The session vocabulary is imported rather than used, the way
;;;; EIKONAL.HARNESS.NATIVE.SESSION-PROJECTION imports what it reads from its
;;;; neighbours: three names are not a vocabulary to adopt.

(defpackage #:eikonal.harness.native.session-persistence
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.util.values
                #:snapshot-json-value
                #:json-value)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+
                #:adopt-session-event
                #:known-session-event-type-p)
  (:export
   ;; the service name and the seam
   #:+session-persistence-service-name+
   #:session-persistence
   #:session-persistence-create
   #:session-persistence-open
   #:session-persistence-flush
   #:session-persistence-stat
   #:session-persistence-list

   ;; one open channel onto a stored session
   #:session-handle
   #:session-handle-id
   #:session-handle-header
   #:session-handle-inherited-event-count
   #:session-handle-access
   #:session-handle-read
   #:session-handle-append
   #:session-handle-flush
   #:session-handle-close
   #:session-handle-read-result-event-state
   #:session-handle-read-result-events

   ;; a lightweight observation of one stored session
   #:session-persistence-snapshot-header
   #:session-persistence-snapshot-revision
   #:session-persistence-snapshot-event-count
   #:session-persistence-snapshot-size-bytes

   ;; the stable failures
   #:session-persistence-not-found-error
   #:session-persistence-not-found-error-session-id
   #:session-already-exists-error
   #:session-already-exists-error-session-id
   #:session-already-owned-error
   #:session-already-owned-error-session-id
   #:session-read-only-error
   #:session-read-only-error-session-id
   #:session-read-only-error-operation
   #:session-ownership-lost-error
   #:session-ownership-lost-error-session-id
   #:session-handle-closed-error
   #:session-handle-closed-error-session-id
   #:session-handle-closed-error-operation
   #:session-persistence-corruption-error
   #:session-persistence-corruption-error-message
   #:session-persistence-corruption-error-cause
   #:session-format-unsupported-error
   #:session-format-unsupported-error-message
   #:session-format-unsupported-error-location
   #:session-format-version-refusal

   ;; the refusals the seam's own interface and storage contract author
   #:stored-session-identity-mismatch-error
   #:stored-session-identity-mismatch-error-requested
   #:stored-session-identity-mismatch-error-stored
   #:append-seq-mismatch-error
   #:append-seq-mismatch-error-session-id
   #:append-seq-mismatch-error-expected
   #:append-seq-mismatch-error-index
   #:append-seq-mismatch-error-actual
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation

   ;; the backend-shared storage contract
   #:assert-stored-id
   #:assert-version
   #:validate-stored-events
   #:materialize-create-header
   #:materialize-append-batch
   #:assert-contiguous

   ;; one backend revision token
   #:session-persistence-revision))
