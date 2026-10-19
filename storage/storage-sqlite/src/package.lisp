;;;; package.lisp --- package definition

(defpackage #:dsh.storage.storage-sqlite
  (:use #:cl)
  (:export
   #:+storage-sqlite-schema-version+
   #:+journal-modes+
   #:journal-mode-sql
   #:unit-name-p
   #:validate-unit-descriptor
   #:record-table-name
   #:schema-version-error
   #:opening-pragmas))
