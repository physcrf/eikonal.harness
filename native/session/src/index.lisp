;;;; index.lisp --- the session object
;;;;
;;;; Port of the `Session' half of packages/core/session/src/index.ts.
;;;;
;;;; An event-sourced session: an append-only log of typed events, plus the
;;;; derived LLM message history.  The log is the durable source of truth;
;;;; everything else — the message history, the request header, the route
;;;; metadata — is derived from it, and the derivation is cached against the
;;;; surface's content generation so a pure tail append costs one projection.
;;;;
;;;; The store that owns the live sessions is in STORE.LISP.  Upstream keeps
;;;; both in one file; splitting them is the only structural difference, and the
;;;; reason is size, not layering — the two are mutually recursive, which the
;;;; attachment table below makes explicit.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The `Session.seq' reader is SESSION-NEXT-SEQ
;;;;     Upstream spells it `seq' because its `SessionSeq' constructor lives in
;;;;     another namespace.  A Common Lisp package has one, so the reader moved.
;;;;   The attachment table is strong, not weak
;;;;     The original keys a WeakMap by the session object, so an entered
;;;;     session nobody holds can be collected.  Here the store holds it and the
;;;;     lifecycle is explicit: ENTER answers the disposer that removes the
;;;;     entry, and a caller that never calls it keeps the session alive.  That
;;;;     is the one place this port asks for a discipline the original did not.
;;;;   The log is an adjustable vector, and the surface manager follows it
;;;;     A JavaScript array is pushed in place.  Here `VECTOR-PUSH-EXTEND' may
;;;;     answer a different vector, so every push stores the answer back into
;;;;     the session and into the surface manager, which reads the same log.
;;;;   The three log readers are ported with their deprecation recorded
;;;;     Upstream marks `eventAt', `snapshotEvents', and `ownEvents' deprecated
;;;;     and prohibits new calls, keeping them only for unmigrated code.  They
;;;;     are ported because the fork path and every test of a log read one of
;;;;     them, and a port with no way to read its own log could not be exercised
;;;;     at all; the deprecation is recorded in each docstring rather than
;;;;     reproduced, because this port has no migration to keep open.
;;;;   An async listener's rejection has no counterpart
;;;;     The original observes the promise a listener returns so a rejected one
;;;;     is logged instead of becoming unhandled.  A Common Lisp listener
;;;;     returns a value, so only the synchronous throw is contained.
;;;;   `deepFreeze' is the identity
;;;;     See EIKONAL.HARNESS.UTIL.VALUES.  The calls are kept where the original makes them,
;;;;     because each one names a contract — a derived fold published to many
;;;;     readers, a header a comparison depends on — that the port states and
;;;;     cannot enforce.

