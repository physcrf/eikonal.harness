;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.ptc-runtime.ptc-runtime-node/tests
  (:use #:cl #:fiveam #:eikonal.harness.ptc-runtime.ptc-runtime-node)
  (:import-from #:eikonal.harness.util.test-support #:refusal-of)
  (:export #:run-tests #:ptc-runtime-node-suite)
  (:import-from #:eikonal.harness.util.test-support #:octets))
