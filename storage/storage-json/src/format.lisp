;;;; format.lisp --- the on-disk JSON unit format
;;;;
;;;; Port of `src/format.ts'.
;;;;
;;;; The file is always the current net state, kept human-readable: pretty-printed
;;;; with a two-space indent and a trailing newline, entry order from insertion.
;;;; That legibility is this backend's reason to exist.  `single'-layout units are
;;;; one document with a unit header; `per-record'-layout units are a directory
;;;; holding one version-stamped document per record plus `global.json' for the
;;;; global slot, so a write rewrites one record instead of the whole unit.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The in-memory state is an alist-backed struct that keeps insertion order
;;;;     The original's `UnitState.tables' is a `Map<string, Map<string, unknown>>'.
;;;;     A Common Lisp hash table has no insertion order, and the document's
;;;;     stability ("stable key order from insertion") is part of what this format
;;;;     promises, so tables and records are association lists keyed by string and
;;;;     appended on insert.  A record replacement keeps its position, as a Map
;;;;     does.
;;;;   Values are this port's JSON model
;;;;     `unknown' is a plist object, a general vector, the symbol `CL:NULL', NIL,
;;;;     T, a keyword, a string, or a number.  The empty object cannot be the empty
;;;;     plist (NIL is JSON false), so `+EMPTY-OBJECT+' is written for it; see
;;;;     `log.md' §3.1 and EIKONAL.HARNESS.UTIL.JSON.
;;;;   Object presence is asked explicitly
;;;;     `globalValue ?? null' treats "field absent" and "field null" the same, so
;;;;     the port asks presence with JSON-OBJECT-FIELD's second value rather than
;;;;     reading NIL, which is also JSON false.
;;;;   The pretty printer is this file's own, over EIKONAL.HARNESS.UTIL.JSON's writer
;;;;     `JSON.stringify(value, null, 2)' has no counterpart in EIKONAL.HARNESS.UTIL.JSON,
;;;;     whose writer is compact.  Leaves are rendered by JSON-STRINGIFY — so the
;;;;     escape set is the repo's, not a second copy — and the containers are
;;;;     indented here.  `+EMPTY-OBJECT+' and an empty array print inline as `{}'
;;;;     and `[]', which is what the original prints.
;;;;   An unaccepted per-record version is a value, not a condition
;;;;     `parseRecord' returns "foreign" rather than signalling; the port answers
;;;;     `(values nil nil)' for a foreign document so a caller can tell an absent
;;;;     record from a record whose value is JSON false, which NIL cannot.
;;;;   An inner table whose value is not an object is rejected as malformed
;;;;     The whole-unit parser checks each declared table's records are an object
;;;;     (`Array.isArray' rejects an array), exactly as the original does.
;;;;   EIKONAL.HARNESS.UTIL.JSON's reader caps one string at jzon's default
;;;;     The reading half of EIKONAL.HARNESS.UTIL.JSON is jzon's, whose parser refuses a
;;;;     single string token longer than its `:max-string-length' default of one
;;;;     mebibyte.  `JSON.parse' in the original has no such cap, so a record
;;;;     holding a string over that size reads as malformed here.  This is a limit
;;;;     of the shared reader, not of this file, and it is recorded rather than
;;;;     worked around by re-implementing the parse.

