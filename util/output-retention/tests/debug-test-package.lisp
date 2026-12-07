;;;; package.lisp --- the debug-policy suite's package

(defpackage #:eikonal.harness.util.debug-policy/tests
  (:use #:cl #:fiveam #:eikonal.harness.util.debug-policy)
  (:import-from #:eikonal.harness.util.test-support
                #:define-test-runner)
  (:export #:run-tests))
