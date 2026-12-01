;;;; package.lisp --- package definition for the native compaction seam
;;;;
;;;; Port of EIKONAL.HARNESS.COMPACTION.COMPACTION.  The package is the native
;;;; port's own, and the native service protocol is USEd because
;;;; COMPACTION-ENGINE is a DEFINE-SERVICE class whose ACTIVATE and DEACTIVATE
;;;; are specializations.
;;;;
;;;; Two families are imported rather than re-authored, because their identity is
;;;; what makes the transition work:
;;;;
;;;;   +COMPACTION-SERVICE-NAME+ is imported, not redefined
;;;;     It is the key a consumer resolves the seam by.  The adapter's `:provide'
;;;;     alist maps the native service onto this exact symbol, so both sides must
;;;;     name one key.
;;;;
;;;;   The refusal family is imported, not re-authored
;;;;     The legacy providers (BASIC-COMPACTION-ENGINE and the tool-result
;;;;     pruner) still signal the legacy conditions, and native consumers catch
;;;;     them with the names this package exports.  Two packages spelling the
;;;;     same condition would be two classes, and no handler would catch the
;;;;     other one.
;;;;
;;;; The protocol generics, the brand and checkpoint helpers, the closed
;;;; vocabularies, the result readers, and the tool-pairing fold are copied and
;;;; re-homed: they are plain functions and generics this package owns.  The
;;;; bridge at the end of INDEX.LISP specializes both the native and the legacy
;;;; spelling on each other's classes, so either package's consumers can call
;;;; through the object the tree provides.
;;;;
;;;; `CORDIS' is not referenced at all: the service is a plain CLOS object and
;;;; the seam reaches no framework symbol.

(defpackage #:eikonal.harness.native.compaction
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.compaction.compaction
                ;; the key a consumer resolves the service by
                #:+compaction-service-name+
                ;; the refusal family the legacy providers still signal
                #:compaction-error
                #:compaction-error-code
                #:unimplemented-operation-error
                #:unimplemented-operation-error-object-class
                #:unimplemented-operation-error-operation
                #:abstract-compaction-engine-error
                #:tool-pairing-error
                #:tool-pairing-error-message
                #:manual-compaction-error
                #:manual-compaction-error-code
                #:manual-compaction-error-message)
  (:import-from #:eikonal.harness.core.session
                #:session
                #:session-at
                #:event-seq
                #:event-type
                #:event-data
                #:session-surface
                #:surface-manager-nodes
                #:surface-manager-replace-generation
                #:event-message)
  (:import-from #:eikonal.harness.native.llm
                #:message-content)
  (:export
   ;; the service and its contract
   #:+compaction-service-name+
   #:compaction-engine
   #:make-compaction-engine
   #:compaction-engine-disposers
   #:compaction-engine-compact-if-needed
   #:compaction-engine-compact-now
   #:compaction-engine-compact-region

   ;; brand.ts: one transaction identity
   #:compaction-id

   ;; checkpoint.ts: the correlated replacement source
   #:compact-checkpoint-source
   #:is-compact-checkpoint-source

   ;; tool-pairing.ts: the two edge checks
   #:tool-pairing-balanced-before
   #:tool-pairing-balanced-after

   ;; types.ts: the closed vocabularies
   #:+compaction-triggers+
   #:compaction-trigger-p
   #:+manual-compaction-error-codes+
   #:manual-compaction-error-code-p

   ;; types.ts: one compaction result
   #:compaction-result-compaction-id
   #:compaction-result-source-command-id
   #:compaction-result-start-seq
   #:compaction-result-summary-seq
   #:compaction-result-end-seq
   #:compaction-result-summary
   #:compaction-result-shadowed-range
   #:compaction-result-shadowed-seqs
   #:compaction-result-shadowed-token-count

   ;; failures, re-exported so one handler catches both spellings
   #:compaction-error
   #:compaction-error-code
   #:unimplemented-operation-error
   #:unimplemented-operation-error-object-class
   #:unimplemented-operation-error-operation
   #:abstract-compaction-engine-error
   #:tool-pairing-error
   #:tool-pairing-error-message
   #:manual-compaction-error
   #:manual-compaction-error-code
   #:manual-compaction-error-message))
