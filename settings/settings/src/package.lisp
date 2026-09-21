;;;; package.lisp --- package definition
;;;;
;;;; The abstract service is named after the service it registers, as the port's
;;;; spill backend, loader, and credential seam are, so `settings` is both the
;;;; class and the name a context resolves.  A context matches a service by the
;;;; caller's own symbol, so a consumer has to reach this one by importing it
;;;; rather than by writing a symbol of its own.

(defpackage #:dsh.settings.settings
  (:use #:cl)
  (:import-from #:dsh.util.json
                #:+empty-object+
                #:json-object-p
                #:json-object-field)
  (:import-from #:dsh.util.values
                #:deep-equal-json
                #:snapshot-json-value)
  (:export
   ;; the empty object, re-exported because a caller writing `{}` needs it: a
   ;; patch, a section, and a composition base are all objects, and NIL is null.
   #:+empty-object+
   ;; the object model a provider reads and writes a document with
   #:object-entries
   #:object-set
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
   #:redact-secrets
   #:redacted-value-value
   #:redacted-value-secrets
   #:redacted-secret-path
   #:redacted-secret-set
   ;; the service
   #:settings
   #:settings-register
   #:settings-install-section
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
   #:settings-scope-watch
   #:settings-scope-update
   #:settings-scope-replace))
