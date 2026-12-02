;;;; package.lisp --- package definition for the native agent-preset registry
;;;;
;;;; Port of the retired EIKONAL.HARNESS.PRESET.AGENT-PRESET-REGISTRY system.  The
;;;; native service protocol is USEd because AGENT-PRESET-REGISTRY is a
;;;; DEFINE-SERVICE class and AGENT-PRESETS-SERVICE is the service the row mounts.
;;;;
;;;; Everything the module published is authored here now:
;;;;
;;;;   The declarations consumers compare
;;;;     +AGENT-PRESETS-SERVICE-NAME+ is the key a consumer resolves the service
;;;;     by, and +AGENT-PRESET-SELECTED-EVENT+ is the durable event name every
;;;;     subscriber shares.  The three remote error codes and the projection key
;;;;     complete the wire vocabulary.
;;;;
;;;;   The refusal family
;;;;     AGENT-PRESET-ERROR and its readers.
;;;;
;;;;   The registry state accessors
;;;;     OWNER, POLICY, DEFINITIONS, BINDINGS, GENERATIONS, and the projection
;;;;     handle are the CLOS accessors on the registry class.
;;;;
;;;;   The revision, definition, mount, and audit structures
;;;;     GENERATION, AGENT-PRESET-DEFINITION, ROW-AUDIT, and PRESET-MOUNT, with
;;;;     their constructors and readers.
;;;;
;;;; CORDIS supplies the hosting event bus and the framework accessors;
;;;; CORDIS-LOADER supplies the entry tree the mount machinery drives.  The
;;;; registry service's neighbours (the session-projection registry and the
;;;; optional agent registry) are constructor arguments.

(defpackage #:eikonal.harness.native.agent-preset-registry
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-min
    #:schema-object
    #:schema-required
    #:schema-string
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.native.agent
                #:agent-registry-turn-boundary-of)
  (:import-from #:eikonal.harness.native.session
                #:agent-preset-selected-event-agent-preset
                #:event-data
                #:event-type
                #:session-append
                #:session-header-agent-preset
                #:session-id)
  (:import-from #:eikonal.harness.native.session-projection
                #:make-projection-definition
                #:projection-handle-dispose
                #:projection-handle-state-of
                #:session-projection-registry-register
                #:session-projection-registry-state-of)
  (:import-from #:eikonal.harness.util.json
                #:json-object-p
                #:+empty-object+)
  (:import-from #:eikonal.harness.core.scope
                #:bind-scope-parent
                #:scope-of
                #:scope-parent-of)
  (:import-from #:cordis
                #:context-effect
                #:context-emit
                #:context-on
                #:fiber-error
                #:fiber-ctx
                #:fiber-inject
                #:service-config
                #:service-ctx)
  (:import-from #:cordis-loader
                #:expr-p
                #:expr-form
                #:entry-tree-entries
                #:entry-tree-ctx
                #:entry-options
                #:entry-id
                #:entry-fiber
                #:entry-parent
                #:entry-owner-entry
                #:entry-group-tree
                #:entry-disabled-of
                #:loader-config)
  (:export
   ;; the client payloads
   #:make-agent-preset-row
   #:agent-preset-row-id
   #:agent-preset-row-default-p
   #:agent-preset-row-name
   #:agent-preset-row-description
   #:agent-preset-row-broken
   #:make-agent-preset-roster
   #:agent-preset-roster-presets
   #:make-agent-preset-document
   #:agent-preset-document-agent-preset
   #:agent-preset-document-content
   #:make-agent-preset
   #:agent-preset-id
   #:agent-preset-name
   #:agent-preset-description
   #:agent-preset-order
   #:agent-preset-broken

   ;; declarations
   #:+agent-presets-service-name+
   #:+agent-preset-selected-event+
   #:+agent-preset-not-found-code+
   #:+agent-preset-invalid-code+
   #:+agent-preset-locked-code+

   ;; the definition validator and the session projection
   ;; display resolution
   #:built-in-preset-p
   #:preset-display-text
   #:make-agent-preset-composition-row
   #:agent-preset-composition-row-enabled
   #:agent-preset-composition-row-entry-id
   #:agent-preset-composition-row-module-name
   #:agent-preset-composition-row-condition
   #:agent-preset-composition-row-fiber-state
   #:make-agent-preset-composition
   #:agent-preset-composition-id
   #:agent-preset-composition-rows
   #:agent-preset-composition-broken
   #:make-agent-preset-policy
   #:agent-preset-policy-default
   #:agent-preset-policy-selected-default
   #:agent-preset-error
   #:agent-preset-error-code
   #:agent-preset-error-message
   #:agent-preset-error-agent-preset
   #:agent-preset-error-available
   #:agent-preset-default-id
   #:agent-preset-rows
   #:agent-preset-roster
   #:agent-preset-resolve
   #:agent-preset-document
   #:make-agent-preset-inspection
   #:make-composition-module
   #:definition-composition
   #:mounted-composition-rows
   #:active-composition-modules

   ;; the native registry, its service subclass, and their protocol
   #:agent-preset-registry
   #:make-agent-preset-registry
   #:agent-presets-service
   #:make-agent-presets-service
   #:agent-presets-service-context
   #:agent-presets-service-configuration
   #:agent-presets-service-projections
   #:agent-presets-service-disposers
   #:+agent-preset-registry-config-schema+
   #:agent-preset-registry-register
   #:agent-preset-registry-unregister
   #:agent-preset-registry-activate
   #:agent-preset-registry-collect
   #:agent-preset-registry-rows
   #:agent-preset-registry-roster
   #:agent-preset-registry-resolve
   #:agent-preset-registry-document
   #:agent-preset-registry-composition-inventory
   #:agent-preset-registry-retain
   #:agent-preset-registry-release
   #:agent-preset-registry-select
   #:agent-preset-registry-preset-for-session
   #:agent-preset-registry-bind
   #:agent-preset-registry-mount
   #:agent-preset-registry-compose-from
   #:agent-preset-registry-composed-preset
   #:agent-preset-registry-generation-for
   #:agent-preset-registry-recompose
   #:agent-preset-definition
   #:agent-preset-definition-config
   #:agent-preset-definition-broken
   #:agent-preset-definition-generation
   #:agent-preset-registry-policy
   #:agent-preset-registry-definition
   #:agent-preset-registry-generations
   #:agent-preset-registry-bindings
   #:agent-preset-definition-list
   #:generation
   #:generation-scope
   #:generation-key
   #:generation-mount
   #:generation-users
   #:generation-retired
   #:selection-locked-p
   #:mount-detail
   #:row-audit
   #:row-audit-failed
   #:row-audit-pending
   #:audit-rows
   #:preset-mount
   #:preset-mount-preset-id
   #:preset-mount-tree
   #:preset-mount-key
   #:mount-preset
   #:entry-list-yaml
   #:entry-list-problem
   #:agent-preset-or-null-p
   #:+agent-preset-projection-key+
   #:agent-preset-projection-definition))
