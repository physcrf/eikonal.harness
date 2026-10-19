;;;; package.lisp --- test package definition

(defpackage #:dsh.boot.hmr/tests
  (:use #:cl #:fiveam #:dsh.boot.hmr)
  (:export #:run-tests #:hmr-suite))
