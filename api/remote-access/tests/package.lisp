;;;; package.lisp --- test package definition

(defpackage #:dsh.api.remote-access/tests
  (:use #:cl #:fiveam #:dsh.api.remote-access)
  (:export #:run-tests #:remote-access-suite))
