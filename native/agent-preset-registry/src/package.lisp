;;;; package.lisp --- package definition for the native agent-preset registry
;;;;
;;;; Port of EIKONAL.HARNESS.PRESET.AGENT-PRESET-REGISTRY.  The native service
;;;; protocol is USEd because AGENT-PRESET-REGISTRY is a DEFINE-SERVICE class and
;;;; AGENT-PRESETS-SERVICE is the service the row mounts.
;;;;
;;;; The legacy package is named on purpose: it is the bridged anchor for the
;;;; transition.  Four families are imported rather than re-authored, because
;;;; their identity is what makes the bridge work:
;;;;
;;;;   The declarations consumers compare
;;;;     +AGENT-PRESETS-SERVICE-NAME+ is the key a consumer resolves the service
;;;;     by, and +AGENT-PRESET-SELECTED-EVENT+ is the durable event name every
;;;;     subscriber shares.  The three remote error codes and the projection key
;;;;     complete the wire vocabulary.  A second package spelling any of them
;;;;     would be a second object, so they are imported and re-exported.
;;;;
;;;;   The refusal family
;;;;     The legacy service still signals AGENT-PRESET-ERROR and a consumer may
;;;;     catch it under either package.  Two packages spelling the condition
;;;;     would be two classes, and no handler would catch the other one.
;;;;
;;;;   The registry state accessors
;;;;     OWNER, POLICY, DEFINITIONS, BINDINGS, GENERATIONS, and the projection
;;;;     handle are CLOS generics the legacy module defines.  The native slots are
;;;;     named with these exact accessor symbols, which is the return half of the
;;;;     bridge: the legacy plain functions read a native instance's state.
;;;;
;;;;   The revision, definition, mount, and audit structures
;;;;     The legacy module's public readers are ordinary defstruct accessors, not
;;;;     generics, so sharing the *structures* is the only way a value crossing
;;;;     the bridge stays readable under both spellings.  Their constructors and
;;;;     accessors are imported and re-exported; both packages operate on one set
;;;;     of objects.  The bridge goes away with the legacy package.
;;;;
;;;; CORDIS supplies the hosting event bus and the framework accessors the
;;;; legacy protocol reads; CORDIS-LOADER supplies the entry tree the mount
;;;; machinery drives.  No body resolves the registry's own neighbours through
;;;; `cordis:context-get': the session-projection registry and the agent registry
;;;; used by SELECT are constructor arguments.

(defpackage #:eikonal.harness.native.agent-preset-registry
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.core.agent
                #:agent-registry-turn-boundary-of)
  (:import-from #:eikonal.harness.core.session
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
  (:import-from #:eikonal.harness.preset.agent-preset-registry
                ;; the service key and the shared wire vocabulary; re-exported so
                ;; both packages name one object
                #:+agent-presets-service-name+
                #:+agent-preset-selected-event+
                #:+agent-preset-not-found-code+
                #:+agent-preset-invalid-code+
                #:+agent-preset-locked-code+
                #:+agent-preset-projection-key+
                ;; the one refusal class a handler catches under either spelling
                #:agent-preset-error
                #:agent-preset-error-code
                #:agent-preset-error-message
                #:agent-preset-error-agent-preset
                #:agent-preset-error-available
                ;; the registry state the legacy plain functions read; naming the
                ;; native slots through these accessors is the return half
                #:agent-preset-registry-owner
                #:agent-preset-registry-policy
                #:agent-preset-registry-definitions
                #:agent-preset-registry-bindings
                #:agent-preset-registry-generations
                #:agent-preset-registry-projection-handle
                ;; the revision the registry retains
                #:generation
                #:%make-generation
                #:generation-scope
                #:generation-key
                #:generation-mount
                #:generation-users
                #:generation-retired
                ;; one registered declaration and its activated revision
                #:agent-preset-definition
                #:%make-agent-preset-definition
                #:agent-preset-definition-config
                #:agent-preset-definition-context
                #:agent-preset-definition-scope
                #:agent-preset-definition-generation
                #:agent-preset-definition-broken
                ;; one mounted subtree's diagnostics
                #:row-audit
                #:%make-row-audit
                #:row-audit-failed
                #:row-audit-pending
                ;; one live revision
                #:preset-mount
                #:%make-preset-mount
                #:preset-mount-preset-id
                #:preset-mount-tree
                #:preset-mount-key)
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

   ;; declarations, shared with the legacy package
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
