;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.tool-executor/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.service
        #:eikonal.harness.native.tool-executor)
  (:export #:run-tests))
