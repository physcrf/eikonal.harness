;;;; errors.lisp --- the refusals the goal module authors itself
;;;;
;;;; Port of the `throw new Error(…)' sites in `goal/goal/src/{runtime,fold,index}.ts'.
;;;; Upstream's domain errors are `GoalError extends HarnessError', one class with a
;;;; code; the fold and the projection reach for bare `Error'.  Nine families are
;;;; modelled here on the same harness base, so a caller routes on
;;;; GOAL-ERROR-CODE exactly as it routes on HARNESS-ERROR-CODE.
;;;;
;;;; Differences from the original:
;;;;
;;;;   One class per code, on the harness base
;;;;     Every refusal upstream is one `GoalError' whose code string is the only
;;;;     distinction.  A class per code makes the distinction a type, which the
;;;;     port's other modules do too, while the harness base keeps the cause chain
;;;;     and the code slot a consumer already knows.
;;;;   A message is built at the throw site
;;;;     Upstream's messages are template literals that interpolate the values
;;;;     that made the refusal necessary, and no caller parses one.  Interpolating
;;;;     at the throw site keeps the two readable apart with nothing to keep in
;;;;     sync; the class exists to carry the code.
;;;;   The fold's failures are plain conditions with a message
;;;;     `fold.ts' throws bare `Error's, and the projection turns each into the
;;;;     `failure' text of its state rather than letting it escape.  A plain
;;;;     condition carrying the message is what that path reads, so it takes no
;;;;     harness code to route on.

(in-package #:eikonal.harness.goal.goal)

;;; ---------------------------------------------------------------------------
;;; The domain refusals
;;; ---------------------------------------------------------------------------

(define-condition goal-error (harness-error)
  ()
  (:default-initargs :message nil)
  (:documentation
   "Base for every goal refusal that reaches a caller.

CODE, inherited from HARNESS-ERROR, is the stable machine-readable tag
(`GOAL_NOT_FOUND', `GOAL_STALE_REVISION', …).  MESSAGE defaults to NIL so a class
that names the refusal through its code alone reports the code; a class whose
message is built at the throw site always supplies one.")
  (:report (lambda (condition stream)
             (let ((message (harness-error-message condition)))
               (if message
                   (write-string message stream)
                   (write-string (harness-error-code condition) stream))))))

(defun goal-error-code (condition)
  "CONDITION's stable machine-readable code.

The slot and its reader are HARNESS-ERROR's; this is the exported spelling the
rest of the goal module and its consumers use."
  (harness-error-code condition))

(define-condition goal-agent-not-live-error (goal-error)
  ()
  (:default-initargs :code "GOAL_AGENT_NOT_LIVE")
  (:documentation
   "The caller passed an agent that is not the exact instance the registry holds
under that id, so there is no session whose goal could be read or changed."))

(define-condition goal-not-found-error (goal-error)
  ()
  (:default-initargs :code "GOAL_NOT_FOUND")
  (:documentation
   "The session carries no current goal, so the ref the caller holds names a goal
that was already cleared or was never created."))

(define-condition goal-already-exists-error (goal-error)
  ()
  (:default-initargs :code "GOAL_ALREADY_EXISTS")
  (:documentation
   "A goal is current and is not complete, so it must be cleared or resumed
rather than replaced by a fresh create."))

(define-condition goal-stale-revision-error (goal-error)
  ()
  (:default-initargs :code "GOAL_STALE_REVISION")
  (:documentation
   "The ref's id and revision do not match the current goal's, so the caller is
mutating a revision that has already been superseded."))

(define-condition goal-invalid-objective-error (goal-error)
  ()
  (:default-initargs :code "GOAL_INVALID_OBJECTIVE")
  (:documentation
   "The objective is not a string, or it is blank once trimmed, so there is no
human-requested completion to record."))

(define-condition goal-invalid-max-rounds-error (goal-error)
  ()
  (:default-initargs :code "GOAL_INVALID_MAX_ROUNDS")
  (:documentation
   "The round cap is not a positive safe integer, whether it came from the
deployment configuration or from a create or edit request."))

(define-condition goal-invalid-block-reason-error (goal-error)
  ()
  (:default-initargs :code "GOAL_INVALID_BLOCK_REASON")
  (:documentation
   "The blocker explanation has no lower-kebab-case code or no non-blank
human-readable message, so nothing routable or readable could be recorded."))

(define-condition goal-invalid-edit-error (goal-error)
  ()
  (:default-initargs :code "GOAL_INVALID_EDIT")
  (:documentation
   "An edit named neither an objective nor a round cap, so there is no
replacement field to apply."))

(define-condition goal-invalid-transition-error (goal-error)
  ()
  (:default-initargs :code "GOAL_INVALID_TRANSITION")
  (:documentation
   "The requested lifecycle transition is not legal from the current phase, the
goal is already armed, or its round budget is exhausted."))

;;; ---------------------------------------------------------------------------
;;; The fold's failures
;;; ---------------------------------------------------------------------------

(define-condition goal-fold-error (error)
  ((message :initarg :message :reader goal-fold-error-message))
  (:documentation
   "A decoded durable goal change is not well formed.

The strict decoder and the replay fold throw this; APPLY-GOAL-PROJECTION contains
it and records the message as the state's `failure', so it reaches a caller as
text rather than as a condition.")
  (:report (lambda (condition stream)
             (write-string (goal-fold-error-message condition) stream))))

;;; ---------------------------------------------------------------------------
;;; The service's refusals
;;; ---------------------------------------------------------------------------

(define-condition goal-replay-failure-error (error)
  ((message :initarg :message :reader goal-replay-failure-error-message))
  (:documentation
   "The durable goal stream retained a replay failure, so the current goal cannot
be trusted.

The message is the withheld failure text verbatim, which is what the original
throws when it re-raises `state.failure'.")
  (:report (lambda (condition stream)
             (write-string (goal-replay-failure-error-message condition) stream))))

(define-condition goal-projection-missing-error (error)
  ()
  (:documentation
   "The `goal' projection is not registered, so the service has no durable state
to read.  This is the shape a disposed service leaves behind.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "goal projection is not registered" stream))))
