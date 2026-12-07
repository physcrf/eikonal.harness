;;;; package.lisp --- package definition for the test suite

(defpackage #:eikonal.harness.native.compaction/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.native.compaction
                #:+compaction-service-name+
                #:compaction-engine
                #:compaction-engine-compact-if-needed
                #:compaction-engine-compact-now
                #:compaction-engine-compact-region
                #:compaction-id
                #:compact-checkpoint-source
                #:is-compact-checkpoint-source
                #:tool-pairing-balanced-before
                #:tool-pairing-balanced-after
                #:compaction-result-compaction-id
                #:compaction-result-start-seq
                #:compaction-result-summary-seq
                #:compaction-result-end-seq
                #:compaction-result-summary
                #:compaction-result-shadowed-range
                #:compaction-result-shadowed-seqs
                #:manual-compaction-error
                #:manual-compaction-error-code)
  (:import-from #:eikonal.harness.native.session
                #:session-create
                #:session-append
                #:session-events
                #:session-surface
                #:surface-manager-nodes
                #:event-seq
                #:event-type
                #:event-data
                #:make-replace-surface-op)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:create-assistant-message
                #:create-tool-result-message)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:export #:run-tests))
