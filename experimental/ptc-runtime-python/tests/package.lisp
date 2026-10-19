;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.ptc-runtime-python/tests
  (:use #:cl #:fiveam #:eikonal.harness.experimental.ptc-runtime-python)
  (:export #:run-tests #:ptc-python-suite))
