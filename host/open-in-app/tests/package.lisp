;;;; package.lisp --- test package definition

(defpackage #:dsh.host.open-in-app/tests
  (:use #:cl #:fiveam #:dsh.host.open-in-app)
  (:export #:run-tests #:open-in-app-suite))
