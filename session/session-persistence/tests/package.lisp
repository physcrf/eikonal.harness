;;;; package.lisp --- test package

(defpackage #:eikonal.harness.session.session-persistence/tests
  (:use #:cl #:fiveam #:eikonal.harness.session.session-persistence)
  (:import-from #:eikonal.harness.core.session
                #:+session-format-version+)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:export #:run-tests))
