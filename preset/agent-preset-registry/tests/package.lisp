;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.preset.agent-preset-registry/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+)
  (:import-from #:eikonal.harness.core.scope
                #:create-scope
                #:scope-of
                #:scope-ctx
                #:scope-dispose)
  (:import-from #:eikonal.harness.core.agent-loop
                #:+turn-boundary-projection-definition+)
  (:import-from #:eikonal.harness.session.session-projection
                #:session-projection-registry
                #:session-projection-registry-state-of
                #:session-projection-registry-register
                #:+session-projections-service-name+)
  (:import-from #:eikonal.harness.core.session
                #:session-create
                #:session-append
                #:session-events
                #:event-type
                #:event-data)
  (:import-from #:cordis-loader
                #:make-loader
                #:register-builtin
                #:entry-tree-root
                #:entry-tree-entries
                #:entry-group-update)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json)
  (:import-from #:eikonal.harness.preset.agent-preset-registry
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
                #:agent-preset-order
                #:agent-preset-broken
                #:built-in-preset-p
                #:preset-display-text
                #:make-agent-preset-composition
                #:make-agent-preset-composition-row
                #:agent-preset-composition-row-enabled
                #:agent-preset-composition-row-entry-id
                #:agent-preset-composition-row-module-name
                #:agent-preset-composition-row-condition
                #:definition-composition
                #:agent-preset-error
                #:agent-preset-error-code
                #:agent-preset-error-available
                #:agent-preset-default-id
                #:agent-preset-rows
                #:agent-preset-roster
                #:agent-preset-resolve
                #:agent-preset-document
                #:agent-preset-roster-presets
                #:agent-preset-row-default-p
                #:entry-list-yaml
                #:agent-preset-registry
                #:agent-preset-registry-policy
                #:make-agent-preset-registry
                #:agent-presets-service
                #:agent-preset-registry-register
                #:agent-preset-registry-unregister
                #:agent-preset-registry-rows
                #:agent-preset-registry-roster
                #:agent-preset-registry-resolve
                #:agent-preset-registry-composition-inventory
                #:agent-preset-registry-retain
                #:agent-preset-registry-mount
                #:agent-preset-registry-bind
                #:agent-preset-registry-compose-from
                #:agent-preset-registry-composed-preset
                #:agent-preset-registry-generation-for
                #:agent-preset-registry-recompose
                #:agent-preset-registry-release
                #:agent-preset-registry-select
                #:agent-preset-registry-definition
                #:agent-preset-definition-config
                #:agent-preset-definition-broken
                #:agent-preset-definition-list
                #:agent-preset-definition-generation
                #:agent-preset-composition-id
                #:agent-preset-composition-rows
                #:agent-preset-composition-broken
                #:generation-scope
                #:agent-preset-registry-bindings
                #:generation-users
                #:generation-mount
                #:preset-mount-preset-id
                #:audit-rows
                #:row-audit-failed
                #:row-audit-pending
                #:mount-detail
                #:mount-preset
                #:preset-mount-preset-id
                #:preset-mount-tree
                #:make-agent-preset-policy
                #:+agent-presets-service-name+
                #:agent-preset-policy-default
                #:agent-preset-policy-selected-default
                #:entry-list-problem
                #:agent-preset-or-null-p
                #:+agent-preset-projection-key+
                #:agent-preset-projection-definition
                #:+agent-preset-selected-event+)
  (:export #:run-tests #:agent-preset-registry-suite))
