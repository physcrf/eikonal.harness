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

(in-package #:eikonal.harness.storage.storage-sqlite)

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
    (error "kv unit name '~a' violates ~a" unit +unit-name-pattern+))
  (unless (unit-name-p table)
    (error "kv table name '~a' in unit '~a' violates ~a" table unit +unit-name-pattern+))
  (format nil "u_~a_~a" unit table))

(defun validate-unit-descriptor (name tables)
  "NAME and TABLES validated, answering the physical table names in order."
  (unless (unit-name-p name)
    (error "kv unit name '~a' violates ~a" name +unit-name-pattern+))
  (dolist (table tables)
    (unless (unit-name-p table)
      (error "kv table name '~a' in unit '~a' violates ~a" table name +unit-name-pattern+)))
  (mapcar (lambda (table) (record-table-name name table)) tables))

(defun journal-mode-sql (mode)
  "MODE as the non-bindable PRAGMA value.

A PRAGMA cannot take a placeholder, so the mode is interpolated; the closed set is what makes that
safe."
  (unless (member mode +journal-modes+ :test #'eq)
    (error "~s is not a supported journal mode (~{~a~^, ~})"
           mode +journal-modes+))
  (string-upcase (symbol-name mode)))

(define-condition schema-version-error (error)
  ((on-disk :initarg :on-disk :reader schema-version-error-on-disk)
   (expected :initarg :expected :reader schema-version-error-expected)
   (path :initarg :path :reader schema-version-error-path))
  (:report (lambda (condition stream)
             (format stream
                     "storage database at ~s has schema version ~a, incompatible with this build (~a)"
                     (schema-version-error-path condition)
                     (schema-version-error-on-disk condition)
                     (schema-version-error-expected condition)))))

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
