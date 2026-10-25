;;;; suite.lisp --- the suite and its entry point

(in-package #:eikonal.harness.util.code-language/tests)

(def-suite code-language-suite
  :description "The shared file-extension table and the read card's persisted hint.")

(in-suite code-language-suite)

(eikonal.harness.util.test-support:define-test-runner
    run-tests code-language-suite "Harness code-language Common Lisp port")
