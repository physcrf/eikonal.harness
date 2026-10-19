;;;; package.lisp --- test package

(defpackage #:eikonal.harness.core.system-prompt/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.core.system-prompt #:eikonal.harness.core.scope)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:export #:run-tests))
