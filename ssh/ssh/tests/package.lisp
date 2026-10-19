;;;; package.lisp --- test package definition

(defpackage #:dsh.ssh.ssh/tests
  (:use #:cl #:fiveam #:dsh.ssh.ssh)
  (:import-from #:dsh.util.test-support #:refusal-of)
  (:export #:run-tests #:ssh-suite))
