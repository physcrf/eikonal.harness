;;;; package.lisp --- test package definition

(defpackage #:dsh.ptc-runtime.ptc-runtime-node/tests
  (:use #:cl #:fiveam #:dsh.ptc-runtime.ptc-runtime-node)
  (:import-from #:dsh.util.test-support #:refusal-of)
  (:export #:run-tests #:ptc-runtime-node-suite)
  (:import-from #:dsh.util.test-support #:octets))
