;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.ssh/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.ssh)
  (:import-from #:eikonal.harness.util.test-support #:refusal-of)
  (:export #:run-tests #:ssh-suite))
