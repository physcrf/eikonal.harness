;;;; package.lisp --- test package for the session-format-catalog port

(defpackage #:dsh.session.session-format-catalog/tests
  (:use #:cl #:fiveam #:dsh.session.session-format-catalog)
  (:import-from #:dsh.session.session-format
                #:session-format-catalog-current-version
                #:session-format-catalog-read-header
                #:session-format-catalog-create-restore
                #:session-format-catalog-encode-current-header
                #:session-format-catalog-encode-current-event
                #:session-format-restore-decode-row
                #:session-format-restore-finish
                #:session-format-error
                #:session-format-unsupported-migration-error)
  (:import-from #:dsh.core.session
                #:+message-projection-event-types+
                #:message-projection-type
                #:session-create
                #:session-append
                #:session-events
                #:session-header
                #:session-id
                #:session-log-offset)
  (:import-from #:dsh.llm.llm
                #:create-user-message)
  (:import-from #:dsh.util.values
                #:deep-equal-json)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-stringify)
  (:export #:run-tests))