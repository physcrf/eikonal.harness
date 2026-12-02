;;;; package.lisp --- package definition
;;;;
;;;; One package for the module: it owns the condition classes, the structures,
;;;; and every exported key it defines.  A consumer loads this system by its
;;;; native name and reads this package's symbols directly.

(defpackage #:eikonal.harness.native.tool-cordis
  (:use #:cl)
  (:export
   #:+default-config-limit+
   #:+max-config-limit+
   #:+config-statuses+
   #:parse-config-query
   #:config-status
   #:page-config-listings
   #:unknown-entry-message))
