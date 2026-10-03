;;;; package.lisp --- test package definition
;;;;
;;;; The suite drives the module through the same services a deployment composes:
;;;; the prompt registry, the tool registry, and this module's service.  What the
;;;; suite reaches for from another package is imported rather than `:use'd, the
;;;; reading every other ported suite takes.

(defpackage #:dsh.mcp.mcp-resources/tests
  (:use #:cl #:fiveam #:dsh.mcp.mcp-resources)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:context-inject
                #:fiber-state
                #:fiber-await
                #:fiber-dispose)
  (:import-from #:dsh.core.scope
                #:bind-scope-parent
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:dsh.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-assemble
                #:render-prompt)
  (:import-from #:dsh.core.tools
                #:+tool-runtime-service-name+
                #:+unknown-tool-code+
                #:tool-runtime
                #:tool-runtime-register
                #:tool-runtime-get
                #:tool-runtime-schemas
                #:tool-runtime-execute
                #:define-tool)
  (:import-from #:dsh.util.timeout
                #:make-abort-signal)
  (:import-from #:dsh.util.values
                #:deep-equal-json)
  (:export #:run-tests))
