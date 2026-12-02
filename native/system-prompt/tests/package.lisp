;;;; package.lisp --- test package

(defpackage #:eikonal.harness.native.system-prompt/tests
  (:use #:cl #:fiveam #:cordis #:eikonal.harness.native.system-prompt)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-ctx
                #:scope-dispose
                #:scope-of)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:export #:run-tests))
