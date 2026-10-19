;;;; package.lisp --- test package definition

(defpackage #:dsh.experimental.client-ui-cot-translation/tests
  (:use #:cl #:fiveam #:dsh.experimental.client-ui-cot-translation)
  (:export #:run-tests #:cot-translation-suite))
