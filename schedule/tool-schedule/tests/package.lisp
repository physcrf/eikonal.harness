;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.schedule.tool-schedule/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.schedule.tool-schedule
                #:schedule-tool-refusal
                #:schedule-tool-refusal-code
                #:+management-authorization+
                #:+output-schema+
                #:wire-schema #:wire-property-name #:wire-properties #:wire-parameters
                #:make-host-schedule-tools
                #:register-host-schedule-tools
                #:register-schedule-composition
                #:register-schedule-guidance)
  (:import-from #:eikonal.harness.util.json
                #:json-object-field
                #:+empty-object+)
  (:export #:run-tests #:tool-schedule-suite))
