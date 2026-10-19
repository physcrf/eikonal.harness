;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.storage.storage-sqlite/tests
  (:use #:cl #:fiveam #:eikonal.harness.storage.storage-sqlite)
  (:import-from #:eikonal.harness.util.test-support #:refusal-of)
  (:export #:run-tests #:storage-sqlite-suite))
