;;;; recovery-policy.lisp --- who decides what a failed tool call does next.
;;;;
;;;; RECOVERY.LISP gives a failed body three restarts (retry / continue / abort) and
;;;; signals TOOL-CALL-FAILED before producing the canonical error result.  Nothing
;;;; installs a policy: an unhandled signal means "fail fast", which is the old
;;;; behaviour.  This file is the opt-in层 a turn-level host uses to say what it
;;;; wants instead:
;;;;
;;;;   :fail-fast        decline every signal (the default; nothing changes)
;;;;   :retry-transient  retry transport/ timeouts up to MAX-ATTEMPTS, then fail
;;;;   :interactive      hand the condition to the debugger (restarts still live)
;;;;
;;;; The decision is a generic function over the condition, so a deployment adds a
;;;; policy by defining a method, not by adding another case to a dispatcher.

(in-package #:eikonal.harness.native.tools)

;;; ---------------------------------------------------------------------------
;;; Policy classes
;;; ---------------------------------------------------------------------------

(defclass recovery-policy ()
  ()
  (:documentation
   "Base class: DECIDE-TOOL-RECOVERY / DECIDE-APPROVAL-RECOVERY answer what to do.

A method answers one of NIL (decline; the pipeline's canonical result stands),
:RETRY, (:CONTINUE VALUE) via two values, :ABORT, or :DEBUGGER."))

(defclass fail-fast-policy (recovery-policy)
  ()
  (:documentation "Decline every signal: the pre-policy behaviour, bit for bit."))

(defclass retry-transient-policy (recovery-policy)
  ((max-attempts :initarg :max-attempts :initform 2 :reader policy-max-attempts))
  (:documentation
   "Retry failures whose cause is a transient transport/timeout condition.

MAX-ATTEMPTS counts body invocations including the first; the default 2 means one
retry.  The pipeline's own *MAX-TOOL-RETRY-ATTEMPTS* still bounds it from below."))

(defclass interactive-policy (recovery-policy)
  ()
  (:documentation
   "Call INVOKE-DEBUGGER with the condition so a developer can pick a restart.

Only for dev images: this blocks the turn until someone at the debugger answers."))

;;; ---------------------------------------------------------------------------
;;; Decisions
;;; ---------------------------------------------------------------------------

(defparameter +transient-tool-error-codes+
  '("TRANSPORT" "TRANSPORT_ERROR" "TIMEOUT" "CONNECTION_RESET"
    "PROVIDER_UNAVAILABLE" "RATE_LIMITED")
  "Machine-readable codes treated as transient by RETRY-TRANSIENT-POLICY.

The set is deliberately small and explicit: a policy that retries arbitrary
failures can repeat side effects.  A deployment with different transport codes
defines its own method on DECIDE-TOOL-RECOVERY.")

(defun transient-tool-failure-p (cause)
  "True when CAUSE looks like a transport/timeout failure rather than a bug."
  (let ((code (and cause
                   (handler-case (progn (eikonal.harness.native.llm:harness.error.code cause)) (error (condition) (declare (ignore condition)) nil)))))
    (and code (member code +transient-tool-error-codes+ :test #'string-equal))))

(defgeneric decide-tool-recovery (policy condition)
  (:documentation
   "Answer what the turn should do with a signalled TOOL-CALL-FAILED.

NIL declines (canonical failure result), :RETRY invokes RETRY-TOOL-CALL,
:ABORT invokes ABORT-TOOL-CALL, :DEBUGGER calls INVOKE-DEBUGGER.  Two values
`(:CONTINUE VALUE)' accept VALUE as the body's answer.")
  (:method ((policy recovery-policy) condition)
    (declare (ignore policy condition))
    nil))

(defgeneric decide-approval-recovery (policy condition)
  (:documentation
   "Answer what to do with a signalled TOOL-APPROVAL-REFUSED.

Same vocabulary as DECIDE-TOOL-RECOVERY; a policy that re-asks the user answers
:RETRY (RETRY-APPROVAL), one that supplies an outcome answers
`(:CONTINUE OUTCOME)'.")
  (:method ((policy recovery-policy) condition)
    (declare (ignore policy condition))
    nil))

(defmethod decide-tool-recovery ((policy retry-transient-policy) condition)
  (when (and (typep condition 'tool-call-failed)
             (< (tool-call-failed-attempt condition)
                (policy-max-attempts policy))
             (transient-tool-failure-p (tool-call-failed-cause condition)))
    :retry))

(defmethod decide-tool-recovery ((policy interactive-policy) condition)
  (declare (ignore condition))
  :debugger)

(defmethod decide-approval-recovery ((policy interactive-policy) condition)
  (declare (ignore condition))
  :debugger)

;;; ---------------------------------------------------------------------------
;;; The turn-level wrapper
;;; ---------------------------------------------------------------------------

(defun call-with-tool-recovery (policy function)
  "Call FUNCTION with POLICY installed for TOOL-CALL-FAILED / TOOL-APPROVAL-REFUSED.

The handler must be a HANDLER-BIND (not HANDLER-CASE): the restarts are established
around the signal inside the tool body, so the only way to invoke them is to run
inside that dynamic extent.  FUNCTION's return value is returned unchanged; a
declined signal falls through to the pipeline's canonical result."
  (handler-bind
      ((tool-call-failed
         (lambda (condition)
           (multiple-value-bind (action value)
               (decide-tool-recovery policy condition)
             (case action
               (:retry (retry-tool-call "recovery policy asked for a retry"))
               (:continue (continue-tool-call "recovery policy supplied a value"
                                              value))
               (:abort (abort-tool-call "recovery policy aborted the call"))
               (:debugger (invoke-debugger condition))
               (t nil)))))
       (tool-approval-refused
         (lambda (condition)
           (multiple-value-bind (action value)
               (decide-approval-recovery policy condition)
             (case action
               (:retry (retry-approval))
               (:continue (request-approval (or value :allowed-once)))
               (:deny (deny-approval))
               (:debugger (invoke-debugger condition))
               (t nil))))))
    (funcall function)))

(defmacro with-tool-recovery ((policy) &body body)
  "Evaluate BODY with POLICY deciding failed tool calls and refused approvals."
  `(call-with-tool-recovery ,policy (lambda () ,@body)))

(defmacro with-turn-recovery ((policy) &body body)
  "RUN-TURN's wrapper name: same as WITH-TOOL-RECOVERY, kept for the turn API."
  `(call-with-tool-recovery ,policy (lambda () ,@body)))
