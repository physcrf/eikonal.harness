;;;; package.lisp --- test package

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:dsh.storage.storage-json/tests
  (:use #:cl #:fiveam
        #:dsh.storage.storage
        #:dsh.storage.storage-json
        #:dsh.util.json)
  (:export #:run-tests))