;;;; package.lisp --- test package

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.storage.storage-json/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.storage.storage
        #:eikonal.harness.storage.storage-json
        #:eikonal.harness.util.json)
  (:export #:run-tests))
