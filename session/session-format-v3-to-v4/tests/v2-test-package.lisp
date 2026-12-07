;;;; package.lisp --- test package for the released v2-to-v3 format port

(defpackage #:eikonal.harness.session.session-format-v2-to-v3/tests
  (:use #:cl #:fiveam #:eikonal.harness.session.session-format-v2-to-v3)
  (:import-from #:eikonal.harness.session.session-format
                #:make-session-format-event-collector
                #:session-format-event-collector-values
                #:session-format-artifact-decoder-header
                #:session-format-artifact-decoder-header-inherited-event-count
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
                #:session-format-safe-integer
                #:snapshot-session-format-json
                #:emit-event
                #:emit-run
                #:make-session-format-event-run
                #:session-format-event-run-run-type
                #:session-format-migration-create-stage
                #:session-format-migration-migrate-header
                #:session-format-migration-validate-target-header
                #:session-format-migration-stage-transform-event
                #:session-format-migration-stage-transform-run
                #:session-format-migration-stage-finish)
  (:import-from #:eikonal.harness.session.session-format-v1-to-v2
                #:released-v2-session-format-codec
                #:released-v2-session-format-encoder)
  (:import-from #:eikonal.harness.session.session-format-v0-to-v1
                #:assert-released-payload-semantics
                #:assert-released-surface-metadata)
  (:import-from #:eikonal.harness.session.session-format-v2-to-v3
                ;; the module internals the ported specs reach directly
                #:assert-event
                #:assert-v3-event
                #:assert-v3-structural-row
                #:canonicalize-transformed-event
                #:remap-event)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:export #:run-tests))
