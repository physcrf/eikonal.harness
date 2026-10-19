;;;; errors.lisp --- the refusals the PTY session seam authors on its own behalf
;;;;
;;;; Port of `TerminalError' in `terminal/terminal/src/index.ts', of
;;;; `TerminalBackendCleanupError' in `terminal/terminal/src/types.ts', and of the
;;;; two plain `throw new Error("…")' sites in the registry.  Upstream's
;;;; `TerminalError' carries a `TerminalErrorCode' and its eight codes are the
;;;; machine-routable refusals; the three bare `Error's carry no type at all, and
;;;; the composition sites throw an `AggregateError' whose message is the only
;;;; thing a caller can match.
;;;;
;;;; Five differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     The bare refusals carry no type upstream, so their classes are new
;;;;     information rather than a ported shape, and they get codes beside the
;;;;     eight the original names.  TERMINAL-ERROR-CODE is the programmatic tag,
;;;;     on the pattern SUBPROCESS-ERROR-CODE and SETTINGS-ERROR-CODE set, and no
;;;;     caller parses a report.  The base inherits the bare `error' for the reason
;;;;     SUBPROCESS/SUBPROCESS's file header gives, and is named for the module.
;;;;
;;;;   The composed failures are classes on a base of their own
;;;;     `AggregateError' is a platform class, so the four plural failures had no
;;;;     terminal-side type to port.  TERMINAL-AGGREGATE-ERROR carries the failures
;;;;     and each subclass names its own situation, which is what makes
;;;;     "a rollback failed" distinguishable from "a disposal failed" without
;;;;     reading a sentence.
;;;;   `TerminalBackendCleanupError' is a condition, not an aggregate
;;;;     It extends `AggregateError' upstream, but what it adds is the pair it was
;;;;     built from, and both halves are kept by name here; the aggregate's array
;;;;     and its `errors' access are the platform's, with no counterpart.
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs keeps that value in a slot
;;;;     and computes the report from it, which is the reading FS-LOCAL-ERROR and
;;;;     SUBPROCESS-EXECUTABLE-NOT-FOUND-ERROR settled on: one place a message can
;;;;     be wrong instead of two.
;;;;   One sentence is unreachable and is not given a class
;;;;     `reserveName' refuses a name already reserved by a spawn that has not
;;;;     published, with `PTY session name "X" is already being created'.  A
;;;;     synchronous SPAWN has no unpublished window to reserve against, so only
;;;;     the second sentence — the one about a published session — has a class
;;;;     here.  See INDEX.LISP's header.

(in-package #:eikonal.harness.terminal.terminal)

;;; ---------------------------------------------------------------------------
;;; The base conditions
;;; ---------------------------------------------------------------------------

(define-condition terminal-error (error)
  ((code :initarg :code :reader terminal-error-code))
  (:documentation
   "Base for every refusal the PTY session seam authors itself.

CODE is the stable machine-readable tag — `:NO-BACKEND', `:OWNER-NOT-LIVE',
`:SERVICE-DISPOSING' — and is what a caller routes on.  Every subclass reports
the wording the original threw, so a surface that renders this family renders
what it rendered before.

The original spells its codes `'NO_BACKEND'' and friends and this port spells
them keywords, which is the reading SUBPROCESS-ERROR-CODE and FS-LOCAL-ERROR-CODE
settled on; all eight of the original's names are present, one code per refusal.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (terminal-error-code condition)))))

