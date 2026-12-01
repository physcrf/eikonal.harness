;;;; package.lisp --- package definition
;;;;
;;;; Port of EIKONAL.HARNESS.COMPACTION.COMPACTION-TOOL-RESULT-PRUNER into the native
;;;; service container.  Upstream is one npm package whose root re-exports
;;;; `config.ts' and `types.ts' beside its own service; a Common Lisp package has no
;;;; subpath exports, so everything the module publishes is exported from here.
;;;;
;;;; Three names are shared with the legacy package on purpose:
;;;;
;;;;   +TOOL-RESULT-PRUNER-SERVICE-NAME+ is imported, not redefined
;;;;     It is the key a consumer resolves the pruner by, and two packages
;;;;     spelling the same name intern two different symbols.  The tree row maps
;;;;     the native service to this exact symbol through the adapter's `:provide'
;;;;     alist, so both sides must name one symbol.
;;;;
;;;;   +TOKEN-METER-SERVICE-NAME+ is imported, not redefined
;;;;     The estimator the original injected as `tokenMeter' is a constructor
;;;;     argument here, but the composition still resolves the meter's provider
;;;;     before this row starts.  The constant is the legacy seam's own symbol for
;;;;     the same identity reason as the pruner's service name.
;;;;
;;;;   the legacy accessors are specialized in INDEX.LISP
;;;;     The legacy `pruneSession' path reads two generic accessors on the
;;;;     object — `%config' and TOOL-RESULT-PRUNER-ESTIMATE-MESSAGE.  Consumers
;;;;     that still import the legacy function (EIKONAL.HARNESS.NATIVE.COMPACTION-BASIC
;;;;     does) keep working with the object the tree provides under
;;;;     +TOOL-RESULT-PRUNER-SERVICE-NAME+ because the compatibility methods in
;;;;     INDEX.LISP specialize those accessors on this class.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.

(defpackage #:eikonal.harness.native.compaction-tool-result-pruner
  (:use #:cl #:eikonal.harness.native.service)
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
  (:import-from #:eikonal.harness.compaction.compaction-tool-result-pruner
                #:+tool-result-pruner-service-name+)
  (:import-from #:eikonal.harness.compaction.compaction-basic
                #:+token-meter-service-name+)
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
   #:+tool-result-pruner-inject+
   #:tool-result-pruner
   #:make-tool-result-pruner
   #:tool-result-pruner-configuration
   #:tool-result-pruner-estimate-message
   #:tool-result-pruner-disposers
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
