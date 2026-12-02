;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package with two
;;;; source files: `index.ts' carries the tool definition and the plugin, and
;;;; `result.ts' the parent-facing text and the job outcome.  A Common Lisp
;;;; package has no subpath exports, so everything the module publishes is
;;;; exported from here.
;;;;
;;;; What another seam owns is imported rather than reached through a package
;;;; prefix: the tool registry lends its service name, the definition builder,
;;;; the registration call, and the execution's agent and signal; the prompt
;;;; registry lends its service name, the section registration, and the
;;;; centrally allocated placement; the workflow seam lends the engine's service
;;;; name and the run vocabulary.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE/DEACTIVATE are specializations.

(defpackage #:eikonal.harness.native.tool-workflow
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-default
    #:schema-min
    #:schema-number
    #:schema-object
    #:schema-string
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.native.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register
                #:execution-agent
                #:execution-signal)
  (:import-from #:eikonal.harness.native.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-get-section-order
                #:system-prompt-section)
  (:import-from #:eikonal.harness.native.workflow
                #:+workflow-engine-service-name+)
  (:export
   ;; the module's own names and the service
   #:+tool-workflow-name+
   #:+tool-workflow-inject+
   #:register-tool-workflow
   #:tool-workflow-service
   #:make-tool-workflow-service
   #:tool-workflow-service-context
   #:tool-workflow-service-services
   #:tool-workflow-service-configuration
   #:tool-workflow-service-disposers

   ;; configuration
   #:+config-schema+
   #:resolve-tool-workflow-config

   ;; what the model reads
   #:+workflow-description+
   #:workflow-guidance
   #:workflow-parameters
   #:workflow-tool-definition

   ;; the outcome half
   #:render-workflow-result
   #:stop-reason-error
   #:job-outcome-of
   #:+workflow-stop-reasons+))
