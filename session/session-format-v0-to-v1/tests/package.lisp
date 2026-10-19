;;;; package.lisp --- test package for the released v0/v1 format port

(defpackage #:eikonal.harness.session.session-format-v0-to-v1/tests
  (:use #:cl #:fiveam #:eikonal.harness.session.session-format-v0-to-v1)
  (:import-from #:eikonal.harness.session.session-format
                #:make-session-format-event-collector
                #:session-format-event-collector-values
                #:session-format-artifact-decoder-header
                #:session-format-artifact-decoder-header-inherited-event-count
                #:session-format-artifact-decoder-decode-row
                #:session-format-artifact-decoder-finish
                #:session-format-codec-create-decoder
                #:session-format-error
                #:session-format-event-run-p
                #:session-format-event-run-first-seq
                #:session-format-event-run-event-count
                #:session-format-event-run-expand
                #:make-session-format-event-run
                #:session-format-migration-create-stage
                #:session-format-migration-migrate-header
                #:session-format-migration-stage-transform-event
                #:session-format-migration-stage-transform-run
                #:session-format-migration-stage-header-inherited-event-count
                #:make-session-format-current-encoder
                #:create-session-format-catalog
                #:session-format-catalog-create-restore
                #:session-format-restore-decode-row
                #:session-format-restore-finish
                #:emit-event
                #:emit-run)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:export #:run-tests))
