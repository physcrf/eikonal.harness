;;;; domain.lisp --- one open domain: memory state, durable writes, changes
;;;;
;;;; Port of packages/storage/storage-domain/src/domain.ts.
;;;;
;;;; Reads are served from authoritative in-memory state; every write goes to the
;;;; backend FIRST and mutates memory only once durability is acknowledged, so a
;;;; rejected write leaves memory untouched and no reader can see a value the
;;;; medium does not hold.  A write that lands then emits `domain/changed'.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There is no write chain
;;;;     `DomainImpl' keeps a promise chain so that async writes to one domain
;;;;     serialize: `enqueue' appends to it, close awaits it as a drain barrier,
;;;;     and chain links are settled with `then(noop, noop)' so a rejected write
;;;;     cannot poison the chain.  Every backend operation answers its value here,
;;;;     so a write runs to completion inside the call that started it and no two
;;;;     writes can interleave.  The chain, its drain barrier, and the settle
;;;;     would have nothing to sequence; what they guaranteed — writes land in
;;;;     call order and a failure leaves no residue — holds by construction.
;;;;   One closed flag, not two
;;;;     `disposing' is set when close begins (new writes reject, queued writes
;;;;     drain, reads stay valid) and `closed' when it finishes (reads reject).
;;;;     Closing is synchronous here, so there is no window between the two and
;;;;     one flag carries both readings.
;;;;   `TableHost' is the domain itself
;;;;     The original hands each table a `TableHost' object of four closures onto
;;;;     its domain.  The domain IS that host here, so the slot writes its own
;;;;     methods on the table once and the closures are gone.
;;;;   `updating' a record is `kv-table-update'
;;;;     The original member is `update'; the hub's own unit operation is
;;;;     `putRecord' and this port already spells that `UNIT-PUT-RECORD', so the
;;;;     table member keeps the hub's verb-noun order rather than the original's.
;;;;     The same applies to `get', `entries', `keys' and `size' on one side and
;;;;     `UNIT-LOAD-ALL' and the rest on the other.
;;;;   Iteration answers fresh lists
;;;;     `entries' and `keys' answer iterators over a copy, so iteration stays
;;;;     stable while queued writes land.  Nothing can land during a synchronous
;;;;     read here, and a list built for the call is a snapshot by construction.
;;;;   A lookup asks for presence, not for a value
;;;;     `delete' decides existence with `records.has(key)' and `update' the same
;;;;     way.  A stored record may be JSON false, which is NIL here, so both use
;;;;     GETHASH's second value rather than the value itself.
;;;;   A contained listener failure is logged, not re-thrown
;;;;     `emitChanged' catches what the emitter throws and warns through the
;;;;     host's warning capability.  The write is already committed on both
;;;;     planes, so a throwing observer must not retroactively reject it — the
;;;;     original's own reasoning, kept.
;;;;   The context is two capabilities, not a Cordis context
;;;;     The original emits through `ctx.emit' and warns through `ctx.logger'.
;;;;     A native service takes functions instead: EMIT is `(NAME PAYLOAD)' and
;;;;     WARN is `(CONTROL &REST ARGS)', both handed down by the facility, so this
;;;;     module names no framework symbol and cannot resolve a service from a
;;;;     scope.

