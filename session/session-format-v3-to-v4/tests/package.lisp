;;;; package.lisp --- test package

(defpackage #:dsh.session.session-format-v3-to-v4/tests
  (:use #:cl #:fiveam #:dsh.session.session-format-v3-to-v4)
  (:import-from #:dsh.util.json
                #:+empty-object+)
  (:import-from #:dsh.session.session-format
                #:session-format-error
                #:make-session-format-event-collector
                #:session-format-event-collector-values
                #:session-format-migration-create-stage
                #:session-format-migration-stage-transform-event
                #:session-format-migration-stage-finish
                #:session-format-current-encoder-encode-header
                #:session-format-current-encoder-encode-event
                #:session-format-codec-decode-header
                #:session-format-codec-create-decoder
                #:session-format-artifact-decoder-decode-row
                #:session-format-artifact-decoder-finish)
  (:export #:run-tests))
