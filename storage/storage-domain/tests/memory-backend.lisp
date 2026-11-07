;;;; memory-backend.lisp --- the in-memory test doubles the domain suite runs against
;;;;
;;;; Port of `packages/storage/storage-domain/tests/helpers/memory-backend.ts',
;;;; plus the two stub backends `domain.spec.ts' builds inline.
;;;;
;;;; The memory backend implements the hub's whole KV primitive set so the suite
;;;; can exercise open, route, and write semantics without touching disk.  Media
;;;; survive across backends through a shared pool, which is how reopening after
;;;; a process restart is simulated; a pool's version stamp can be written
;;;; directly to fabricate an on-medium version and force a `version-mismatch'
;;;; without a prior open, and its failing-write count injects primitive failures.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Two object literals became classes
;;;;     `domain.spec.ts' registers a `nokv' backend as `{close}' and a `sparse'
;;;;     one as `{kv: {...}}' whose `loadAll' omits declared table keys.  A CLOS
;;;;     backend states its facet by subclassing, so each is a small class here.
;;;;   The plain `throw new Error(...)` sites are conditions
;;;;     The injected write failure and the double-open refusal are bare platform
;;;;     Errors upstream; both are conditions with a report here, so a case can
;;;;     name the one it expects.
;;;;   Presence is asked for, not the value
;;;;     A stamped version of zero and a record whose value is NIL are both
;;;;     reachable, so the version map is read with GETHASH's second value.  The
;;;;     original compares against `undefined' and reaches the same reading.

(in-package #:eikonal.harness.storage.storage-domain/tests)

;;; ---------------------------------------------------------------------------
;;; Conditions the doubles raise
;;; ---------------------------------------------------------------------------

(define-condition injected-write-failure (error)
  ()
  (:documentation
   "Raised by one injected write failure from a pool's failing-write count.  The
case that injected it asserts the write left memory untouched.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "injected write failure" stream))))

(define-condition memory-unit-already-open-error (error)
  ((name :initarg :name :reader memory-unit-already-open-error-name))
  (:documentation
   "A memory unit of NAME is already open on this backend.

The hub makes a double open a caller bug with no dedicated code of its own, and
the original's double throws an untagged Error for it.")
  (:report (lambda (condition stream)
             (format stream "memory unit '~a' is already open (double-open is a caller bug)"
                     (memory-unit-already-open-error-name condition)))))

;;; ---------------------------------------------------------------------------
;;; The pooled medium
;;; ---------------------------------------------------------------------------

(defstruct (memory-medium (:constructor make-memory-medium (&key global)))
  "One unit's medium: tables of records plus the global slot.

The global slot starts as the null sentinel, the hub's never-written value."
  (tables (make-hash-table :test #'equal) :type hash-table)
  (global 'null))

(defclass memory-media-pool ()
  ((media :initform (make-hash-table :test #'equal) :reader memory-pool-media)
   (versions :initform (make-hash-table :test #'equal) :reader memory-pool-versions)
   (fail-next-writes :initform 0 :accessor memory-pool-fail-next-writes))
  (:documentation
   "Media shared across memory backends, which is what survives a restart.

MEDIA maps a unit name to its medium and VERSIONS to the version stamped on it; a
case may pre-stamp a version to force `version-mismatch' without a prior open.
FAIL-NEXT-WRITES, while positive, makes that many subsequent write primitives
reject without touching the medium."))

