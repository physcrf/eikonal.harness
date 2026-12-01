;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.timeout-policy/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.service
        #:eikonal.harness.native.timeout-policy)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:import-from #:eikonal.harness.util.timeout
                #:abort-signal-aborted-p
                #:make-abort-signal)
  (:export #:run-tests))
