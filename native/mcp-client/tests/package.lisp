;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.native.mcp-client/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.mcp-client)
  (:export #:run-tests #:mcp-client-suite))
