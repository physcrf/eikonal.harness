;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.llm.llm-deepseek-api-key/tests
  (:use #:cl #:fiveam #:eikonal.harness.llm.llm-deepseek-api-key)
  (:import-from #:eikonal.harness.native.llm
                #:llm-error
                #:harness.error.code
                #:harness.error.message)
  (:export #:run-tests #:api-key-suite))
