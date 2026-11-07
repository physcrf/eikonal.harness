;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose root
;;;; re-exports `brand.ts', `checkpoint.ts', and `tool-pairing.ts' beside its own
;;;; seam.  `types.ts' carries the vocabulary with no runtime value of its own,
;;;; and `invariant.ts' is a companion that belongs to `dsh-invariants'; neither
;;;; the brand nor the companion is ported (see the index and brand headers).
;;;;
;;;; `CORDIS' stays qualified: what the one file that uses it reaches for is the
;;;; framework itself, which reads better spelled out at the few sites than
;;;; imported wholesale.

(defpackage #:eikonal.harness.compaction.compaction
  (:use #:cl)
  (:import-from #:eikonal.harness.core.session
                #:session
                #:session-at
                #:event-seq
                #:event-type
                #:event-data
                #:session-surface
                #:surface-manager-nodes
                #:surface-manager-replace-generation
                #:message-event-message)
  (:import-from #:eikonal.harness.llm.llm
                #:message-content)
  (:export
   ;; the service and its contract
   #:+compaction-service-name+
   #:compaction-engine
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

   ;; failures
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
