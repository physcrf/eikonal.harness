;;;; errors.lisp --- the user-questions failure family
;;;;
;;;; Port of the `UserQuestionError' class in
;;;; `packages/interaction/user-questions/src/index.ts'.  One class carries every
;;;; refusal this module authors — ASK_ABORTED, EMPTY_QUESTIONS,
;;;; CALLER_NOT_LIVE, DELEGATED_CALLER, NO_PROVIDER, BAD_INTENT — because
;;;; upstream has exactly one such class and distinguishes the members by code.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The class name is the `name'
;;;;     The original's constructor sets `name = "UserQuestionError"' so a
;;;;     transported error can be told apart by a string field.  A Common Lisp
;;;;     condition's class name already is that identity, so no slot is spent on
;;;;     it and the transported-object detection it exists for goes with the
;;;;     serialization boundary; see index.lisp for how the corresponding test
;;;;     cases were rewritten.
;;;;
;;;;   The code slot is inherited, and the reader is a function over it
;;;;     Upstream `UserQuestionError extends HarnessError', which already stores
;;;;     `code' and `message'.  EIKONAL.HARNESS.LLM.LLM's `HARNESS.ERROR' is the same base
;;;;     here, so this class declares no slot of its own and
;;;;     USER-QUESTION-ERROR-CODE is the package's own reader over the inherited
;;;;     one — the spelling EIKONAL.HARNESS.FS.TOOL-FS-SEARCH's SEARCH-ERROR-CODE already
;;;;     uses.  A second `code' slot would be a distinct slot that merely shared
;;;;     a print name with the inherited one, so the reader is a function
;;;;     instead.
;;;;
;;;;   The cause is the inherited slot, not an options bag
;;;;     `new UserQuestionError(message, code, { cause })' threads an ErrorOptions
;;;;     object; here the same cause is the base's own `:cause' initarg, which is
;;;;     also what ABORTED-QUESTION passes when an abort raced an answerer.

(in-package #:eikonal.harness.interaction.user-questions)

;;; ---------------------------------------------------------------------------
;;; The failure family
;;; ---------------------------------------------------------------------------

(define-condition user-question-error (harness.error)
  ()
  (:documentation
   "Every refusal the user-questions capability seam authors itself.

The message and the code live in the inherited slots, and the code is the stable
machine-readable tag: ASK_ABORTED, EMPTY_QUESTIONS, CALLER_NOT_LIVE,
DELEGATED_CALLER, NO_PROVIDER, or BAD_INTENT.  The class name is the identity the
original parked in a `name' field, so a caller narrows with TYPEP rather than by
reading a string."))

(defun user-question-error-code (condition)
  "CONDITION's stable machine-readable user-questions code.

The package's own reader over the inherited HARNESS.ERROR.CODE slot, so a caller
keeps one name for the family."
  (harness.error.code condition))
