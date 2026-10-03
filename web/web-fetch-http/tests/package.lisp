;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the provider, its constructor, the
;;;; constants, and the policy functions are resolved by the names a consumer
;;;; would read.  DSH.WEB.WEB is used too, because the fixtures mount the web
;;;; seam and read its fetch request/result vocabulary.
;;;;
;;;; HARNESS-ERROR-CODE and HARNESS-ERROR-MESSAGE are imported because the ported
;;;; cases assert the code and message a refused call carries, which are the
;;;; harness base's readers rather than names this module re-exports.
;;;; MAKE-ABORT-SIGNAL and ABORT-SIGNAL-ABORT are imported because the
;;;; cancellation cases build and trip an abort signal.

(defpackage #:dsh.web.web-fetch-http/tests
  (:use #:cl #:fiveam #:cordis #:dsh.web.web #:dsh.web.web-fetch-http)
  (:import-from #:dsh.llm.llm
                #:harness-error-code
                #:harness-error-message)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal
                #:abort-signal-abort)
  (:export #:run-tests))