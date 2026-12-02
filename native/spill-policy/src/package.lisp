;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with three
;;;; source files: `notice.ts' owns the persisted notice spelling and scan,
;;;; `retention.ts' the pure head/tail budget fold, and `index.ts' the plugin that
;;;; registers the tool waterfall.  A Common Lisp package has no subpath exports,
;;;; so everything the module publishes is exported from here.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the output-retention seam the omission clause, the spill seam the
;;;; store and its artifact accessors, the llm seam the image attachment path
;;;; resolution and the route pricing, the token-meter seam the fixed text
;;;; estimate, the session seam the header readers, and the tool seam the
;;;; execution identity and the service name the row injects.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  HOST is not imported:
;;;; the listener and the warning sink are constructor arguments, and the service
;;;; resolves no service through a context.

(defpackage #:eikonal.harness.native.spill-policy
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-number
    #:schema-object
    #:schema-validate)
  (:import-from #:eikonal.harness.util.output-retention
                #:describe-omitted)
  (:import-from #:eikonal.harness.native.spill
                #:spill-ref-locator
                #:spill-ref-retrieval-hint
                #:spill-store
                #:save-text)
  (:import-from #:eikonal.harness.native.llm
                #:attachment-store-image-host-path
                #:create-user-message
                #:filesystem-process-path-from-host-path
                #:llm
                #:llm-image-request-pricing
                #:resolve-image-attachment-access)
  (:import-from #:eikonal.harness.native.token-meter
                #:estimate-content)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:execution-agent
                #:execution-call-id
                #:execution-name
                #:execution-parent)
  (:import-from #:eikonal.harness.native.session
                #:session-header
                #:session-header-id
                #:session-request-header)
  (:export
   ;; the native service, its constructor arguments, and the row's inject spelling
   #:spill-policy-service
   #:make-spill-policy-service
   #:spill-policy-service-services
   #:spill-policy-service-configuration
   #:spill-policy-service-disposers
   #:+spill-policy-inject+
   #:register-spill-policy
   #:resolve-spill-policy-config

   ;; the configuration
   #:check-config
   #:+config-schema+

   ;; conditions and restarts
   #:spill-retention-failed
   #:spill-retention-failed-cause
   #:spill-retention-failed-tool-name
   #:spill-retention-failed-call-id
   #:retry-retention
   #:use-inline-content

   ;; the notice
   #:format-spill-notice
   #:has-spill-notice

   ;; retention
   #:text-block-p
   #:image-block-p
   #:retainable-block-p
   #:retained-content
   #:retained-content-head
   #:retained-content-tail
   #:retained-content-omitted-bytes
   #:retained-content-omitted-images
   #:retain-content))
