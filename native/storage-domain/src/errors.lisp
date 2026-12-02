;;;; errors.lisp --- the refusals the domain data form authors
;;;;
;;;; Port of packages/storage/storage-domain/src/error.ts, plus the untagged
;;;; `throw new Error(...)` sites of `spec.ts' and `domain.ts'.
;;;;
;;;; The original declares ONE class carrying five discriminant codes for the
;;;; form's own refusals, and signals a bare platform Error for a misdeclared
;;;; spec and for a caller naming an undeclared member.  A Common Lisp caller
;;;; routes on the condition's type, which the framework compares for it, so
;;;; each code is also a class here on one base that keeps the code readable —
;;;; the reading EIKONAL.HARNESS.NATIVE.STORAGE-PROTOCOL and
;;;; EIKONAL.HARNESS.NATIVE.SESSION-PROJECTION record for theirs.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The family descends from `error', not from the hub's STORAGE-ERROR
;;;;     `DomainError extends Error' is a separate family upstream: backend
;;;;     failures pass through as `StorageError' and the domain layer never
;;;;     rewraps them.  The same split is kept here, so a handler for the hub's
;;;;     family does not catch a domain refusal and the reverse is also true.
;;;;     EIKONAL.HARNESS.STORAGE.STORAGE-JSON, being a backend, descends from the hub's base
;;;;     instead; see that system's `errors.lisp'.
;;;;   The untagged Errors are classes with codes too
;;;;     A misdeclared spec (bad name, version, layout, …) and a caller naming
;;;;     an undeclared table or reading a global no spec declared are faults the
;;;;     original reports with an untagged Error carrying no discriminant.  Each
;;;;     is a class on the base here, with a code, so a caller can route on the
;;;;     same field the tagged refusals carry.
;;;;   Fields are slots, and the report is derived
;;;;     The original interpolates a message at the throw site and keeps the
;;;;     `invalid-record' location in a separate `detail' object.  The offending
;;;;     value, the table, and the key are slots here and the report is computed
;;;;     from them, so a report cannot disagree with its own data.
;;;;   The null sentinel is spelled
;;;;     `defineDomain' refuses a global schema that accepts `null'.  This port's
;;;;     JSON null is the symbol `CL:NULL', and that is what such a schema is
;;;;     asked to accept; the report spells the sentinel in prose rather than
;;;;     quoting the symbol.

(in-package #:eikonal.harness.native.storage-domain)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition domain-error (error)
  ((code :initarg :code :reader domain-error-code)
   (cause :initarg :cause :initform nil :reader domain-error-cause))
  (:documentation
   "Base for every refusal the domain data form authors itself.

CODE is the stable discriminant a caller that routes on the tag reads — the
original's `DomainErrorCode' (`:already-open', `:facet-unsupported',
`:invalid-record', `:missing-key', `:closed') plus a code for each fault the
original reported without one.  CAUSE is the failure caught and handed on, or
NIL.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (domain-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; Opening a domain
;;; ---------------------------------------------------------------------------

(define-condition domain-already-open-error (domain-error)
  ((name :initarg :name :reader domain-already-open-error-name))
  (:default-initargs :code :already-open)
  (:documentation
   "NAME is already open, or an earlier open of it has not finished, so a second
open is refused rather than replacing the first.  NAME is the domain name.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' is already open"
                     (domain-already-open-error-name condition)))))

(define-condition domain-facet-unsupported-error (domain-error)
  ((domain :initarg :domain :reader domain-facet-unsupported-error-domain)
   (backend :initarg :backend :reader domain-facet-unsupported-error-backend))
  (:default-initargs :code :facet-unsupported)
  (:documentation
   "The backend routed for DOMAIN serves no key-value facet, so the domain cannot
be opened over it.  BACKEND is the registry name the route resolved to.")
  (:report (lambda (condition stream)
             (format stream "backend '~a' routed for domain '~a' has no kv facet"
                     (domain-facet-unsupported-error-backend condition)
                     (domain-facet-unsupported-error-domain condition)))))

;;; ---------------------------------------------------------------------------
;;; Reading and writing a domain
;;; ---------------------------------------------------------------------------

(define-condition domain-invalid-record-error (domain-error)
  ((domain :initarg :domain :reader domain-invalid-record-error-domain)
   (table :initarg :table :reader domain-invalid-record-error-table)
   (key :initarg :key :reader domain-invalid-record-error-key))
  (:default-initargs :code :invalid-record)
  (:documentation
   "A stored record (or the stored global) does not satisfy its declared schema.

DOMAIN names the domain, TABLE and KEY locate the offending value, and both are
the empty string for the global singleton — the original's own marker.  The
base's DOMAIN-ERROR-CAUSE holds the validation failure, so a diagnostic can name
which field was wrong.  A backend's `backup-and-skip' policy is decided by the
caller and not by this condition: the failure is reported first and the policy
is applied to it.")
  (:report (lambda (condition stream)
             (let ((table (domain-invalid-record-error-table condition))
                   (key (domain-invalid-record-error-key condition)))
               (format stream "domain '~a': stored ~a does not match its schema"
                       (domain-invalid-record-error-domain condition)
                       (if (string= table "")
                           "global"
                           (format nil "record '~a' in table '~a'" key table)))
               (let ((cause (domain-error-cause condition)))
                 (when cause
                   (format stream ": ~a" cause)))))))

