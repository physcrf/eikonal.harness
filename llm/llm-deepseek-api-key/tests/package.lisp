;;;; package.lisp --- test package definition

(defpackage #:dsh.llm.llm-deepseek-api-key/tests
  (:use #:cl #:fiveam #:dsh.llm.llm-deepseek-api-key)
  (:import-from #:dsh.llm.llm
                #:llm-error
                #:harness-error-code
                #:harness-error-message)
  (:export #:run-tests #:api-key-suite))
