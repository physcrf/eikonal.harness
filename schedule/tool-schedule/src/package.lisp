;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.schedule.tool-schedule
  (:use #:cl)
  (:import-from #:eikonal.harness.native.tools
                #:define-tool)
  (:import-from #:eikonal.harness.schedule.schedule
                #:+max-title-length+
                #:host-service-create
                #:host-service-list
                #:host-service-view
                #:host-service-edit
                #:schedule-input-error)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field)
  (:export
   #:schedule-tool-refusal
   #:schedule-tool-refusal-code
   #:schedule-tool-refusal-message
   #:+management-authorization+
   #:+schedule-section-name+
   #:register-schedule-guidance
   #:wire-schema #:wire-property-name #:wire-properties #:wire-parameters
   #:+output-schema+
   #:make-host-schedule-tools
   #:register-host-schedule-tools
   #:register-schedule-composition
   #:schedule-host-create-tool
   #:schedule-host-list-tool
   #:schedule-host-view-tool
   #:schedule-host-edit-tool)
  (:import-from #:eikonal.harness.native.tools
                #:execution-agent))
