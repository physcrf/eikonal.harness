;;;; index.lisp --- the durable session-persistence seam
;;;;
;;;; Port of packages/session/session-persistence/src/index.ts.
;;;;
;;;; The Service Definition a backend implements and a consumer resolves.  A
;;;; backend stores events as the event-sourced log and carries non-replayable
;;;; header metadata separately; a caller addresses one stored session through a
;;;; handle obtained from CREATE or OPEN.
;;;;
;;;; Storage semantics shared by every backend: events are contiguous from
;;;; sequence zero and never rewritten; a torn physical tail is never returned to
;;;; a reader and is truncated by the write path before its first append; reads
;;;; validate current-format records only and refuse unknown vocabulary
;;;; fail-closed.  APPEND persists best-effort, and FLUSH — per handle or
;;;; service-wide — is the durability barrier.
;;;;
;;;; Visibility: a created session is observable through STAT, LIST, and OPEN in
;;;; this process from the moment CREATE returns, even while a backend defers
;;;; physical materialization, which is a pure optimization.  Another process sees
;;;; the session only once it materializes, and a session that never materialized
;;;; before a crash never existed.  A handle's FLUSH forces materialization.
;;;;
;;;; Two shapes are declared by the original and produced by backends rather than
;;;; by this file: `SessionStorageMetadata' is `(:meta HEADER
;;;; :inherited-event-count N)' and `SessionInspection' is that plus `:events', a
;;;; vector of contiguous validated events from sequence zero.  Both are read with
;;;; GETF; this file neither builds nor reads them, so it exports no accessors for
;;;; them.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The service name is pinned by the base class
;;;;     The original passes the string `'sessionPersistence'' to the Service
;;;;     constructor, so a backend subclass registers under that name whatever it
;;;;     is called.  DEFSERVICE would register each class under its own name, so
;;;;     the base class pins the name in an INITIALIZE-INSTANCE :BEFORE method —
;;;;     the same three lines EIKONAL.HARNESS.CREDENTIALS.CREDENTIALS,
;;;;     EIKONAL.HARNESS.SPILL.SPILL, and EIKONAL.HARNESS.FS.FS each need, and for the same reason.
;;;;   An abstract method is a method that signals
;;;;     Five operations are abstract upstream, which is a compile-time
;;;;     obligation; each is a generic function here whose method on the base
;;;;     class signals.
;;;;   There is no asynchrony
;;;;     Every operation that answered a promise answers its value.  A backend
;;;;     that must wait for a lock waits in the call, which is what this port's
;;;;     whole stack does.
;;;;   The snapshot is a plist with four readers
;;;;     `SessionPersistenceSnapshot' is `(:header H :revision R [:event-count N]
;;;;     [:size-bytes N])': the two optional members are stated only when the
;;;;     backend can provide them cheaply, so an absent one is NIL and a reader
;;;;     cannot tell it from a backend that does not measure it — which is the
;;;;     original's own reading of an optional member.

