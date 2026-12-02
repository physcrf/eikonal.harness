;;;; package.lisp --- package definition
;;;;
;;;; The credentials seam is imported rather than used, so every name this file
;;;; needs from it is visible in one place, including the key a consumer resolves
;;;; the provider by — the native seam package exports it, so the adapter's
;;;; `:provide' alist and a consumer's read meet the same symbol.
;;;;
;;;; The native service protocol is USEd because this module defines one service
;;;; whose ACTIVATE and DEACTIVATE are specializations.  The registration context,
;;;; the launch environment, and the row's configuration arrive as constructor
;;;; arguments, so no body resolves a service through `cordis:context-get'.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed: INDEX.LISP inspects
;;;; the document's permission bits before it reads a byte of the document.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.native.credentials-local
  (:use #:cl #:eikonal.harness.native.service)
  (:import-from #:eikonal.harness.native.config
    #:schema-object
    #:schema-string
    #:schema-validate
    #:validation-error)
  (:import-from #:eikonal.harness.native.credentials
                #:+credentials-service-name+
                #:credential-ref
                #:parse-credential-key
                #:credential-record-kind
                #:api-key-record-key
                #:api-key-record-env
                #:grant-record-payload
                #:credential-resolve
                #:credential-describe
                #:credential-set
                #:credential-unset
                #:credential-read-record
                #:credential-describe-record
                #:credential-list-records
                #:credential-modify-record
                #:credential-delete-record
                #:credential-notify-updated
                #:credential-notify-record-updated)
  (:import-from #:eikonal.harness.util.home-paths
                #:resolve-dsh-home
                #:join-path
                #:normalize-path
                #:blank-p)
  (:import-from #:eikonal.harness.util.json
                #:json-parse
                #:json-stringify
                #:json-null-p
                #:json-object-p
                #:json-object-field
                #:+empty-object+
                #:json-error
                #:json-error-message
                #:json-error-position)
  (:import-from #:eikonal.harness.util.values
                #:is-json-value
                #:deep-equal-json)
  (:import-from #:eikonal.harness.util.atomic-write
                #:ensure-directories
                #:with-file-lock
                #:write-file-atomic)
  (:import-from #:eikonal.harness.util.launch-environment
                #:launch-environment-of
                #:launch-environment-get-from
                #:launch-environment-entry-value
                #:launch-environment-entry-source)
  (:export
   ;; the consumer-visible service key, re-exported for a composition's provide
   ;; mapping and the test fixture
   #:+credentials-service-name+

   ;; the refusals the provider authors itself
   #:credentials-local-error
   #:credentials-local-error-code
   #:extension-unsupported-error
   #:extension-unsupported-error-extension
   #:document-shape-error
   #:document-shape-error-file
   #:document-shape-error-detail
   #:document-mode-error
   #:document-mode-error-file
   #:document-mode-error-mode
   #:empty-value-error
   #:empty-value-error-ref
   #:shadowed-write-error
   #:shadowed-write-error-ref
   #:shadowed-write-error-verb
   #:disposed-error
   #:disposed-error-subject
   #:disposed-error-verb
   #:record-write-error
   #:record-write-error-key
   #:record-write-error-detail
   ;; configuration and location
   #:+credentials-document-name+
   #:+document-version+
   #:+config-schema+
   #:resolve-spec
   #:validate-config
   ;; the document
   #:parse-credentials-document
   #:render-flat-layout-migration
   #:render-ref
   #:render-record
   ;; the provider
   #:credentials-local-service
   #:make-credentials-local-service
   #:credentials-local-service-context
   #:credentials-local-service-environment
   #:credentials-local-service-configuration
   #:credentials-local-service-disposers
   #:credentials-local-filename
   #:credentials-local-text
   #:credentials-local-refs
   #:credentials-local-records
   #:credentials-local-closed))
