;;;; package.lisp --- test package

(defpackage #:eikonal.harness.boot.delivery/tests
  (:use #:cl #:fiveam #:eikonal.harness.boot.delivery)
  (:import-from #:eikonal.harness.util.test-support
                #:define-test-runner)
  (:export #:run-tests))
