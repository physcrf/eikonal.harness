;;;; errors.lisp --- the refusals this backend authors for caller bugs
;;;;
;;;; Port of the bare `throw new Error(...)` sites in `index.ts',
;;;; `single-unit.ts', and `per-record-unit.ts'.
;;;;
;;;; The original throws an untagged platform Error for four caller bugs and a
;;;; tagged StorageError for everything a medium can be wrong about.  The tagged
;;;; ones already have classes in the hub (`malformed-medium', `version-mismatch',
;;;; `closed'), so only the untagged four are authored here.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Each bare Error is a condition class on this module's base
;;;;     `unit '...' is already open', `does not declare table ...', `does not
;;;;     declare a global slot', and `... is not path-safe' each become a class
;;;;     carrying a stable `code', following `eikonal.harness.native.spill' and
;;;;     `eikonal.harness.native.storage-protocol'.  A Common Lisp caller routes on
;;;;     the class, and the code is what a caller that reads the discriminant
;;;;     instead gets.
;;;;   The base inherits the hub's condition
;;;;     The hub documents STORAGE-ERROR as "the base for every refusal the
;;;;     storage hub and its backends author", and its `code' slot is exactly the
;;;;     stable tag a bare Error lacks, so this family descends from it rather
;;;;     than from `error' directly.
;;;;   Fields are slots, and the report is derived
;;;;     The original interpolates a message at the throw site.  The unit name,
;;;;     the table, and the key are slots and the report is computed from them,
;;;;     so a report cannot disagree with its own data.

(in-package #:eikonal.harness.native.storage-json)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition storage-json-error (storage-error)
  ()
  (:default-initargs :code :storage-json)
  (:documentation
   "Base for the caller-bug refusals the JSON backend authors.

A subclass is signalled when a caller misuses the backend in a way no medium
condition describes: a double open, an undeclared table or global slot, or a
per-record key that is unsafe as a path segment.  The base's code,
`:storage-json', is only reached by the base itself; every subclass states its
own."))

;;; ---------------------------------------------------------------------------
;;; The refusals
;;; ---------------------------------------------------------------------------

(define-condition unit-already-open-error (storage-json-error)
  ((name :initarg :name :reader unit-already-open-error-name))
  (:default-initargs :code :unit-already-open)
  (:documentation
   "A unit of NAME is already open on this backend, so the second open is refused.

A unit has exactly one live handle: the original reserves the open slot
synchronously for that reason, and the port keeps the refusal even though its
promises are synchronous.")
  (:report (lambda (condition stream)
             (format stream "unit '~a' is already open; a unit has exactly one live handle"
                     (unit-already-open-error-name condition)))))

(define-condition undeclared-table-error (storage-json-error)
  ((name :initarg :name :reader undeclared-table-error-name)
   (table :initarg :table :reader undeclared-table-error-table))
  (:default-initargs :code :undeclared-table)
  (:documentation
   "TABLE is not one of the tables NAME's descriptor declares.

The descriptor is the unit's shape; writing a table it never declared is a caller
bug, not a medium condition.")
  (:report (lambda (condition stream)
             (format stream "unit '~a' does not declare table '~a'"
                     (undeclared-table-error-name condition)
                     (undeclared-table-error-table condition)))))

(define-condition undeclared-global-slot-error (storage-json-error)
  ((name :initarg :name :reader undeclared-global-slot-error-name))
  (:default-initargs :code :undeclared-global-slot)
  (:documentation
   "NAME's descriptor declared no global singleton, so UNIT-SET-GLOBAL is refused.

Writing a slot no reader would look for is a caller bug; the hub's contract says
a unit that did not declare it refuses.")
  (:report (lambda (condition stream)
             (format stream "unit '~a' does not declare a global slot"
                     (undeclared-global-slot-error-name condition)))))

(define-condition unsafe-record-key-error (storage-json-error)
  ((name :initarg :name :reader unsafe-record-key-error-name)
   (key :initarg :key :reader unsafe-record-key-error-key))
  (:default-initargs :code :unsafe-record-key)
  (:documentation
   "KEY cannot be a path segment of NAME's `per-record' medium.

In the `per-record' layout a record key becomes a file name, so it must match
`[a-zA-Z0-9_-]+'; the original refuses anything else at the write.")
  (:report (lambda (condition stream)
             (format stream "unit '~a': per-record key '~a' is not path-safe (must match [a-zA-Z0-9_-]+)"
                     (unsafe-record-key-error-name condition)
                     (unsafe-record-key-error-key condition)))))
