;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its registries, the
;;;; provider protocol, the whole request/result vocabulary, and the error are
;;;; resolved by the names a consumer would read.
;;;;
;;;; CORDIS is used, as the sibling service suites use it, because the fixtures
;;;; mount plugins and read services through it and none of its exported names
;;;; collide with the module's.  HARNESS-ERROR-CODE is imported because the ported
;;;; cases assert the code a refused call carries, which is the harness base's
;;;; reader rather than a name this module re-exports.

(defpackage #:dsh.web.web/tests
  (:use #:cl #:fiveam #:cordis #:dsh.web.web)
  (:import-from #:dsh.llm.llm
                #:harness-error-code)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))