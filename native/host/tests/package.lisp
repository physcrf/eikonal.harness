;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.host/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.host)
  (:import-from #:eikonal.harness.util.test-support
                #:define-test-runner)
  (:export #:run-tests))