(in-package #:eikonal.harness.native.storage-domain)

;;; ---------------------------------------------------------------------------
;;; The change event, contained
;;; ---------------------------------------------------------------------------

(defun %emit-changed (domain change)
  "Emit CHANGE as `domain/changed' through DOMAIN's emitter, containing failures.

The commit point has passed by the time this runs, so a throwing listener is
logged through DOMAIN's warning capability and swallowed rather than allowed to
reject a write that already landed.  Answers no values."
  (handler-case
      (funcall (%domain-emit domain) +domain-changed-event+ change)
    (error (condition)
      (funcall (%domain-warn domain)
               "domain '~a': domain/changed listener failed: ~a"
               (domain-name domain) condition)))
  (values))

;;; ---------------------------------------------------------------------------
;;; The write gate
;;; ---------------------------------------------------------------------------

(defun %assert-readable (domain)
  "Signal DOMAIN-CLOSED-ERROR when DOMAIN has closed."
  (when (%domain-closed-p domain)
    (error 'domain-closed-error :name (domain-name domain))))

(defun %enqueue (domain job)
  "Run JOB as one queued write of DOMAIN and answer its values.

A closed domain rejects before JOB runs — the original's `disposing' guard, which
is the same guard here because closing is synchronous.  Everything else JOB
raises reaches the caller, so a backend failure is reported to whoever asked for
the write."
  (%assert-readable domain)
  (funcall job))

;;; ---------------------------------------------------------------------------
;;; The table, global, and domain operations
;;; ---------------------------------------------------------------------------
;;; The generics live here, beside the classes they dispatch on, so this package
;;; owns every name a consumer calls rather than leaving a method to create it
;;; implicitly.  Each method below states the operation's contract.

(defgeneric kv-table-get (table key)
  (:documentation
   "The record KEY holds in TABLE, or NIL when TABLE holds none."))

(defgeneric kv-table-entries (table)
  (:documentation
   "TABLE's records as a fresh list of (KEY . RECORD) pairs."))

(defgeneric kv-table-keys (table)
  (:documentation
   "TABLE's record keys as a fresh list."))

(defgeneric kv-table-size (table)
  (:documentation
   "How many records TABLE holds."))

(defgeneric kv-table-put (table key value)
  (:documentation
   "Store VALUE under KEY in TABLE durably, replacing whatever was there."))

(defgeneric kv-table-delete (table key)
  (:documentation
   "Delete KEY from TABLE durably, answering T when it was there."))

(defgeneric kv-table-update (table key function)
  (:documentation
   "Replace KEY's record in TABLE with FUNCTION of the current record."))

(defgeneric domain-global-get (global)
  (:documentation
   "The current value of GLOBAL, a DOMAIN-GLOBAL-HANDLE."))

(defgeneric domain-global-set (global value)
  (:documentation
   "Replace GLOBAL's value durably with VALUE."))

(defgeneric domain-table (domain name)
  (:documentation
   "The handle on DOMAIN's table NAME; handles are stable across calls."))

(defgeneric domain-global (domain)
  (:documentation
   "The handle on DOMAIN's global singleton."))

(defgeneric domain-close (domain)
  (:documentation
   "Close DOMAIN: release its unit and refuse later reads and writes."))

;;; ---------------------------------------------------------------------------
;;; The table handle
;;; ---------------------------------------------------------------------------

(defclass kv-table ()
  ((domain :initarg :domain :reader %kv-table-domain)
   (name :initarg :name :reader %kv-table-name)
   (records :initarg :records :reader %kv-table-records))
  (:documentation
   "One declared table of an open domain: its in-memory records and their writes.

Records are the stored values themselves — no defensive copy is made and none
should be mutated in place; replace one with KV-TABLE-PUT or KV-TABLE-UPDATE.
Handles are stable: DOMAIN-TABLE answers the same instance every time, as the
original's `table()' does."))

(defmethod kv-table-get ((table kv-table) key)
  "The record KEY holds, or NIL when the table holds none.

A stored JSON false is NIL too, so this reader alone cannot tell an absent record
from a false one; the original's `get' answers `undefined' against `false' and has
the same gap once NIL carries both."
  (%assert-readable (%kv-table-domain table))
  (gethash key (%kv-table-records table)))

(defmethod kv-table-entries ((table kv-table))
  "TABLE's records as a fresh list of (KEY . RECORD) pairs, in no stated order.

A snapshot rather than a live view: it is built for the call, so iteration cannot
meet a write that lands later."
  (%assert-readable (%kv-table-domain table))
  (loop for key being the hash-keys of (%kv-table-records table)
          using (hash-value record)
        collect (cons key record)))

(defmethod kv-table-keys ((table kv-table))
  "TABLE's record keys as a fresh list, in no stated order."
  (%assert-readable (%kv-table-domain table))
  (loop for key being the hash-keys of (%kv-table-records table) collect key))

(defmethod kv-table-size ((table kv-table))
  "How many records TABLE holds."
  (%assert-readable (%kv-table-domain table))
  (hash-table-count (%kv-table-records table)))

(defmethod kv-table-put ((table kv-table) key value)
  "Store VALUE under KEY durably, replacing whatever was there.

VALUE is the full new record: there is no partial merge.  Answers no values; the
original resolves `undefined' and this port states the same by answering NIL."
  (let ((domain (%kv-table-domain table)))
    (%enqueue domain
              (lambda ()
                (unit-put-record (%domain-unit domain) (%kv-table-name table) key value)
                (setf (gethash key (%kv-table-records table)) value)
                (%emit-changed
                 domain
                 (make-domain-changed (domain-name domain) (%kv-table-name table)
                                      key :put value))))))

(defmethod kv-table-delete ((table kv-table) key)
  "Delete KEY durably, answering T when it was there and NIL when it was not.

Existence is decided at the write's own slot, not at call time, which is what
makes a queued put of the same key observable by a later delete.  An already
absent key is no write and no event."
  (let ((domain (%kv-table-domain table)))
    (%enqueue domain
              (lambda ()
                (multiple-value-bind (record present)
                    (gethash key (%kv-table-records table))
                  (declare (ignore record))
                  (if (not present)
                      nil
                      (progn
                        (unit-delete-record (%domain-unit domain) (%kv-table-name table) key)
                        (remhash key (%kv-table-records table))
                        (%emit-changed
                         domain
                         (make-domain-changed (domain-name domain) (%kv-table-name table)
                                              key :deleted))
                        t)))))))

(defmethod kv-table-update ((table kv-table) key function)
  "Replace KEY's record with FUNCTION of the current one, answering the new record.

FUNCTION sees the value current at this write's slot, so two updates of one key
cannot interleave and lose an increment.  FUNCTION must be a pure transform from
the current record to the next; a key with no record signals
DOMAIN-MISSING-KEY-ERROR rather than being created."
  (let ((domain (%kv-table-domain table)))
    (%enqueue domain
              (lambda ()
                (multiple-value-bind (current present)
                    (gethash key (%kv-table-records table))
                  (unless present
                    (error 'domain-missing-key-error
                           :domain (domain-name domain)
                           :table (%kv-table-name table)
                           :key key))
                  (let ((next (funcall function current)))
                    (unit-put-record (%domain-unit domain) (%kv-table-name table) key next)
                    (setf (gethash key (%kv-table-records table)) next)
                    (%emit-changed
                     domain
                     (make-domain-changed (domain-name domain) (%kv-table-name table)
                                          key :put next))
                    next))))))

;;; ---------------------------------------------------------------------------
;;; The global handle
;;; ---------------------------------------------------------------------------

(defclass domain-global-handle ()
  ((domain :initarg :domain :reader %global-handle-domain))
  (:documentation
   "The handle on one open domain's global singleton.

Constructed only when the spec declared a global, so a spec without one has no
handle and DOMAIN-GLOBAL refuses instead of answering a handle that could not
serve a value."))

(defmethod domain-global-get ((global domain-global-handle))
  "The global's current value, before the first write the spec's `initial'."
  (let ((domain (%global-handle-domain global)))
    (%assert-readable domain)
    (%domain-global-value domain)))

(defmethod domain-global-set ((global domain-global-handle) value)
  "Replace the global's value durably.

The first set is what materializes the global on the medium; the spec's `initial'
is served until then and is never written.  Answers no values."
  (let* ((domain (%global-handle-domain global))
         (name (domain-name domain)))
    (%enqueue domain
              (lambda ()
                (unit-set-global (%domain-unit domain) value)
                (setf (%domain-global-value domain) value)
                (%emit-changed
                 domain
                 (make-domain-changed name "" "" :put value))))))

;;; ---------------------------------------------------------------------------
;;; The domain
;;; ---------------------------------------------------------------------------

(defclass domain ()
  ((name :initarg :name :reader domain-name)
   (emit :initarg :emit :reader %domain-emit)
   (warn :initarg :warn :reader %domain-warn)
   (unit :initarg :unit :reader %domain-unit)
   (records :initarg :records :reader %domain-records)
   (global-value :initarg :global-value :initform nil :accessor %domain-global-value)
   (has-global :initarg :has-global :initform nil :reader %domain-has-global)
   (tables :initform nil :accessor %domain-tables)
   (global-handle :initform nil :accessor %domain-global-handle)
   (closed :initform nil :accessor %domain-closed-p)
   (on-closed :initarg :on-closed :reader %domain-on-closed))
  (:documentation
   "One open domain: the authoritative in-memory state over one backend unit.

The facility constructs it from a validated `loadAll' snapshot and answers it as
the caller's handle; nothing else constructs one.  RECORDS is one hash per
declared table (empty ones included), which is what makes the entry set the table
set — a table the facility did not pass is a table the domain does not serve."))

(defmethod initialize-instance :after ((domain domain) &key)
  "Resolve the table handles and the global handle of DOMAIN.

Both need DOMAIN itself, which is why they are built here rather than passed in:
a table's host is its domain, and a global handle's is too."
  (let ((tables (make-hash-table :test #'equal)))
    (maphash (lambda (name records)
               (setf (gethash name tables)
                     (make-instance 'kv-table :domain domain :name name :records records)))
             (%domain-records domain))
    (setf (%domain-tables domain) tables))
  (when (%domain-has-global domain)
    (setf (%domain-global-handle domain)
          (make-instance 'domain-global-handle :domain domain))))

(defmethod domain-table ((domain domain) name)
  "The handle on DOMAIN's table NAME; handles are stable across calls.

Signals DOMAIN-NO-TABLE-ERROR for a name DOMAIN does not declare, which is a
caller bug: the table set is fixed by the spec."
  (multiple-value-bind (table present) (gethash name (%domain-tables domain))
    (unless present
      (error 'domain-no-table-error :domain (domain-name domain) :table name))
    table))

(defmethod domain-global ((domain domain))
  "The handle on DOMAIN's global singleton.

Signals DOMAIN-NO-GLOBAL-ERROR when DOMAIN's spec declared none, which is what
the original's `global' getter throws for."
  (or (%domain-global-handle domain)
      (error 'domain-no-global-error :name (domain-name domain))))

(defmethod domain-close ((domain domain))
  "Close DOMAIN: release its unit, refuse later reads and writes, free its name.

Idempotent — repeated calls share the one teardown.  The closure the facility
handed over runs last, and it is what frees the name for a later open, so a
reader cannot observe the name released before the unit is gone.  Answers no
values."
  (unless (%domain-closed-p domain)
    (unit-close (%domain-unit domain))
    (setf (%domain-closed-p domain) t)
    (funcall (%domain-on-closed domain)))
  (values))
