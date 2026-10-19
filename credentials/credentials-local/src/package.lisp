;;;; package.lisp --- package definition
;;;;
;;;; The credentials seam is imported rather than used, so every name this file
;;;; needs from it is visible in one place — except the service itself, which a
;;;; consumer resolves by the caller's own symbol.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed: INDEX.LISP inspects
;;;; the document's permission bits before it reads a byte of the document.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:eikonal.harness.credentials.credentials-local
  (:use #:cl)
  (:import-from #:eikonal.harness.credentials.credentials
                #:credentials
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
   #:resolve-spec
   #:validate-config
   ;; the document
   #:parse-credentials-document
   #:render-flat-layout-migration
   #:render-ref
   #:render-record
   ;; the provider
   #:credentials-local-provider
   #:credentials-local-filename
   #:credentials-local-text
   #:credentials-local-refs
   #:credentials-local-records
   #:credentials-local-closed))
