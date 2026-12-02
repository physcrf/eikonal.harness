;;;; package.lisp --- package definition
;;;;
;;;; Native port of the harness user-settings seam.  The native service protocol
;;;; is USEd because this module defines services whose ACTIVATE and DEACTIVATE
;;;; are specializations.
;;;;
;;;; The service key is authored here
;;;;   The tree row maps the native service onto the symbol every consumer
;;;;   resolves the seam by, and that symbol is now this package's own SETTINGS:
;;;;   a defconstant below interns it, and the class is SETTINGS-SERVICE.  The
;;;;   retired EIKONAL.HARNESS.SETTINGS.SETTINGS package is not a dependency, so
;;;;   there is one spelling of the key, one provider protocol, and one set of
;;;;   accessors.  No bridge remains.
;;;;
;;;; The provider protocol is native
;;;;   A provider implements the methods on the generic functions defined in this
;;;;   package; every backend subclasses SETTINGS-SERVICE directly rather than a
;;;;   framework service.
;;;;
;;;; The definition-surface macro comes from NATIVE.CONFIG
;;;;   DEFCONFIG-VIEW is imported from EIKONAL.HARNESS.NATIVE.CONFIG, where the
;;;;   retired EIKONAL.HARNESS.SETTINGS.CONFIG system's macro was re-homed.

(defpackage #:eikonal.harness.native.settings
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
                #:defconfig-view
                #:schema-copy
                #:schema-dict-entries
                #:schema-inner
                #:schema-list
                #:schema-meta
                #:schema-object
                #:schema-to-json
                #:schema-type
                #:schema-validate
                #:validation-error)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-null-p
                #:json-object-p
                #:json-object-field)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json
                #:snapshot-json-value)
  (:export
   ;; the service key: the tree's `:provide' mapping and every consumer import
   ;; name this one symbol, which the defconstant below interns here
   #:settings
   #:+settings-service-name+

   ;; the native service and its constructor arguments
   #:settings-service
   #:make-settings-service
   #:settings-service-context
   #:settings-service-disposers
   #:settings-registrations
   #:settings-registration-order
   #:settings-document
   #:settings-stopped-p

   ;; the file-backed provider
   #:settings-file-service
   #:make-settings-file-service
   #:settings-file-filename
   #:settings-file-text
   #:settings-file-provider-config
   #:settings-file-service-configuration

   ;; the empty object, re-exported because a caller writing `{}` needs it: a
   ;; patch, a section, and a composition base are all objects, and the empty
   ;; plist is NIL, which is JSON false rather than the empty object.
   #:+empty-object+
   ;; the object model a provider reads and writes a document with
   #:object-entries
   #:object-set
   ;; the refusals the service authors itself
   #:settings-error
   #:settings-error-code
   #:settings-document-error
   #:settings-document-error-filename
   #:settings-document-error-tail
   #:unimplemented-operation-error
   #:unimplemented-operation-error-provider-class
   #:unimplemented-operation-error-operation
   #:stored-section-shape-error
   #:stored-section-shape-error-namespace
   #:namespace-unregistered-error
   #:namespace-unregistered-error-namespace
   #:service-disposed-error
   #:service-disposed-error-namespace
   #:provider-read-only-error
   #:provider-read-only-error-namespace
   #:write-shape-error
   #:write-shape-error-verb
   #:write-shape-error-namespace
   #:write-data-error
   #:write-data-error-verb
   #:write-data-error-namespace
   #:write-data-error-label
   #:write-data-error-path
   #:mutate-ops-shape-error
   #:mutate-ops-shape-error-namespace
   #:mutate-op-shape-error
   #:mutate-op-shape-error-namespace
   #:mutate-path-shape-error
   #:mutate-path-shape-error-namespace
   #:section-root-shape-error
   #:namespace-duplicate-error
   #:namespace-duplicate-error-namespace
   ;; a refused write
   #:settings-conflict-error
   #:settings-conflict-error-code
   #:settings-conflict-error-namespace
   #:settings-conflict-error-expected
   #:settings-conflict-error-actual
   #:+settings-conflict-code+
   ;; one registered namespace as a configuration surface reads it
   #:settings-descriptor-ns
   #:settings-descriptor-schema
   #:settings-descriptor-value
   #:settings-descriptor-revision
   #:settings-descriptor-base
   #:settings-descriptor-user
   #:settings-descriptor-applies
   #:settings-descriptor-secrets
   ;; one path-addressed edit
   #:settings-path-op-kind
   #:settings-path-op-path
   #:settings-path-op-value
   ;; structural secret redaction
   #:plain-config
   #:plain-schema
   #:volatile-form
   #:project-form
   #:is-volatile-path
   #:settings-volatile-p
   #:settings-volatile-value
   #:redact-secrets
   #:redacted-value-value
   #:redacted-value-secrets
   #:redacted-secret-path
   #:redacted-secret-set
   ;; the provider hooks
   #:settings-provider-writable-p
   #:settings-provider-document-path
   #:settings-provider-prepare-document
   #:settings-provider-load
   #:settings-provider-persist
   ;; the service operations
   #:settings-register
   #:settings-install-section
   #:section-from-json
   #:document-from-json
   #:document-to-json
   #:file-layer-reconcile-action
   #:file-layer-rendered-document
   #:create-exclusive-file
   #:+legacy-section-entries+
   #:legacy-section-entry
   #:legacy-import-plan
   #:legacy-import-kept-p
   #:legacy-imported-path
   #:+legacy-document-names+
   #:legacy-import-outcome
   #:settings-describe
   #:settings-get
   #:settings-update
   #:settings-replace
   #:settings-mutate
   #:settings-publish
   #:detach
   ;; the owner-facing handle
   #:settings-scope
   #:settings-scope-get
   #:settings-scope-resolved
   #:settings-scope-watch
   #:settings-scope-update
   #:settings-scope-replace
   ;; the file layer's configuration and provider factory
   #:+file-provider-config-schema+
   #:provider-config
   #:provider-config-p
   #:provider-config-path
   #:provider-config-dsh-home
   #:settings-file-provider-config
   #:settings-options
   #:settings-options-p
   #:settings-options-base
   #:settings-options-base-present-p
   #:settings-options-applies
   #:settings-options-validate
   #:settings-options-redact-secrets
   #:make-settings-options
   #:settings-hooks
   #:settings-hooks-p
   #:settings-hooks-set-source
   #:settings-hooks-on-change
   #:settings-hooks-validate
   #:make-settings-hooks
   #:resolved-config
   #:resolved-config-p
   #:resolved-config-value
   #:resolved-config-raw
   #:make-resolved-config
   #:resolved-config-field
   #:defconfig-view
   #:make-provider-config
   #:resolve-file-document
   #:read-file-document
   #:parse-file-document
   #:legacy-documents-present
   #:import-legacy-document))

(in-package #:eikonal.harness.native.settings)

(defconstant +settings-service-name+ 'settings
  "The name the user-settings service is provided under, as a context key.

The source registered the abstract service under the literal `'settings'`, and
consumers resolve that one name whatever the implementation is called.  This is
this package's own SETTINGS symbol, so re-homing the key and the class keeps one
spelling; the compat adapter's `:provide' alist maps a provider's native service
name onto this exact object.")
