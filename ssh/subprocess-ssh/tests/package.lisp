;;;; package.lisp --- test package definition

(defpackage #:dsh.ssh.subprocess-ssh/tests
  (:use #:cl #:fiveam #:dsh.ssh.subprocess-ssh)
  (:import-from #:dsh.util.test-support #:refusal-of)
  (:export #:run-tests #:subprocess-ssh-suite))
