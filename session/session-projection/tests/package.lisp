;;;; package.lisp --- test package

(defpackage #:eikonal.harness.session.session-projection/tests
  (:use #:cl #:fiveam #:cordis
        #:eikonal.harness.session.session-projection
        #:eikonal.harness.core.session)
  (:export #:run-tests))
