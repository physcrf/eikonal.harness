;;;; storage.lisp --- the ported handle and tracker cases of jsonl.spec.ts
;;;;
;;;; `JsonlSessionHandle' and `JsonlBackendTracker' are phase A's storage
;;;; runtime, and their observable behavior is what `jsonl.spec.ts' pins through
;;;; the backend.  A backend is phase B, so the storage primitives here are a
;;;; small in-memory implementation of the `JSONL-STORAGE-*' protocol, which is
;;;; exactly the seam `storage.ts' declares and the ported handle drives.
;;;;
;;;; Cases ported, from `jsonl.spec.ts' (`durability and crash semantics' and the
;;;; `SessionPersistence contract' the file runs), restated at the handle seam:
;;;;   - 'round-trips through one write handle: append, self-read, offset/length
;;;;     defaults'
;;;;   - 'read rejects negative or fractional offsets and lengths'
;;;;   - 'a read handle refuses append and flush with SessionReadOnlyError'
;;;;   - 'operations on a closed handle reject; close is idempotent'
;;;;   - 'append rejects a batch that does not contiguously continue the log'
;;;;   - 'append rejects non-JSON-serializable event data without storing anything'
;;;;   - 'flush materializes an empty session durably'
;;;;   - 'lazy materialization: create() writes no file until the first append'
;;;;     (the handle's own read path)
;;;;   - 'close drains a routed event'
;;;;   - 'a read handle over an erased pending session fails loudly'
;;;;   - 'a read handle rejects a stored log that shrank below an observed prefix'
;;;;   - the `JsonlBackendTracker' ownership bookkeeping (register/claim/release,
;;;;     pending visibility, adopt/release, service flush aggregation)
;;;;
;;;; Port-local, with no `.spec.ts' counterpart: the port drives one handle from
;;;; several threads (the session's append path, the `session/flush' listener and
;;;; the flush-all sweep, the live routing listener, and close), which the
;;;; single-threaded original never had to.  `HANDLE-AN-ENQUEUE-DURING-A-FAILING-
;;;; DRAIN-SURVIVES-THE-RETRY' and the two parallel-drain cases at the end of this
;;;; file pin the per-handle LOCK that serializes that state.
;;;;
;;;; Deferred to phase B: everything that runs the plugin — `stat', `list',
;;;; discovery, revisions, the cold-log memo, torn-tail truncation through the
;;;; real file tree, `install' against a context's session events, and the
;;;; live-write contract (`LIVE_WRITE_BATCH_MAX_DELAY_MS' batching, which this
;;;; port replaces with a barrier drain).

