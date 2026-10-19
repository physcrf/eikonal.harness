;;;; package.lisp --- test package
;;;;
;;;; SB-POSIX is required here rather than assumed: the environment helpers below
;;;; need it, and the suite is meant to run on its own as well as after the whole
;;;; repository has been loaded.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.identity.anonymous-user-id/tests
  (:use #:cl #:fiveam #:eikonal.harness.identity.anonymous-user-id)
  (:export #:run-tests))
