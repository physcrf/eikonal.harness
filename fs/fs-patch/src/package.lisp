;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.fs.fs-patch
  (:use #:cl)
  (:export
   ;; failures
   #:patch-parse-error
   #:patch-parse-error-line-number
   #:patch-parse-error-reason
   ;; parsed syntax
   #:patch-hunk
   #:make-patch-hunk
   #:patch-hunk-line-number
   #:patch-hunk-context
   #:patch-hunk-old-lines
   #:patch-hunk-new-lines
   #:patch-hunk-is-end-of-file-p
   #:patch-operation
   #:make-patch-operation
   #:patch-operation-kind
   #:patch-operation-path
   #:patch-operation-line-number
   #:patch-operation-content
   #:patch-operation-move-to
   #:patch-operation-hunks
   ;; the two entry points
   #:parse-patch
   #:apply-hunks))
