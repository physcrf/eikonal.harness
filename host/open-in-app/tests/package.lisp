;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.host.open-in-app/tests
  (:use #:cl #:fiveam #:eikonal.harness.host.open-in-app)
  (:export #:run-tests #:open-in-app-suite))
