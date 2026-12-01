;;;; package.lisp --- test package for the released v1-to-v2 format port

(defpackage #:eikonal.harness.session.session-format-v1-to-v2/tests
  (:use #:cl #:fiveam #:eikonal.harness.session.session-format-v1-to-v2)
  (:import-from #:eikonal.harness.session.session-format
                #:make-session-format-event-collector
                #:session-format-event-collector-values
                #:session-format-artifact-decoder-header
                #:session-format-artifact-decoder-decode-row
                #:session-format-artifact-decoder-finish
                #:session-format-codec-create-decoder
                #:session-format-codec-decode-header
                #:session-format-codec-version
                #:session-format-current-encoder-encode-header
                #:session-format-current-encoder-encode-event
                #:session-format-error
                #:session-format-unsupported-migration-error
                #:session-format-count
                #:snapshot-session-format-json
                #:make-session-format-event-run
                #:emit-event
                #:emit-run
                #:session-format-migration-create-stage
                #:session-format-migration-migrate-header
                #:session-format-migration-stage-transform-event
                #:session-format-migration-stage-transform-run
                #:session-format-migration-stage-finish)
  (:import-from #:eikonal.harness.session.session-format-v0-to-v1
                #:assert-released-surface-metadata
                #:assert-released-payload-semantics)
  (:import-from #:eikonal.harness.native.llm
                #:make-block-assembler
                #:assembler-push
                #:assembler-blocks
                #:assembler-interrupted-blocks
                #:assembler-usage
                #:assembler-replay-state
                #:expand-assistant-stream)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:export #:run-tests))
