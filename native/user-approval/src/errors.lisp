;;;; errors.lisp --- the refusal the policy write path authors itself
;;;;
;;;; Port of the one plain throw left in `packages/interaction/user-approval/src'
;;;; (`index.ts'): SET-APPROVAL-POLICY appends the sole durable representation of
;;;; a session policy override, and a value outside the closed vocabulary is
;;;; refused before the log changes.
;;;;
;;;; The original throws `new TypeError(`approval policy must be one of "ask" or
;;;; "never"`)'.  A class and a code are new information rather than a ported
;;;; shape: the base inherits the bare `error', and the sentence keeps naming the
;;;; two members by hand exactly as the original named them, so a vocabulary that
;;;; grew would have to widen the sentence here just as it would there.
;;;;
;;;; Two differences from the original:
;;;;
;;;;   A class and a code, on a root of its own
;;;;     INVALID-APPROVAL-POLICY-ERROR carries `:invalid-approval-policy', and
;;;;     USER-APPROVAL-ERROR-CODE is the programmatic tag on the pattern
;;;;     SETTINGS-ERROR-CODE set; no caller parses a report.  The base is named
;;;;     for the module, as every sibling module's base is.
;;;;   The sentence takes no slot
;;;;     The refusal names no caller value — the accepted set is fixed — so the
;;;;     report writes the wording out and the condition carries nothing.
;;;;
;;;; The definitions live here now that the legacy anchor has retired; no
;;;; consumer resolves them through another package.

(in-package #:eikonal.harness.native.user-approval)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition user-approval-error (error)
  ((code :initarg :code :reader user-approval-error-code))
  (:documentation
   "Base for every refusal the approval capability seam authors itself.

CODE is the stable machine-readable tag — `:invalid-approval-policy' — and is
what a caller routes on.  Every subclass reports the wording the original threw,
so a surface that renders this family renders what it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (user-approval-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The policy write path
;;; ---------------------------------------------------------------------------

(define-condition invalid-approval-policy-error (user-approval-error)
  ()
  (:default-initargs :code :invalid-approval-policy)
  (:documentation
   "A policy outside the closed vocabulary was asked for.

The two members the original named are in the sentence, as they are there, rather
than in a slot: the accepted set is closed and the wording has to widen with it.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "approval policy must be one of \"ask\" or \"never\""
                           stream))))
