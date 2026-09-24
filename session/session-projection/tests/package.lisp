;;;; package.lisp --- test package

(defpackage #:dsh.session.session-projection/tests
  (:use #:cl #:fiveam #:cordis
        #:dsh.session.session-projection
        #:dsh.core.session)
  (:export #:run-tests))
