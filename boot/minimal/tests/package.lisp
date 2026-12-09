;;;; package.lisp --- test package for the minimal profile

(defpackage #:eikonal.harness.boot.minimal/tests
  (:use #:cl #:fiveam #:eikonal.harness.boot.minimal)
  (:import-from #:eikonal.harness.util.test-support
                #:define-test-runner)
  (:export #:run-tests))
