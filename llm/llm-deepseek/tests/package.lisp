;;;; package.lisp --- test package

(defpackage #:dsh.llm.llm-deepseek/tests
  (:use #:cl #:fiveam #:dsh.llm.llm-deepseek)
  (:export #:run-tests))