(in-package #:eikonal.harness.session.session-persistence)

(defconstant +session-persistence-service-name+ 'session-persistence
  "The name the seam registers under, as a context key.

See EIKONAL.HARNESS.CORE.SESSION's +SESSIONS-SERVICE-NAME+ for why this is a symbol rather
than the original's string: a context resolves a service by whatever key it was
provided under, and EQUAL keeps a symbol and a string apart, so the name is one
exported symbol every consumer imports rather than one string each spells.")

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(cordis:defservice session-persistence (cordis:service) ()
  :provide +session-persistence-service-name+
  :documentation
  "Durable append-only session storage addressed through per-session handles.

Subclass it, implement the five operations, and load the subclass as a plugin.
One backend per context: a second load fails, the framework's standard
duplicate-service behavior.

A backend answers CREATE with a `:write' handle, refuses a second write owner,
and answers a read handle that never takes ownership.  What it must not do is
weaken the shared semantics: see the file header for the storage, visibility, and
freshness rules every backend is held to.")

(defmethod initialize-instance :before ((persistence session-persistence)
                                       &key name &allow-other-keys)
  "Pin the name every backend registers under, whether or not it is SESSION-PERSISTENCE.

The original hardcodes `'sessionPersistence'' in the base constructor, so a
backend that calls `super' is registered under it no matter what the backend is
called.  A DEFSERVICE class would instead register under its own name, which would
make a backend reachable only as itself and leave every consumer unable to
resolve the seam.

The name has to be pinned here rather than in an :AFTER method.  CLOS runs :AFTER
methods least-specific first, so SERVICE's own :AFTER — the one that registers —
runs before any :AFTER written on a subclass, which would be too late.  A :BEFORE
method on the base class runs ahead of every :AFTER, and a slot set there is not
overwritten by the slot's initform later in the same INITIALIZE-INSTANCE.

The caller's NAME is read from the keyword arguments rather than from the slot,
because a :BEFORE method runs before the slot initargs are stored, so the slot is
still unbound there.  An explicit :NAME is left alone."
  (unless name
    (setf (cordis:service-name persistence) +session-persistence-service-name+)))

(defun %unimplemented (persistence operation)
  "Report that PERSISTENCE implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of persistence))
         :operation operation))

;;; ---------------------------------------------------------------------------
;;; The operations
;;; ---------------------------------------------------------------------------

(defgeneric session-persistence-create (persistence header
                                                   &key inherited-event-count signal)
  (:documentation
   "Create a new stored session and take its write ownership.

HEADER is the immutable header — id, version, cwd, lineage — to store, and is
validated and detached by MATERIALIZE-CREATE-HEADER before the backend sees it.

INHERITED-EVENT-COUNT is the exact fork-inherited prefix length.  It is required
when the header's `isSeeded' is true and must be omitted or zero otherwise; the
backend refuses a mismatch at create, because a cut that disagrees with the
lineage would make every later read start in the wrong place.

The answer is a `:write' handle owned by the caller; close it to release
ownership.  Signals SESSION-ALREADY-EXISTS-ERROR when the id already exists.")
  (:method ((persistence session-persistence) header &key inherited-event-count signal)
    (declare (ignore header inherited-event-count signal))
    (%unimplemented persistence 'session-persistence-create)))

(defgeneric session-persistence-open (persistence id access &key signal)
  (:documentation
   "Open an existing stored session.

ID is the stored session to open and ACCESS is `:read' or `:write'.  `:read'
never takes ownership and works while another handle or process holds write
ownership; `:write' atomically claims single-writer ownership, and an existing
active owner rejects.

Signals SESSION-PERSISTENCE-NOT-FOUND-ERROR when the session does not exist, and
SESSION-ALREADY-OWNED-ERROR for `:write' when ownership is taken.")
  (:method ((persistence session-persistence) id access &key signal)
    (declare (ignore id access signal))
    (%unimplemented persistence 'session-persistence-open)))

(defgeneric session-persistence-flush (persistence)
  (:documentation
   "Flush every active write handle owned by this service instance in one barrier.

Each handle's routed live events drain durably and its session materializes,
exactly as that handle's own SESSION-HANDLE-FLUSH would.  Read handles buffer
nothing and are untouched, and a handle closed concurrently counts as flushed —
close itself drains durably.

Signals an AGGREGATE-ERROR naming each session whose flush failed; the remaining
handles still flush, so one broken session cannot make the others look unflushed.")
  (:method ((persistence session-persistence))
    (%unimplemented persistence 'session-persistence-flush)))

(defgeneric session-persistence-stat (persistence id &key signal)
  (:documentation
   "Observe one stored session without reading its event log or taking ownership.

The answer is a snapshot plist, or NIL when the session does not exist.

The snapshot's revision is an opaque change token comparable only against
revisions from the same service instance and session id: equal revisions may be
treated as an unchanged log, and unequal ones promise nothing.  Write-ownership
churn does not change a revision.  It exists for derived read-model caches keyed
off STAT and LIST, and plays no part in open, read, or resume.")
  (:method ((persistence session-persistence) id &key signal)
    (declare (ignore id signal))
    (%unimplemented persistence 'session-persistence-stat)))

(defgeneric session-persistence-list (persistence &key signal)
  (:documentation
   "List every stored session visible to this process, in no promised order.

The answer is a vector of snapshot plists, one per stored session.")
  (:method ((persistence session-persistence) &key signal)
    (declare (ignore signal))
    (%unimplemented persistence 'session-persistence-list)))

;;; ---------------------------------------------------------------------------
;;; Reading a snapshot
;;; ---------------------------------------------------------------------------

(defun session-persistence-snapshot-header (snapshot)
  "The detached metadata of the session SNAPSHOT describes."
  (getf snapshot :header))

(defun session-persistence-snapshot-revision (snapshot)
  "SNAPSHOT's opaque change token.

See SESSION-PERSISTENCE-STAT for what may be concluded from two of them."
  (getf snapshot :revision))

(defun session-persistence-snapshot-event-count (snapshot)
  "SNAPSHOT's logical event count, or NIL when the backend cannot provide it.

An absent count is the backend saying it does not answer this cheaply from
metadata, not that the log is empty."
  (getf snapshot :event-count))

(defun session-persistence-snapshot-size-bytes (snapshot)
  "SNAPSHOT's physical artifact byte size, or NIL when the backend cannot provide it.

Only a backend with one file per session — JSONL — has a size to report."
  (getf snapshot :size-bytes))
