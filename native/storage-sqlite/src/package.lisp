;;;; package.lisp --- package definition
;;;;
;;;; One package for the whole module.  The schema version, the journal-mode set,
;;;; the identifier pattern, the condition family, and the DDL helpers are
;;;; authored here.  The module has no Cordis plugin and no service: it is the
;;;; provider-independent schema half of a backend whose driver this checkout
;;;; does not carry.

(defpackage #:eikonal.harness.native.storage-sqlite
  (:use #:cl)
  (:export
   ;; the database's identity and its DDL rules
   #:+storage-sqlite-schema-version+
   #:+journal-modes+
   #:journal-mode-sql
   #:unit-name-p
   #:validate-unit-descriptor
   #:record-table-name
   #:opening-pragmas

   ;; the native condition family
   #:storage-sqlite-error
   #:storage-sqlite-error-code
   #:invalid-unit-name-error
   #:invalid-unit-name-error-name
   #:invalid-table-name-error
   #:invalid-table-name-error-name
   #:invalid-table-name-error-unit
   #:unsupported-journal-mode-error
   #:unsupported-journal-mode-error-mode
   #:unsupported-journal-mode-error-supported
   #:schema-version-error
   #:schema-version-error-on-disk
   #:schema-version-error-expected
   #:schema-version-error-path))
