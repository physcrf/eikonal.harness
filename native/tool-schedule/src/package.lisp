;;;; package.lisp --- package definition
;;;;
;;;; One package for the module, because upstream is one npm package whose
;;;; `src/index.ts' carries the tools, their shared refusal surface, and the
;;;; authorization section.
;;;;
;;;; The native service protocol is USEd because SCHEDULE-TOOLS-SERVICE and
;;;; SCHEDULE-COMPOSITION-SERVICE are DEFINE-SERVICE classes whose ACTIVATE and
;;;; DEACTIVATE are specializations.  The wire converter (`wire.lisp') is Lisp
;;;; data rather than a JSON Schema, and `define-tool' compiles it.

(defpackage #:eikonal.harness.native.tool-schedule
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.tools
                #:define-tool
                #:execution-agent
                #:tool-runtime-register)
  (:import-from #:eikonal.harness.native.schedule
                #:+max-title-length+
                #:host-service-create
                #:host-service-list
                #:host-service-view
                #:host-service-edit
                #:schedule-input-error
                #:schedule-input-error-code
                #:schedule-input-error-message)
  (:import-from #:eikonal.harness.native.schedule-runtime
                #:schedule-runtime-service
                #:make-schedule-runtime-service
                #:schedule-runtime-service-runtime
                #:schedule-runtime-service-store
                #:schedule-runtime-service-start)
  (:import-from #:eikonal.harness.native.agent
                #:agent-session)
  (:import-from #:eikonal.harness.native.session
                #:session-id
                #:session-header
                #:session-header-delegation-depth)
  (:import-from #:eikonal.harness.native.system-prompt
                #:system-prompt-section
                #:system-prompt-get-section-order)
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
   #:schedule-host-edit-tool

   ;; the native services and their constructor arguments
   #:schedule-tools-service
   #:make-schedule-tools-service
   #:schedule-tools-service-context
   #:schedule-tools-service-store
   #:schedule-tools-service-tool-runtime
   #:schedule-tools-service-system-prompt
   #:schedule-tools-service-disposers
   #:schedule-composition-service
   #:make-schedule-composition-service
   #:schedule-composition-service-context
   #:schedule-composition-service-store
   #:schedule-composition-service-directory
   #:schedule-composition-service-interval-ms
   #:schedule-composition-service-sessions
   #:schedule-composition-service-tool-runtime
   #:schedule-composition-service-system-prompt
   #:schedule-composition-service-start-on-activate
   #:schedule-composition-service-runtime-service
   #:schedule-composition-service-tools-service
   #:schedule-composition-service-disposers))
