;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.browser-use-runtime/tests
  (:use #:cl #:fiveam #:dsh.experimental.browser-use-runtime)
  (:export #:run-tests #:browser-config-suite))
