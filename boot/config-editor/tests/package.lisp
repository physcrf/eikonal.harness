;;;; package.lisp --- test package definition

(defpackage #:eikonal.harness.boot.config-editor/tests
  (:use #:cl #:fiveam)
  (:import-from #:eikonal.harness.boot.config-editor
                #:make-config-editor
                #:config-editor-edit
                #:config-editor-lock-path
                #:patch-document
                #:read-patch-document
                #:write-patch-document
                #:patch-row-index
                #:set-patch-config
                #:edit-patch-document
                #:clear-patch-config
                #:patch-row-id
                #:patch-row-name
                #:patch-row-config)
  (:export #:run-tests #:config-editor-suite))
