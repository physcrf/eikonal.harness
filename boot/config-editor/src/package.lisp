;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.boot.config-editor
  (:use #:cl)
  (:import-from #:eikonal.harness.boot.app-boot
                #:+profile-patch-filename+
                #:read-data-text)
  (:import-from #:eikonal.harness.util.atomic-write
                #:write-file-atomic)
  (:export
   #:config-editor
   #:make-config-editor
   #:config-editor-lock-path
   #:config-editor-hmr
   #:config-editor-edit
   #:config-editor-document-path
   #:patch-document
   #:read-patch-document
   #:write-patch-document
   #:patch-row-index
   #:set-patch-config
   #:edit-patch-document
   #:clear-patch-config
   #:patch-row-id
   #:patch-row-name
   #:patch-row-config))