(define-condition domain-missing-key-error (domain-error)
  ((domain :initarg :domain :reader domain-missing-key-error-domain)
   (table :initarg :table :reader domain-missing-key-error-table)
   (key :initarg :key :reader domain-missing-key-error-key))
  (:default-initargs :code :missing-key)
  (:documentation
   "An update named KEY in TABLE of DOMAIN, and no such record is there to
transform.  The read is what a missing key makes impossible, so the refusal is
raised at the update rather than answered as an absent value.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' table '~a' has no record '~a' to update"
                     (domain-missing-key-error-domain condition)
                     (domain-missing-key-error-table condition)
                     (domain-missing-key-error-key condition)))))

(define-condition domain-no-global-error (domain-error)
  ((name :initarg :name :reader domain-no-global-error-name))
  (:default-initargs :code :no-global)
  (:documentation
   "NAME's spec declares no global singleton, so there is no handle to read.
The original's `domain.global' getter throws for this, and the port's
DOMAIN-GLOBAL raises the same refusal rather than answering NIL.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' declares no global"
                     (domain-no-global-error-name condition)))))

(define-condition domain-no-table-error (domain-error)
  ((domain :initarg :domain :reader domain-no-table-error-domain)
   (table :initarg :table :reader domain-no-table-error-table))
  (:default-initargs :code :no-table)
  (:documentation
   "DOMAIN declares no table named TABLE, so a handle cannot be resolved.

An undeclared name is a caller bug rather than a data condition: the spec's table
set is fixed at declaration, and the original throws for the same reason.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' declares no table '~a'"
                     (domain-no-table-error-domain condition)
                     (domain-no-table-error-table condition)))))

(define-condition domain-closed-error (domain-error)
  ((name :initarg :name :reader domain-closed-error-name))
  (:default-initargs :code :closed)
  (:documentation
   "NAME has closed, so a queued write or a read is refused.

A write is refused as soon as closing starts and a read once closing finishes;
this port's closing is synchronous, so the two coincide and one condition covers
both.  NAME is what the caller needs, the handle it used being one of several.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' is closed"
                     (domain-closed-error-name condition)))))

;;; ---------------------------------------------------------------------------
;;; A misdeclared spec
;;; ---------------------------------------------------------------------------

