;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.open-in-app/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.open-in-app)
  (:export #:run-tests #:open-in-app-suite))
