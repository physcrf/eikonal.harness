;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.ptc-runtime-python/tests
  (:use #:cl #:fiveam #:dsh.experimental.ptc-runtime-python)
  (:export #:run-tests #:ptc-python-suite))
