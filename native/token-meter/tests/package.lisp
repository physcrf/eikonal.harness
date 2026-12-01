;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The pure folds are reached through the native module's exports.  The service
;;;; cases mount a native composition -- the session store, the projection
;;;; registry, and the meter -- through the compat adapter, so they also name the
;;;; adapter, the projection registry's service name, and the native service
;;;; protocol's reader.

(defpackage #:eikonal.harness.native.token-meter/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.token-meter
                #:+block-overhead+
                #:+chars-per-token+
                #:+role-overhead+
                #:+token-meter-service-name+
                #:estimate-content
                #:estimate-message
                #:estimate-structural-block
                #:estimate-system-message
                #:estimate-tools-tokens
                #:make-meter-surface-node
                #:make-token-meter-service
                #:meter-surface-node-heuristic-tokens
                #:meter-surface-node-images
                #:plan-surface-tokens
                #:commit-surface-tokens
                #:price-surface
                #:make-shadow-price-claim
                #:fold-surface-projection
                #:+token-usage-projection-definition+
                #:+context-pressure-projection-definition+
                #:+context-breakdown-projection-definition+
                #:derive-turn-token-usage
                #:token-meter-service
                #:token-meter-service-llm
                #:token-meter-runtime-measure
                #:token-meter-runtime-estimate-message)
  (:import-from #:eikonal.harness.native.service
                #:service-name)
  (:import-from #:eikonal.harness.native.compat
                #:host-service)
  (:import-from #:eikonal.harness.compaction.compaction-basic
                #:token-measurement-nodes
                #:token-measurement-total-tokens)
  (:import-from #:cordis
                #:context-get
                #:context-plugin
                #:fiber-await
                #:fiber-state
                #:make-context)
  (:import-from #:eikonal.harness.core.session
                #:+sessions-service-name+
                #:canonical-header
                #:session-append
                #:session-store
                #:session-store-create)
  (:import-from #:eikonal.harness.native.llm
                #:adapter-image-request-pricing
                #:create-assistant-message
                #:create-system-message
                #:create-user-message
                #:llm-adapter
                #:llm-register-adapter)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:projection-definition-apply
                #:projection-definition-init
                #:projection-definition-wire-view)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:export #:run-tests))
