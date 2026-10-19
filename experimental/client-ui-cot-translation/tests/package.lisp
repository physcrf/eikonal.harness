;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.experimental.client-ui-cot-translation/tests
  (:use #:cl #:fiveam #:eikonal.harness.experimental.client-ui-cot-translation)
  (:export #:run-tests #:cot-translation-suite))
