;;;; package.lisp --- package definition
;;;;
;;;; The settings seam is imported rather than used, so every name this file
;;;; needs from it is visible in one place — except the service itself, which a
;;;; consumer resolves by the caller's own symbol.
;;;;
;;;; SBCL's POSIX layer is loaded here rather than assumed: INDEX.LISP opens the
;;;; document itself to create it exclusively.

(eval-when (:compile-toplevel :load-toplevel :execute)
  (require :sb-posix))

(defpackage #:dsh.settings.settings-file
  (:use #:cl)
  (:import-from #:dsh.settings.settings
                #:settings
                #:settings-publish
                #:settings-provider-writable-p
                #:settings-provider-document-path
                #:settings-provider-prepare-document
                #:settings-provider-load
                #:settings-provider-persist
                #:+empty-object+
                #:object-entries
                #:object-set)
  (:import-from #:dsh.util.home-paths
                #:resolve-dsh-home
                #:join-path
                #:normalize-path)
  (:import-from #:dsh.util.json
                #:json-parse
                #:json-stringify
                #:json-object-p)
  (:import-from #:dsh.util.atomic-write
                #:ensure-directories
                #:with-file-lock
                #:write-file-atomic)
  (:export
   ;; the refusals the provider authors itself
   #:settings-file-error
   #:settings-file-error-code
   #:extension-unsupported-error
   #:extension-unsupported-error-extension
   #:document-shape-error
   #:document-shape-error-file
   #:+default-document-name+
   #:resolve-spec
   #:file-settings-provider
   #:file-settings-filename
   #:file-settings-text))
