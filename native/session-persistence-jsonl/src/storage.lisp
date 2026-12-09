;;;; storage.lisp --- the JSONL storage runtime
;;;;
;;;; Port of packages/session/session-persistence-jsonl/src/storage.ts.
;;;;
;;;; The concrete write/read handle, the storage primitives it drives on its
;;;; owning service, and the backend's in-process bookkeeping: one active writer
;;;; per session id (doubling as the live event router), the open-handle set the
;;;; teardown sweep closes, and the created-but-unmaterialized sessions this
;;;; process can already observe.
;;;;
;;;; The storage primitives are a protocol: phase B's backend implements
;;;; `JSONL-STORAGE-*' for the file tree, and a test may implement them over
;;;; memory.  The default method of each signals
;;;; JSONL-UNIMPLEMENTED-OPERATION-ERROR, the shape EIKONAL.HARNESS.NATIVE.SESSION-PERSISTENCE
;;;; gives its own abstract operations.
;;;;
;;;; Differences from the original:
;;;;
;;;;   There is no asynchrony
;;;;     Every operation that answered a promise answers its value.  The handle's
;;;;     per-handle promise chain existed to serialize awaited mutations; with
;;;;     synchronous calls two mutations cannot interleave, so the chain and the
;;;;     single-flight drain are gone and the operations run directly.
;;;;   The batching timer is not ported, so routed live events drain at a barrier
;;;;     Upstream buffers a published `session/event' and arms a
;;;;     `LIVE_WRITE_BATCH_MAX_DELAY_MS' timer whose expiry drains it.  This port
;;;;     has no event loop (see `log.md' §4.4), so ENQUEUE-LIVE only buffers and a
;;;;     drain happens on `session/flush', on the service-wide flush, and on
;;;;     close.  The retained-batch and paused-automatic-path behavior is kept in
;;;;     DRAIN-BUFFERED, but there is no background path to pause.  The constant is
;;;;     kept because phase B's live-write contract names it.
;;;;   `structuredClone' is a JSON snapshot
;;;;     ENQUEUE-LIVE keeps a persistence-owned copy through
;;;;     SNAPSHOT-JSON-VALUE, which is what the original's structured clone
;;;;     achieves for the JSON event graph.
;;;;   `signal' is carried, not read
;;;;     The seam carries a backend's cancellation option without reading it, and
;;;;     this port has no `AbortSignal' to observe; the option is accepted so a
;;;;     caller compiles and is ignored.
;;;;   A bare Error is a condition, an AggregateError is JSONL-AGGREGATE-ERROR
;;;;     See `errors.lisp'.
;;;;   `install' is synchronous and returns nothing
;;;;     Upstream's `session/flush' listener returns a promise the session store
;;;;     awaits.  This port emits synchronously and does not await a listener's
;;;;     answer, so the listener performs the drain inline and answers NIL.

