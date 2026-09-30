;;;; package.lisp --- test package

(defpackage #:dsh.storage.storage-domain/tests
  (:use #:cl #:fiveam
        #:dsh.storage.storage
        #:dsh.storage.storage-domain)
  (:export #:run-tests))