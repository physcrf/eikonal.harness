;;;; index.lisp --- the owner-scoped persistent PTY registry
;;;;
;;;; Port of `packages/terminal/terminal/src/index.ts'.
;;;;
;;;; TERMINAL-SESSION-SERVICE is the seam's one implementation, registered as the
;;;; `terminals' service: backends own terminal mechanics while this service owns
;;;; ids, publication, authorization, and awaited cleanup.  A session belongs to
;;;; one exact agent, every operation is fenced to that owner, and disposal is the
;;;; only place a session's backend cleanup stops being the caller's problem.
;;;;
;;;; Six differences from the original:
;;;;
;;;;   Spawn is synchronous, so the unpublished-setup interleaving is gone
;;;;     `spawn' is async upstream and wraps the backend call in a reservation: a
;;;;     `pendingSpawns' entry holding an `AbortController' and a `settled'
;;;;     promise.  An owner disposal or a service disposal that lands while the
;;;;     backend is still starting aborts that controller and awaits the
;;;;     settlement, so the disposal can report what the backend's own cleanup
;;;;     left behind; and `reservedNames' keeps a name reserved against a spawn
;;;;     that has not published yet, which is what makes two same-named spawns of
;;;;     one owner collide before either of them exists.  A Common Lisp call
;;;;     cannot be interleaved, so there is no unpublished window to abort and no
;;;;     name to reserve against: SPAWN waits for the backend and answers, and the
;;;;     signal a backend receives is the caller's own rather than a fuse of it
;;;;     with a controller nothing can reach.  What survives of the reservation is
;;;;     the half that outlives the call — a backend that fails while reporting a
;;;;     cleanup failure leaves that failure RETAINED-CLEANUP-FAILURES, so
;;;;     HAS-OWNER-ACTIVITY keeps answering T and disposal is where it is finally
;;;;     reported.  Lookups and CACEL's join disappear for the same reason.
;;;;   A promise is its value, and a close is no longer joined
;;;;     `kill' answers true for a newly closed session and, when a close is
;;;;     already in flight, awaits that promise and answers false.  There is no
;;;;     promise here, and the only way a record is already closing is a reentrant
;;;;     call from inside its own backend close, so the answer is NIL immediately
;;;;     and means the same thing: this call did not newly close the session.  The
;;;;     `closing' flag survives for the part that is still observable — a send
;;;;     started against a closing session is refused, and a disposal that meets
;;;;     one leaves that record to the call that owns it.
;;;;   `TerminalSessionId' is not ported
;;;;     The original brands a registry-minted string with a phantom type and
;;;;     exports the brand function beside it.  A Common Lisp string needs no
;;;;     brand to be a string and there is no type checker to convince, so the
;;;;     brand and its function have no counterpart; an id is the `pty-N' text the
;;;;     registry minted.
;;;;   The `declare module' augmentation is not ported
;;;;     `interface Context { terminals: TerminalSessionService }' is a
;;;;     compile-time declaration with no runtime counterpart; a consumer resolves
;;;;     the service by +TERMINALS-SERVICE-NAME+.
;;;;   Owner cleanup failures are logged rather than rethrown
;;;;     The owner-cleanup effect runs on the owner's own scope, and the
;;;;     original's rejection reaches whoever disposed that scope.  CORDIS:FIBER-
;;;;     UNLOAD contains every disposer error and logs it, so a failure found while
;;;;     an owner's scope unwinds is recorded rather than propagated; the service's
;;;;     own disposal path still reports it, and that is the path the original's
;;;;     cases observe.
;;;;   The session registry is a list and the owner table is weak
;;;;     `sessions' is an insertion-ordered Map and publication order is what the
;;;;     order-sensitive members answer in, so it is a list here and a lookup walks
;;;;     it — over counts of one or two in practice.  `disposedOwners' is a
;;;;     `WeakSet' and is a weak-key hash table here, which is the same statement:
;;;;     an owner nothing else holds is not remembered.

(in-package #:eikonal.harness.native.terminal)

;;; ---------------------------------------------------------------------------
;;; What the registry holds
;;; ---------------------------------------------------------------------------

(defstruct (terminal-session-record
            (:constructor %make-terminal-session-record (id owner name type session)))
  "One published PTY session and the interaction currently in flight on it.

ACTIVE is the one send operation a session may have unsettled, retained so a
second START-SEND is refused while the first is still running.  CLOSING marks a
record whose backend close is running, which is what refuses a send against a
session already being torn down."
  (id nil :read-only t)
  (owner nil :read-only t)
  (name nil :read-only t)
  (type nil :read-only t)
  (session nil :read-only t)
  (active nil)
  (closing nil))

(defconstant +terminals-service-name+ 'terminals
  "The name the PTY registry registers under, as a context key.

The original names it with the string \"terminals\", which is the property a
consumer reaches.  See EIKONAL.HARNESS.CORE.AGENT's +AGENTS-SERVICE-NAME+ for why this port's
service names are symbols a consumer imports rather than strings it spells.")

(alexandria:define-constant +default-kill-reason+ "model request"
  :test #'equalp
  :documentation "What KILL records when its caller states no reason.")

(alexandria:define-constant +spawn-rollback-reason+ "PTY spawn rolled back"
  :test #'equalp
  :documentation "What an unpublished session is closed with when its spawn does not publish.")

(alexandria:define-constant +owner-disposed-reason+ "PTY owner disposed"
  :test #'equalp
  :documentation "What an owner's sessions are closed with when that owner's scope unwinds.")

(alexandria:define-constant +service-disposed-reason+ "PTY service disposed"
  :test #'equalp
  :documentation "What every remaining session is closed with when the service is disposed.")

;;; ---------------------------------------------------------------------------
;;; The service
;;; ---------------------------------------------------------------------------

(define-service terminal-session-service
    (:documentation
     "In-process registry for replaceable PTY backends and exact-Agent sessions.

A backend is registered for one effect scope and a session belongs to one exact
agent; every operation on a session is fenced to that owner, ids are minted here,
and disposal is where a session's backend cleanup stops being the caller's
problem.

BACKENDS is the registered providers in registration order, SESSIONS the published
records in publication order, RETAINED-CLEANUP-FAILURES the backend-reported
cleanup failures whose owner has not been disposed yet, OWNER-CLEANUPS the
disposer that closes one owner's sessions when that owner's scope unwinds,
DISPOSED-OWNERS the owners whose scope has already unwound, and DISPOSING whether
teardown has begun.

AGENTS is the live agent registry the ownership fence reads.  The source read
`ctx.get('agents')' from the root at every spawn; here the registry is a
constructor argument, so the service never resolves a sibling through the
framework.  A composition that supplies NIL keeps the source's `?.' reading: no
owner is live and every spawn is refused.

