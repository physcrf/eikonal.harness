;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.llm.llm-deepseek-account/tests
  (:use #:cl #:fiveam #:eikonal.harness.llm.llm-deepseek-account)
  (:import-from #:eikonal.harness.llm.llm
                #:llm-error #:harness.error.code)
  (:export #:run-tests #:account-suite))
