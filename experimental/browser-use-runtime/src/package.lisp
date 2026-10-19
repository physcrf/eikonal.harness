;;;; package.lisp --- package definition

(defpackage #:dsh.experimental.browser-use-runtime
  (:use #:cl)
  (:export
   #:+browser-mcp-modes+
   #:+browser-endpoint-schemes+
   #:+browser-endpoint-message+
   #:+browser-endpoint-whitespace-message+
   #:validate-browser-endpoint
   #:resolve-browser-mcp-config
   #:browser-tools-available-p))
