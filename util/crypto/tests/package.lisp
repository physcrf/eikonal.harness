;;;; package.lisp --- test package

(defpackage #:dsh.util.crypto/tests
  (:use #:cl #:fiveam #:dsh.util.crypto)
  (:export #:run-tests))
