;;;; package.lisp --- test package definition
;;;;
;;;; The suite drives the module through the same services a deployment composes:
;;;; the prompt registry, the tool registry, and this module's native service.
;;;; The service is mounted through the compat bridge's NATIVE-CONTEXT-PLUGIN, so
;;;; the fixture also names that bridge and the plugin loader's lifecycle calls.
;;;; What the suite reaches for from another package is imported rather than
;;;; `:use'd, the reading every other ported suite takes.

(defpackage #:eikonal.harness.native.mcp-resources/tests
  (:use #:cl #:fiveam #:eikonal.harness.native.mcp-resources)
  (:import-from #:cordis
                #:make-context
                #:context-plugin
                #:context-get
                #:fiber-state
                #:fiber-await
                #:fiber-dispose)
  (:import-from #:eikonal.harness.core.scope
                #:bind-scope-parent
                #:create-scope
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:eikonal.harness.native.system-prompt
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