(define-condition domain-spec-error (domain-error)
  ((name :initarg :name :reader domain-spec-error-name)
   (value :initarg :value :initform nil :reader domain-spec-error-value))
  (:default-initargs :code :invalid-spec)
  (:documentation
   "Base for the spec faults DOMAIN-DEFINE refuses at declaration time.

NAME is the domain name the spec states (which for a bad name is the offending
value itself), and VALUE is whatever the offending field holds.  A misdeclared
spec fails loud where it is written, before any medium is touched — the whole
point of validating at declaration rather than at open.")
  (:report (lambda (condition stream)
             (format stream "domain ~s is misdeclared: ~s"
                     (domain-spec-error-name condition)
                     (domain-spec-error-value condition)))))

(define-condition domain-name-error (domain-spec-error)
  ()
  (:default-initargs :code :invalid-name)
  (:documentation
   "A domain name is not of the shape the hub's UNIT-NAME-P accepts.

The name doubles as the backend unit's name, and the hub documents why a unit
name may be used unescaped as a file name and as an SQL identifier segment.")
  (:report (lambda (condition stream)
             (format stream "domain name '~a' must match ^[a-z][a-z0-9_]*$"
                     (domain-spec-error-name condition)))))

(define-condition domain-version-error (domain-spec-error)
  ()
  (:default-initargs :code :invalid-version)
  (:documentation
   "A domain version is not a non-negative integer.  The version is stamped on
the medium and compared for equality, so a float or a negative number is not a
version a backend could check.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' version must be a non-negative integer, got ~s"
                     (domain-spec-error-name condition)
                     (domain-spec-error-value condition)))))

(define-condition domain-compatible-versions-error (domain-spec-error)
  ((version :initarg :version :reader domain-compatible-versions-error-version))
  (:default-initargs :code :invalid-compatible-versions)
  (:documentation
   "A `compatibleVersions' entry is not a non-negative integer below the current
version.  VERSION is the current version the entries must stay below; an entry at
or above it would claim the current format is readable as an older one.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' compatibleVersions entries must be non-negative integers below version ~d, got ~s"
                     (domain-spec-error-name condition)
                     (domain-compatible-versions-error-version condition)
                     (domain-spec-error-value condition)))))

(define-condition domain-layout-error (domain-spec-error)
  ()
  (:default-initargs :code :invalid-layout)
  (:documentation
   "A domain layout is neither `:single' nor `:per-record'.

A spec built from configuration can carry any value — the union of layouts is a
compile-time constraint upstream and has no runtime presence — so the boundary
check is what catches a bad one.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' layout must be :single or :per-record, got ~s"
                     (domain-spec-error-name condition)
                     (domain-spec-error-value condition)))))

(define-condition domain-invalid-records-error (domain-spec-error)
  ()
  (:default-initargs :code :invalid-invalid-records)
  (:documentation
   "A domain's `invalidRecords' policy is not `:backup-and-skip'.  The policy is
a closed vocabulary of one accepted word, so anything else is refused rather
than silently ignored.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' invalidRecords must be :backup-and-skip when present, got ~s"
                     (domain-spec-error-name condition)
                     (domain-spec-error-value condition)))))

(define-condition domain-table-name-error (domain-spec-error)
  ()
  (:default-initargs :code :invalid-table-name)
  (:documentation
   "A declared table name is not of the shape UNIT-NAME-P accepts.  VALUE is the
offending name; a table name is also the unit's table key and, in a `per-record'
layout, becomes a directory segment under the unit.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' table name '~a' must match ^[a-z][a-z0-9_]*$"
                     (domain-spec-error-name condition)
                     (domain-spec-error-value condition)))))

(define-condition domain-nullable-global-error (domain-spec-error)
  ()
  (:default-initargs :code :nullable-global)
  (:documentation
   "A global schema accepts the null sentinel, which would make a stored null
indistinguishable from a medium that was never written.  The medium stores the
global as opaque JSON, so the schema is what has to reject the sentinel; VALUE is
the schema that accepted it.")
  (:report (lambda (condition stream)
             (format stream "domain '~a' global schema must not accept null: null is the medium's never-written sentinel, so a stored null could not round-trip"
                     (domain-spec-error-name condition)))))
