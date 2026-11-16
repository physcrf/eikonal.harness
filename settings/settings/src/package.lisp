;;;; package.lisp --- package definition
;;;;
;;;; The abstract service is named after the service it registers, as the port's
;;;; spill backend, loader, and credential seam are, so `settings` is both the
;;;; class and the name a context resolves.  A context matches a service by the
;;;; caller's own symbol, so a consumer has to reach this one by importing it
;;;; rather than by writing a symbol of its own.

(defpackage #:eikonal.harness.settings.settings
  (:use #:cl)
  (:import-from #:eikonal.harness.settings.config
                #:defconfig)
  (:import-from #:eikonal.harness.util.json
                #:+empty-object+
                #:json-null-p
                #:json-object-p
                #:json-object-field)
  (:import-from #:eikonal.harness.util.values
                #:deep-equal-json
                #:snapshot-json-value)
  (:export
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
   ;; the service
   #:settings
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
   #:settings-provider-writable-p
   #:settings-provider-document-path
   #:settings-provider-prepare-document
   #:settings-provider-load
   #:settings-provider-persist
   ;; the owner-facing handle
   #:settings-scope
   #:settings-scope-get
   #:settings-scope-resolved
   #:settings-scope-watch
   #:settings-scope-update
   #:settings-scope-replace   #:settings-file
   #:settings-file-filename
   #:settings-file-text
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
   #:defconfig
   #:make-provider-config
   #:resolve-file-document
   #:read-file-document
   #:parse-file-document
   #:legacy-documents-present
   #:import-legacy-document
))
