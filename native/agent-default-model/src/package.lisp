;;;; package.lisp --- package definition
;;;;
;;;; P3 migration of EIKONAL.HARNESS.CORE.AGENT-DEFAULT-MODEL.  The selection the
;;;; agent reads is still built by EIKONAL.HARNESS.CORE.AGENT's constructor, and the
;;;; settings section is still installed through
;;;; EIKONAL.HARNESS.NATIVE.SETTINGS' own entry points; both are imported rather
;;;; than qualified, because what this file reaches for is a handful of entry
;;;; points rather than the whole of either package.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  The settings service key
;;;; is imported only as the injection dependency symbol; the provider itself is a
;;;; constructor argument, so no body resolves it from a context.  CORDIS stays
;;;; qualified at the one injection site, as the sibling native packages keep it —
;;;; the section lives on an injection fiber because that is what makes the
;;;; composition entry come back when the provider detaches.

(defpackage #:eikonal.harness.native.agent-default-model
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.agent
                #:make-model-selection)
  (:import-from #:eikonal.harness.native.config
                #:defconfig-view
                #:schema-object
                #:schema-required
                #:schema-string
                #:schema-validate
                #:validation-error)
  (:import-from #:eikonal.harness.native.settings
                #:settings
                #:settings-install-section
                #:settings-replace
                #:settings-stopped-p)
  (:export
   ;; the service name
   #:+default-model-service-name+
   ;; the settings namespace and the two schemas
   #:+settings-ns+
   #:+settings-schema+
   #:+config-schema+
   ;; the native service and its constructor arguments
   #:agent-default-model-service
   #:make-agent-default-model-service
   #:agent-default-model-service-context
   #:agent-default-model-service-settings
   #:agent-default-model-service-configuration
   #:agent-default-model-service-entry
   #:agent-default-model-service-injection
   #:agent-default-model-service-source
   #:agent-default-model-service-disposers
   ;; the selection view and its two operations
   #:selection-config
   #:selection-config-p
   #:selection-config-provider
   #:selection-config-model
   #:selection-config-reasoning-effort
   #:make-selection-config
   #:agent-default-model-current-selection
   #:agent-default-model-save-selection))