(in-package #:eikonal.harness.storage.storage-json)

;;; ---------------------------------------------------------------------------
;;; The in-memory state
;;; ---------------------------------------------------------------------------

(defstruct (unit-state (:constructor make-unit-state))
  (version 0 :type integer)
  ;; The global singleton, the symbol NULL until first written.
  (global 'null)
  ;; An alist (table-name-string . records-alist); records-alist is an alist
  ;; (record-key-string . value), appended on insert.
  (tables '() :type list))

(defun descriptor-tables-vector (descriptor)
  "DESCRIPTOR's declared table names as a vector."
  (coerce (or (unit-descriptor-tables descriptor) #()) 'vector))

(defun fresh-state (descriptor)
  "A state for DESCRIPTOR with every declared table empty and no global.

The tables are created in declaration order, which is the order the original's
`Map' seeds them in."
  (make-unit-state :version (unit-descriptor-version descriptor)
                   :global 'null
                   :tables (loop for table across (descriptor-tables-vector descriptor)
                                 collect (cons table nil))))

(defun state-table-cell (state table)
  "The `(table . records)' cell of TABLE in STATE, or NIL when undeclared."
  (assoc table (unit-state-tables state) :test #'string=))

;;; ---------------------------------------------------------------------------
;;; Reading a document's object fields
;;; ---------------------------------------------------------------------------

(defun %object-field (object name)
  "Return two values: NAME's value in OBJECT, and whether OBJECT states one.

NIL for an object that is not one, where JSON-OBJECT-FIELD would loop over a
non-list; NIL is JSON false here, so the presence flag is how absence is told
from a false value."
  (if (json-object-p object)
      (json-object-field object name)
      (values nil nil)))

(defun %json-array-p (value)
  "Whether VALUE is a JSON array of this model: a general vector, never a string."
  (and (vectorp value) (not (stringp value))))

(defun object-records (object)
  "OBJECT's entries as an association list, in document order."
  (if (eq object +empty-object+)
      '()
      (loop for (key value) on object by #'cddr collect (cons key value))))

(defun records->plist (records)
  "RECORDS, an alist, as a plist in the same order."
  (loop for (key . value) in records append (list key value)))

;;; ---------------------------------------------------------------------------
;;; Parse
;;; ---------------------------------------------------------------------------

(defun parse (text descriptor)
  "Parse TEXT into the unit state DESCRIPTOR names.

Signals MALFORMED-MEDIUM-ERROR when the document is not this unit's shape and
VERSION-MISMATCH-ERROR when its header carries another version."
  (let* ((name (unit-descriptor-name descriptor))
         (document (handler-case (json-parse text)
                     (json-error (cause)
                       (error 'malformed-medium-error :name name :cause cause)))))
    (unless (json-object-p document)
      (error 'malformed-medium-error :name name))
    (multiple-value-bind (unit unit-present) (%object-field document "unit")
      (unless (and unit-present (json-object-p unit))
        (error 'malformed-medium-error :name name))
      (multiple-value-bind (stored-name name-present) (%object-field unit "name")
        (unless (and name-present (stringp stored-name) (string= stored-name name))
          (error 'malformed-medium-error :name name)))
      (multiple-value-bind (stored-version version-present) (%object-field unit "version")
        (unless (and version-present (numberp stored-version))
          (error 'malformed-medium-error :name name))
        (unless (= stored-version (unit-descriptor-version descriptor))
          (error 'version-mismatch-error
                 :name name
                 :expected-version (unit-descriptor-version descriptor)
                 :stored-version stored-version))))
    (multiple-value-bind (tables tables-present) (%object-field document "tables")
      (unless (and tables-present (or (json-object-p tables) (%json-array-p tables)))
        (error 'malformed-medium-error :name name))
      (let ((state (fresh-state descriptor)))
        (multiple-value-bind (global-value global-present) (%object-field document "global")
          (setf (unit-state-global state)
                (if global-present global-value 'null)))
        (loop for table across (descriptor-tables-vector descriptor)
              for cell = (state-table-cell state table)
              do (multiple-value-bind (records records-present) (%object-field tables table)
                   (when records-present
                     (unless (json-object-p records)
                       (error 'malformed-medium-error :name name))
                     (setf (cdr cell) (object-records records)))))
        state))))

;;; ---------------------------------------------------------------------------
;;; Serialize
;;; ---------------------------------------------------------------------------

(defun serialize (name state)
  "STATE as a pretty-printed JSON document with a trailing newline.

NAME is stamped into the header.  The document is `{unit, global, tables}' in
that order, each record value written verbatim."
  (let* ((tables (unit-state-tables state))
         (tables-object
           (if tables
               (loop for (table . records) in tables
                     append (list table (if records (records->plist records) +empty-object+)))
               +empty-object+)))
    (concatenate 'string
                 (%pretty (list "unit" (list "name" name "version" (unit-state-version state))
                                "global" (unit-state-global state)
                                "tables" tables-object))
                 (string #\Newline))))

(defun serialize-record (version value)
  "One per-record document: the unit's version stamp plus VALUE."
  (concatenate 'string
               (%pretty (list "version" version "record" value))
               (string #\Newline)))

;;; ---------------------------------------------------------------------------
;;; Parse one per-record document
;;; ---------------------------------------------------------------------------

(defun parse-record (text versions)
  "Return two values: the record VALUE of the per-record document TEXT, and
whether TEXT is a readable record this unit accepts.

A document that is malformed or stamped with a version outside VERSIONS is
FOREIGN: it answers NIL and NIL rather than signalling, so one bad or stale file
never bricks the whole unit.  The second value is what tells an accepted JSON
false from a discarded document."
  (let ((document (handler-case (json-parse text)
                    (json-error () (return-from parse-record (values nil nil))))))
    (unless (json-object-p document)
      (return-from parse-record (values nil nil)))
    (multiple-value-bind (stamped present) (%object-field document "version")
      (unless (and present (numberp stamped) (member stamped versions :test #'=))
        (return-from parse-record (values nil nil))))
    (json-object-field document "record")))

;;; ---------------------------------------------------------------------------
;;; The pretty printer
;;; ---------------------------------------------------------------------------

(defun %pretty (value)
  "VALUE written as pretty-printed JSON, two spaces per level."
  (with-output-to-string (out)
    (%pretty-write value out 0)))

(defun %pretty-indent (out depth)
  "Two spaces per level written to OUT."
  (loop repeat (* 2 depth)
        do (write-char #\Space out)))

(defun %pretty-object (value out depth)
  "VALUE, a non-empty object, written one entry per line."
  (write-char #\{ out)
  (loop with first = t
        for (key item) on value by #'cddr
        do (unless first (write-char #\, out))
           (setf first nil)
           (terpri out)
           (%pretty-indent out (1+ depth))
           (write-string (json-stringify key) out)
           (write-string ": " out)
           (%pretty-write item out (1+ depth)))
  (terpri out)
  (%pretty-indent out depth)
  (write-char #\} out))

(defun %pretty-array (value out depth)
  "VALUE, an array, written one element per line."
  (if (zerop (length value))
      (write-string "[]" out)
      (progn
        (write-char #\[ out)
        (loop for index from 0 below (length value)
              do (when (plusp index) (write-char #\, out))
                 (terpri out)
                 (%pretty-indent out (1+ depth))
                 (%pretty-write (aref value index) out (1+ depth)))
        (terpri out)
        (%pretty-indent out depth)
        (write-char #\] out))))

(defun %pretty-write (value out depth)
  "Write VALUE to OUT at nesting DEPTH.

Containers are indented here; every leaf — including the empty object and the
empty array, which print inline — is rendered by EIKONAL.HARNESS.UTIL.JSON's writer, so the
escape set is that package's."
  (cond ((and (consp value) (json-object-p value))
         (%pretty-object value out depth))
        ((%json-array-p value)
         (%pretty-array value out depth))
        (t
         (write-string (json-stringify value) out))))

;;; ---------------------------------------------------------------------------
;;; The snapshot a unit answers
;;; ---------------------------------------------------------------------------

(defun snapshot (state)
  "STATE as the `(:tables TABLES :global VALUE)' shape UNIT-LOAD-ALL answers.

TABLES is a plist keyed by the table names, each value a plist of record key to
record; an untouched table is the empty plist."
  (list :tables (loop for (table . records) in (unit-state-tables state)
                      append (list table (records->plist records)))
        :global (unit-state-global state)))