(define-condition terminal-aggregate-error (terminal-error)
  ((failures :initarg :failures :reader terminal-aggregate-error-failures))
  (:documentation
   "Base for the failures that hold more than one cause.

The original composes these with `AggregateError', which carries an array of
causes and a message.  FAILURES is that array, in the order the original pushed
it: the cancellation or spawn failure first, then whatever the rollback or the
close added.")
  (:report (lambda (condition stream)
             (format stream "~{~a~^; ~}" (terminal-aggregate-error-failures condition)))))

(defun %unimplemented (object operation)
  "Report that OBJECT implements nothing for OPERATION.

Lives here rather than beside the members that signal it — VOCABULARY — because
this is the first component loaded, so both the session members and the operation
members can reach it."
  (error 'unimplemented-operation-error
         :object-class (class-name (class-of object))
         :operation operation))

(define-condition unimplemented-operation-error (terminal-error)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation
              :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "A member of the backend, session, or send-operation interface was called on a
provider that implements nothing for it.

Upstream those three are TypeScript interfaces, so a provider that omits a member
is a build failure rather than a runtime refusal; nothing is abstract in a
dynamically typed language, so the member is a generic function whose method on
the class refuses.  OBJECT-CLASS is the class the call reached and OPERATION is
the member's name, each interpolated exactly as the port interpolated it.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))

;;; ---------------------------------------------------------------------------
;;; The backend registry
;;; ---------------------------------------------------------------------------

(define-condition empty-terminal-backend-type-error (terminal-error)
  ()
  (:default-initargs :code :empty-backend-type)
  (:documentation
   "REGISTER-BACKEND was handed a provider whose type is empty.

The original throws a bare `Error' here and reads `backend.type.length', so an
absent type is a failure of its own kind there; here it is read as not being a
non-empty type, which is the same refusal.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "pty backend type must be non-empty"))))

(define-condition duplicate-backend-error (terminal-error)
  ((type :initarg :type :reader duplicate-backend-error-type))
  (:default-initargs :code :duplicate-backend)
  (:documentation
   "A backend is already registered for TYPE.

Backend types are unique for the whole service and not per effect scope, so a
second registration under a live type is refused rather than shadowing it.")
  (:report (lambda (condition stream)
             (format stream "a PTY backend named \"~a\" is already registered"
                     (duplicate-backend-error-type condition)))))

(define-condition no-backend-error (terminal-error)
  ((type :initarg :type :reader no-backend-error-type))
  (:default-initargs :code :no-backend)
  (:documentation
   "SPAWN named a backend type that no registered provider owns.

The service cannot substitute a provider, so the request is refused before an id
is minted or an owner cleanup is installed.")
  (:report (lambda (condition stream)
             (format stream "no PTY backend registered for \"~a\""
                     (no-backend-error-type condition)))))

;;; ---------------------------------------------------------------------------
;;; Session identity, ownership, and lifecycle
;;; ---------------------------------------------------------------------------

(define-condition empty-terminal-session-name-error (terminal-error)
  ()
  (:default-initargs :code :empty-session-name)
  (:documentation
   "SPAWN was asked for a named session with the empty name.

An absent name is the anonymous session and is not refused; an empty one is a
name the caller meant to supply.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "PTY session name must be non-empty"))))

