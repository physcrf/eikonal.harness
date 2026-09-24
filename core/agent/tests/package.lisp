;;;; package.lisp --- test package

(defpackage #:dsh.core.agent/tests
  (:use #:cl #:fiveam #:dsh.core.agent)
  (:import-from #:dsh.core.session
                #:+session-format-version+
                #:event-data
                #:event-type
                #:session-append
                #:session-create
                #:session-events)
  (:import-from #:dsh.llm.llm
                #:create-user-message)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-assemble)
  (:import-from #:dsh.util.values
                #:deep-equal-json)
  (:import-from #:dsh.util.timeout
                #:abort-signal-abort
                #:make-abort-signal)
  (:export #:run-tests))
