;;;; package.lisp --- test package
;;;;
;;;; The native registry package is used, because the service, the entry points,
;;;; and the whole refusal family are resolved by the names a consumer would
;;;; read.  The compat bridge and CORDIS are package-qualified at their call
;;;; sites, as the sibling native suites keep them, because each fixture mounts a
;;;; native service into a Cordis tree.

(defpackage #:eikonal.harness.native.deepseek-llm-api-extensions/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.deepseek-llm-api-extensions)
  (:export #:run-tests))
