;;;; package.lisp --- test package

;; The readonly case takes the write bit off a file and puts it back, which is a
;; POSIX call rather than a Common Lisp one.
(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:cordis-include/tests
  ;; CORDIS-LOADER is used alongside CORDIS-INCLUDE because a test reaches into the
  ;; tree an include is: its entries, their fibers, and the expression test.
  (:use #:cl #:fiveam #:cordis-include #:cordis-loader)
  (:export #:run-tests #:include-suite))
