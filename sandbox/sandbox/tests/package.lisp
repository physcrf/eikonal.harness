;;;; package.lisp --- test package
;;;;
;;;; The source package is used, not imported from: the seam is resolved by the name
;;;; a consumer would read, so the test has to reach that same name.
;;;;
;;;; EIKONAL.HARNESS.LLM.LLM is imported from for the two readers the fail-closed error's
;;;; identity is pinned through, plus the condition type itself — the type the error
;;;; extends, which is the one thing about it this package does not own.

(defpackage #:eikonal.harness.sandbox.sandbox/tests
  (:use #:cl #:fiveam #:eikonal.harness.sandbox.sandbox)
  (:import-from #:eikonal.harness.native.llm
                #:harness.error
                #:harness.error.code
                #:harness.error.message)
  (:export #:run-tests))
