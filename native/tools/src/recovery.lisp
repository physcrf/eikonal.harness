;;;; recovery.lisp --- the restarts a failed tool call and a refused approval offer
;;;;
;;;; The rest of this system reports a failed body as a value: DISPATCH-TOOL-BODY
;;;; catches every error and turns it into the canonical `isError' result.  That is
;;;; the right durable answer, but it is not the whole of what a Lisp condition
;;;; system is for.  A host often knows something the pipeline does not — that a
;;;; failure is transient, that a cached value is good enough, that the user has
;;;; just widened the sandbox policy — and the pipeline should let it act on that
;;;; knowledge without taking the body's error apart by message.
;;;;
;;;; This file is that seam.  A tool body failure first SIGNALS TOOL-CALL-FAILED,
;;;; a plain condition, from inside the dynamic extent of three restarts:
;;;;
;;;;   RETRY-TOOL-CALL     run the body again, up to *MAX-TOOL-RETRY-ATTEMPTS*
;;;;   CONTINUE-TOOL-CALL  accept a handler-supplied value as the body's answer
;;;;   ABORT-TOOL-CALL     end the call with a structured failure of the handler's own
;;;;
;;;; A refusal from the approval channel signals TOOL-APPROVAL-REFUSED with three
;;;; more restarts (RETRY-APPROVAL, ACCEPT-APPROVAL, DENY-APPROVAL).
;;;;
;;;; The signal is a CONDITION, not an ERROR.  That distinction is the point: a
;;;; handler that knows nothing about recovery simply returns, the signal returns,
;;;; and the canonical error result is produced exactly as before.  A handler that
;;;; does know invokes a restart and transfers control.  No policy is installed by
;;;; default, because an automatic retry of a tool with side effects is a decision
;;;; only the composition can make.
;;;;
;;;; Usage, from a host that treats one family of failures as transient:
;;;;
;;;;   (handler-bind ((tool-call-failed
;;;;                    (lambda (condition)
;;;;                      (when (transient-p (tool-call-failed-cause condition))
;;;;                        (retry-tool-call "transient transport failure")))))
;;;;     (tool-runtime-execute registry input))
;;;;
;;;; The same shape, with TOOL-APPROVAL-REFUSED, lets a host re-ask after the
;;;; user changes a policy, or answer a question a channel cannot.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; Limits
;;; ---------------------------------------------------------------------------

(defparameter *max-tool-retry-attempts* 1
  "How many times RETRY-TOOL-CALL may re-run one body before it gives up.

The initial invocation is not counted, so the default allows one retry and two
body invocations.  A retry can repeat side effects, which is why the default is
one and why nothing installs a retrying handler on its own.")

(defparameter *max-approval-retries* 1
  "How many times RETRY-APPROVAL may ask again before it answers the last outcome.

The initial question is not counted.  Re-asking is cheap but not free — every
question is audited — so the default allows one retry.")

;;; ---------------------------------------------------------------------------
;;; The conditions a handler sees
;;; ---------------------------------------------------------------------------

(define-condition tool-call-failed (condition)
  ((cause :initarg :cause :reader tool-call-failed-cause)
   (exec :initarg :exec :reader tool-call-failed-exec)
   (attempt :initarg :attempt :reader tool-call-failed-attempt))
  (:documentation
   "A tool body signalled an error; the recovery restarts are now available.

CAUSE is the original condition, kept whole so a handler can route on its class
and code instead of parsing the rendered text.  EXEC is the execution plist the
body ran under, and ATTEMPT is zero for the first invocation.

This is signalled with SIGNAL, never ERROR: an unhandled TOOL-CALL-FAILED means
\"produce the canonical error result\", which is exactly what happened before this
file existed.")
  (:report (lambda (condition stream)
             (format stream "tool call failed on attempt ~d: ~a"
                     (tool-call-failed-attempt condition)
                     (tool-call-failed-cause condition)))))

(define-condition tool-approval-refused (condition)
  ((outcome :initarg :outcome :reader tool-approval-refused-outcome)
   (tool-name :initarg :tool-name :reader tool-approval-refused-tool-name)
   (call-id :initarg :call-id :initform nil :reader tool-approval-refused-call-id)
   (attempt :initarg :attempt :reader tool-approval-refused-attempt))
  (:documentation
   "The approval channel declined to grant a call; its restarts are now available.

OUTCOME is one of :REJECTED, :CANCELLED, or :UNAVAILABLE — the three non-grants,
each with the reason the pipeline would otherwise render.  A grant does not
signal: there is nothing to recover from.")
  (:report (lambda (condition stream)
             (format stream "approval for tool ~s was ~(~a~) on attempt ~d"
                     (tool-approval-refused-tool-name condition)
                     (tool-approval-refused-outcome condition)
                     (tool-approval-refused-attempt condition)))))

(define-condition tool-retry-exhausted-error (harness.error)
  ((tool-name :initarg :tool-name :reader tool-retry-exhausted-error-tool-name)
   (attempts :initarg :attempts :reader tool-retry-exhausted-error-attempts))
  (:default-initargs :code "TOOL_RETRY_EXHAUSTED")
  (:documentation
   "RETRY-TOOL-CALL was invoked after the retry budget was already spent.

Answers through the same durable failed-result shape as any other tool failure,
so a model sees a stable code rather than a retry loop.")
  (:report (lambda (condition stream)
             (format stream "tool ~s still failed after ~d attempts"
                     (tool-retry-exhausted-error-tool-name condition)
                     (tool-retry-exhausted-error-attempts condition)))))

(define-condition tool-recovery-aborted-error (harness.error)
  ()
  (:default-initargs :code "TOOL_RECOVERY_ABORTED")
  (:documentation
   "A recovery handler ended a failed tool call with ABORT-TOOL-CALL.

MESSAGE is the sentence the handler supplied and CODE is its machine-readable
tag; both ride the canonical result so the model can route on them.")
  (:report (lambda (condition stream)
             (write-string (harness.error.message condition) stream))))

(define-condition tool-recovery-unavailable-error (harness.error)
  ((restart :initarg :restart :reader tool-recovery-unavailable-error-restart))
  (:default-initargs :code "TOOL_RECOVERY_UNAVAILABLE")
  (:documentation
   "One of the recovery functions was called outside its restart's extent.

That is a host bug — a handler invoking RETRY-TOOL-CALL from a different thread,
or after the call already settled — so it is an ERROR rather than a no-op.")
  (:report (lambda (condition stream)
             (format stream "no ~s restart is active here"
                     (tool-recovery-unavailable-error-restart condition)))))

;;; ---------------------------------------------------------------------------
;;; Invoking the restarts
;;; ---------------------------------------------------------------------------

(defun %find-tool-restart (name)
  "NAME's active restart, or a TOOL-RECOVERY-UNAVAILABLE-ERROR."
  (or (find-restart name)
      (error 'tool-recovery-unavailable-error
             :restart name
             :message (format nil "no ~s restart is active here" name))))

(defun retry-tool-call (&optional reason)
  "Re-run the failed tool body, at most *MAX-TOOL-RETRY-ATTEMPTS* times.

REASON is for the host's own diagnostics; the pipeline does not render it.  Call
this from a handler for TOOL-CALL-FAILED."
  (invoke-restart (%find-tool-restart 'retry-tool-call) reason))

(defun continue-tool-call (value)
  "Accept VALUE as the failed tool body's answer.

VALUE goes through the same success projection and rendering as a value the body
returned, so a cached or reconstructed answer gets the tool's declared output
shape.  Call this from a handler for TOOL-CALL-FAILED."
  (invoke-restart (%find-tool-restart 'continue-tool-call) value))

(defun abort-tool-call (&optional (message "tool call aborted by a recovery handler")
                                  (code "TOOL_RECOVERY_ABORTED"))
  "End the failed tool call with MESSAGE and CODE, without running the body again.

The result is the canonical failed result, carrying CODE as its structured error
code.  Call this from a handler for TOOL-CALL-FAILED."
  (invoke-restart (%find-tool-restart 'abort-tool-call) message code))

(defun retry-approval ()
  "Ask the approval channel again, at most *MAX-APPROVAL-RETRIES* times.

Call this from a handler for TOOL-APPROVAL-REFUSED, typically after the user has
changed the policy that produced the refusal."
  (invoke-restart (%find-tool-restart 'retry-approval)))

(defun deny-approval ()
  "Settle the refused call as denied without asking again.

Call this from a handler for TOOL-APPROVAL-REFUSED when the host wants the
canonical denial result rather than the reason the channel gave."
  (invoke-restart (%find-tool-restart 'deny-approval)))

(defun request-approval (&optional (decision :allowed-once))
  "Answer the refused call with DECISION without asking the channel again.

DECISION is the approval outcome to use; `:ALLOWED-ONCE' is the only grant.
Call this from a handler for TOOL-APPROVAL-REFUSED when the host already knows
what the user would answer."
  (invoke-restart (%find-tool-restart 'request-approval) decision))

;;; ---------------------------------------------------------------------------
;;; The default policy
;;; ---------------------------------------------------------------------------

(defun retry-declared-tool-failure (condition exec)
  "Retry CONDITION when EXEC's tool declared this failure retryable.

CONDITION is the original body failure, not the TOOL-CALL-FAILED wrapper: the
registry calls this policy before it signals, so a predicate sees exactly what the
body raised.

This is the registry's default recovery policy.  It is deliberately narrow: a
tool opts in with DEFINE-TOOL's `:retryable' member, either T or a predicate over
the original condition, and nothing else is retried automatically.  A policy
that wants a different rule replaces the registry's with
`(setf (tool-runtime-recovery-policy registry) ...)', including NIL to disable
automatic recovery entirely.

A predicate that signals is treated as a decline: the replacement must never
replace the tool's own failure with the predicate's."
  (let ((declaration (execution-retryable exec)))
    (when (and declaration
               ;; Invalid arguments are deterministic: the same call would be
               ;; refused identically, so a retry only burns the budget.
               (not (typep condition 'tool-args-error)))
      (let ((retryable-p
              (if (eq declaration t)
                  t
                  (handler-case (funcall declaration condition)
                    (error () nil)))))
        (when retryable-p
          (retry-tool-call "the tool declared this failure retryable"))))))