(defun make-memory-media-pool ()
  "A fresh set of media, to be handed to one or more memory backends."
  (make-instance 'memory-media-pool))

(defun memory-pool-consume-injected-failure (pool)
  "Consume one injected failure of POOL, raising it, or answer if none is left."
  (when (plusp (memory-pool-fail-next-writes pool))
    (decf (memory-pool-fail-next-writes pool))
    (error 'injected-write-failure)))

;;; ---------------------------------------------------------------------------
;;; The unit
;;; ---------------------------------------------------------------------------

(defclass memory-kv-unit (kv-unit)
  ((pool :initarg :pool :reader %unit-pool)
   (medium :initarg :medium :reader %unit-medium)
   (descriptor :initarg :descriptor :reader %unit-descriptor)
   (on-close :initarg :on-close :reader %unit-on-close)
   (closed :initform nil :accessor %unit-closed-p)))

(defun %unit-assert-open (unit)
  "Signal the hub's CLOSED-ERROR when UNIT has closed."
  (when (%unit-closed-p unit)
    (error 'closed-error)))

(defun %records-as-plist (records)
  "RECORDS, a key-to-value hash or NIL, as a plist in no stated order."
  (if records
      (loop for key being the hash-keys of records
              using (hash-value value)
            append (list key value))
      '()))

(defmethod unit-load-all ((unit memory-kv-unit))
  "UNIT's whole snapshot, with every declared table present even when empty."
  (%unit-assert-open unit)
  (let* ((medium (%unit-medium unit))
         (tables (loop for table across (unit-descriptor-tables (%unit-descriptor unit))
                       append (list table
                                    (%records-as-plist
                                     (gethash table (memory-medium-tables medium)))))))
    (list :tables tables :global (memory-medium-global medium))))

(defmethod unit-put-record ((unit memory-kv-unit) table key value)
  (%unit-assert-open unit)
  (memory-pool-consume-injected-failure (%unit-pool unit))
  (let* ((medium (%unit-medium unit))
         (records (gethash table (memory-medium-tables medium))))
    (unless records
      (setf records (make-hash-table :test #'equal))
      (setf (gethash table (memory-medium-tables medium)) records))
    (setf (gethash key records) value))
  (values))

(defmethod unit-delete-record ((unit memory-kv-unit) table key)
  (%unit-assert-open unit)
  (memory-pool-consume-injected-failure (%unit-pool unit))
  (let ((records (gethash table (memory-medium-tables (%unit-medium unit)))))
    (when records
      (remhash key records)))
  (values))

(defmethod unit-set-global ((unit memory-kv-unit) value)
  (%unit-assert-open unit)
  (memory-pool-consume-injected-failure (%unit-pool unit))
  (setf (memory-medium-global (%unit-medium unit)) value)
  (values))

(defmethod unit-close ((unit memory-kv-unit))
  (unless (%unit-closed-p unit)
    (setf (%unit-closed-p unit) t)
    (funcall (%unit-on-close unit)))
  (values))

;;; ---------------------------------------------------------------------------
;;; The backend
;;; ---------------------------------------------------------------------------

(defclass memory-kv-facet (kv-facet)
  ((backend :initarg :backend :reader %facet-backend)))

(defclass memory-storage-backend (storage-backend)
  ((pool :initarg :pool :reader memory-backend-pool)
   (facet :initform nil :accessor %backend-facet)
   (open-units :initform (make-hash-table :test #'equal) :reader %backend-open-units)
   (closed :initform nil :accessor %backend-closed-p))
  (:documentation
   "An in-memory KV backend over a shareable media pool.

The hub's optional `backupRecord' is deliberately not implemented, so a case can
show that a `backup-and-skip' policy falls back to failing loud on a backend that
cannot move a document."))

(defun make-memory-storage-backend (&optional (pool (make-memory-media-pool)))
  "A memory backend over POOL, or over a fresh private pool when none is given."
  (make-instance 'memory-storage-backend :pool pool))

(defmethod initialize-instance :after ((backend memory-storage-backend) &key)
  (setf (%backend-facet backend) (make-instance 'memory-kv-facet :backend backend)))

(defmethod backend-kv ((backend memory-storage-backend))
  (%backend-facet backend))

(defmethod kv-open-unit ((facet memory-kv-facet) descriptor)
  "Open DESCRIPTOR's unit, stamping its version on first materialization.

Double-open is refused, the medium is materialized on first open, and a version
already stamped on the medium that differs from the descriptor's is refused."
  (let* ((backend (%facet-backend facet))
         (name (unit-descriptor-name descriptor))
         (pool (memory-backend-pool backend)))
    (when (%backend-closed-p backend)
      (error 'closed-error))
    (when (nth-value 1 (gethash name (%backend-open-units backend)))
      (error 'memory-unit-already-open-error :name name))
    (multiple-value-bind (stamped present) (gethash name (memory-pool-versions pool))
      (cond ((not present)
             (setf (gethash name (memory-pool-versions pool))
                   (unit-descriptor-version descriptor)))
            ((/= stamped (unit-descriptor-version descriptor))
             (error 'version-mismatch-error
                    :name name
                    :expected-version (unit-descriptor-version descriptor)
                    :stored-version stamped))))
    (let ((medium (gethash name (memory-pool-media pool))))
      (unless medium
        (setf medium (make-memory-medium))
        (setf (gethash name (memory-pool-media pool)) medium))
      (let ((unit (make-instance 'memory-kv-unit
                                 :pool pool :medium medium :descriptor descriptor
                                 :on-close (lambda ()
                                             (remhash name (%backend-open-units backend))))))
        (setf (gethash name (%backend-open-units backend)) unit)
        unit))))

(defmethod backend-close ((backend memory-storage-backend))
  "Mark BACKEND closed and forget its open names, leaving the units alone."
  (setf (%backend-closed-p backend) t)
  (clrhash (%backend-open-units backend))
  (values))

;;; ---------------------------------------------------------------------------
;;; A backend with no facet, and one whose medium is always sparse
;;; ---------------------------------------------------------------------------

(defclass no-facet-backend (storage-backend)
  ()
  (:documentation
   "A backend that serves no facet at all, so a route to it is refused for want
of a `kv' facet.  The original registers one as `{close}'."))

(defmethod backend-close ((backend no-facet-backend))
  (declare (ignore backend))
  (values))

(defclass sparse-kv-unit (kv-unit)
  ()
  (:documentation
   "A read-only stand-in unit whose whole snapshot is empty.

It is what lets a case show that a table the backend omitted from `loadAll' is
served as an empty table rather than as an error."))

(defmethod unit-load-all ((unit sparse-kv-unit))
  (declare (ignore unit))
  (list :tables '() :global 'null))

(defmethod unit-put-record ((unit sparse-kv-unit) table key value)
  (declare (ignore unit table key value))
  (values))

(defmethod unit-delete-record ((unit sparse-kv-unit) table key)
  (declare (ignore unit table key))
  (values))

(defmethod unit-set-global ((unit sparse-kv-unit) value)
  (declare (ignore unit value))
  (values))

(defmethod unit-close ((unit sparse-kv-unit))
  (declare (ignore unit))
  (values))

(defclass sparse-kv-facet (kv-facet)
  ((backend :initarg :backend :reader %facet-backend)))

(defclass sparse-backend (storage-backend)
  ((facet :initform nil :accessor %backend-facet))
  (:documentation
   "A backend whose `loadAll' omits its declared table keys entirely instead of
answering them as empty objects.  The original builds it as an inline object
literal."))

(defmethod initialize-instance :after ((backend sparse-backend) &key)
  (setf (%backend-facet backend) (make-instance 'sparse-kv-facet :backend backend)))

(defmethod backend-kv ((backend sparse-backend))
  (%backend-facet backend))

(defmethod kv-open-unit ((facet sparse-kv-facet) descriptor)
  (declare (ignore descriptor))
  (make-instance 'sparse-kv-unit))

(defmethod backend-close ((backend sparse-backend))
  (declare (ignore backend))
  (values))
