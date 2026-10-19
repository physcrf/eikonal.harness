;;;; package.lisp --- test package definition

(defpackage #:dsh.mcp.mcp-client/tests
  (:use #:cl #:fiveam #:dsh.mcp.mcp-client)
  (:export #:run-tests #:mcp-client-suite))
