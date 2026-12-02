;;;; package.lisp --- test package

(defpackage #:eikonal.harness.native.session-persistence/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.session-persistence)
  (:import-from #:eikonal.harness.native.session
                #:+session-format-version+)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:export #:run-tests))
