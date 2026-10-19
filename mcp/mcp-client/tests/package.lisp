;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.mcp.mcp-client/tests
  (:use #:cl #:fiveam #:eikonal.harness.mcp.mcp-client)
  (:export #:run-tests #:mcp-client-suite))
