;;;; package.lisp --- test package definition

(defpackage #:dsh.extensions.tool-cordis/tests
  (:use #:cl #:fiveam #:dsh.extensions.tool-cordis)
  (:export #:run-tests #:tool-cordis-suite))
