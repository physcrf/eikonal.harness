;;;; package.lisp --- test package definition

(defpackage #:dsh.storage.storage-sqlite/tests
  (:use #:cl #:fiveam #:dsh.storage.storage-sqlite)
  (:import-from #:dsh.util.test-support #:refusal-of)
  (:export #:run-tests #:storage-sqlite-suite))
