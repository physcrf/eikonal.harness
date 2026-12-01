;;;; package.lisp --- test package
;;;;
;;;; The native package is used, because the service, its registries, the
;;;; provider protocol, the whole request/result vocabulary, and the error are
;;;; resolved by the names a consumer would read.  The service name is the one
;;;; re-exported legacy symbol, so the fixture's `:provide' mapping and the tests'
;;;; reads meet the same key production consumers do.
;;;;
;;;; CORDIS is used, as the sibling native suites use it, because the fixtures
;;;; mount the adapter plugin and read services through the tree and none of its
;;;; exported names collide with the module's.  HARNESS.ERROR.CODE is imported
;;;; because the ported cases assert the code a refused call carries, which is
;;;; the harness base's reader rather than a name this module re-exports.

(defpackage #:eikonal.harness.native.web/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.native.web)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error.code)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:export #:run-tests))
