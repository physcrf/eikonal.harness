;;;; package.lisp --- package definition
;;;;
;;;; Port of EIKONAL.HARNESS.COMPACTION.COMPACTION-TOOL-RESULT-PRUNER into the native
;;;; service container.  Upstream is one npm package whose root re-exports
;;;; `config.ts' and `types.ts' beside its own service; a Common Lisp package has no
;;;; subpath exports, so everything the module publishes is exported from here.
;;;;
;;;; The service key +TOOL-RESULT-PRUNER-SERVICE-NAME+ is owned here: the tree row
;;;; maps the native service to this exact symbol through the row's `:provide'
;;;; alist, so a consumer resolves whichever provider is mounted under one name.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.

(defpackage #:eikonal.harness.native.compaction-tool-result-pruner
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig)
  (:import-from #:eikonal.harness.native.session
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
   #:code-point-length
   #:tool-result-pruner-config
   #:make-tool-result-pruner-config
   #:tool-result-pruner-config-threshold-chars
   #:tool-result-pruner-config-head-chars
   #:tool-result-pruner-config-tail-chars
   #:resolve-config

   ;; config.ts readers
   #:config-threshold-chars
   #:config-head-chars
   #:config-tail-chars

   ;; index.ts: one landed replacement and one pass's aggregate
   #:+tool-result-pruner-service-name+
   #:tool-result-pruner
   #:make-tool-result-pruner
   #:tool-result-pruner-configuration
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
