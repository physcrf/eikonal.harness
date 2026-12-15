;;;; package.lisp --- package definition for the sequential workflow tool
;;;;
;;;; The tool is a model-facing adapter over the subagent runtime: each step is
;;;; one fresh subagent call, and the previous step's text is fed into the next.
;;;; It lives beside TOOL-WORKFLOW (the plan engine's tool) because both are
;;;; workflow-shaped surfaces over the same delegation family.

(defpackage #:eikonal.harness.native.tool-workflow-sequential
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
                #:schema-default
                #:schema-min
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
  (:import-from #:eikonal.harness.native.subagent
                #:+subagents-service-name+
                #:subagent-runtime-start)
  (:import-from #:eikonal.harness.native.tool-subagent
                #:settle-foreground-run)
  (:export
   #:+config-schema+
   #:+workflow-max-steps+
   #:resolve-config
   #:run-workflow
   #:workflow-tool-definition
   #:register-tool-workflow-sequential
   #:tool-workflow-sequential-service
   #:make-tool-workflow-sequential-service
   #:tool-workflow-sequential-service-context
   #:tool-workflow-sequential-service-tools
   #:tool-workflow-sequential-service-subagents
   #:tool-workflow-sequential-service-configuration))
