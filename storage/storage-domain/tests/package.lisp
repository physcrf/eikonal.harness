;;;; package.lisp --- test package

(defpackage #:eikonal.harness.storage.storage-domain/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.storage.storage
        #:eikonal.harness.storage.storage-domain)
  (:export #:run-tests))
