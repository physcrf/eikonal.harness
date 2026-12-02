;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose three
;;;; source files are `index.ts' (the service and its two registries), `tools.ts'
;;;; (the three model-facing tools), and `render.ts' (the binary-aware result
;;;; projection).  A Common Lisp package has no subpath exports, so everything the
;;;; module publishes is exported from here.
;;;;
;;;; The scoped-layer tables, the prompt registry, and the tool registry are
;;;; imported rather than `:use'd — a handful of names is not a vocabulary to
;;;; adopt wholesale — the reading EIKONAL.HARNESS.NATIVE.TOOLS and EIKONAL.HARNESS.SESSION.SESSION-PROJECTION
;;;; already take.  `CORDIS' stays qualified: what the service reaches for is the
;;;; framework's registration and effect primitives, never a service lookup.
;;;;
;;;; EIKONAL.HARNESS.NATIVE.SERVICE is used because this module defines one native
;;;; service whose ACTIVATE/DEACTIVATE are specializations, the same reading
;;;; EIKONAL.HARNESS.NATIVE.TOOL-SKILL and EIKONAL.HARNESS.NATIVE.TOOL-JOBS take.

(defpackage #:eikonal.harness.native.mcp-resources
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.core.scope
                #:scope-of
                #:layer-empty-p
                #:make-named-entries
                #:named-entries-insert
                #:named-entries-empty-p
                #:make-scoped-layers
                #:scoped-layers-merge
                #:scoped-layers-effect
                #:create-scope
                #:scope-ctx
                #:scope-raw-dispose)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-section
                #:system-prompt-get-section-order)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:tool-runtime-register
                #:define-tool)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-object-field
                #:json-object-p
                #:json-stringify)
  (:export
   ;; the module's own names
   #:+mcp-resources-service-name+
   #:+mcp-resources-inject+
   #:+mcp-resource-servers-section+
   #:+resource-tool-names+

   ;; the result projection
   #:render-resource-result

   ;; the shared tools
   #:register-resource-tools

   ;; the native service and its registration entry point
   #:mcp-resource-runtime-service #:make-mcp-resource-runtime-service
   #:mcp-resource-runtime-service-context
   #:mcp-resource-runtime-service-services
   #:mcp-resource-runtime-service-configuration
   #:mcp-resource-runtime-service-layers
   #:mcp-resource-runtime-service-disposers
   #:mcp-resource-runtime-register

   ;; the refusals this module authors itself
   #:mcp-resources-error
   #:mcp-resources-error-code
   #:mcp-resource-server-registered-error
   #:mcp-resource-server-unavailable-error)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent))
