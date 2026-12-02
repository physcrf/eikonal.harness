;;;; package.lisp --- package definition
;;;;
;;;; P3 migration of eikonal.harness.extensions.tool-cordis.  The package is renamed to eikonal.harness.native.tool-cordis, so the
;;;; condition classes, the structure, and every exported key this module owns
;;;; are re-homed here rather than in the legacy package.  There is no bridge:
;;;; a consumer loads this system by its native name and reads the native
;;;; package's symbols directly.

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
