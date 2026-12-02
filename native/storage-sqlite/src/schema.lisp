;;;; schema.lisp --- the storage database's identity and its DDL rules
;;;;
;;;; Port of `packages/storage/storage-sqlite/src/schema.ts' (minus the SQLite driver): the schema
;;;; version a build stamps and refuses to disagree with, the journal modes the backend will run
;;;; under, the unit-name pattern every identifier segment must match, and the physical table name a
;;;; unit table gets.
;;;;
;;;; Differences from the original:
;;;;   No driver calls
;;;;     The original opens a `DatabaseSync' and runs the pragmas.  This port answers the ordered
;;;;     statement list and the name checks, so the sequencing that matters — stamp the version
;;;;     **last**, so a failure leaves the medium unstamped — is stated and testable.
;;;;   The bare refusals are a native condition family
;;;;     The original throws an untagged platform `Error' for a bad unit or table name and for a
;;;;     journal mode outside the closed set.  Each is a class on STORAGE-SQLITE-ERROR here,
;;;;     carrying a stable `code', and each report reproduces the wording the original
;;;;     interpolated.  SCHEMA-VERSION-ERROR was already a class upstream; it moves onto the same
;;;;     root so a caller can catch the whole family in one place.

(in-package #:eikonal.harness.native.storage-sqlite)

(alexandria:define-constant +storage-sqlite-schema-version+ 1
  :test #'equalp
  :documentation "The schema version this build writes and accepts.")

(alexandria:define-constant +journal-modes+ '(:wal :delete :truncate :persist)
  :test #'equalp
  :documentation "The journal modes the backend will run under.

`memory' and `off' are excluded: dropping journal durability silently contradicts the KV backend's
durability clause, and a deployment that wants that must not get it by accident.")

(alexandria:define-constant +unit-name-pattern+ "^(?:[a-z][a-z0-9_]*)$"
  :test #'equalp
  :documentation "The pattern a unit and table name must match.  Both become SQL identifier segments.")

;;; ---------------------------------------------------------------------------
;;; The refusals this module authors
;;; ---------------------------------------------------------------------------

(define-condition storage-sqlite-error (error)
  ((code :initarg :code :reader storage-sqlite-error-code))
  (:documentation
   "Base for every refusal the SQLite schema rules author.

CODE is the stable machine-readable tag — `:invalid-unit-name',
`:invalid-table-name', `:unsupported-journal-mode', `:schema-version' — and is
what a caller that routes on the discriminant reads.  Every subclass reports the
wording the original threw, so a surface that renders this family renders what it
rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (storage-sqlite-error-code condition)))))

(define-condition invalid-unit-name-error (storage-sqlite-error)
  ((name :initarg :name :reader invalid-unit-name-error-name))
  (:default-initargs :code :invalid-unit-name)
  (:documentation
   "NAME cannot be a unit or table segment because it violates +UNIT-NAME-PATTERN+.

A unit name is interpolated into DDL and prepared-statement text, so a name that
is not `^[a-z][a-z0-9_]*$' is refused before any identifier is built.")
  (:report (lambda (condition stream)
             (format stream "kv unit name '~a' violates ~a"
                     (invalid-unit-name-error-name condition)
                     +unit-name-pattern+))))

(define-condition invalid-table-name-error (storage-sqlite-error)
  ((name :initarg :name :reader invalid-table-name-error-name)
   (unit :initarg :unit :reader invalid-table-name-error-unit))
  (:default-initargs :code :invalid-table-name)
  (:documentation
   "NAME cannot be a table segment of UNIT because it violates +UNIT-NAME-PATTERN+.

The report names both segments, because a table is only meaningful inside the
unit that declares it and a caller with several descriptors needs to know which
one refused.")
  (:report (lambda (condition stream)
             (format stream "kv table name '~a' in unit '~a' violates ~a"
                     (invalid-table-name-error-name condition)
                     (invalid-table-name-error-unit condition)
                     +unit-name-pattern+))))

(define-condition unsupported-journal-mode-error (storage-sqlite-error)
  ((mode :initarg :mode :reader unsupported-journal-mode-error-mode)
   (supported :initarg :supported :initform +journal-modes+
              :reader unsupported-journal-mode-error-supported))
  (:default-initargs :code :unsupported-journal-mode)
  (:documentation
   "MODE is outside +JOURNAL-MODES+, so it cannot become a PRAGMA value.

A PRAGMA cannot bind a placeholder, so the mode is interpolated; the closed set
is what makes that safe, which is why the refusal names the whole set.")
  (:report (lambda (condition stream)
             (format stream "~s is not a supported journal mode (~{~a~^, ~})"
                     (unsupported-journal-mode-error-mode condition)
                     (unsupported-journal-mode-error-supported condition)))))

(define-condition schema-version-error (storage-sqlite-error)
  ((on-disk :initarg :on-disk :reader schema-version-error-on-disk)
   (expected :initarg :expected :reader schema-version-error-expected)
   (path :initarg :path :reader schema-version-error-path))
  (:default-initargs :code :schema-version)
  (:documentation
   "The database at PATH is stamped with a schema version this build cannot read.

ON-DISK is the version the medium carries and EXPECTED the one this build
writes; both are in the report so the operator sees the migration direction.")
  (:report (lambda (condition stream)
             (format stream
                     "storage database at ~s has schema version ~a, incompatible with this build (~a)"
                     (schema-version-error-path condition)
                     (schema-version-error-on-disk condition)
                     (schema-version-error-expected condition)))))

;;; ---------------------------------------------------------------------------
;;; Names and journal modes
;;; ---------------------------------------------------------------------------

(defun unit-name-p (name)
  "Whether NAME is a safe unit or table segment.

Only lowercase letters, digits, and underscores, starting with a letter: the name is interpolated
into DDL and prepared-statement text, so the pattern is the only thing standing between a descriptor
and an injection."
  (and (stringp name)
       (plusp (length name))
       ;; The pattern is stated as a regex in +UNIT-NAME-PATTERN+ for documentation; the check
       ;; itself is written out so it cannot drift from the description.
       (and (alpha-char-p (char name 0))
            (lower-case-p (char name 0)))
       (every (lambda (character)
                (or (digit-char-p character)
                    (char= character #\_)
                    (and (alpha-char-p character) (lower-case-p character))))
              name)))

(defun record-table-name (unit table)
  "The physical table name for UNIT's TABLE, after validating both segments.

The prefix keeps a unit's tables out of the reserved names (`units`, `unit_globals'), and the
validation is repeated here so a caller that skips `VALIDATE-UNIT-DESCRIPTOR' still cannot inject."
  (unless (unit-name-p unit)
    (error 'invalid-unit-name-error :name unit))
  (unless (unit-name-p table)
    (error 'invalid-table-name-error :name table :unit unit))
  (format nil "u_~a_~a" unit table))

(defun validate-unit-descriptor (name tables)
  "NAME and TABLES validated, answering the physical table names in order."
  (unless (unit-name-p name)
    (error 'invalid-unit-name-error :name name))
  (dolist (table tables)
    (unless (unit-name-p table)
      (error 'invalid-table-name-error :name table :unit name)))
  (mapcar (lambda (table) (record-table-name name table)) tables))

(defun journal-mode-sql (mode)
  "MODE as the non-bindable PRAGMA value.

A PRAGMA cannot take a placeholder, so the mode is interpolated; the closed set is what makes that
safe."
  (unless (member mode +journal-modes+ :test #'eq)
    (error 'unsupported-journal-mode-error :mode mode))
  (string-upcase (symbol-name mode)))

(defun opening-pragmas (journal-mode path on-disk-version)
  "The ordered statements that open a database, or the version-mismatch condition.

The version stamp comes **last** and only for a fresh database: the stamp asserts the layout is
complete, so a failure part-way must leave the medium unstamped, and a re-open after the obstruction
is cleared retries materialization from scratch."
  (when (and (plusp on-disk-version) (/= on-disk-version +storage-sqlite-schema-version+))
    (error 'schema-version-error :on-disk on-disk-version
                                :expected +storage-sqlite-schema-version+
                                :path path))
  (append (list (format nil "PRAGMA foreign_keys = ON")
                (format nil "PRAGMA journal_mode = ~a" (journal-mode-sql journal-mode)))
          (list "CREATE TABLE IF NOT EXISTS units (name TEXT PRIMARY KEY, version INTEGER NOT NULL) STRICT"
                "CREATE TABLE IF NOT EXISTS unit_globals (unit TEXT PRIMARY KEY REFERENCES units(name), value TEXT NOT NULL) STRICT")
          (when (zerop on-disk-version)
            (list (format nil "PRAGMA user_version = ~a" +storage-sqlite-schema-version+)))))
