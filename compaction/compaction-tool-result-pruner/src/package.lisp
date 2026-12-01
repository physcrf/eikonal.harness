;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose root
;;;; re-exports `config.ts' and `types.ts' beside its own service.  A Common Lisp
;;;; package has no subpath exports, so everything the module publishes is
;;;; exported from here.
;;;;
;;;; The session log and the llm seam's message freezer are imported rather than
;;;; reached through a package prefix; the schema builder stays qualified, because
;;;; what the one schema reaches for is the framework itself.

(defpackage #:eikonal.harness.compaction.compaction-tool-result-pruner
  (:use #:cl)
  (:import-from #:eikonal.harness.core.session
                #:session
                #:session-at
                #:session-append
                #:session-derive-event-message
                #:session-surface
                #:surface-manager-nodes
                #:event-seq
                #:event-type
                #:event-data
                #:make-replace-surface-op)
  (:import-from #:eikonal.harness.native.llm
                #:freeze-message)
  (:export
   ;; config.ts: the fixed marker, the defaults, and the measure
   #:+prune-marker+
   #:+defaults+
   #:+config-keys+
   #:code-point-length
   #:resolve-config

   ;; config.ts readers
   #:config-threshold-chars
   #:config-head-chars
   #:config-tail-chars

   ;; index.ts: one landed replacement and one pass's aggregate
   #:+tool-result-pruner-service-name+
   #:tool-result-pruner
   #:tool-result-pruner-estimate-message
   #:tool-result-pruner-measure-content
   #:tool-result-pruner-prune-content
   #:tool-result-pruner-prune-session
   #:pruned-entry-original-seq
   #:pruned-entry-replacement-seq
   #:pruned-entry-call-id
   #:pruned-entry-chars-before
   #:pruned-entry-chars-after
   #:prune-result-pruned
   #:prune-result-chars-removed

   ;; failures
   #:tool-result-pruner-error
   #:tool-result-pruner-error-code
   #:tool-result-pruner-error-message
   #:tool-result-pruner-config-error
   #:missing-estimator-error
   #:span-not-located-error
   #:not-smaller-error))
