;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.deliverables.workspace-changes
  (:use #:cl)
  (:export
   #:parse-numstat
   #:numstat-entry-path
   #:numstat-entry-old-path
   #:numstat-entry-added
   #:numstat-entry-deleted
   #:numstat-entry-binary-p
   #:to-posix-path
   #:path-inside-p
   #:numstat-totals))
