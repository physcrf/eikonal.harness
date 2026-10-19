;;;; package.lisp --- package definition

(defpackage #:eikonal.harness.extensions.tool-cordis
  (:use #:cl)
  (:export
   #:+default-config-limit+
   #:+max-config-limit+
   #:+config-statuses+
   #:parse-config-query
   #:config-status
   #:page-config-listings
   #:unknown-entry-message))
