;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The pure folds are reached through the native module's exports.  The service
;;;; cases mount a native composition -- the session store, the projection
;;;; registry, and the meter -- through the native host, so they also name the
;;;; adapter, the projection registry's service name, and the native service
;;;; protocol's reader.

(defpackage #:eikonal.harness.native.token-meter/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.token-meter
                #:+block-overhead+
                #:+cjk-token-hundredths+
                #:+chars-per-token+
                #:+dense-character-hundredths+
                #:+punctuation-token-hundredths+
                #:+role-overhead+
                #:+script-switch-token-hundredths+
                #:+system-role-overhead+
                #:+token-meter-service-name+
                #:+tool-call-argument-key-tokens+
                #:+tool-call-array-base-tokens+
                #:+tool-call-array-value-base-tokens+
                #:+tool-call-literal-tokens+
                #:+tool-call-nested-key-tokens+
                #:+tool-call-nested-object-base-tokens+
                #:+tool-call-overhead+
                #:+tool-call-scalar-base-tokens+
                #:+tool-schema-density-hundredths+
                #:+tool-schema-overhead+
                #:+word-token-hundredths+
                #:estimate-content
                #:estimate-message
                #:estimate-structural-block
                #:estimate-system-message
                #:estimate-text-tokens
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
  (:import-from #:eikonal.harness.native.host
                #:host-service)
  (:import-from #:eikonal.harness.native.compaction-basic
                #:token-measurement-nodes
                #:token-measurement-total-tokens)
  (:import-from #:host
                #:context-get
                #:fiber-await
                #:fiber-state
                #:make-context)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:canonical-header
                #:decode-event
                #:session-append
                #:session-store
                #:session-store-create)
  (:import-from #:eikonal.harness.native.llm
                #:adapter-image-request-pricing
                #:create-assistant-message
                #:create-system-message
                #:create-tool-result-message
                #:create-user-message
                #:llm-adapter
                #:llm-register-adapter)
  (:import-from #:eikonal.harness.native.llm-deepseek
                #:deepseek-image-tokens)
  (:import-from #:eikonal.harness.native.session-projection
                #:+session-projections-service-name+
                #:projection-definition-apply
                #:projection-definition-init
                #:projection-definition-wire-view)
  (:import-from #:eikonal.harness.util.json
                #:json-stringify)
  (:export #:run-tests))
