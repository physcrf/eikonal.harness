;;;; package.lisp --- test package

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.storage-json/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.storage-protocol
        #:eikonal.harness.native.storage-json
        #:eikonal.harness.util.json)
  (:export #:run-tests))
