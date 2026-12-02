;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.subprocess-ssh/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.subprocess-ssh)
  (:import-from #:eikonal.harness.util.test-support #:refusal-of)
  (:export #:run-tests #:subprocess-ssh-suite))
