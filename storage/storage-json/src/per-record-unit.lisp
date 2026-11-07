;;;; per-record-unit.lisp --- the `per-record'-layout JSON unit
;;;;
;;;; Port of `src/per-record-unit.ts'.
;;;;
;;;; One opened JSON unit in `per-record' layout: the unit is a directory at
;;;; `<root>/<name>/', holding one document per record under `<dir>/<table>/<key>.json'
;;;; plus `global.json' for the global slot.  The directory is the state — this
;;;; unit holds no in-memory state: `loadAll' re-reads the tree and every write is
;;;; one durable file operation.  The domain layer owns the live in-memory tables
;;;; and serializes writes through its write chain, so this unit never mutates
;;;; memory and needs no rollback.
;;;;
;;;; Per-record contract: a record document that is malformed or stamped with a
;;;; version outside the accepted set (the descriptor's current version plus its
;;;; `compatible-versions') reads as an absent record — one bad or stale file never
;;;; bricks the whole unit, and an unaccepted stamp discards the record instead of
;;;; migrating it.  Record keys become path segments, so they must be path-safe;
;;;; an unsafe key rejects at write.
;;;;
;;;; Legacy bootstrap: when the new tree has no document path, a legacy whole-unit
;;;; file `<root>/<name>.json' seeds per-record documents, provided its stored unit
;;;; version is accepted — a legacy file stamped with any other version is left
;;;; alone and reads as the empty unit.  Any new document path suppresses the
;;;; bootstrap for the whole unit.  The legacy file is never changed or deleted.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There are no promises and no in-flight tracking
;;;;     Every write is one synchronous durable file operation, so the original's
;;;;     `inFlight' set and `tracked()' have no counterpart; `close' has nothing to
;;;;     drain.  The original's `loadAll' reads the whole tree in parallel with
;;;;     `Promise.all'; the port reads it sequentially, which changes nothing the
;;;;     contract promises.
;;;;   Directory listings are read with an explicit existence flag
;;;;     `readdir' answers a list and a found flag rather than throwing on a
;;;;     missing directory, so "empty unit" is a value here; any other failure is
;;;;     re-signalled, as `ENOENT' vs otherwise is handled in the original.
;;;;   A record document is read through a helper that catches everything
;;;;     `readRecord' catches every failure and reads it as absent; the port's
;;;;     `%read-record-value' does the same, and `parse-record' makes an
;;;;     unaccepted stamp a value rather than a condition.
;;;;   The backup stamp uses the local time
;;;;     `backupStamp(new Date())' uses local getters; DECODE-UNIVERSAL-TIME with
;;;;     no zone is the same clock.
;;;;   The bootstrap's path-safety gap is preserved, not fixed
;;;;     The original writes a legacy record's key verbatim as a path segment
;;;;     without applying `SAFE_KEY_RE'; an unsafe key in a legacy document could
;;;;     therefore name a path outside the table directory.  This port keeps that
;;;;     behaviour rather than introducing a guard the original does not have; the
;;;;     loader that reads the tree back still admits only safe keys.

(in-package #:eikonal.harness.storage.storage-json)

;;; ---------------------------------------------------------------------------
;;; Keys and names
;;; ---------------------------------------------------------------------------

(defun safe-key-p (key)
  "Whether KEY is safe as a path segment: `^[a-zA-Z0-9_-]+$'."
  (and (stringp key)
       (plusp (length key))
       (loop for character across key
             always (or (char<= #\a character #\z)
                        (char<= #\A character #\Z)
                        (char<= #\0 character #\9)
                        (char= character #\-)
                        (char= character #\_)))))

(defun json-file-name-p (name)
  "Whether NAME ends in `.json'."
  (let ((length (length name)))
    (and (>= length 5)
         (string= name ".json" :start1 (- length 5) :end1 length))))

(defun assert-safe-key (unit-name key)
  "Signal UNSAFE-RECORD-KEY-ERROR unless KEY is path-safe."
  (unless (safe-key-p key)
    (error 'unsafe-record-key-error :name unit-name :key key)))

;;; ---------------------------------------------------------------------------
;;; Reading the tree
;;; ---------------------------------------------------------------------------

(defun %read-record-value (path versions)
  "Return two values: the record PATH holds, and whether it is readable.

A document that cannot be read at all reads as absent, which is what the
original's `readRecord' does."
  (handler-case
      (multiple-value-bind (text present) (%read-text path)
        (if present (parse-record text versions) (values nil nil)))
    (error () (values nil nil))))

(defun load-table-records (cell versions directory)
  "Read DECLARED table CELL's record documents into its records alist.

Return whether DIRECTORY holds any `.json' path at all, independently of key
safety, readability, or stored version."
  (multiple-value-bind (names present) (%list-directory directory)
    (declare (ignore present))
    (let ((has-documents nil)
          (loaded '()))
      (dolist (name names)
        (when (json-file-name-p name)
          (setf has-documents t)
          (let ((key (subseq name 0 (- (length name) 5))))
            (when (safe-key-p key)
              (multiple-value-bind (value value-present)
                  (%read-record-value (%join-path directory name) versions)
                (when value-present
                  (push (cons key value) loaded)))))))
      (when loaded
        (setf (cdr cell) (nconc (cdr cell) (nreverse loaded))))
      has-documents)))

(defun accepted-stamps (descriptor)
  "The version stamps this unit reads as its own: current plus compatible."
  (let ((compatible (unit-descriptor-compatible-versions descriptor)))
    (cons (unit-descriptor-version descriptor)
          (and compatible (coerce compatible 'list)))))

(defun bootstrap-legacy-unit (descriptor directory state)
  "Seed STATE from a legacy whole-unit file beside DIRECTORY, if one applies.

The legacy file is `<root>/<name>.json'.  Every declared-table record is copied
into a current-version document, while the legacy file is retained unchanged.  A
missing, foreign, malformed, or non-unit legacy file is left alone, and so is one
whose stored version is outside the accepted set."
  (let ((legacy (%join-path (%parent-directory directory)
                            (concatenate 'string (unit-descriptor-name descriptor) ".json"))))
    (multiple-value-bind (text present) (%read-text legacy)
      (unless present
        (return-from bootstrap-legacy-unit nil))
      (let ((document (handler-case (json-parse text)
                        (json-error () (return-from bootstrap-legacy-unit nil)))))
        (unless (json-object-p document)
          (return-from bootstrap-legacy-unit nil))
        (multiple-value-bind (unit unit-present) (%object-field document "unit")
          (unless (and unit-present (json-object-p unit))
            (return-from bootstrap-legacy-unit nil))
          (multiple-value-bind (stored-name name-present) (%object-field unit "name")
            (unless (and name-present (stringp stored-name)
                         (string= stored-name (unit-descriptor-name descriptor)))
              (return-from bootstrap-legacy-unit nil)))
          (multiple-value-bind (stamped stamped-present) (%object-field unit "version")
            (unless (and stamped-present (numberp stamped)
                         (member stamped (accepted-stamps descriptor) :test #'=))
              (return-from bootstrap-legacy-unit nil))))
        (multiple-value-bind (tables tables-present) (%object-field document "tables")
          (unless (and tables-present (json-object-p tables))
            (return-from bootstrap-legacy-unit nil))
          (loop for (table records) on tables by #'cddr
                for cell = (state-table-cell state table)
                when (and cell (json-object-p records))
                  do (let ((table-directory (%join-path directory table)))
                       (ensure-directory-tree table-directory #o700)
                       (loop for (key value) on records by #'cddr
                             do (write-atomic
                                 (%join-path table-directory (concatenate 'string key ".json"))
                                 (serialize-record (unit-descriptor-version descriptor) value))
                                (setf (cdr cell) (nconc (cdr cell) (list (cons key value)))))))))))
  nil)

(defun load-per-record-state (descriptor directory)
  "Reconstruct the authoritative state from DESCRIPTOR's DIRECTORY tree.

A missing directory is the empty unit, and the legacy bootstrap still runs.
A foreign document reads as an absent record."
  (let* ((versions (accepted-stamps descriptor))
         (state (fresh-state descriptor)))
    (multiple-value-bind (names present) (%list-directory directory)
      (let ((has-new-documents nil))
        (when present
          (dolist (name names)
            (cond
              ((and (string= name "global.json")
                    (unit-descriptor-has-global descriptor))
               (setf has-new-documents t)
               (multiple-value-bind (value value-present)
                   (%read-record-value (%join-path directory name) versions)
                 (when value-present
                   (setf (unit-state-global state) value))))
              ((and (directory-p (%join-path directory name))
                    (state-table-cell state name))
               (when (load-table-records (state-table-cell state name)
                                         versions (%join-path directory name))
                 (setf has-new-documents t))))))
        (unless has-new-documents
          (bootstrap-legacy-unit descriptor directory state))))
    state))

;;; ---------------------------------------------------------------------------
;;; The unit
;;; ---------------------------------------------------------------------------

(defclass per-record-json-unit (kv-unit)
  ((descriptor :initarg :descriptor :reader per-record-json-unit-descriptor)
   (directory :initarg :directory :reader per-record-json-unit-directory)
   (on-close :initarg :on-close :reader per-record-json-unit-on-close)
   (closed :initform nil :accessor per-record-json-unit-closed-p))
  (:documentation
   "One open `per-record'-layout unit.  Stateless by design: the directory is the
medium, the domain layer owns the live memory, and each method is a single durable
file operation.  ON-CLOSE releases the backend's open slot."))

(defun open-per-record-unit (descriptor root on-close)
  "Open DESCRIPTOR's `per-record'-layout unit under ROOT.

Opening touches nothing on the medium: the unit directory is `<root>/<name>/' and
its state is read lazily on the first `UNIT-LOAD-ALL'."
  (make-instance 'per-record-json-unit
                 :descriptor descriptor
                 :directory (%join-path root (unit-descriptor-name descriptor))
                 :on-close on-close))

(defun per-record-unit-assert-open (unit)
  "Signal CLOSED-ERROR when UNIT has been closed."
  (when (per-record-json-unit-closed-p unit)
    (error 'closed-error)))

(defun %table-directory (unit table)
  "TABLE's directory under UNIT, or a caller-bug refusal when undeclared."
  (unless (find table (descriptor-tables-vector (per-record-json-unit-descriptor unit))
                :test #'string=)
    (error 'undeclared-table-error
           :name (unit-descriptor-name (per-record-json-unit-descriptor unit))
           :table table))
  (%join-path (per-record-json-unit-directory unit) table))

(defun %write-record-document (unit path value)
  "Durably replace one record document, creating its parent directory."
  (ensure-directory-tree (%parent-directory path) #o700)
  (write-atomic path (serialize-record (unit-descriptor-version (per-record-json-unit-descriptor unit))
                                       value)))

(defmethod unit-load-all ((unit per-record-json-unit))
  (per-record-unit-assert-open unit)
  (snapshot (load-per-record-state (per-record-json-unit-descriptor unit)
                                   (per-record-json-unit-directory unit))))

(defmethod unit-put-record ((unit per-record-json-unit) table key value)
  (per-record-unit-assert-open unit)
  (assert-safe-key (unit-descriptor-name (per-record-json-unit-descriptor unit)) key)
  (%write-record-document unit
                          (%join-path (%table-directory unit table)
                                      (concatenate 'string key ".json"))
                          value)
  (values))

(defmethod unit-delete-record ((unit per-record-json-unit) table key)
  (per-record-unit-assert-open unit)
  (assert-safe-key (unit-descriptor-name (per-record-json-unit-descriptor unit)) key)
  (%delete-file (%join-path (%table-directory unit table)
                            (concatenate 'string key ".json")))
  (values))

(defmethod unit-backup-record ((unit per-record-json-unit) table key)
  "Move one record's document aside as `<key>.json.bak.<YYYYMMDDHHmm>'.

The moved file no longer ends in `.json', so every later read ignores it and the
bytes stay on disk for inspection."
  (per-record-unit-assert-open unit)
  (assert-safe-key (unit-descriptor-name (per-record-json-unit-descriptor unit)) key)
  (let* ((path (%join-path (%table-directory unit table) (concatenate 'string key ".json")))
         (moved (concatenate 'string path ".bak." (%backup-stamp))))
    (%rename path moved)
    moved))

(defmethod unit-set-global ((unit per-record-json-unit) value)
  (per-record-unit-assert-open unit)
  (unless (unit-descriptor-has-global (per-record-json-unit-descriptor unit))
    (error 'undeclared-global-slot-error
           :name (unit-descriptor-name (per-record-json-unit-descriptor unit))))
  (%write-record-document unit
                          (%join-path (per-record-json-unit-directory unit) "global.json")
                          value)
  (values))

(defmethod unit-close ((unit per-record-json-unit))
  (unless (per-record-json-unit-closed-p unit)
    (setf (per-record-json-unit-closed-p unit) t)
    (funcall (per-record-json-unit-on-close unit)))
  (values))

(defun %backup-stamp ()
  "Local-time `YYYYMMDDHHmm' suffix for backed-up documents."
  (multiple-value-bind (second minute hour date month year)
      (decode-universal-time (get-universal-time))
    (declare (ignore second))
    (format nil "~4,'0d~2,'0d~2,'0d~2,'0d~2,'0d" year month date hour minute)))
