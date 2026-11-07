;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.preset.agent-preset-registry
  (:use #:cl)
  (:import-from #:eikonal.harness.core.agent
                #:+agents-service-name+
                #:agent-registry-turn-boundary-of)
  (:import-from #:eikonal.harness.core.session
                #:agent-preset-selected-event-agent-preset
                #:event-data
                #:event-type
                #:session-header-agent-preset)
  (:import-from #:eikonal.harness.session.session-projection
                #:make-projection-definition)
  (:import-from #:eikonal.harness.util.json
                #:json-object-p)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:import-from #:eikonal.harness.core.scope
                #:bind-scope-parent
                #:scope-of
                #:scope-parent-of)
  (:import-from #:cordis
                #:context-get
                #:context-effect
                #:fiber-error
                #:fiber-ctx
                #:fiber-inject)
  (:import-from #:cordis-loader
                #:loader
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
   #:agent-preset-composition-row-enabled
   #:agent-preset-composition-row-entry-id
   #:agent-preset-composition-row-module-name
   #:agent-preset-composition-row-condition
   #:agent-preset-composition-row-fiber-state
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
   ;; the registry service
   #:agent-preset-registry
   #:make-agent-preset-registry
   #:agent-presets-service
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
   #:agent-preset-definition-config
   #:agent-preset-definition-broken
   #:agent-preset-definition-generation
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
