;;;; package.lisp --- test package

(defpackage #:dsh.llm.llm/tests
  (:use #:cl #:fiveam #:dsh.llm.llm)
  (:export #:run-tests))