(in-package #:eikonal.harness.native.session-persistence-jsonl/tests)

(in-suite jsonl-suite)

;;; ---------------------------------------------------------------------------
;;; An in-memory implementation of the storage protocol
;;; ---------------------------------------------------------------------------

(defclass memory-storage ()
  ((events :initform (make-array 0 :adjustable t :fill-pointer 0) :accessor mem-events)
   (materialized :initform nil :accessor mem-materialized-p)
   (dir :initarg :dir :reader mem-dir)
   (path :initarg :path :reader mem-path)
   (pending :initform nil :accessor mem-pending-p)
   ;; When set, the stored log reports fewer events than were appended.
   (shrink :initform nil :accessor mem-shrink)
   ;; When set, PERSIST-BATCH signals it, for the flush-aggregation case.
   (failure :initform nil :accessor mem-failure)))

(defun make-memory-storage ()
  "One scratch-backed in-memory storage."
  (let ((dir (make-scratch-dir "dsh-jsonl-mem-")))
    (make-instance 'memory-storage :dir dir :path (make-path dir "session.jsonl"))))

(defmethod jsonl-storage-persist-batch ((storage memory-storage) header events materialized inherited-event-count)
  (declare (ignore header materialized inherited-event-count))
  (when (mem-failure storage)
    (error (mem-failure storage)))
  (loop for event across events do (vector-push-extend event (mem-events storage)))
  (setf (mem-materialized-p storage) t)
  (values))

(defmethod jsonl-storage-persist-header ((storage memory-storage) header inherited-event-count)
  (declare (ignore header inherited-event-count))
  (setf (mem-materialized-p storage) t)
  (values))

(defmethod jsonl-storage-truncate-torn-tail ((storage memory-storage) header truncate-to
                                            &optional reason)
  (declare (ignore header truncate-to reason))
  (values))

(defmethod jsonl-storage-resolve-current-log ((storage memory-storage) id &key signal)
  (declare (ignore id signal))
  (when (mem-materialized-p storage) (mem-path storage)))

(defmethod jsonl-storage-read-stored-log ((storage memory-storage) path expected-id &key signal)
  (declare (ignore path expected-id signal))
  (let* ((all (mem-events storage))
         (count (or (mem-shrink storage) (length all)))
         (out (make-array count)))
    (loop for index from 0 below count do (setf (aref out index) (aref all index)))
    (list :event-state :detached :events out)))

(defmethod jsonl-storage-has-pending-session ((storage memory-storage) id)
  (declare (ignore id))
  (mem-pending-p storage))

(defmethod jsonl-storage-acquire-write-lease ((storage memory-storage) header)
  (session-write-lease-acquire (mem-dir storage) (getf header :id)))

(defmethod jsonl-storage-release-handle ((storage memory-storage) handle materialized)
  (declare (ignore handle materialized))
  (values))

;;; ---------------------------------------------------------------------------
;;; Handles
;;; ---------------------------------------------------------------------------

(defun phase-a-log ()
  "A contiguous two-event log."
  (vector (turn-start 0) (turn-end 1)))

(defun make-write-handle (storage header)
  "One write handle over STORAGE for HEADER."
  (make-jsonl-session-handle storage (getf header :id) header :write
                             :cursor 0 :materialized nil :inherited-event-count 0))

(defun make-read-handle (storage header)
  "One read handle over STORAGE for HEADER."
  (make-jsonl-session-handle storage (getf header :id) header :read
                             :cursor 0 :materialized t :inherited-event-count 0))

(defun read-events (handle &key offset length)
  "The events one read of HANDLE answers."
  (session-handle-read-result-events
   (if (or offset length)
       (session-handle-read handle :offset (or offset 0) :length (or length +max-safe-integer+))
       (session-handle-read handle))))

(test handle-round-trips-append-self-read-offset-and-length-defaults
  (let* ((storage (make-memory-storage))
         (header (meta-header "round-trip" "/work"))
         (handle (make-write-handle storage header))
         (log (phase-a-log)))
    (is (eq :write (session-handle-access handle)))
    (is (string= (getf header :id) (session-handle-id handle)))
    (session-handle-append handle log)
    ;; An empty batch is a no-op, not an error.
    (session-handle-append handle (vector))
    (is (same log (read-events handle)))
    (is (same (vector (turn-end 1)) (read-events handle :offset 1)))
    (is (same (vector (turn-start 0)) (read-events handle :offset 0 :length 1)))
    (is (same (vector (turn-end 1)) (read-events handle :offset 1 :length 3)))
    (is (same #() (read-events handle :offset 2)))
    (is (same #() (read-events handle :offset 102)))
    (session-handle-flush handle)
    (session-handle-close handle)))

(test handle-read-rejects-negative-or-fractional-offsets-and-lengths
  (let* ((storage (make-memory-storage))
         (handle (make-write-handle storage (meta-header "read-args"))))
    (is (signalled-with "non-negative safe integer" (lambda () (session-handle-read handle :offset -1))))
    (is (signalled-with "non-negative safe integer" (lambda () (session-handle-read handle :offset 3/2))))
    (is (signalled-with "non-negative safe integer" (lambda () (session-handle-read handle :length -1))))
    (session-handle-close handle)))

(test handle-read-handle-refuses-append-and-flush
  (let* ((storage (make-memory-storage))
         (header (meta-header "read-only"))
         (handle (make-read-handle storage header)))
    (is (typep (signalled-condition (lambda () (session-handle-append handle (phase-a-log))))
               'session-read-only-error))
    (is (typep (signalled-condition (lambda () (session-handle-flush handle)))
               'session-read-only-error))
    (session-handle-close handle)))

(test handle-operations-on-a-closed-handle-reject-and-close-is-idempotent
  (let* ((storage (make-memory-storage))
         (handle (make-write-handle storage (meta-header "closed"))))
    (session-handle-append handle (phase-a-log))
    (session-handle-close handle)
    (session-handle-close handle)
    (is (typep (signalled-condition (lambda () (session-handle-read handle))) 'session-handle-closed-error))
    (is (typep (signalled-condition (lambda () (session-handle-append handle (phase-a-log)))) 'session-handle-closed-error))
    (is (typep (signalled-condition (lambda () (session-handle-flush handle))) 'session-handle-closed-error))))

(test handle-append-rejects-a-batch-that-does-not-contiguously-continue-the-log
  (let* ((storage (make-memory-storage))
         (handle (make-write-handle storage (meta-header "contiguity"))))
    (session-handle-append handle (phase-a-log))
    (is (signalled-with "expected 2" (lambda () (session-handle-append handle (phase-a-log)))))
    (is (signalled-with "expected 3"
                        (lambda () (session-handle-append handle (vector (turn-start 2) (turn-end 4))))))
    (is (same (map 'vector (lambda (event) (getf event :seq)) (phase-a-log))
              (map 'vector (lambda (event) (getf event :seq)) (read-events handle))))
    (session-handle-close handle)))

(test handle-append-rejects-non-json-serializable-event-data
  (let* ((storage (make-memory-storage))
         (handle (make-write-handle storage (meta-header "non-json")))
         (bad (vector (list :type :turn/start :seq 0 :time 1 :data (list :turn 1 :extra 1/2)))))
    (is (signalled-with "losslessly JSON-serializable" (lambda () (session-handle-append handle bad))))
    (is (same #() (read-events handle)))
    (session-handle-append handle (phase-a-log))
    (is (same (phase-a-log) (read-events handle)))
    (session-handle-close handle)))

(test handle-flush-materializes-an-empty-session
  (let* ((storage (make-memory-storage))
         (handle (make-write-handle storage (meta-header "durable-empty"))))
    ;; A created-but-unmaterialized write handle reads the empty log.
    (is (same #() (read-events handle)))
    (is (null (jsonl-storage-resolve-current-log storage (session-handle-id handle))))
    (session-handle-flush handle)
    (is (equal (mem-path storage) (jsonl-storage-resolve-current-log storage (session-handle-id handle))))
    (is (same #() (read-events handle)))
    ;; A second flush is a satisfied barrier, not an error.
    (session-handle-flush handle)
    (session-handle-close handle)))

(test handle-close-drains-a-routed-live-event
  (let* ((storage (make-memory-storage))
         (handle (make-write-handle storage (meta-header "routed"))))
    (jsonl-session-handle-enqueue-live handle (turn-start 0) (lambda (error) (declare (ignore error))))
    (session-handle-close handle)
    (is (same (vector (turn-start 0)) (coerce (mem-events storage) 'vector)))))

(test handle-a-read-handle-over-an-absent-session-fails-loudly
  (let* ((storage (make-memory-storage))
         (handle (make-read-handle storage (meta-header "absent"))))
    (is (typep (signalled-condition (lambda () (session-handle-read handle)))
               'session-persistence-not-found-error))))

(test handle-a-read-handle-rejects-a-stored-log-that-shrank
  (let* ((storage (make-memory-storage))
         (handle (make-write-handle storage (meta-header "shrank"))))
    (session-handle-append handle (phase-a-log))
    (is (same (phase-a-log) (read-events handle)))
    (setf (mem-shrink storage) 1)
    (is (typep (signalled-condition (lambda () (read-events handle))) 'session-log-shrunk-error))
    (session-handle-close handle)))

;;; ---------------------------------------------------------------------------
;;; The tracker's in-process bookkeeping
;;; ---------------------------------------------------------------------------

(test tracker-register-created-makes-the-session-pending-and-observable
  (let* ((tracker (make-jsonl-backend-tracker "test"))
         (header (meta-header "pending" "/work")))
    (jsonl-backend-tracker-register-created tracker header 0)
    (is (jsonl-backend-tracker-has-pending tracker "pending"))
    (let ((entry (jsonl-backend-tracker-pending-of tracker "pending")))
      (is (pending-session-p entry))
      (is (same header (pending-session-header entry)))
      (is (eql 0 (pending-session-inherited-event-count entry)))
      (is (stringp (pending-session-revision entry))))
    ;; A duplicate create is refused.
    (is (typep (signalled-condition (lambda () (jsonl-backend-tracker-register-created tracker header 0)))
               'session-already-exists-error))
    (let ((entries (jsonl-backend-tracker-pending-entries tracker)))
      (is (= 1 (length entries)))
      (is (string= "pending" (car (first entries)))))
    (jsonl-backend-tracker-materialized tracker "pending")
    (is (not (jsonl-backend-tracker-has-pending tracker "pending")))))

(test tracker-claim-write-refuses-when-claimed-and-release-frees-it
  (let ((tracker (make-jsonl-backend-tracker "test")))
    (jsonl-backend-tracker-claim-write tracker "owned")
    (is (typep (signalled-condition (lambda () (jsonl-backend-tracker-claim-write tracker "owned")))
               'session-already-owned-error))
    (jsonl-backend-tracker-release-claim tracker "owned")
    (jsonl-backend-tracker-claim-write tracker "owned")
    (jsonl-backend-tracker-release-claim tracker "owned")))

(test tracker-adopt-and-release-bind-and-free-the-writer
  (let* ((tracker (make-jsonl-backend-tracker "test"))
         (storage (make-memory-storage))
         (handle (make-write-handle storage (meta-header "adopted"))))
    (jsonl-backend-tracker-register-created tracker (meta-header "adopted") 0)
    (jsonl-backend-tracker-adopt tracker handle)
    ;; The adopted write handle holds the claim; a second claim is refused.
    (is (typep (signalled-condition (lambda () (jsonl-backend-tracker-claim-write tracker "adopted")))
               'session-already-owned-error))
    (jsonl-backend-tracker-release tracker handle nil)
    ;; A never-materialized creator leaves nothing behind: the id is free.
    (jsonl-backend-tracker-claim-write tracker "adopted")
    (jsonl-backend-tracker-release-claim tracker "adopted")))

(test tracker-flush-all-flushes-active-writers
  (let* ((tracker (make-jsonl-backend-tracker "test"))
         (storage (make-memory-storage))
         (handle (make-write-handle storage (meta-header "flush-all"))))
    (jsonl-backend-tracker-adopt tracker handle)
    (jsonl-session-handle-enqueue-live handle (turn-start 0) (lambda (error) (declare (ignore error))))
    (jsonl-backend-tracker-flush-all tracker)
    (is (same (vector (turn-start 0)) (coerce (mem-events storage) 'vector)))
    (jsonl-backend-tracker-release tracker handle t)))

(test tracker-flush-all-aggregates-failures-without-abandoning-the-sweep
  (let* ((tracker (make-jsonl-backend-tracker "test"))
         (healthy (make-memory-storage))
         (failing (make-memory-storage))
         (healthy-handle (make-write-handle healthy (meta-header "flush-all-healthy")))
         (failing-handle (make-write-handle failing (meta-header "flush-all-failing")))
         (failure (make-condition 'simple-error :format-control "backend write refused")))
    (jsonl-backend-tracker-adopt tracker healthy-handle)
    (jsonl-backend-tracker-adopt tracker failing-handle)
    (jsonl-session-handle-enqueue-live healthy-handle (turn-start 0) (lambda (error) (declare (ignore error))))
    (jsonl-session-handle-enqueue-live failing-handle (turn-start 0) (lambda (error) (declare (ignore error))))
    (setf (mem-failure failing) failure)
    (let ((condition (signalled-condition (lambda () (jsonl-backend-tracker-flush-all tracker)))))
      (is (typep condition 'jsonl-aggregate-error))
      (is (= 1 (length (jsonl-aggregate-error-errors condition))))
      ;; The append boundary classifies the storage failure, so the aggregate
      ;; carries the typed refusal and its cause rather than the raw simple-error.
      (let ((first (first (jsonl-aggregate-error-errors condition))))
        (is (typep first 'jsonl-append-failed-error))
        (is (eq failure (jsonl-append-failed-error-cause first)))))
    ;; The healthy session flushed despite its neighbor's failure.
    (is (same (vector (turn-start 0)) (coerce (mem-events healthy) 'vector)))
    (setf (mem-failure failing) nil)
    (jsonl-backend-tracker-flush-all tracker)
    (is (same (vector (turn-start 0)) (coerce (mem-events failing) 'vector)))))

;;; ---------------------------------------------------------------------------
;;; Concurrency: one handle driven from several threads
;;; ---------------------------------------------------------------------------
;;;
;;; Every mutation of the routed buffer, the cursor, and the closed flag shares
;;; the handle's LOCK.  These cases are the two ways a live editor turn lost
;;; durability before it: two barriers that both found a non-empty buffer wrote
;;; the same batch twice and advanced the cursor once each — the log then holds
;;; the batch twice with the cursor past it, and every later append is refused
;;; with `append seq mismatch: expected 259 at index 0, got 255' — and an enqueue
;;; that landed between a failed drain's swap and its restore was overwritten by
;;; that restore, dropping one live event.

(defclass concurrent-storage (memory-storage)
  ((delay :initarg :delay :initform nil :accessor concurrent-delay)
   (refuse :initarg :refuse :initform nil :accessor concurrent-refuse-p)
   ;; Every persisted event's seq, recorded under a lock of its own: these cases
   ;; are about what the HANDLE writes, so the recorder itself must not lose or
   ;; corrupt anything.
   (written :initform '() :accessor concurrent-written)
   (recorder :initform (sb-thread:make-mutex :name "concurrent storage recorder")
             :reader concurrent-recorder)))

(defun make-concurrent-storage (&key delay refuse)
  "One scratch-backed storage whose write can be made slow and/or refusing."
  (let ((dir (make-scratch-dir "dsh-jsonl-concurrent-")))
    (make-instance 'concurrent-storage
                   :dir dir :path (make-path dir "session.jsonl")
                   :delay delay :refuse refuse)))

(defmethod jsonl-storage-persist-batch ((storage concurrent-storage) header events
                                        materialized inherited-event-count)
  (declare (ignore header materialized inherited-event-count))
  (when (concurrent-delay storage)
    (sleep (concurrent-delay storage)))
  (when (concurrent-refuse-p storage)
    (error 'simple-error :format-control "storage write refused"))
  (sb-thread:with-mutex ((concurrent-recorder storage))
    (loop for event across events do (push (getf event :seq) (concurrent-written storage))))
  (setf (mem-materialized-p storage) t)
  (values))

(defun enqueue-silently (handle event)
  "Route EVENT into HANDLE's live buffer, ignoring the background-failure hook."
  (jsonl-session-handle-enqueue-live
   handle event (lambda (error) (declare (ignore error)))))

(defun persisted-seqs (storage)
  "The seqs STORAGE was asked to persist, oldest first."
  (reverse (concurrent-written storage)))

(test handle-an-enqueue-during-a-failing-drain-survives-the-retry
  (let* ((storage (make-concurrent-storage :delay 0.3 :refuse t))
         (handle (make-write-handle storage (meta-header "drain-enqueue-race")))
         (failure nil)
         (drainer (sb-thread:make-thread
                   (lambda ()
                     (handler-case (jsonl-session-handle-drain-live handle)
                       (error (condition) (setf failure condition)))))))
    ;; e0 is buffered when the drain swaps it out and enters its slow, refusing
    ;; write; e1 is routed while that write is in flight.
    (enqueue-silently handle (turn-start 0))
    (sleep 0.1)
    (enqueue-silently handle (turn-end 1))
    (sb-thread:join-thread drainer)
    (is (typep failure 'jsonl-append-failed-error)
        "the refusing write did not reach the drainer as a typed append failure: ~a" failure)
    ;; The retry persists both events in order: the failed batch's restore kept
    ;; the event that was routed while the write was in flight.
    (setf (concurrent-refuse-p storage) nil
          (concurrent-delay storage) nil)
    (jsonl-session-handle-drain-live handle)
    (is (equal '(0 1) (persisted-seqs storage)))))

(test handle-parallel-drains-persist-each-routed-event-exactly-once
  ;; Two barriers released together against one non-empty buffer.  Without the
  ;; handle lock both read it, both persist it, and the cursor advances twice.
  (let* ((storage (make-concurrent-storage))
         (handle (make-write-handle storage (meta-header "drain-race")))
         (rounds 12)
         (per-round 20000)
         (total (* rounds per-round))
         (go (sb-thread:make-semaphore :count 0))
         (done (sb-thread:make-semaphore :count 0))
         (failures '())
         (failure-lock (sb-thread:make-mutex :name "parallel drain failures"))
         (workers (loop repeat 2
                        collect (sb-thread:make-thread
                                 (lambda ()
                                   (loop repeat rounds
                                         do (sb-thread:wait-on-semaphore go)
                                            (handler-case
                                                (jsonl-session-handle-drain-live handle)
                                              (error (condition)
                                                (sb-thread:with-mutex (failure-lock)
                                                  (push condition failures))))
                                            (sb-thread:signal-semaphore done)))))))
    (loop for round from 0 below rounds
          for base = (* round per-round)
          do (loop for index from 0 below per-round
                   do (enqueue-silently handle (turn-start (+ base index))))
             (sb-thread:signal-semaphore go 2)
             (sb-thread:wait-on-semaphore done)
             (sb-thread:wait-on-semaphore done))
    (mapc #'sb-thread:join-thread workers)
    (is (null failures) "a parallel drain was refused: ~a" failures)
    (is (= total (eikonal.harness.native.session-persistence-jsonl::%handle-cursor handle))
        "the cursor drifted past the log: ~a stored events, cursor ~a"
        (length (concurrent-written storage))
        (eikonal.harness.native.session-persistence-jsonl::%handle-cursor handle))
    (is (equal (loop for seq from 0 below total collect seq)
               (sort (copy-list (persisted-seqs storage)) #'<))
        "the stored log is not each routed seq exactly once")))
