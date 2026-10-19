;;;; handle.lisp --- one open channel onto a stored session
;;;;
;;;; Port of packages/session/session-persistence/src/handle.ts.
;;;;
;;;; The contract a backend's handle answers, and nothing that a backend can
;;;; inherit wrongly: the four fields are fixed when the handle is created and the
;;;; four operations are the backend's.  A handle is single-owner state, not a
;;;; shared service — reads never backtrack below what this handle already
;;;; observed, a write handle reads its own successful appends, and CLOSE is the
;;;; one teardown.
;;;;
;;;; Differences from the original:
;;;;
;;;;   An interface is an abstract class, an abstract method a signalling method
;;;;     Upstream this file is an interface with no runtime presence, and the
;;;;     backend supplies the methods.  A Common Lisp class plus generic functions
;;;;     is what a backend implements here, and each generic's method on
;;;;     SESSION-HANDLE signals, so a backend that forgets one fails at the call
;;;;     rather than at compile time — as close as a dynamically typed language
;;;;     comes, and the shape EIKONAL.HARNESS.CREDENTIALS.CREDENTIALS and EIKONAL.HARNESS.SPILL.SPILL
;;;;     already take.
;;;;   There is no asynchrony, and `AsyncDisposable' has no counterpart
;;;;     Every operation that answered a promise answers its value, and `close' is
;;;;     called directly rather than through `Symbol.asyncDispose'.
;;;;   `signal' is carried, not read
;;;;     Each operation's options carry the backend's own cancellation signal, and
;;;;     this file never looks at it: the seam declares the option so a backend
;;;;     can accept it, which is why this system does not depend on
;;;;     `dsh-timeout'.  A backend that observes it depends on that package
;;;;     itself.

(in-package #:eikonal.harness.session.session-persistence)

;;; ---------------------------------------------------------------------------
;;; The handle
;;; ---------------------------------------------------------------------------

(defclass session-handle ()
  ((id :initarg :id :reader session-handle-id)
   (header :initarg :header :reader session-handle-header)
   (inherited-event-count :initarg :inherited-event-count
                           :reader session-handle-inherited-event-count)
   (access :initarg :access :reader session-handle-access))
  (:documentation
   "One open channel onto a stored session, returned by CREATE or OPEN.

ID is the stored session this handle addresses, HEADER the immutable stored header
fixed at create or open, and INHERITED-EVENT-COUNT the exact fork-inherited prefix
length stored with the log — zero when the header's `isSeeded' is false.  The cut
travels beside the header for every body read and is never part of the replayable
event log.

ACCESS is `:read' or `:write'.  `:write' is read-write: the session's single
mutator, which also reads its own log.  `:read' only observes — it never takes
ownership and works while another handle or process holds `:write'.

Freshness across handles: once an append or a flush resolves on a write handle,
every read STARTED afterwards on the same backend instance — on any handle, or
through STAT or LIST — observes at least that prefix.  Reads concurrent with a
mutation carry no ordering promise beyond the valid contiguous prefix."))

(defun %unimplemented (handle operation)
  "Report that HANDLE implements nothing for OPERATION."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of handle))
         :operation operation))

;;; ---------------------------------------------------------------------------
;;; Reading
;;; ---------------------------------------------------------------------------

(defgeneric session-handle-read (handle &key offset length signal)
  (:documentation
   "Read a slice of the valid contiguous logical log.

The slice is a legal log prefix segment: a torn physical tail is never returned,
and repeated reads on this handle never observe an older state than a prior read.

OFFSET is the first logical event sequence number to include and defaults to
zero; LENGTH is the maximum number of events to answer and defaults to the rest of
the log.  An offset at or past the end answers an empty list.

The answer is `(:event-state :detached|:shared-frozen :events #(…))': whether the
event values are exclusively owned or shared only after deep freezing, plus the
events in a caller-owned outer vector.  Slicing preserves the producer's state
even when no events remain.")
  (:method ((handle session-handle) &key offset length signal)
    (declare (ignore offset length signal))
    (%unimplemented handle 'session-handle-read)))

(defun session-handle-read-result-event-state (result)
  "The ownership state of RESULT's event values.

`:DETACHED' when they are exclusively the caller's, `:SHARED-FROZEN' when the
producer shares them and they are frozen against every reader — see
EIKONAL.HARNESS.CORE.SESSION's SESSION-FROM-RESTORE for what a consumer may do with each."
  (getf result :event-state))

(defun session-handle-read-result-events (result)
  "RESULT's events, in a caller-owned outer vector."
  (getf result :events))

;;; ---------------------------------------------------------------------------
;;; Mutating
;;; ---------------------------------------------------------------------------

(defgeneric session-handle-append (handle events &key signal)
  (:documentation
   "Append a contiguous batch continuing the current logical end.

The first event's `seq' must equal the stored next sequence number, and committed
events are never rewritten.  Persistence is best-effort: on return the batch is
accepted, ordered, and visible to reads on this backend instance, but only a
resolved flush promises it survives a crash — a backend may buffer or batch
physical writes behind append.

Signals SESSION-READ-ONLY-ERROR on a read handle and
SESSION-OWNERSHIP-LOST-ERROR when write ownership is gone.")
  (:method ((handle session-handle) events &key signal)
    (declare (ignore events signal))
    (%unimplemented handle 'session-handle-append)))

(defgeneric session-handle-flush (handle &key signal)
  (:documentation
   "The durability barrier — the one operation that promises storage.

On return every acknowledged append is durable and the session is materialized
for other processes; an empty created session becomes durably listable here.
A caller that must survive a crash flushes; a backend whose append already
persists on return treats this as materialize-if-needed.

Signals SESSION-READ-ONLY-ERROR on a read handle.")
  (:method ((handle session-handle) &key signal)
    (declare (ignore signal))
    (%unimplemented handle 'session-handle-flush)))

(defgeneric session-handle-close (handle)
  (:documentation
   "Release the handle: a read handle frees local resources, and a write handle
completes pending durability and releases write ownership.

Idempotent and deliberately not cancellable — close itself drains durably, so a
caller that could cancel it would have no way to know whether the drain happened.
Every operation on a closed handle signals SESSION-HANDLE-CLOSED-ERROR, except
close itself, which does nothing the second time.")
  (:method ((handle session-handle))
    (%unimplemented handle 'session-handle-close)))
