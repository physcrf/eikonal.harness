;;;; package.lisp --- the metrics test package

(defpackage #:eikonal.harness.native.metrics/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.metrics)
  (:import-from #:eikonal.harness.util.test-support
                #:define-test-runner)
  (:export #:run-tests))
