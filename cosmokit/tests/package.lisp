;;;; package.lisp --- test package definition

(defpackage #:cosmokit/tests
  (:use #:cl #:fiveam #:cosmokit)
  (:export #:run-tests))
