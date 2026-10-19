;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.ssh.subprocess-ssh/tests
  (:use #:cl #:fiveam #:eikonal.harness.ssh.subprocess-ssh)
  (:import-from #:eikonal.harness.util.test-support #:refusal-of)
  (:export #:run-tests #:subprocess-ssh-suite))
