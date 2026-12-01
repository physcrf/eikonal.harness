;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.compat/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.service
        #:eikonal.harness.native.compat)
  (:export #:run-tests))
