;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.workflow.tool-workflow
  (:use #:cl)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:import-from #:eikonal.harness.core.tools
                #:+tool-runtime-service-name+
                #:define-tool
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.core.system-prompt
                #:+system-prompt-service-name+
                #:system-prompt-get-section-order
                #:system-prompt-section)
  (:export
   #:tool-workflow
   #:apply-tool-workflow
   #:+workflow-description+
   #:workflow-guidance
   #:+config-schema+
   #:resolve-tool-workflow-config
   #:workflow-parameters
   #:workflow-tool-definition
   #:render-workflow-result
   #:stop-reason-error
   #:job-outcome-of
   #:+workflow-stop-reasons+)
  (:import-from #:eikonal.harness.core.tools
                #:execution-agent
                #:execution-signal))