Unlike a widespread service this one is not abstract: it is the seam's only
implementation, and it serves whatever providers have registered backends.")
  ((backends :initform '() :accessor %backends)
   (sessions :initform '() :accessor %sessions)
   (retained-cleanup-failures :initform (make-hash-table :test #'eq)
                              :accessor %retained-cleanup-failures)
   (owner-cleanups :initform (make-hash-table :test #'eq)
                   :accessor %owner-cleanups)
   (disposed-owners :initform (make-hash-table :test #'eq :weakness :key)
                    :accessor %disposed-owners)
   (next-id :initform 0 :accessor %next-id)
   (disposing :initform nil :accessor %disposing)
   (agents :initarg :agents :initform nil
           :reader terminal-session-service-agents)
   (disposers :initform '() :accessor terminal-session-service-disposers)))

(defmethod activate ((service terminal-session-service))
  "Start SERVICE and reset the one-shot teardown flag.

The source installed its `disposeAll' teardown as a context effect in the
constructor.  A native service's teardown is DEACTIVATE, so ACTIVATE only clears
the disposal flag and the disposer list; a reload starts from a stopped registry
whose DEACTIVATE already closed every session."
  (setf (%disposing service) nil
        (terminal-session-service-disposers service) '())
  service)

(defmethod deactivate ((service terminal-session-service))
  "Dispose SERVICE: run every disposer, then close every session and owner cleanup.

Disposal refuses new sessions from the moment it starts, and every captured owner
cleanup still runs after the sessions are closed, so one stuck session cannot
orphan a backend or an owner's detacher.  Re-signals the aggregated lifecycle
failure, which is what the source's `disposeAll' rejection reaches the disposal
with."
  (let ((disposers (terminal-session-service-disposers service)))
    (setf (terminal-session-service-disposers service) '())
    (dolist (dispose (reverse disposers))
      (funcall dispose)))
  (%dispose-all service))

;;; ---------------------------------------------------------------------------
;;; The backend registry
;;; ---------------------------------------------------------------------------

(defun terminal-register-backend (service backend)
  "Register BACKEND's type for SERVICE's effect scope.

Answers the disposer that removes exactly this contribution, so a contribution
replaced under the same type is left alone: the disposer removes the entry only
while it is still BACKEND itself.  Signals DUPLICATE-BACKEND-ERROR when the type
is already registered, which is a service-wide fact and not a per-scope one."
  (let ((type (terminal-backend-type backend)))
    (unless (and type (plusp (length type)))
      (error 'empty-terminal-backend-type-error))
    (when (%backend-for service type)
      (error 'duplicate-backend-error :type type))
    (setf (%backends service) (append (%backends service) (list backend)))
    (lambda ()
      (when (eq (%backend-for service type) backend)
        (setf (%backends service)
              (remove-if (lambda (candidate) (eq candidate backend))
                         (%backends service)))))))

(defun terminal-list-backends (service)
  "Answer the registered backend types, in registration order.

A fresh list, so a caller that sorts it does not reorder the registry."
  (mapcar #'terminal-backend-type (%backends service)))

;;; ---------------------------------------------------------------------------
;;; Publication
;;; ---------------------------------------------------------------------------

(defun terminal-spawn (service owner request &optional signal)
  "Create and publish one owner-scoped session, and answer its spawn result.

OWNER is the exact registered agent that will own access and cleanup, REQUEST is
`(:TYPE … [:NAME …] [:CWD …])', and SIGNAL is a EIKONAL.HARNESS.UTIL.TIMEOUT:ABORT-SIGNAL that
cancels the setup, or NIL.

The session is not published until the backend has answered it and the owner has
been found still live, so a failure after the backend started closes the
unpublished session with the rollback reason before this signals.  When that
rollback fails too, both causes are reported rather than the first alone, unless
the caller had already cancelled — a caller that cancelled asked for its own
reason and nothing else.

Signals NO-BACKEND-ERROR, EMPTY-TERMINAL-SESSION-NAME-ERROR,
DUPLICATE-NAME-ERROR, OWNER-NOT-LIVE-ERROR, SERVICE-DISPOSING-ERROR, the caller's
own cancellation reason, or whatever the backend signalled."
  (%assert-active service)
  (%throw-if-aborted signal)
  (%ensure-owner-cleanup service owner)
  (let* ((type (terminal-spawn-request-type request))
         (backend (%backend-for service type)))
    (unless backend
      (error 'no-backend-error :type type))
    (let ((name (terminal-spawn-request-name request)))
      (when (and name (zerop (length name)))
        (error 'empty-terminal-session-name-error))
      (when (and name (%published-name-p service owner name))
        (error 'duplicate-name-error :name name))
      (let ((id (format nil "pty-~d" (incf (%next-id service))))
            (session nil)
            (cleanup-failure nil))
        (labels ((fail (condition)
                   "Roll back the unpublished session, then report the failure.

CONDITION is what the spawn signalled, and CLEANUP-FAILURE is left holding the
failure that has to outlive this call — the backend's own cleanup failure, or the
rollback this adds when the rollback fails too."
                   (let ((rollback-failure nil))
                     (when (and session (not (%published-p service id)))
                       (handler-case
                           (terminal-backend-session-close
                            session +spawn-rollback-reason+)
                         (error (close-error)
                           (setf rollback-failure close-error
                                 cleanup-failure close-error))))
                     (let ((cancelled (and signal (abort-signal-aborted-p signal)))
                           (failure condition))
                       (when cancelled
                         (setf failure (abort-signal-reason signal)))
                       (if (and rollback-failure (not cancelled))
                           (error 'terminal-spawn-rollback-error
                                  :failures (list failure rollback-failure))
                           (error failure))))))
          (unwind-protect
               (handler-case
                   (progn
                     (setf session
                           (terminal-backend-spawn
                            backend
                            (%backend-spawn-spec id owner request signal)))
                     ;; The backend may have observed the cancellation itself;
                     ;; the publish decision belongs to the state at this point.
                     (%throw-if-aborted signal)
                     (when (%disposing service)
                       (error 'service-disposing-error))
                     (unless (%live-owner-p service owner)
                       (error 'owner-not-live-error))
                     (let ((record (%make-terminal-session-record
                                    id owner name type session)))
                       (setf (%sessions service)
                             (append (%sessions service) (list record)))
                       (%snapshot record
                                  (terminal-backend-session-motd session))))
                 (terminal-backend-cleanup-error (condition)
                   (setf cleanup-failure
                         (terminal-backend-cleanup-error-cleanup-error condition))
                   (fail condition))
                 (error (condition) (fail condition)))
            (when cleanup-failure
              (%retain-cleanup-failure service owner cleanup-failure))))))))

(defun terminal-has-owner-activity (service owner)
  "Whether OWNER has a published session or an unreported cleanup failure.

Answers T across the whole spawn-to-close interval, and stays T after a failed
spawn whose backend could not release what it acquired, because that owner still
owns live resources the service intends to report."
  (or (and (gethash owner (%retained-cleanup-failures service)) t)
      (and (some (lambda (record) (eq (terminal-session-record-owner record) owner))
                 (%sessions service))
           t)))

;;; ---------------------------------------------------------------------------
;;; Interaction
;;; ---------------------------------------------------------------------------

(defun terminal-start-send (service owner id request)
  "Start one exclusive interactive send on OWNER's session ID, and answer it.

Answers the live TERMINAL-SEND-OPERATION for a caller to read, cancel, or await.
Signals SESSION-CLOSING-ERROR when the session is already being closed, and
SEND-ACTIVE-ERROR when the previous operation has not settled."
  (let ((record (%expect-owned service owner id)))
    (when (terminal-session-record-closing record)
      (error 'session-closing-error :id id))
    (let ((active (terminal-session-record-active record)))
      (when (and active (not (terminal-send-operation-settled-p active)))
        (error 'send-active-error :id id)))
    (let ((operation (terminal-backend-session-start-send
                      (terminal-session-record-session record) request)))
      ;; A settled operation is replaced rather than cleared, which is what the
      ;; original's `done.then(…)' continuation would have done by the time the
      ;; next send arrives.
      (setf (terminal-session-record-active record) operation)
      operation)))

(defun terminal-read (service owner id &optional (request '()))
  "Answer one bounded scrollback page from OWNER's session ID.

REQUEST is `([:OFFSET N] [:COUNT N])'; the defaults are the backend's."
  (terminal-backend-session-read
   (terminal-session-record-session (%expect-owned service owner id))
   request))

(defun terminal-signal (service owner id signal)
  "Deliver SIGNAL to OWNER's session ID's foreground process group.

Answers the TERMINAL-SIGNAL-RESULT naming the group that received it.  SIGNAL is
one of +TERMINAL-SIGNALS+."
  (terminal-backend-session-signal
   (terminal-session-record-session (%expect-owned service owner id))
   signal))

(defun terminal-kill (service owner id &optional (reason +default-kill-reason+))
  "Close OWNER's session ID and remove it once the backend is quiescent.

Answers T for a session this call closed and NIL when the record was already
closing.  A backend failure leaves the session published and its closing mark
cleared, so the caller may retry, and the failure is signalled rather than
reported as a closed session."
  (let ((record (%expect-owned service owner id)))
    (when (terminal-session-record-closing record)
      (return-from terminal-kill nil))
    (setf (terminal-session-record-closing record) t)
    (handler-case
        (progn
          (terminal-backend-session-close (terminal-session-record-session record)
                                          reason)
          (%forget-session service record)
          t)
      (error (condition)
        (setf (terminal-session-record-closing record) nil)
        (error condition)))))

(defun terminal-list (service owner)
  "Answer owner-visible snapshots of OWNER's sessions, in publication order."
  (loop for record in (%sessions service)
        when (eq (terminal-session-record-owner record) owner)
          collect (%snapshot record)))

;;; ---------------------------------------------------------------------------
;;; Ownership
;;; ---------------------------------------------------------------------------

(defun %assert-active (service)
  "Refuse an operation against a service whose teardown has begun."
  (when (%disposing service)
    (error 'service-disposing-error)))

(defun %throw-if-aborted (signal)
  "Signal SIGNAL's reason when it has already aborted, or answer NIL.

The original's `signal?.throwIfAborted()'.  A signal that carried no reason still
has to become a condition, so its rendering is signalled in that case."
  (when signal
    (when (abort-signal-aborted-p signal)
      (let ((reason (abort-signal-reason signal)))
        (if (typep reason 'condition)
            (error reason)
            (error "~a" reason))))))

(defun %live-owner-p (service owner)
  "Whether OWNER is a live owner this service may fence a session to.

Answers NIL once OWNER's scope has unwound, and NIL when the agents registry no
longer holds this exact object under OWNER's id.

The registry is the constructor-injected AGENTS instance.  The source read it from
the root context at every spawn; here the composition hands it in, so the service
does not resolve a sibling through the framework and a composition that supplies
NIL keeps the source's `?.' reading — no owner is live."
  (and (not (gethash owner (%disposed-owners service)))
       (let ((registry (terminal-session-service-agents service)))
         (and registry (eq (agent-registry-get registry (agent-id owner)) owner)))))

(defun %ensure-owner-cleanup (service owner)
  "Refuse a non-live OWNER, and install OWNER's cleanup effect once.

The effect belongs to OWNER's own scope, so an owner that unwinds takes its
sessions with it; the disposer is remembered so a second spawn does not install a
second one."
  (unless (%live-owner-p service owner)
    (error 'owner-not-live-error :id (agent-id owner)))
  (when (gethash owner (%owner-cleanups service))
    (return-from %ensure-owner-cleanup nil))
  (setf (gethash owner (%owner-cleanups service))
        (cordis:context-effect
         (agent-ctx owner)
         (lambda ()
           (lambda ()
             (setf (gethash owner (%disposed-owners service)) t)
             (remhash owner (%owner-cleanups service))
             (%dispose-owned service owner)))
         "pty.ownerCleanup()")))

;;; ---------------------------------------------------------------------------
;;; Publication bookkeeping
;;; ---------------------------------------------------------------------------

(defun %backend-for (service type)
  "The backend registered for TYPE, or NIL."
  (find type (%backends service) :key #'terminal-backend-type :test #'equal))

(defun %session-record (service id)
  "The published record registered under ID, or NIL."
  (find id (%sessions service) :key #'terminal-session-record-id :test #'equal))

(defun %published-p (service id)
  "Whether a session is published under ID."
  (and (%session-record service id) t))

(defun %forget-session (service record)
  "Remove exactly RECORD from the published sessions."
  (setf (%sessions service) (remove record (%sessions service) :test #'eq))
  nil)

(defun %published-name-p (service owner name)
  "Whether OWNER already has a published session named NAME."
  (and (some (lambda (record)
               (and (eq (terminal-session-record-owner record) owner)
                    (equal (terminal-session-record-name record) name)))
             (%sessions service))
       t))

(defun %expect-owned (service owner id)
  "The published record named ID, which must belong to OWNER.

Signals NO-SESSION-ERROR when no session is published under ID and
FOREIGN-SESSION-ERROR when the published one belongs to another agent; ownership
is exact-object identity, so an agent that merely shares an id is foreign."
  (let ((record (%session-record service id)))
    (unless record
      (error 'no-session-error :id id))
    (unless (eq (terminal-session-record-owner record) owner)
      (error 'foreign-session-error :id id))
    record))

(defun %backend-spawn-spec (id owner request signal)
  "The spec a backend receives for ID, including only what REQUEST stated.

An absent name, directory, or signal is the absence of the member rather than a
member holding NIL, which is the reading SPAWN-SPEC-ENV and its siblings settled
on for the same reason: a plist has one way to say the caller stated nothing."
  (append (list :session-id id
                :owner owner
                :type (terminal-spawn-request-type request))
          (when (terminal-spawn-request-name request)
            (list :name (terminal-spawn-request-name request)))
          (when (terminal-spawn-request-cwd request)
            (list :cwd (terminal-spawn-request-cwd request)))
          (when signal
            (list :signal signal))))

(defun %snapshot (record &optional (motd nil motd-p))
  "RECORD's owner-visible snapshot, with MOTD appended when one was supplied.

A member the record does not carry is omitted rather than set to NIL, because the
original spreads it conditionally and a caller distinguishes `pid: undefined'
from `pid: 123' by the member's presence."
  (let ((session (terminal-session-record-session record)))
    (append (list :session-id (terminal-session-record-id record))
            (when (terminal-session-record-name record)
              (list :name (terminal-session-record-name record)))
            (list :type (terminal-session-record-type record))
            (when (terminal-backend-session-pid session)
              (list :pid (terminal-backend-session-pid session)))
            (list :status (terminal-backend-session-status session))
            (when motd-p
              (list :motd motd)))))

(defun %retain-cleanup-failure (service owner failure)
  "Keep FAILURE against OWNER until OWNER's or the service's disposal reports it.

This is what a reservation leaves behind in the port: the original keeps the
unpublished spawn itself, whose only remaining content is this failure."
  (setf (gethash owner (%retained-cleanup-failures service))
        (append (gethash owner (%retained-cleanup-failures service))
                (list failure))))

;;; ---------------------------------------------------------------------------
;;; Disposal
;;; ---------------------------------------------------------------------------

(defun %collect-retained-cleanup-failures (service owner)
  "Answer and forget the cleanup failures retained against OWNER, or against all.

The original reaches this by aborting the still-pending spawns and reading what
each of them recorded; with no spawn to abort, the record is the whole of it.
Signals TERMINAL-PENDING-ROLLBACK-ERROR when there was anything to report, so a
disposal that finds resources it cannot account for does not look clean."
  (let ((failures '()))
    (if owner
        (let ((retained (gethash owner (%retained-cleanup-failures service))))
          (remhash owner (%retained-cleanup-failures service))
          (setf failures retained))
        (progn
          (maphash (lambda (each retained)
                     (declare (ignore each))
                     (setf failures (append failures retained)))
                   (%retained-cleanup-failures service))
          (clrhash (%retained-cleanup-failures service))))
    (when failures
      (error 'terminal-pending-rollback-error :failures failures))))

(defun %close-records (service records reason)
  "Close every RECORD in RECORDS, and report the ones that would not close.

Every record is attempted before anything is signalled, and a record that closed
is removed whether or not a sibling failed; a record that did not close keeps its
place and loses its closing mark, so a later attempt may retry it.  A record whose
close is already running is left to the call that owns it, because this port has
no promise to join."
  (let ((failures '()))
    (dolist (record records)
      (unless (terminal-session-record-closing record)
        (setf (terminal-session-record-closing record) t)
        (handler-case
            (progn
              (terminal-backend-session-close
               (terminal-session-record-session record) reason)
              (%forget-session service record))
          (error (condition)
            (setf (terminal-session-record-closing record) nil)
            (push condition failures)))))
    (when failures
      (error 'terminal-close-error :failures (nreverse failures)))))

(defun %abort-and-close (service owner close-reason)
  "Report OWNER's retained cleanup failures, then close OWNER's sessions.

OWNER NIL means every owner, which is what a service disposal does.  Both halves
run whatever the other found, and the two are composed into
TERMINAL-LIFECYCLE-ERROR so one stuck session cannot hide the other."
  (let ((failures '()))
    (handler-case (%collect-retained-cleanup-failures service owner)
      (error (condition) (push condition failures)))
    (let ((records (if owner
                       (remove-if-not (lambda (record)
                                        (eq (terminal-session-record-owner record)
                                            owner))
                                      (%sessions service))
                       (copy-list (%sessions service)))))
      (handler-case (%close-records service records close-reason)
        (error (condition) (push condition failures))))
    (when failures
      (error 'terminal-lifecycle-error :failures (nreverse failures)))))

(defun %dispose-owned (service owner)
  "Close every session OWNER owns and report what could not be released."
  (%abort-and-close service owner +owner-disposed-reason+))

(defun %dispose-all (service)
  "Dispose SERVICE: close every session, then every owner's cleanup.

Teardown is best-effort.  A close failure still clears the backend registry, the
retained failures, and the owner-cleanup table before the aggregated error
propagates, and every captured owner cleanup still runs, so one stuck session
cannot orphan a backend, a retained failure, or an owner's detacher."
  (setf (%disposing service) t)
  (unwind-protect
       (%abort-and-close service nil +service-disposed-reason+)
    (setf (%backends service) '())
    (clrhash (%retained-cleanup-failures service))
    (let ((cleanups '())
          (failure nil))
      (maphash (lambda (owner cleanup)
                 (declare (ignore owner))
                 (push cleanup cleanups))
               (%owner-cleanups service))
      (clrhash (%owner-cleanups service))
      ;; Every captured cleanup runs, because each one owns a different owner's
      ;; sessions; the first failure is the one reported, which is what waiting
      ;; on all of them and rethrowing the first rejection amounts to.
      (dolist (cleanup (nreverse cleanups))
        (handler-case (funcall cleanup)
          (error (condition) (unless failure (setf failure condition)))))
      (when failure
        (error failure)))))
