;;;; package.lisp --- package definition for the native agent-preset integration
;;;;
;;;; Port of the retired EIKONAL.HARNESS.PRESET.AGENT-PRESET-INTEGRATION and
;;;; EIKONAL.HARNESS.PRESET.AGENT-PRESET systems.  The two were one capability:
;;;; the declarative `agent-preset' row registers a definition with the registry,
;;;; and the registry answers the subagent runtime's composition seam.
;;;;
;;;; Everything both modules published is authored here now:
;;;;
;;;;   The subagent composition seam
;;;;     AGENT-PRESETS-COMPOSED-PRESET, AGENT-PRESETS-COMPOSE-FROM, and
;;;;     AGENT-PRESETS-MOUNT are this package's generics, specialized on the
;;;;     native registry.  No method touches another container.
;;;;
;;;;   The declarative row
;;;;     AGENT-PRESET-INTEGRATION-SERVICE is the native service the
;;;;     `preset-standard' row mounts.  Its configuration schema,
;;;;     VALIDATE-CONFIG, and the row's refusal family are authored here.
;;;;
;;;; The service name and the registry are imported from the native registry:
;;;; both packages must name the same symbol, because a context resolves a service
;;;; by key identity.  The registry instance itself arrives as a constructor
;;;; argument, never through a context lookup.

(defpackage #:eikonal.harness.native.agent-preset-integration
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:defconfig
    #:schema-any
    #:schema-array
    #:schema-min
    #:schema-number
    #:schema-object
    #:schema-required
    #:schema-string
    #:schema-validate)
  (:import-from #:eikonal.harness.native.agent-preset-registry
                #:+agent-presets-service-name+
                #:agent-preset-registry
                #:agent-preset-registry-composed-preset
                #:agent-preset-registry-compose-from
                #:agent-preset-registry-mount
                #:agent-preset-registry-register
                #:agent-preset-registry-unregister)
  (:export
   ;; the native subagent composition seam
   #:agent-presets-composed-preset
   #:agent-presets-compose-from
   #:agent-presets-mount

   ;; the declarative row's service
   #:+agent-preset-integration-service-name+
   #:agent-preset-integration-service
   #:make-agent-preset-integration-service
   #:agent-preset-integration-service-registry
   #:agent-preset-integration-service-context
   #:agent-preset-integration-service-configuration

   ;; the row's configuration
   #:agent-preset-config
   #:make-agent-preset-config
   #:agent-preset-config-id
   #:agent-preset-config-name
   #:agent-preset-config-description
   #:agent-preset-config-order
   #:agent-preset-config-plugins
   #:validate-config

   ;; the row's refusal
   #:agent-preset-configuration-error
   #:agent-preset-configuration-error-code
   #:agent-preset-configuration-error-issues))
