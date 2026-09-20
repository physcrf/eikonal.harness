;;;; package.lisp --- test package

(defpackage #:cordis-include/tests
  ;; CORDIS-LOADER is used alongside CORDIS-INCLUDE because a test reaches into the
  ;; tree an include is: its entries, their fibers, and the expression test.
  (:use #:cl #:fiveam #:cordis-include #:cordis-loader)
  (:export #:run-tests #:include-suite))
