;;;; package.lisp --- test package definition

(defpackage #:dsh.llm.llm-deepseek-account/tests
  (:use #:cl #:fiveam #:dsh.llm.llm-deepseek-account)
  (:import-from #:dsh.llm.llm
                #:llm-error #:harness-error-code)
  (:export #:run-tests #:account-suite))
