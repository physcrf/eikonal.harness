;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.ssh.ssh/tests
  (:use #:cl #:fiveam #:eikonal.harness.ssh.ssh)
  (:import-from #:eikonal.harness.util.test-support #:refusal-of)
  (:export #:run-tests #:ssh-suite))
