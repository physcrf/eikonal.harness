;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The tests reach the module through its exports and, where a fixture mounts a
;;;; service, through that service's own package: the session store and log, the
;;;; projection registry and its definition accessors, and the compaction seam's
;;;; measurement readers.

(defpackage #:dsh.llm.token-meter/tests
  (:use #:cl #:fiveam)
  (:import-from #:dsh.llm.token-meter
                #:+block-overhead+
                #:+chars-per-token+
                #:+role-overhead+
                #:estimate-content
                #:estimate-message
                #:estimate-structural-block
                #:estimate-system-message
                #:estimate-tools-tokens
                #:make-meter-surface-node
                #:meter-surface-node-heuristic-tokens
                #:meter-surface-node-images
                #:meter-surface-node-seq
                #:plan-surface-tokens
                #:commit-surface-tokens
                #:price-surface
                #:make-shadow-price-claim
                #:fold-surface-projection
                #:+token-usage-projection-definition+
                #:+context-pressure-projection-definition+
                #:+context-breakdown-projection-definition+
                #:derive-turn-token-usage
                #:token-meter-error
                #:token-meter-runtime
                #:token-meter-runtime-measure
                #:token-meter-runtime-estimate-message)
  (:import-from #:dsh.compaction.compaction-basic
                #:+token-meter-service-name+
                #:token-measurement-nodes
                #:token-measurement-total-tokens)
  (:import-from #:cordis
                #:context-get
                #:context-plugin
                #:make-context)
  (:import-from #:dsh.core.session
                #:+sessions-service-name+
                #:event-type
                #:session-append
                #:session-store
                #:session-store-create)
  (:import-from #:dsh.llm.llm
                #:create-assistant-message
                #:create-system-message
                #:create-user-message)
  (:import-from #:dsh.util.json
                #:json-stringify)
  (:import-from #:dsh.session.session-projection
                #:+session-projections-service-name+
                #:projection-definition-apply
                #:projection-definition-init
                #:projection-definition-wire-view
                #:session-projection-registry
                #:session-projection-registry-state-of)
  (:export #:run-tests))
