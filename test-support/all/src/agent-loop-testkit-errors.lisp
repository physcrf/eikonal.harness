;;;; errors.lisp --- the refusal the fail-fast Inbox stub signals
;;;;
;;;; Upstream has no counterpart file: this refusal is a plain `throw new
;;;; Error("this test Agent does not support Inbox mutations")' inside
;;;; `unsupportedInbox''s `rejectMutation'.  The module authors that message, so
;;;; it becomes a condition class here on the pattern every ported package uses —
;;;; a class per refusal, with a stable code and a report derived from the slots.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal
;;;;     `throw new Error("…")' carries no type, so the class and its `code' slot
;;;;     are new information rather than a ported shape: the programmatic tag is
;;;;     the analogue of HARNESS.ERROR.CODE and AGENT-LOOP-ERROR-CODE.
;;;;
;;;;   The text is the original's
;;;;     The report reproduces the message `rejectMutation' threw verbatim,
;;;;     because that wording is the one thing a caller can already match.

(in-package #:eikonal.harness.test-support.agent-loop-testkit)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition agent-loop-testkit-error (error)
  ((code :initarg :code :reader agent-loop-testkit-error-code))
  (:documentation
   "Base for every refusal this test-support module authors itself.

CODE is the stable machine-readable tag, which is what a caller routes on; the
report is derived from the subclass's own slots so one message cannot drift from
another.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (agent-loop-testkit-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The fail-fast Inbox
;;; ---------------------------------------------------------------------------

(define-condition unsupported-inbox-mutation-error (agent-loop-testkit-error)
  ()
  (:default-initargs :code :unsupported-inbox-mutation)
  (:documentation
   "The fail-fast Inbox stub was asked to mutate pending input.

The stub exists for tests whose subject must never touch pending input, so the
first unexpected dependency fails loudly rather than altering a queue.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "this test Agent does not support Inbox mutations" stream))))