(define-condition duplicate-name-error (terminal-error)
  ((name :initarg :name :reader duplicate-name-error-name))
  (:default-initargs :code :duplicate-name)
  (:documentation
   "The owner already has a published session under NAME.

Names are unique per owner and not per service, so another owner may hold the
same name.  The original also refuses a name a still-unpublished spawn of the
same owner reserved; see this file's header for why that half has no class.")
  (:report (lambda (condition stream)
             (format stream "PTY session name \"~a\" already exists for this owner"
                     (duplicate-name-error-name condition)))))

(define-condition owner-not-live-error (terminal-error)
  ((id :initarg :id :initform nil :reader owner-not-live-error-id))
  (:default-initargs :code :owner-not-live)
  (:documentation
   "The exact agent a spawn is fenced to is not the live owner of its id.

ID is the owner's id when the caller was an agent that could not be resolved and
NIL when an already-authorized owner stopped being live while its spawn was in
flight.  The two readings share the code upstream and are spelled differently
there, so the slot selects between the two sentences.")
  (:report (lambda (condition stream)
             (let ((id (owner-not-live-error-id condition)))
               (if id
                   (format stream "agent \"~a\" is not the registered PTY owner" id)
                   (format stream "PTY owner is no longer live"))))))

(define-condition foreign-session-error (terminal-error)
  ((id :initarg :id :reader foreign-session-error-id))
  (:default-initargs :code :foreign-session)
  (:documentation
   "A session exists under ID but belongs to a different agent.

Ownership is exact-object identity, so an agent that merely shares an id with the
owner is foreign.")
  (:report (lambda (condition stream)
             (format stream "PTY session ~a belongs to another agent"
                     (foreign-session-error-id condition)))))

(define-condition no-session-error (terminal-error)
  ((id :initarg :id :reader no-session-error-id))
  (:default-initargs :code :no-session)
  (:documentation
   "No published session is registered under ID.

A session that was closed is gone, so an operation against it reports this rather
than a stale snapshot.")
  (:report (lambda (condition stream)
             (format stream "unknown PTY session ~a"
                     (no-session-error-id condition)))))

(define-condition session-closing-error (terminal-error)
  ((id :initarg :id :reader session-closing-error-id))
  (:default-initargs :code :session-closing)
  (:documentation
   "START-SEND was called on a session whose backend close is running.

The original throws a bare `Error' here.  Refusing the send is what keeps a
teardown from racing a new interactive operation; the close itself is the
caller's, so this is not a reason to fail it.")
  (:report (lambda (condition stream)
             (format stream "PTY session ~a is closing"
                     (session-closing-error-id condition)))))

(define-condition send-active-error (terminal-error)
  ((id :initarg :id :reader send-active-error-id))
  (:default-initargs :code :send-active)
  (:documentation
   "The session already has an unsettled send operation.

Exactly one interactive send may be in flight per session, because the backend's
readiness observation belongs to the operation that owns the foreground.")
  (:report (lambda (condition stream)
             (format stream "PTY session ~a already has an active send"
                     (send-active-error-id condition)))))

(define-condition service-disposing-error (terminal-error)
  ()
  (:default-initargs :code :service-disposing)
  (:documentation
   "SPAWN reached a service whose teardown has begun.

Disposal refuses new sessions from the moment it starts rather than from the
moment it finishes, so a spawn cannot publish into a registry that is being
cleared.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "PTY service is disposing"))))

;;; ---------------------------------------------------------------------------
;;; Backend-side startup cleanup
;;; ---------------------------------------------------------------------------

(define-condition terminal-backend-cleanup-error (terminal-error)
  ((spawn-error :initarg :spawn-error
                :reader terminal-backend-cleanup-error-spawn-error)
   (cleanup-error :initarg :cleanup-error
                  :reader terminal-backend-cleanup-error-cleanup-error))
  (:default-initargs :code :backend-cleanup)
  (:documentation
   "A backend could not release what its unpublished setup had already acquired.

The backend that fails mid-setup reports both halves: SPAWN-ERROR is what went
wrong — the original setup failure or the cancellation that arrived — and
CLEANUP-ERROR is the failure that may leave backend-owned resources alive.  The
registry keeps CLEANUP-ERROR against the owner and reports it when that owner's
or the service's disposal runs, because only the backend knows what is left.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "PTY backend startup and cleanup both failed"))))

;;; ---------------------------------------------------------------------------
;;; Composed failures
;;; ---------------------------------------------------------------------------

(define-condition terminal-spawn-rollback-error (terminal-aggregate-error)
  ()
  (:default-initargs :code :spawn-rollback)
  (:documentation
   "An unpublished session's rollback failed while its spawn was already failing.

The original aggregates the two causes, so neither half is lost: the first failure
is why the session was never published and the second is why closing it did not
help.  A caller cancellation is reported as itself instead, because the caller's
own reason is the answer it asked for.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "PTY spawn and rollback both failed"))))

(define-condition terminal-pending-rollback-error (terminal-aggregate-error)
  ()
  (:default-initargs :code :pending-rollback)
  (:documentation
   "Disposal found backend cleanup failures a failed spawn had retained.

The original reports these when it aborts the still-pending spawns and learns
what their cleanups left behind; here they are what a spawn that failed while
reporting a cleanup failure left retained, so disposal reports them once and
forgets them.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "failed to roll back unpublished PTY setup"))))

(define-condition terminal-lifecycle-error (terminal-aggregate-error)
  ()
  (:default-initargs :code :lifecycle)
  (:documentation
   "A disposal could not reach quiescence.

The original aggregates everything the disposal found — a retained rollback
failure and the sessions that would not close — so one stuck session cannot hide
the rest.  Cleanup is best-effort either way: what the disposal could clear it
cleared before this was signalled.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "failed to clean up PTY lifecycle"))))

(define-condition terminal-close-error (terminal-aggregate-error)
  ()
  (:default-initargs :code :close-failed)
  (:documentation
   "One or more sessions could not be closed.

Every record is attempted before this is signalled, and a record that closed is
removed whether or not a sibling failed, so the count in the sentence is the
number of failures and not the size of the batch.")
  (:report (lambda (condition stream)
             (format stream "failed to close ~d PTY session(s)"
                     (length (terminal-aggregate-error-failures condition))))))
