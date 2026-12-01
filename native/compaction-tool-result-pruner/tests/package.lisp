;;;; package.lisp --- test package
;;;;
;;;; FIVEAM is imported name by name rather than `:use'd, the reading
;;;; EIKONAL.HARNESS.GOAL.COMMAND-GOAL's suites take.
;;;;
;;;; The subject is the native package.  The legacy package is named only where a
;;;; case proves the protocol bridge: the native object still answers the legacy
;;;; `pruneSession' entry point, resolved through the same consumer-visible key the
;;;; tree row provides it under.

(defpackage #:eikonal.harness.native.compaction-tool-result-pruner/tests
  (:use #:cl)
  (:import-from #:fiveam
                #:def-suite
                #:in-suite
                #:test
                #:is
                #:run
                #:results-status
                #:explain!)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:fiber-await
                #:fiber-state)
  (:import-from #:eikonal.harness.native.compat
                #:host-service
                #:native-context-plugin)
  (:import-from #:eikonal.harness.core.session
                #:session-create
                #:session-id
                #:session-append
                #:session-events
                #:session-at
                #:session-derive-messages
                #:session-derive-event-message
                #:session-surface
                #:surface-manager-nodes
                #:surface-manager-replace-generation
                #:event-seq
                #:event-type
                #:event-data
                #:make-replace-surface-op
                #:surface-op-start-seq
                #:surface-op-end-seq
                #:make-projection-list)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.native.llm
                #:create-assistant-message
                #:create-tool-result-message)
  (:import-from #:eikonal.harness.native.compaction-image-offload
                #:+image-offload-projection+
                #:make-image-offload-target)
  (:import-from #:eikonal.harness.native.compaction-tool-result-pruner
                #:+prune-marker+
                #:+defaults+
                #:code-point-length
                #:resolve-config
                #:config-threshold-chars
                #:config-head-chars
                #:config-tail-chars
                #:+tool-result-pruner-service-name+
                #:tool-result-pruner
                #:make-tool-result-pruner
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
                #:tool-result-pruner-config-error
                #:tool-result-pruner-error-message)
  (:export #:run-tests))
