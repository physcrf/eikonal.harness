;;;; single-unit.lisp --- the `single'-layout JSON unit
;;;;
;;;; Port of `src/single-unit.ts'.
;;;;
;;;; One opened JSON unit in `single' layout: the whole unit is one document at
;;;; `<root>/<name>.json'.  The in-memory state is authoritative; every write
;;;; primitive mutates it and republishes the whole file atomically.  Writes are
;;;; not queued here — per the backend contract, write ordering belongs to the
;;;; caller (the domain layer's write chain); this unit only guarantees that each
;;;; single call publishes a complete, durable file.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There are no promises and no in-flight tracking
;;;;     `publish' answers synchronously after the durable rename, so the
;;;;     original's `inFlight' set — a `Set<Promise<void>>' that `close' drains
;;;;     with `Promise.allSettled' — has no counterpart.  A write is complete when
;;;;     the call returns, and close has nothing to drain.
;;;;   Rollback on a failed publish is the same, spelled synchronously
;;;;     The original mutates memory and awaits the publish, restoring the old
;;;;     value in a rejection handler.  The port mutates, publishes, and restores
;;;;     in a `handler-case'; memory is authoritative either way, so a rejected
;;;;     write never survives to ride along with the next publish.
;;;;   `assertOpen' is a function over the closed slot
;;;;     The original's method guards every entry point; the port has the same
;;;;     guard as `SINGLE-UNIT-ASSERT-OPEN'.

(in-package #:eikonal.harness.storage.storage-json)

(defclass single-json-unit (kv-unit)
  ((descriptor :initarg :descriptor :reader single-json-unit-descriptor)
   (path :initarg :path :reader single-json-unit-path)
   (state :initarg :state :reader single-json-unit-state)
   (on-close :initarg :on-close :reader single-json-unit-on-close)
   (closed :initform nil :accessor single-json-unit-closed-p))
  (:documentation
   "One open `single'-layout unit.

STATE is the authoritative in-memory projection and PATH is the document it is
published to.  ON-CLOSE releases the backend's open slot."))

(defun open-single-unit (descriptor root on-close)
  "Open (load or lazily create) DESCRIPTOR's `single'-layout unit under ROOT.

The document is `<root>/<name>.json'.  A missing file is the empty unit and
materialization defers to the first write; a present one is parsed."
  (let ((path (%join-path root (concatenate 'string (unit-descriptor-name descriptor) ".json"))))
    (multiple-value-bind (text present) (%read-text path)
      (make-instance 'single-json-unit
                     :descriptor descriptor
                     :path path
                     :state (if present (parse text descriptor) (fresh-state descriptor))
                     :on-close on-close))))

(defun single-unit-assert-open (unit)
  "Signal CLOSED-ERROR when UNIT has been closed."
  (when (single-json-unit-closed-p unit)
    (error 'closed-error)))

(defun %publish (unit)
  "Republish UNIT's whole document durably."
  (write-atomic (single-json-unit-path unit)
                (serialize (unit-descriptor-name (single-json-unit-descriptor unit))
                           (single-json-unit-state unit))))

(defmethod unit-load-all ((unit single-json-unit))
  (single-unit-assert-open unit)
  (snapshot (single-json-unit-state unit)))

(defmethod unit-put-record ((unit single-json-unit) table key value)
  (single-unit-assert-open unit)
  (let* ((state (single-json-unit-state unit))
         (cell (state-table-cell state table)))
    (unless cell
      (error 'undeclared-table-error
             :name (unit-descriptor-name (single-json-unit-descriptor unit))
             :table table))
    (let* ((records (cdr cell))
           (existing (assoc key records :test #'equal))
           (previous (and existing (cdr existing)))
           (cell-added nil))
      (if existing
          (setf (cdr existing) value)
          (let ((added (cons key value)))
            (setf cell-added added)
            (setf (cdr cell) (append records (list added)))))
      (handler-case (%publish unit)
        (error (condition)
          (if existing
              (setf (cdr existing) previous)
              (setf (cdr cell) (remove cell-added (cdr cell) :test #'eq)))
          (error condition)))))
  (values))

(defmethod unit-delete-record ((unit single-json-unit) table key)
  (single-unit-assert-open unit)
  (let* ((state (single-json-unit-state unit))
         (cell (state-table-cell state table)))
    (unless cell
      (error 'undeclared-table-error
             :name (unit-descriptor-name (single-json-unit-descriptor unit))
             :table table))
    (let* ((records (cdr cell))
           (existing (assoc key records :test #'equal)))
      (when existing
        (setf (cdr cell) (remove existing records :test #'eq))
        (handler-case (%publish unit)
          (error (condition)
            (setf (cdr cell) records)
            (error condition))))))
  (values))

(defmethod unit-set-global ((unit single-json-unit) value)
  (single-unit-assert-open unit)
  (unless (unit-descriptor-has-global (single-json-unit-descriptor unit))
    (error 'undeclared-global-slot-error
           :name (unit-descriptor-name (single-json-unit-descriptor unit))))
  (let* ((state (single-json-unit-state unit))
         (previous (unit-state-global state)))
    (setf (unit-state-global state) value)
    (handler-case (%publish unit)
      (error (condition)
        (setf (unit-state-global state) previous)
        (error condition))))
  (values))

(defmethod unit-close ((unit single-json-unit))
  (unless (single-json-unit-closed-p unit)
    (setf (single-json-unit-closed-p unit) t)
    (funcall (single-json-unit-on-close unit)))
  (values))
