;;;; package.lisp --- package definition for the test suite
;;;;
;;;; The module under test is used, because the cases reach its exported names,
;;;; its acceptance-fold reader, its configuration resolver, and its condition
;;;; classes by the names a consumer would read.  CORDIS, the two mounted
;;;; services, the session readers a fixture builds a log through, the message
;;;; constructors the wire cases seed with, the request-field registry the
;;;; contribution is read from, and FIVEAM are imported, because each mounted
;;;; fixture or each case drives one of them.  The native service constructor is
;;;; reached through the module's own exports; the bridge it is mounted through
;;;; stays package-qualified, as the sibling native suites keep it.

(defpackage #:eikonal.harness.native.session-log-deepseek/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.session-log-deepseek)
  (:import-from #:eikonal.harness.native.config
    #:validation-error)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:fiber-state
                #:fiber-await
                #:fiber-dispose)
  (:import-from #:eikonal.harness.native.service
                #:service-activation-failed
                #:service-activation-failed-cause)
  (:import-from #:eikonal.harness.native.session
                #:+sessions-service-name+
                #:+session-format-version+
                #:session-id
                #:session-store
                #:session-store-create
                #:session-store-get
                #:session-append
                #:session-next-seq
                #:session-at
                #:session-events
                #:session-seq
                #:session-log-offset
                #:session-create
                #:session-header
                #:session-header-version
                #:session-inherited-event-count
                #:make-replace-surface-op
                #:event-seq
                #:event-data
                #:event-time)
  (:import-from #:eikonal.harness.native.llm
                #:create-user-message
                #:create-assistant-message)
  (:import-from #:eikonal.harness.native.deepseek-llm-api-extensions
                #:deepseek-llm-api-extensions
                #:api-extensions-prepare
                #:api-extensions-fields
                #:api-extension-field
                #:api-extensions-accept)
  (:export #:run-tests))
