;;;; package.lisp --- test package

(defpackage #:dsh.core.scope/tests
  (:use #:cl #:fiveam #:cordis #:dsh.core.scope)
  (:export #:run-tests))
