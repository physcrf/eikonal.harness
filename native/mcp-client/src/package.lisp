;;;; package.lisp --- package definition
;;;;
;;;; One package for the module: it owns the condition classes, the structures,
;;;; and every exported key it defines.  A consumer loads this system by its
;;;; native name and reads this package's symbols directly.

(defpackage #:eikonal.harness.native.mcp-client
  (:use #:cl)
  (:export
   #:public-tool-name
   #:+max-public-name-length+
   #:+public-name-hash-length+
   #:duplicate-tool-list-error
   #:duplicate-tool-list-error-server
   #:duplicate-tool-list-error-name
   #:mcp-tool-plan
   #:+reconnect-defaults+
   #:+default-max-instruction-bytes+
   #:resolve-reconnect-policy
   #:image-diagnostic
   #:project-mcp-content
   #:extract-mcp-text
   #:+default-tool-call-timeout-ms+
   #:+server-name-pattern+
   #:resolve-mcp-config
   #:assert-server-name-free
   #:startup-failure-message
   #:mcp-call-arguments
   #:+mcp-protocol-versions+
   #:+mcp-client-name+
   #:initialize-request
   #:supported-protocol-version-p
   #:server-advertises-tools-p
   #:tools-page-state
   #:make-tools-page-state
   #:accumulate-tools-page
   #:accumulate-tools-pages
   #:mcp-tool-error
   #:mcp-tool-error-tool-name
   #:mcp-tool-error-message
   #:task-required-refusal
   #:mcp-output-schema
   #:mcp-call-result
   #:render-mcp-result))
