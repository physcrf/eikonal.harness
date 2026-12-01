;;;; package.lisp --- test package
;;;;
;;;; The source package is used, because the service, its registries, the
;;;; provider protocol, the whole request/result vocabulary, and the error are
;;;; resolved by the names a consumer would read.
;;;;
;;;; CORDIS is used, as the sibling service suites use it, because the fixtures
;;;; mount plugins and read services through it and none of its exported names
;;;; collide with the module's.  HARNESS.ERROR.CODE is imported because the ported
;;;; cases assert the code a refused call carries, which is the harness base's
;;;; reader rather than a name this module re-exports.

(defpackage #:eikonal.harness.web.web/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.web.web)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error.code)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))
