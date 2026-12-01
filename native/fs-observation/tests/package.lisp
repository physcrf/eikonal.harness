;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.fs-observation/tests
  (:use #:cl #:fiveam
        #:eikonal.harness.native.service
        #:eikonal.harness.native.fs-observation)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error.code)
  (:import-from #:eikonal.harness.native.compat
                #:listener-capability)
  (:export #:run-tests))
