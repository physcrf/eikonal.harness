;;;; package.lisp --- test package

(defpackage #:dsh.storage.storage/tests
  (:use #:cl #:fiveam #:dsh.storage.storage)
  (:export #:run-tests))