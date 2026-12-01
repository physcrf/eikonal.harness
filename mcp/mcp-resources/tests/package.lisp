;;;; package.lisp --- test package definition
;;;;
;;;; The suite drives the module through the same services a deployment composes:
;;;; the prompt registry, the tool registry, and this module's service.  What the
;;;; suite reaches for from another package is imported rather than `:use'd, the
;;;; reading every other ported suite takes.

(defpackage #:eikonal.harness.mcp.mcp-resources/tests
  (:use #:cl #:fiveam #:eikonal.harness.mcp.mcp-resources)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:context-inject
                #:fiber-state
                #:fiber-await
                #:fiber-dispose)
  (:import-from #:eikonal.harness.core.scope
                #:bind-scope-parent
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:eikonal.harness.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt
                #:system-prompt-assemble
                #:render-prompt)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:+unknown-tool-code+
                #:tool-runtime
                #:tool-runtime-register
                #:tool-runtime-get
                #:tool-runtime-schemas
                #:make-native-tool-executor
                #:tool-runtime-set-executor
                #:tool-runtime-execute
                #:define-tool
                #:execution-signal)
  (:import-from #:eikonal.harness.util.timeout
                #:make-abort-signal)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:export #:run-tests))
