;;;; package.lisp --- test package

(defpackage #:dsh.spill.spill-local/tests
  (:use #:cl #:fiveam #:dsh.spill.spill-local #:dsh.spill.spill)
  (:export #:run-tests))