(in-package #:eikonal.harness.native.session-persistence-jsonl)

(defconstant +live-write-batch-max-delay-ms+ 200
  "The original's maximum intentional wait before a routed live batch writes.

Kept for phase B's live-write contract to name; this port's buffer drains at a
barrier rather than on a timer.")

;;; ---------------------------------------------------------------------------
;;; The storage primitives a backend implements
;;; ---------------------------------------------------------------------------

(defun %unimplemented (object operation)
  "Report that OBJECT implements nothing for OPERATION."
  (error 'jsonl-unimplemented-operation-error
         :object-class (class-name (class-of object))
         :operation operation))

(defgeneric jsonl-storage-persist-batch (storage header events materialized inherited-event-count)
  (:documentation
   "Append encoded lines; MATERIALIZED selects create-versus-extend publication.")
  (:method ((storage t) header events materialized inherited-event-count)
    (declare (ignore header events materialized inherited-event-count))
    (%unimplemented storage 'jsonl-storage-persist-batch)))

(defgeneric jsonl-storage-persist-header (storage header inherited-event-count)
  (:documentation
   "Materialize the header-only artifact for an explicitly flushed empty session.")
  (:method ((storage t) header inherited-event-count)
    (declare (ignore header inherited-event-count))
    (%unimplemented storage 'jsonl-storage-persist-header)))

(defgeneric jsonl-storage-truncate-torn-tail (storage header truncate-to &optional reason)
  (:documentation
   "Truncate the unrecovered tail before the first new append lands.

REASON is the COMMITTED-EVENT-ERROR that stopped the scan, or NIL for a torn
crash tail.  It is for the repair report only.")
  (:method ((storage t) header truncate-to &optional reason)
    (declare (ignore header truncate-to reason))
    (%unimplemented storage 'jsonl-storage-truncate-torn-tail)))

(defgeneric jsonl-storage-resolve-current-log (storage id &key signal)
  (:documentation
   "Resolve the current-generation artifact path, or NIL when absent.")
  (:method ((storage t) id &key signal)
    (declare (ignore id signal))
    (%unimplemented storage 'jsonl-storage-resolve-current-log)))

(defgeneric jsonl-storage-read-stored-log (storage path expected-id &key signal)
  (:documentation
   "Read and validate the stored log at PATH, including its established aliasing state.")
  (:method ((storage t) path expected-id &key signal)
    (declare (ignore path expected-id signal))
    (%unimplemented storage 'jsonl-storage-read-stored-log)))

(defgeneric jsonl-storage-has-pending-session (storage id)
  (:documentation
   "Whether ID is still a created-but-unmaterialized session on STORAGE.")
  (:method ((storage t) id)
    (declare (ignore id))
    (%unimplemented storage 'jsonl-storage-has-pending-session)))

(defgeneric jsonl-storage-acquire-write-lease (storage header)
  (:documentation
   "Acquire the session's cross-process write lock in its artifact directory.")
  (:method ((storage t) header)
    (declare (ignore header))
    (%unimplemented storage 'jsonl-storage-acquire-write-lease)))

(defgeneric jsonl-storage-release-handle (storage handle materialized)
  (:documentation "Drop HANDLE's bookkeeping on STORAGE when it closes.")
  (:method ((storage t) handle materialized)
    (declare (ignore handle materialized))
    (%unimplemented storage 'jsonl-storage-release-handle)))

;;; ---------------------------------------------------------------------------
;;; The handle
;;; ---------------------------------------------------------------------------

(defun %read-result (event-state events &optional degradations)
  "One read result: EVENT-STATE, a caller-owned EVENTS vector, and DEGRADATIONS.

DEGRADATIONS is the list of typed recoverable notifications the read met — today
the ZSTD-TORN-PREFIX-DEGRADED condition when a torn frame's prefix could not be
recovered.  It is present only when non-empty, so a healthy read's shape does not
grow a member that says nothing."
  (if degradations
      (list :event-state event-state :events events :degradations degradations)
      (list :event-state event-state :events events)))

(defclass jsonl-session-handle (session-handle)
  ((storage :initarg :storage :reader %handle-storage)
   (cursor :initarg :cursor :accessor %handle-cursor)
   (materialized :initarg :materialized :initform nil :accessor %handle-materialized-p)
   (torn-truncate-to :initarg :torn-truncate-to :initform nil :accessor %handle-torn-truncate-to)
   (recovered-tail :initarg :recovered-tail :initform nil :accessor %handle-recovered-tail)
   ;; The COMMITTED-EVENT-ERROR the scan stopped at, when the pending truncation
   ;; is repairing a corrupt row rather than a torn crash tail.  Carried to the
   ;; repair warning so the operator sees which of the two happened.
   (truncate-reason :initarg :truncate-reason :initform nil
                    :accessor %handle-truncate-reason)
   (primed :initarg :primed :initform nil :accessor %handle-primed)
   (lease :initarg :lease :initform nil :accessor %handle-lease)
   (closed :initform nil :accessor %handle-closed-p)
   (observed-length :initform 0 :accessor %handle-observed-length)
   (buffered :initform '() :accessor %handle-buffered)
   (drain-paused :initform nil :accessor %handle-drain-paused-p)
   ;; Serializes every mutation of the routed buffer, CURSOR, MATERIALIZED, and
   ;; CLOSED.  One handle is reachable from several threads at once: the session's
   ;; own append path, the `session/flush' listener (and `flush-all' service
   ;; barrier), the routing listener that feeds the live buffer, and close.  Two
   ;; threads that both read a non-empty BUFFERED would each swap it out, persist
   ;; the same events, and advance CURSOR once each — the log then holds the batch
   ;; twice and the cursor sits past it, so every later append is refused with an
   ;; `append seq mismatch'.  Recursive, because the persist body can signal
   ;; through layers (lease, logger) that re-enter this handle on the same thread,
   ;; and a plain mutex would deadlock where a plain lock-less race did not.
   (lock :initform (eikonal.harness.threads:make-mutex :name "jsonl session handle")
         :reader %handle-lock))
  (:documentation
   "One open channel onto a JSONL-stored session.

The seam's ID, HEADER, INHERITED-EVENT-COUNT, and ACCESS slots carry the
contract; CURSOR is the stored next-seq this handle knows, MATERIALIZED whether
a durable artifact exists, TORN-TRUNCATE-TO the pending torn-tail repair, and
RECOVERED-TAIL the complete events recovered from it.  PRIMED is the validated
stored prefix served to reads until the first append, BUFFERED the routed live
events awaiting a barrier, and LEASE the held write lock.  LOCK guards every
mutation of that state; see its slot comment."))

(defun make-jsonl-session-handle (storage id header access
                                  &key cursor materialized torn-truncate-to
                                       recovered-tail truncate-reason
                                       inherited-event-count primed lease)
  "One JSONL session handle over STORAGE."
  (make-instance 'jsonl-session-handle
                 :storage storage
                 :id id
                 :header header
                 :access access
                 :inherited-event-count inherited-event-count
                 :cursor cursor
                 :materialized materialized
                 :torn-truncate-to torn-truncate-to
                 :recovered-tail recovered-tail
                 :truncate-reason truncate-reason
                 :primed primed
                 :lease lease))

(defmacro %with-handle-lock ((handle) &body body)
  "Run BODY as one critical section on HANDLE's mutation state.

The lock is recursive, so a critical section that re-enters the same handle on
the same thread nests instead of deadlocking; see the LOCK slot."
  `(eikonal.harness.threads:with-recursive-lock ((%handle-lock ,handle))
     ,@body))

(defun %assert-open (handle operation)
  "Refuse OPERATION when HANDLE has been closed."
  (when (%handle-closed-p handle)
    (error 'session-handle-closed-error
           :session-id (session-handle-id handle)
           :operation operation)))

(defun %assert-read-argument (value label)
  "Require VALUE as a non-negative safe integer, naming LABEL."
  (unless (%safe-non-negative-integer-p value)
    (error 'simple-type-error
           :datum value
           :expected-type `(integer 0 ,+max-safe-integer+)
           :format-control "~a must be a non-negative safe integer, got ~a"
           :format-arguments (list label value)))
  value)

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(defmethod session-handle-read ((handle jsonl-session-handle)
                                &key (offset 0) (length +max-safe-integer+) signal)
  (declare (ignore signal))
  ;; Closed-handle refusal precedes argument validation.
  (%assert-open handle "read")
  (%assert-read-argument offset "read offset")
  (%assert-read-argument length "read length")
  (let ((primed (%handle-primed handle)))
    (cond
      (primed
       (if (eq (session-handle-access handle) :write)
           (%read-primed handle primed offset length)
           (let ((current-path (jsonl-storage-resolve-current-log (%handle-storage handle)
                                                                  (session-handle-id handle))))
             (if (null current-path)
                 (%read-primed handle primed offset length)
                 (progn
                   (setf (%handle-primed handle) nil)
                   (%read-current handle current-path offset length))))))
      ((and (eq (session-handle-access handle) :write)
            (not (%handle-materialized-p handle)))
       (%read-result :detached #()))
      (t
       (let ((current-path (jsonl-storage-resolve-current-log (%handle-storage handle)
                                                              (session-handle-id handle))))
         (cond
           (current-path (%read-current handle current-path offset length))
           ((jsonl-storage-has-pending-session (%handle-storage handle)
                                               (session-handle-id handle))
            (%read-result :detached #()))
           (t (error 'session-persistence-not-found-error
                     :session-id (session-handle-id handle)))))))))

(defun %read-primed (handle source offset length)
  "Read one slice from the prepared historical prefix SOURCE retains."
  (let ((events (session-handle-read-result-events source)))
    (setf (%handle-observed-length handle)
          (max (%handle-observed-length handle) (length events)))
    (%read-result (session-handle-read-result-event-state source)
                  (%slice-vector events offset length)
                  (let ((torn (getf source :torn-recovery)))
                    (and torn (list torn))))))

(defun %read-current (handle path offset length)
  "Read one current physical generation and enforce this handle's monotonic view."
  (let* ((source (jsonl-storage-read-stored-log (%handle-storage handle)
                                                path
                                                (session-handle-id handle)))
         (events (session-handle-read-result-events source))
         (stored (length events))
         (observed (%handle-observed-length handle)))
    (when (< stored observed)
      (error 'session-log-shrunk-error
             :session-id (session-handle-id handle)
             :observed observed
             :stored stored))
    (setf (%handle-observed-length handle) stored)
    (%read-result (session-handle-read-result-event-state source)
                  (%slice-vector events offset length)
                  (let ((torn (getf source :torn-recovery)))
                    (and torn (list torn))))))

;;; ---------------------------------------------------------------------------
;;; Mutating
;;; ---------------------------------------------------------------------------

(defmethod session-handle-append ((handle jsonl-session-handle) events &key signal)
  (declare (ignore signal))
  ;; Validation, the durability write, and the cursor advance are one critical
  ;; section: this path and a barrier drain can both be appending the same
  ;; session, and two writers that both pass ASSERT-CONTIGUOUS against one cursor
  ;; would persist overlapping seqs and leave the cursor ahead of the log.
  (%with-handle-lock (handle)
    (%assert-open handle "append")
    ;; Validate and deep-snapshot the batch HERE, so the checked value is exactly
    ;; the value persisted.
    (%persist-contiguous handle (materialize-append-batch events))))

(defmethod session-handle-flush ((handle jsonl-session-handle) &key signal)
  (declare (ignore signal))
  ;; The empty-session materialization is under the same lock: two threads that
  ;; both saw an unmaterialized handle would each write the header.
  (%with-handle-lock (handle)
    (%assert-open handle "flush")
    (unless (eq (session-handle-access handle) :write)
      (error 'session-read-only-error
             :session-id (session-handle-id handle)
             :operation "flush"))
    (unless (%handle-materialized-p handle)
      (%ensure-lease handle)
      (jsonl-storage-persist-header (%handle-storage handle)
                                    (session-handle-header handle)
                                    (session-handle-inherited-event-count handle))
      (setf (%handle-materialized-p handle) t))
    (values)))

(defmethod session-handle-close ((handle jsonl-session-handle))
  "Release the handle.  Idempotent and not cancellable.

A write handle first drains its routed live buffer, then releases the lock.  A
drain or lock-release failure still frees the in-process claim, then rejects;
both failures together reject as one JSONL-AGGREGATE-ERROR."
  ;; The closed test, the flag, and the final drain are one critical section, so
  ;; a concurrent close (the `session/disposed' listener racing the teardown
  ;; sweep) cannot drain or release the lease twice.
  (%with-handle-lock (handle)
    (when (%handle-closed-p handle)
      (return-from session-handle-close (values)))
    (setf (%handle-closed-p handle) t)
    (let ((failures '()))
      (handler-case (%drain-live-locked handle)
        (error (condition) (push condition failures)))
      (let ((lease (%handle-lease handle)))
        (when lease
          (handler-case (session-write-lease-release lease)
            (error (condition) (push condition failures)))))
      (jsonl-storage-release-handle (%handle-storage handle)
                                    handle
                                    (%handle-materialized-p handle))
      (when (> (length failures) 1)
        (error 'jsonl-aggregate-error
               :message (format nil "session \"~a\": close failed to drain and to release its write lock"
                                (session-handle-id handle))
               :errors (nreverse failures)))
      (when failures
        (error (first failures))))
    (values)))

;;; ---------------------------------------------------------------------------
;;; The routed live buffer
;;; ---------------------------------------------------------------------------

(defun jsonl-session-handle-enqueue-live (handle event report-background-failure)
  "Buffer one published live session event for the next barrier.

REPORT-BACKGROUND-FAILURE observes a deadline-driven drain failure upstream; this
port has no deadline timer, so it is accepted and never called."
  (declare (ignore report-background-failure))
  (multiple-value-bind (copy present) (snapshot-json-value event)
    (unless present
      (error 'simple-type-error
             :datum event
             :expected-type 'json-value
             :format-control "routed session event is not losslessly JSON-serializable"))
    ;; The snapshot is taken outside the lock, but the buffer it lands in is not:
    ;; a drain that is retrying a failed batch puts that batch back, and an
    ;; enqueue that slipped into the emptied buffer in between would be
    ;; overwritten — one live event silently lost.
    (%with-handle-lock (handle)
      (push copy (%handle-buffered handle))))
  (values))

(defun jsonl-session-handle-drain-live (handle)
  "Durably drain the routed live buffer.

A failure retains the batch in order so the next barrier retries and rejects
loudly."
  (drain-live handle))

(defun drain-live (handle)
  "Drain HANDLE's routed live buffer through the mutation path.

The batch swap, the durable write, and the cursor advance are one critical
section.  Two callers that both found a non-empty buffer would otherwise write
the same events twice and advance the cursor once each."
  (%with-handle-lock (handle)
    (%drain-live-locked handle)))

(defun %drain-live-locked (handle)
  "DRAIN-LIVE's body, which runs with HANDLE's lock already held."
  (setf (%handle-drain-paused-p handle) nil)
  (loop while (%handle-buffered handle)
        do (let ((batch (reverse (%handle-buffered handle))))
             (setf (%handle-buffered handle) '())
             (handler-case
                 (%persist-contiguous handle (materialize-append-batch (coerce batch 'vector)))
               (error (condition)
                 (setf (%handle-buffered handle) (reverse batch)
                       (%handle-drain-paused-p handle) t)
                 (error condition)))))
  (values))

;;; ---------------------------------------------------------------------------
;;; The shared durable-append body
;;; ---------------------------------------------------------------------------

(defun %append-failure-condition (condition &key path session-id (operation "append"))
  "CONDITION as the append boundary's typed refusal.

An already-typed append failure is returned unchanged, so a layer that
classifies twice cannot nest two wrappers.  `ENOSPC' and `EDQUOT' become
JSONL-DISK-FULL-ERROR, whose bytes are intact and whose batch can be retried
once space is reclaimed; every other failure becomes JSONL-APPEND-FAILED-ERROR
with the original condition in CAUSE.  The errno is read only from
`SB-POSIX:SYSCALL-ERROR', because another storage implementation's error has no
errno this port can trust."
  (if (typep condition 'jsonl-append-failed-error)
      condition
      (let ((errno (and (typep condition 'sb-posix:syscall-error)
                        (sb-posix:syscall-errno condition))))
        (make-condition (if (and errno
                                 (member errno (list sb-posix:enospc sb-posix:edquot)))
                            'jsonl-disk-full-error
                            'jsonl-append-failed-error)
                        :operation operation
                        :path path
                        :session-id session-id
                        :errno errno
                        :cause condition))))

(defun %persist-contiguous (handle batch)
  "The shared durable-append body, offering RETRY-APPEND and ABORT-APPEND.

Contiguity, ownership, torn-tail repair, storage write, and state advance.  Each
pending-repair step clears only once it lands, so a failed step retries on the
next mutation.

A storage or filesystem failure is reported as JSONL-APPEND-FAILED-ERROR (or its
JSONL-DISK-FULL-ERROR subclass) and the restarts are offered from the same dynamic
extent, so a caller can retry the identical batch once the cause is gone.  The
protocol refusals before the write — a read handle, a non-contiguous batch, a
missing lease — are not append failures and are signalled outside the restart.

RETRY-APPEND assumes the failed attempt left no committed bytes, which the JSONL
backend's rollback and every `JSONL-STORAGE-PERSIST-BATCH' implementation owe the
handle.  ABORT-APPEND re-signals the failure as JSONL-APPEND-ABORTED-ERROR, a
distinct class, so declining recovery is an explicit terminal outcome rather than
a silent no-op — and a handler for the failure class cannot catch its own abort."
  (unless (eq (session-handle-access handle) :write)
    (error 'session-read-only-error
           :session-id (session-handle-id handle)
           :operation "append"))
  (when (zerop (length batch))
    (return-from %persist-contiguous (values)))
  (%ensure-lease handle)
  (assert-contiguous (session-handle-id handle) batch (%handle-cursor handle))
  (let ((failure nil))
    (restart-case
        (handler-case (%persist-contiguous-batch handle batch)
          (error (condition)
            (setf failure (%append-failure-condition
                           condition
                           :session-id (session-handle-id handle)))
            (error failure)))
      (retry-append ()
        :report "Retry appending this batch to the session log."
        (%persist-contiguous handle batch))
      (abort-append ()
        :report "Abandon this append and re-signal the failure as an abort."
        (error 'jsonl-append-aborted-error :cause failure)))))

(defun %persist-contiguous-batch (handle batch)
  "PERSIST-CONTIGUOUS's write half, with the pre-checks already done."
  (when (%handle-torn-truncate-to handle)
    (jsonl-storage-truncate-torn-tail (%handle-storage handle)
                                      (session-handle-header handle)
                                      (%handle-torn-truncate-to handle)
                                      (%handle-truncate-reason handle))
    (setf (%handle-torn-truncate-to handle) nil
          (%handle-truncate-reason handle) nil))
  (let ((recovered (%handle-recovered-tail handle)))
    (when recovered
      (when (plusp (length recovered))
        (jsonl-storage-persist-batch (%handle-storage handle)
                                     (session-handle-header handle)
                                     recovered
                                     (%handle-materialized-p handle)
                                     (session-handle-inherited-event-count handle)))
      (setf (%handle-recovered-tail handle) nil)))
  (jsonl-storage-persist-batch (%handle-storage handle)
                               (session-handle-header handle)
                               batch
                               (%handle-materialized-p handle)
                               (session-handle-inherited-event-count handle))
  (setf (%handle-materialized-p handle) t)
  (incf (%handle-cursor handle) (length batch))
  (setf (%handle-primed handle) nil)
  (setf (%handle-observed-length handle) (%handle-cursor handle))
  (values))

(defun %ensure-lease (handle)
  "Hold the cross-process write lock before this session's first durable write.

An open write handle holds it from construction; a create handle acquires it
immediately before the first log bytes publish and keeps it through close."
  (unless (%handle-lease handle)
    (setf (%handle-lease handle)
          (jsonl-storage-acquire-write-lease (%handle-storage handle)
                                             (session-handle-header handle))))
  (%handle-lease handle))

;;; ---------------------------------------------------------------------------
;;; The backend's in-process bookkeeping
;;; ---------------------------------------------------------------------------

(defstruct (pending-session (:constructor %make-pending-session
                             (header revision inherited-event-count)))
  "One created-but-unmaterialized session tracked in this process only."
  (header nil :read-only t)
  (revision nil :read-only t)
  (inherited-event-count 0 :read-only t))

(defclass jsonl-backend-tracker ()
  ((name :initarg :name :reader %tracker-name)
   ;; Every open handle; teardown closes what remains.
   (open-handles :initform '() :accessor %tracker-open-handles)
   ;; `NIL' as a value marks a claim whose handle is still being constructed.
   (writers :initform (make-hash-table :test #'equal) :reader %tracker-writers)
   (pending :initform (make-hash-table :test #'equal) :reader %tracker-pending)
   (counter :initform 0 :accessor %tracker-counter))
  (:documentation
   "The JSONL backend's in-process bookkeeping: the single active writer per
session id, the open-handle set the teardown sweep closes, and this process's
created-but-unmaterialized sessions."))

(defun make-jsonl-backend-tracker (name)
  "A tracker labelled NAME, used in in-memory revision tokens and teardown errors."
  (make-instance 'jsonl-backend-tracker :name name))

(defmethod print-object ((tracker jsonl-backend-tracker) stream)
  (print-unreadable-object (tracker stream :type t)
    (format stream "~a ~d writer(s)" (%tracker-name tracker)
            (hash-table-count (%tracker-writers tracker)))))

(defun %tracker-writer (tracker id)
  "The write handle or NIL claim bound to ID, plus whether ID is claimed."
  (gethash id (%tracker-writers tracker)))

(defun jsonl-backend-tracker-register-created (tracker header inherited-event-count)
  "Claim write ownership and record the created session as pending.

Signals the seam's SESSION-ALREADY-EXISTS-ERROR when a concurrent create or an
open write handle holds the id."
  (let ((id (getf header :id)))
    (when (nth-value 1 (%tracker-writer tracker id))
      (error 'session-already-exists-error :session-id id))
    (setf (gethash id (%tracker-writers tracker)) nil)
    (setf (gethash id (%tracker-pending tracker))
          (%make-pending-session
           header
           (session-persistence-revision
            (format nil "memory:~a:~d" (%tracker-name tracker) (incf (%tracker-counter tracker))))
           inherited-event-count)))
  (values))

(defun jsonl-backend-tracker-claim-write (tracker id)
  "Claim write ownership for an existing session.

Signals the seam's SESSION-ALREADY-OWNED-ERROR when an active write handle exists."
  (when (nth-value 1 (%tracker-writer tracker id))
    (error 'session-already-owned-error :session-id id))
  (setf (gethash id (%tracker-writers tracker)) nil)
  (values))

(defun jsonl-backend-tracker-release-claim (tracker id)
  "Roll a failed write open back."
  (remhash id (%tracker-writers tracker))
  (values))

(defun jsonl-backend-tracker-pending-of (tracker id)
  "The pending entry for a created-but-unmaterialized session, if any."
  (gethash id (%tracker-pending tracker)))

(defun jsonl-backend-tracker-has-pending (tracker id)
  "Whether this process still tracks a created-but-unmaterialized session."
  (nth-value 1 (gethash id (%tracker-pending tracker))))

(defun jsonl-backend-tracker-pending-entries (tracker)
  "The pending sessions as an alist of `(id . pending-session)'."
  (let ((entries '()))
    (maphash (lambda (id pending) (push (cons id pending) entries))
             (%tracker-pending tracker))
    (nreverse entries)))

(defun jsonl-backend-tracker-materialized (tracker id)
  "Drop a pending entry once the session materialized durably."
  (remhash id (%tracker-pending tracker))
  (values))

(defun jsonl-backend-tracker-adopt (tracker handle)
  "Track one open handle for teardown and bind a write handle as its id's route."
  (push handle (%tracker-open-handles tracker))
  (when (eq (session-handle-access handle) :write)
    (setf (gethash (session-handle-id handle) (%tracker-writers tracker)) handle))
  handle)

(defun jsonl-backend-tracker-release (tracker handle materialized)
  "Release one handle's bookkeeping on close.

A write handle drops its ownership claim; a creator that never materialized
leaves nothing behind — the session never existed."
  (setf (%tracker-open-handles tracker)
        (delete handle (%tracker-open-handles tracker) :test #'eq))
  (when (eq (session-handle-access handle) :write)
    (remhash (session-handle-id handle) (%tracker-writers tracker))
    (unless materialized
      (remhash (session-handle-id handle) (%tracker-pending tracker))))
  (values))

(defun jsonl-backend-tracker-flush-all (tracker)
  "Drain and flush every active write handle — the service-wide durability barrier.

Signals JSONL-AGGREGATE-ERROR naming each session whose flush failed; the
remaining handles still flush, and a handle closed during the sweep counts as
flushed."
  (let ((errors '()))
    (maphash
     (lambda (id writer)
       (declare (ignore id))
       (when (typep writer 'jsonl-session-handle)
         (handler-case
             (progn (drain-live writer)
                    (session-handle-flush writer))
           (session-handle-closed-error () nil)
           (error (condition) (push condition errors)))))
     (%tracker-writers tracker))
    (when errors
      (error 'jsonl-aggregate-error
             :message (format nil "~a flush failed" (%tracker-name tracker))
             :errors (nreverse errors))))
  (values))

(defun jsonl-backend-tracker-install (tracker ctx)
  "Install the backend's live session routing and teardown on CTX.

Listeners route published sessions' events by id — persistence enforces one
active write handle per id — and the teardown effect closes every open handle,
aggregating failures.  This provider owns no separate storage connection, so
closing handles is the complete teardown.

Answers the disposers in registration order.  The source's plugin relied on its
fiber owning them; a native service has no fiber of its own, so the caller keeps
this list and its DEACTIVATE runs it in reverse.  A registration that fails after
earlier ones succeeded is rolled back here before the condition is re-signalled."
  (let ((logger (host:context-logger ctx))
        (disposers '()))
    (flet ((on (name callback)
             (push (host:context-on ctx name callback) disposers)))
      (handler-case
          (progn
            (on 'session/event
                (lambda (session event)
                  (let ((writer (gethash (session-id session) (%tracker-writers tracker))))
                    (when (typep writer 'jsonl-session-handle)
                      (jsonl-session-handle-enqueue-live
                       writer event
                       (lambda (error)
                         (host:logger-warn
                          logger
                          "session-persistence: background write for session \"~a\" failed (buffered events retained): ~a"
                          (session-id session) error)))))))
            (on 'session/flush
                (lambda (session)
                  (let ((writer (gethash (session-id session) (%tracker-writers tracker))))
                    (when (typep writer 'jsonl-session-handle)
                      (drain-live writer)
                      (session-handle-flush writer)))))
            (on 'session/disposed
                (lambda (session)
                  (let ((writer (gethash (session-id session) (%tracker-writers tracker))))
                    (when (typep writer 'jsonl-session-handle)
                      (handler-case (session-handle-close writer)
                        (error (condition)
                          (host:logger-warn
                           logger
                           "session-persistence: final drain for session \"~a\" failed: ~a"
                           (session-id session) condition)))))))
            (push (host:context-effect
                   ctx
                   (lambda ()
                     (lambda ()
                       (let ((errors '()))
                         (dolist (handle (copy-list (%tracker-open-handles tracker)))
                           (handler-case (session-handle-close handle)
                             (error (condition) (push condition errors))))
                         (when errors
                           (error 'jsonl-aggregate-error
                                  :message (format nil "~a dispose failed" (%tracker-name tracker))
                                  :errors (nreverse errors))))))
                   (format nil "~a open handles" (%tracker-name tracker)))
                  disposers)
            (nreverse disposers))
        (error (condition)
          (dolist (dispose disposers)
            (handler-case (progn (funcall dispose)) (error (condition) (declare (ignore condition)) nil)))
          (error condition))))))
