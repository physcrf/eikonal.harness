;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.api.remote-access/tests
  (:use #:cl #:fiveam #:eikonal.harness.api.remote-access)
  (:export #:run-tests #:remote-access-suite))