(in-package #:eikonal.harness.native.session)

;;; ---------------------------------------------------------------------------
;;; Store attachments
;;; ---------------------------------------------------------------------------
;;; Module-private, so a session is store-agnostic in its public shape.  See the
;;; file header for why this is a strong table.

(defstruct (session-entry (:constructor %make-session-entry))
  "All mutable lifecycle state for one exact store entry.

The publication hooks live here rather than on the session, so a session that
was never entered publishes nothing: an append consults this table and finds no
entry."
  (store nil)
  (id nil)
  (session nil)
  (carrier nil)
  (emit-ctx nil)
  (announced nil)
  (announcing nil)
  (published nil)
  (detached nil)
  (appending nil)
  (detach-requested nil)
  (detach nil))

(defvar *attachments* (make-hash-table :test #'eq :weakness :key)
  "The store entry each attached session object belongs to.")

;;; ---------------------------------------------------------------------------
;;; The session object
;;; ---------------------------------------------------------------------------

(defclass session ()
  ((log :initarg :log :accessor %session-log)
   (surface-manager :initarg :surface-manager :accessor %session-surface-manager)
   (header :initarg :header :reader session-header)
   (inherited-event-count :initarg :inherited-event-count
                          :reader session-inherited-event-count)
   (first-live-seq :initarg :first-live-seq :reader session-first-live-seq)
   ;; Appends are serialized across threads: a background job records its
   ;; lifecycle from the job's own thread while the turn thread appends, and the
   ;; log, the surface, and the derived history are one mutable structure.  The
   ;; lock is recursive so a listener that appends from the publishing thread
   ;; still reaches the APPEND-REENTERED guard below instead of deadlocking.
   (append-lock :initform (make-recursive-lock :name "session append")
                :reader %session-append-lock)
   (events-snapshot :initform nil :accessor %session-events-snapshot)
   (header-fold :initform nil :accessor %session-header-fold)
   (header-fold-seq :initform 0 :accessor %session-header-fold-seq)
   (context-fold :initform nil :accessor %session-context-fold)
   (context-fold-seq :initform 0 :accessor %session-context-fold-seq)
   (tool-history-projection :initform (make-tool-history-projection)
                            :accessor %session-tool-history-projection)
   (tool-history-seq :initform 0 :accessor %session-tool-history-seq)
   (derived :initform (make-array 8 :adjustable t :fill-pointer 0)
            :accessor %session-derived)
   ;; The seq of each derived message, maintained in the same pass as DERIVED so
   ;; SESSION-DERIVE-MESSAGE-ENTRIES does not re-project the whole history.
   (derived-seqs :initform (make-array 8 :adjustable t :fill-pointer 0)
                 :accessor %session-derived-seqs)
   (derived-nodes :initform 0 :accessor %session-derived-nodes)
   (derived-generation :initform 0 :accessor %session-derived-generation))
  (:documentation
   "An event-sourced session: an append-only log of session events.

A plain object, not a service.  Live instances come from a store's CREATE;
detached instances from SESSION-CREATE, and seeding either with an existing event
log replays or forks a session.

The header is the only storage metadata a session carries, and it is kept out of
the log: it is not replayable conversation state.  Everything a caller derives —
the message history, the request header, the route metadata — comes from the log
through the surface."))

(defun session-p (value)
  "Whether VALUE is a session."
  (typep value 'session))

;;; ---------------------------------------------------------------------------
;;; Public API types (P5; see docs/type-conventions.md)
;;; ---------------------------------------------------------------------------
;;; The owning package declares the shapes; these declarations are what the
;;; compiler can use at a call site.  They are checked by the boundary tests and
;;; by the benchmark in tools/bench-native.lisp, not by a runtime wrapper.

(declaim (inline session-id session-next-seq))

(declaim
 (ftype (function (t) boolean) session-p)
 (ftype (function (session) session-id) session-id)
 (ftype (function (session) event-seq) session-next-seq)
 ;; SESSION-AT accepts any integer and answers NIL outside the log (the seeded
 ;; path relies on (SESSION-AT session -1) answering NIL), so its position type is
 ;; INTEGER, not the non-negative EVENT-SEQ.
 (ftype (function (session integer &key (:decode t))
                  (or null list session-event))
         session-at)
 ;; SESSION-EVENTS keeps its &OPTIONAL-plus-&KEY lambda list (the range plus the
 ;; decode switch), which SBCL notes at the definition; the declaration adds no
 ;; second note and states that either range end may be NIL ("to the current
 ;; end").  Its answer is always a vector.
 (ftype (function (session &optional t t &key (:decode t)) vector)
         session-events)
 ;; SESSION-CREATE takes the identity as a SESSION-ID and a seed/header of any
 ;; storage shape the validators accept; SESSION-FROM-RESTORE additionally names
 ;; the aliasing state the restoring operation reported.
 ;; The id argument is the SESSION-ID domain type; the proclamation spells it the
 ;; way SBCL normalizes the definition, and states the result as SBCL's values
 ;; form, per §4 rules 2-3.
 (ftype (function (string
                   &key (:seed t) (:header t) (:inherited-event-count t)
                        (:seed-supplied-p t) (:inherited-supplied-p t)
                        (:projections t))
                  (values &optional session &rest t))
         session-create)
 (ftype (function (string t t t (member :shared-frozen :detached)
                   &key (:projections t))
                  (values &optional session &rest t))
         session-from-restore)
 (ftype (function (session) vector) session-own-events)
 (ftype (function (session event-seq) boolean) session-is-own-seq)
 (ftype (function (session list) list) %log-push)
 (ftype (function (session (or session-event symbol string) &optional t
                   &key (:surface-op t) (:source-event-seqs t))
                  list)
         session-append))

(defun session-id (session)
  "SESSION's identity, from its durable header's single copy."
  (declare (optimize (speed 3) (safety 1))
           (type session session))
  (check-type session session)
  (session-header-id (session-header session)))

(defun session-surface (session)
  "The ordered surface over SESSION's event log.

The same object on every read: it is the incremental owner of the surface, and a
caller comparing generations holds one reference."
  (%session-surface-manager session))

(defun session-next-seq (session)
  "The sequence number the next appended event will get.

Always the log length, which is the `seq = log.length' contiguity contract the
whole system relies on."
  (declare (optimize (speed 3) (safety 1))
           (type session session))
  ;; No CHECK-TYPE: this reader is on SESSION-APPEND's hot path, its FTYPE states
  ;; the argument, and every caller reaches it with a session the append boundary
  ;; already admitted.  A check here measured 7.3 -> 12.8 ns per call, which is
  ;; 75% of a call that only reads a fill pointer.
  (length (%session-log session)))

(defun %log-push (session event)
  "Append EVENT to SESSION's log and keep the derived caches honest.

The answer of `VECTOR-PUSH-EXTEND' may be a different vector after growth, so
both the session and the surface manager — which reads the same log — are
refreshed."
  (let ((log (%session-log session)))
    (setf log (%vector-push-extending log event))
    (unless (eq log (%session-log session))
      (setf (%session-log session) log)
      (setf (surface-manager-log (%session-surface-manager session)) log))
    (setf (%session-events-snapshot session) nil)
    event))

;;; ---------------------------------------------------------------------------
;;; Construction
;;; ---------------------------------------------------------------------------

(defun %make-session (id &key seed (seed-supplied-p nil) header (mode :snapshot)
                                (inherited-event-count nil) (inherited-supplied-p nil)
                                projections)
  "Build a session from ID, an optional SEED, and optional storage metadata.

MODE is :SNAPSHOT for a borrowed seed and header — every event is validated and
detached in one lossless-JSON pass — or :DETACHED / :SHARED-FROZEN for an
exclusively owned one, whose events are adopted without copying or freezing.
SEED-SUPPLIED-P and INHERITED-SUPPLIED-P tell a supplied empty seed or a supplied
zero cut from an absent one: the original reads that off `undefined', and a
Common Lisp default cannot."
  (let* ((log (make-array 8 :adjustable t :fill-pointer 0))
         (manager (make-surface-manager log 0 (or projections (make-projection-list)))))
    (labels ((push-event (event)
               (let ((grown (%vector-push-extending log event)))
                 (unless (eq grown log)
                   (setf log grown)
                   (setf (surface-manager-log manager) log))
                 event)))
      (when (and seed-supplied-p seed)
        ;; The seed is a persistence or replay boundary, so it is validated to
        ;; the SAME invariants APPEND enforces: a seed that could not have been
        ;; stored would build a live log no backend can persist, and the damage
        ;; would surface later as a backend rejection or a silent divergence
        ;; between the live log and disk.
        (loop for source across (coerce seed 'vector)
              for index from 0
              do (let ((source (%wire-event-data source)))
                   (let ((snapshot
                         (if (eq mode :snapshot)
                             (multiple-value-bind (copy present) (snapshot-json-value source)
                               (unless present
                                 (error 'seed-event-serialization-error :index index))
                               copy)
                             source)))
                   (assert-session-event-envelope snapshot index)
                   (unless (eql (event-seq snapshot) index)
                     (error 'seed-contiguity-error
                            :index index
                            :actual (%seq-text (event-seq snapshot))
                            :expected index))
                   ;; The candidate is planned before it enters the log, so a
                   ;; failure cannot partially mutate the surface.
                   (handler-case (surface-manager-validate-next manager snapshot)
                     (error (condition)
                       (error 'seed-event-invalid-error
                              :index index
                              :cause condition)))
                   (push-event snapshot)))))
      (let* ((first-live-seq (length log))
             (session-header (if (eq mode :snapshot)
                                 (snapshot-session-header id header)
                                 (validate-restored-session-header id header)))
             (inherited (session-log-offset (if inherited-supplied-p inherited-event-count 0)))
             (seeded (session-header-is-seeded-p session-header)))
        (when (and seeded (not seed-supplied-p))
          (error 'seeded-without-seed-error))
        (when (and seeded (not inherited-supplied-p))
          (error 'seeded-without-inherited-count-error))
        (when (and (not seeded) (plusp inherited))
          (error 'unseeded-inherited-count-error))
        (when (> inherited (length log))
          (error 'inherited-count-exceeds-log-error))
        (when (and (eq mode :snapshot) seeded (/= inherited (length log)))
          (error 'seed-prefix-mismatch-error))
        (let ((session (make-instance 'session
                                      :log log
                                      :surface-manager manager
                                      :header session-header
                                      :inherited-event-count inherited
                                      :first-live-seq first-live-seq)))
          ;; A fresh seeded child always owns one tagged marker at its inherited
          ;; cut, even when the copied prefix already ends in an ancestor marker.
          ;; A restore keeps that durable marker and appends only the ordinary
          ;; resume marker, and a seed already ending in one is not re-marked.
          (cond
            ((and seed-supplied-p (eq mode :snapshot) seeded)
             (session-append session :session/end-seed (list :inherited t)))
            ((and seed-supplied-p
                  (not (eq (event-type (session-at session (1- (length log)) :decode nil))
                           :session/end-seed)))
             (session-append session :session/end-seed +empty-object+)))
          session)))))

(defun session-create (id &key (seed nil seed-p) header
                          (inherited-event-count nil inherited-p)
                          (seed-supplied-p seed-p)
                          (inherited-supplied-p inherited-p) projections)
  "Create a detached session from borrowed SEED events and storage metadata.

ID is the session identity.  SEED, when supplied, is a replay or fork history:
its events are validated and detached, so mutating them afterwards cannot reach
the session.  HEADER is the storage metadata; without one a minimal current
header is synthesized.  INHERITED-EVENT-COUNT is the exact fork-inherited prefix
length a seeded header requires.  PROJECTIONS is a projection list.
Signals when a seed event needs a missing message interpreter or fails
validation.

SEED-SUPPLIED-P and INHERITED-SUPPLIED-P exist because an empty seed and a zero
inherited count are meaningful: a seeded session with neither is a different
error from an unseeded one, and a Common Lisp default cannot tell a supplied NIL
from an absent keyword."
  (check-type id session-id)
  (%make-session id
                 :seed seed :seed-supplied-p seed-supplied-p
                 :header header
                 :mode :snapshot
                 :inherited-event-count inherited-event-count
                 :inherited-supplied-p inherited-supplied-p
                 :projections projections))

(defun session-from-restore (id seed header inherited-event-count event-state
                             &key projections)
  "Restore a detached session by adopting an exclusively owned or frozen seed.

SEED is a vector of events that are independently owned or already frozen, and
HEADER storage metadata on the same terms; both are validated without being
copied.  EVENT-STATE is :DETACHED or :SHARED-FROZEN, the aliasing state the
operation that produced the seed reports.  INHERITED-EVENT-COUNT is the exact
fork-inherited prefix length decoded from storage, or NIL when storage did not
carry one — a seeded header then refuses for want of it, and an unseeded one
proceeds with 0, which is what the original's `?? 0' plus its
`suppliedInheritedEventCount === undefined' check amount to.  Embedded assistant
streams stay opaque until a stream consumer or a storage verifier reads them."
  (check-type id session-id)
  (check-type event-state (member :detached :shared-frozen))
  (%make-session id
                 :seed seed :seed-supplied-p t
                 :header header
                 :mode event-state
                 :inherited-event-count inherited-event-count
                 :inherited-supplied-p (not (null inherited-event-count))
                 :projections projections))

;;; ---------------------------------------------------------------------------
;;; Reading the log
;;; ---------------------------------------------------------------------------

(defun session-at (session seq &key (decode t))
  "The immutable event SESSION stores at one exact sequence number, or NIL.

The default answer is the typed SESSION-EVENT.  Pass `:decode nil' for the wire
plist a codec or a surface fold needs; the wire view is one keyword away.

@deprecated Upstream keeps this reader for unmigrated logic and prohibits new
calls: a durable log is read through the `session/event' feed and a storage
backend, not by reaching into a live session.  The port keeps it because the fork
path and every test of a log read one of these three readers."
  (declare (optimize (speed 3) (safety 1))
           (type session session))
  (check-type session session)
  (let ((event (%events-at (%session-log session) seq)))
    (if (and decode event)
        (decode-event event)
        event)))

(defun session-events (session &optional (from 0) (to-exclusive nil) &key (decode t))
  "A snapshot of a half-open range of SESSION's events.

The default answer is a vector of typed SESSION-EVENT objects.  Pass `:decode nil'
for the wire plists a durable backend, a codec, or a surface fold needs; a decoded
event answers its source plist from ENCODE-EVENT, so the wire view is recoverable
from either answer.

FROM is an inclusive sequence number and TO-EXCLUSIVE an exclusive one, which
defaults to the current end.  A full current snapshot is reused until the next
append, and every previously returned snapshot stays stable after later appends,
so a caller may hold one across appends.

Both ends are clamped to the log's bounds, so a range past either end answers the
events that exist — empty, when none do — rather than signalling.  That is what
`slice' does for the original, and a reader asking for a window it does not know
the length of is the normal case, not a caller error.

@deprecated As SESSION-AT: upstream prohibits new calls.  A caller that needs
complete canonical history still starts at sequence 0.

**Threading.**  This is the reader a co-resident host may call from another
thread: the answer is a copy (a fresh vector, or a cached one that later appends
never touch), so holding it stays valid while the turn thread appends.  The
live log and the counters behind SESSION-NEXT-SEQ belong to appends, which are
serialized per session (see SESSION-APPEND) — an append writes the element and
then moves the fill pointer, so a reader that never looks past a snapshot cannot
observe a half-written event."
  (declare (optimize (speed 3) (safety 1))
           (type session session))
  (check-type session session)
  (let* ((log (%session-log session))
         (limit (length log))
         (start (min (max from 0) limit))
         (end (min (or to-exclusive limit) limit)))
    (let ((events (if (and (zerop start) (= end limit))
                      (or (%session-events-snapshot session)
                          (setf (%session-events-snapshot session) (copy-seq log)))
                      (if (<= end start) (vector) (subseq log start end)))))
      (if decode
          (map 'vector #'decode-event events)
          events))))

(defun session-own-events (session)
  "SESSION's events after its fork-inherited prefix, in log order.

@deprecated As SESSION-AT: upstream prohibits new calls."
  (session-events session (session-inherited-event-count session) nil :decode nil))

(defun session-is-own-seq (session seq)
  "Whether SEQ is an event position outside SESSION's fork-inherited prefix.

Answers NIL for the inherited prefix and for a position that does not exist yet,
which is what makes it a predicate over this session's own work rather than over
the log."
  (and (>= seq (session-inherited-event-count session))
       (< seq (session-next-seq session))
       t))

;;; ---------------------------------------------------------------------------
;;; Publishing
;;; ---------------------------------------------------------------------------

(defun %collect-session-callbacks (carrier name args)
  "Resolve the listener snapshot for NAME dispatched through CARRIER.

The carrier is what makes the dispatch scope-filtered: a listener owned by an
enclosing scope hears the event and one owned by a sibling scope does not.  This
reaches the event bus's dispatch rather than CONTEXT-EMIT, because that function
stops at the first throwing listener and would starve the ones behind it."
  (events-dispatch (context-events carrier) :emit name args carrier))

(defun %invoke-contained-session-observers (entry name args callbacks)
  "Run an observe-only listener snapshot, containing every failure.

Every listener runs, and a throw is logged without changing the committed
operation's outcome — an observer must never make a committed append look
failed, nor prevent a later listener from observing the same event."
  (dolist (callback callbacks)
    (handler-case (apply callback args)
      (error (condition)
        (logger-warn
         (context-logger (session-entry-emit-ctx entry))
         "~a"
         (format nil "session ~s: ~a listener threw: ~a"
                 (session-entry-id entry)
                 (string-downcase (string name))
                 (princ-to-string condition)))))))

(defun session-append (session type-or-event &optional data
                       &key surface-op source-event-seqs)
  "Append one typed event to SESSION's log and synchronously notify observers.

TYPE-OR-EVENT is either the event type (with DATA as its payload) or a
SESSION-EVENT -- a typed draft built by the DEFINE-EVENT constructor, or an event
this session read back.  A typed event supplies its type, payload, and surface
metadata, so the object form and the plist form append the same wire event; the
log itself still stores the plist.  DATA must be losslessly JSON-serializable.  SURFACE-OP says how the event enters the ordered surface and
SOURCE-EVENT-SEQS lists the earlier events it derives from; the first is required
for a message-producing type and refused on any other.

The hot path never blocks on I/O — a persistence plugin buffers — and once the
event enters the log the append is committed: observer failures are contained per
listener, so they change neither the answer nor what later listeners see.

Appends are serialized per session: a background job records `job/registered' and
`job/settled' from the producer's own thread, which can be publishing while the
turn thread appends a step, a tool result, or the closing `turn/end'.  The two
used to meet the reentrancy guard and one of them lost — on 2026-10-26 a job
settled exactly while the turn's `job_output' wait resumed, the turn thread's
appends were refused, and the turn disappeared without a `turn/end' (the editor's
chat panel reported a turn that did not finish).  The lock makes a concurrent
append wait for the publisher instead; a listener that appends from the
publishing thread itself still signals, because that would interleave one
session's events with another append's publication.

Answers the logged event, whose DATA is the SNAPSHOT that entered the log, so a
caller that mutates its own input afterwards cannot reach the log.

Signals when DATA or the surface metadata is not losslessly
JSON-serializable, when the payload violates the request-header empty-field or
tool-error consistency rules, when the surface contract is violated (marker shape
and eligibility, unique earlier source references, positional replacement
validity, and complete shadowed-node coverage), or when an append is reentered
while another is being published."
  (let* ((event-p (session-event-p type-or-event))
         (type (if event-p (event-type type-or-event) type-or-event))
         (data (if event-p (encode-event-data type-or-event) data))
         (surface-op (if event-p (event-surface-op type-or-event) surface-op))
         (source-event-seqs
           (if event-p (event-source-event-seqs type-or-event) source-event-seqs)))
    (with-recursive-lock ((%session-append-lock session))
      (let ((metadata '()))
      (when source-event-seqs
        (setf metadata (append metadata (list :source-event-seqs source-event-seqs))))
      (when surface-op
        (setf metadata (append metadata (list :surface-op surface-op))))
      (multiple-value-bind (data-snapshot present)
          (snapshot-json-value (%wire-event-data data))
        (unless present
          (error 'event-payload-not-serializable-error
                 :type (%type-name type)
                 :part "data"))
        (multiple-value-bind (metadata-snapshot metadata-present)
            ;; The common append states no surface metadata.  SNAPSHOT-JSON-VALUE
            ;; would walk NIL and allocate its visited table; the empty metadata
            ;; has one detached answer and it is NIL.
            (if (null metadata)
                (values nil t)
                (snapshot-json-value metadata))
          (unless metadata-present
            (error 'event-payload-not-serializable-error
                   :type (%type-name type)
                   :part "surface metadata"))
          (let ((entry (gethash session *attachments*)))
            ;; 0.2.1-rc.3: a Store-owned session accepts writes only after its
            ;; `session/created' dispatch completed.  A detached session has no
            ;; entry and keeps writing its own log.
            (when (and entry
                       (or (not (session-entry-published entry))
                           (session-entry-detached entry)))
              (error 'session-not-published-error :id (session-id session)))
            (when (and entry (session-entry-appending entry))
              (error 'append-reentered-error))
            (let ((event (deep-freeze (list* :type type
                                             :seq (session-next-seq session)
                                             :time (cosmokit:now-milliseconds)
                                             :data data-snapshot
                                             metadata-snapshot))))
              (validate-session-event-data
               event
               ;; A thunk: the subject text is only needed when a condition is
               ;; signalled, and this line is on every append.
               (lambda ()
                 (format nil "session event ~a at seq ~a"
                         (%type-name type) (%seq-text (event-seq event)))))
              (surface-manager-validate-next (%session-surface-manager session) event)
              (when entry (setf (session-entry-appending entry) t))
              (unwind-protect
                   (let ((callbacks (and entry
                                         (%collect-session-callbacks
                                          (session-entry-carrier entry) 'session/event
                                          (list session event)))))
                     ;; The listener snapshot is resolved BEFORE the log push, so a
                     ;; dispatch failure cannot leave a logged event unpublished.
                     (%log-push session event)
                     (when callbacks
                       (%invoke-contained-session-observers
                        entry 'session/event (list session event) callbacks))
                     event)
                (when entry
                  (setf (session-entry-appending entry) nil)
                  (when (and (session-entry-detach-requested entry)
                             (not (session-entry-announcing entry)))
                    (funcall (session-entry-detach entry)))))))))))))

;;; ---------------------------------------------------------------------------
;;; Deriving what a reader asks for
;;; ---------------------------------------------------------------------------

(defun session-request-header (session)
  "The request header in force after SESSION's last header event, or NIL.

This is the header the NEXT request will be compared against.  The live,
incrementally maintained form of FOLD-REQUEST-HEADER: each header event is
folded once, when first seen, so a per-step read costs O(new events)."
  (let ((log (%session-log session))
        (from (%session-header-fold-seq session)))
    (when (< from (length log))
      (setf (%session-header-fold session)
            (deep-freeze (fold-request-header
                          (map 'vector #'decode-event (subseq log from))
                          (%session-header-fold session)))
            (%session-header-fold-seq session) (length log)))
    (%session-header-fold session)))

(defun session-tool-history (session)
  "The tool history folded from SESSION's committed headers and developer messages.

The live, incrementally maintained form of TOOL-HISTORY-SNAPSHOT: each event is
folded once, when first seen, so a per-step read costs O(new events)."
  (let ((log (%session-log session))
        (from (%session-tool-history-seq session)))
    (when (< from (length log))
      (let ((projection (%session-tool-history-projection session)))
        (loop for index from from below (length log)
              do (tool-history-apply projection
                                     (decode-event (aref log index))))
        (setf (%session-tool-history-seq session) (length log))))
    (tool-history-snapshot (%session-tool-history-projection session))))

(defun session-request-context (session)
  "The latest resolved route metadata, or NIL before the first record.

Each `request/context' event is folded once.  The answer is a shallow copy, so a
consumer that mutates it in place cannot desync a later read."
  (let ((log (%session-log session))
        (from (%session-context-fold-seq session)))
    (when (< from (length log))
      (loop for index from from below (length log)
            for event = (aref log index)
            when (eq (event-type event) :request/context)
              do (setf (%session-context-fold session)
                       (deep-freeze (copy-list (event-data event)))))
      (setf (%session-context-fold-seq session) (length log)))
    (%session-context-fold session)))

(defun session-derive-messages (session)
  "Derive the LLM message history from the ordered surface.

The surface is the single source of derived history: a raw event with no marker
(a stream chunk, a turn boundary) is correctly absent, and a replacement deletes
the shadowed nodes from the derivation.

CACHED: pure tail growth costs one projection per new node, while a replacement
or a plugin-owned message change rebuilds.  The answer is a fresh vector per
call, so a later append never grows an array a caller already holds; the messages
in it are shared and frozen, so a consumer cannot reach the log through them."
  (let* ((manager (%session-surface-manager session))
         (nodes (surface-manager-nodes manager))
         (generation (surface-manager-content-generation manager)))
    (when (/= generation (%session-derived-generation session))
      (setf (%session-derived session) (make-array 8 :adjustable t :fill-pointer 0)
            (%session-derived-seqs session) (make-array 8 :adjustable t :fill-pointer 0)
            (%session-derived-nodes session) 0
            (%session-derived-generation session) generation))
    (loop for index from (%session-derived-nodes session) below (length nodes)
          for seq = (aref nodes index)
          ;; A surface node is one of the four message-producing types, but an
          ;; empty-content assistant message derives to nothing and must not
          ;; enter the transcript.
          do (let ((message (surface-manager-derive-event-message
                             manager (aref (%session-log session) seq))))
               (when message
                 (setf (%session-derived session)
                       (%vector-push-extending (%session-derived session) message)
                       (%session-derived-seqs session)
                       (%vector-push-extending (%session-derived-seqs session) seq)))))
    (setf (%session-derived-nodes session) (length nodes))
    (copy-seq (%session-derived session))))

(defun session-derive-event-message (session event)
  "Project EVENT with every committed message projection applied.

The original durable event is unchanged.  Answers NIL when EVENT produces no
message."
  (surface-manager-derive-event-message (%session-surface-manager session) event))

(defun session-derive-message-entries (session)
  "The derived messages paired with the durable event seq each came from.

Answers an alist `(SEQ . MESSAGE)', oldest first.  A message index is not a
stable identity: a surface replacement (compaction) rebuilds the derivation and
shifts every index after the replaced span, while the seq of a newly appended
message never moves.  A consumer that needs to say \"what did this turn add?\"
should hold SEQ, not an index into SESSION-DERIVE-MESSAGES.
"
  (session-derive-messages session)
  (let ((messages (%session-derived session))
        (seqs (%session-derived-seqs session))
        (entries '()))
    (loop for index from (1- (length messages)) downto 0
          do (push (cons (aref seqs index) (aref messages index)) entries))
    entries))

;;; ---------------------------------------------------------------------------
;;; Inspection
;;; ---------------------------------------------------------------------------
;;; A session is the object a REPL user reaches for first, and the default
;;; printer showed only `#<SESSION {id}>'.  These two methods are the Lisp-side
;;; equivalent of the durable log's header: they read the log, never mutate it.

(defmethod print-object ((session session) stream)
  "Print SESSION as its id and log length, without deriving the transcript."
  (print-unreadable-object (session stream :type t :identity t)
    (format stream "~a events=~d"
            (session-id session)
            (length (%session-log session)))))

(defmethod describe-object ((session session) stream)
  "Describe SESSION's header and derived history for the REPL."
  (let* ((header (session-header session))
         (messages (length (session-derive-messages session))))
    (format stream "~&~a~%  id: ~a~%  created-at: ~a~%"
            session
            (session-id session)
            (session-header-created-at header))
    (format stream "  cwd: ~a~%  parent: ~a~%  origin: ~a~%"
            (or (session-header-cwd header) "(none)")
            (or (session-header-parent-session header) "(none)")
            (or (session-header-origin header) ":root"))
    (format stream "  events: ~d (inherited ~d)~%  messages: ~d~%"
            (length (%session-log session))
            (session-inherited-event-count session)
            messages)))


;;; ---------------------------------------------------------------------------
;;; REPL inspection
;;; ---------------------------------------------------------------------------
;;; D4 asks for a live session and its current turn to be readable from the REPL
;;; without reaching into the event vector by hand.  These two functions print;
;;; they do not replace INSPECT or DESCRIBE-OBJECT, which remain CL's generic
;;; entry points.

(defun inspect-session (session &optional (stream *standard-output*) (limit 20))
  "Print SESSION's header, event count, and the last LIMIT events.

Answers SESSION, so a REPL caller can keep working with it.  LIMIT NIL prints
every event."
  (let* ((header (session-header session))
         (events (session-events session 0 nil :decode t))
         (count (length events))
         (start (if (and limit (> count limit)) (- count limit) 0)))
    (format stream "~&Session ~a~%  cwd: ~a~%  created: ~a~%  events: ~d~%"
            (session-header-id header)
            (session-header-cwd header)
            (session-header-created-at header)
            count)
    (loop for index from start below count
          for event = (aref events index)
          do (format stream "  ~5d ~(~a~)~%" (event-seq event) (event-type event)))
    session))

(defun inspect-turn (session &optional (stream *standard-output*))
  "Print SESSION's most recent turn/start and the events that follow it.

Answers the turn number, or NIL when the log has no turn/start."
  (let* ((events (session-events session 0 nil :decode t))
         (count (length events))
         (start nil))
    (loop for index downfrom (1- count) to 0
          when (eq :turn/start (event-type (aref events index)))
            do (setf start index)
               (return))
    (if (null start)
        (progn (format stream "~&Session ~a has no turn yet.~%"
                       (session-id session))
               nil)
        (let* ((event (aref events start))
               (turn (getf (event-data event) :turn)))
          (format stream "~&Session ~a, turn ~a~%" (session-id session) turn)
          (loop for index from start below count
                for row = (aref events index)
                do (format stream "  ~5d ~(~a~)~%" (event-seq row) (event-type row)))
          turn))))
