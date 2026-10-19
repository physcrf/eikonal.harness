;;;; errors.lisp --- the refusals the model-facing goal tools author
;;;;
;;;; Port of the `throw new HarnessError(…)' sites in
;;;; `goal/tool-goal/src/{index,authority}.ts'.  Upstream throws one `HarnessError'
;;;; whose code string is the only distinction between the seven refusals; a class
;;;; per code makes the distinction a type, on the same harness base the rest of
;;;; the port's domains use, which keeps the code slot and the cause chain a
;;;; consumer already knows.
;;;;
;;;; Differences from the original:
;;;;
;;;;   One class per code, on the harness base
;;;;     `reject(message, code)' and the four inline `new HarnessError(...)' calls
;;;;     name seven codes.  Each becomes a `GOAL-TOOL-ERROR' subclass carrying its
;;;;     code as a default initarg, so a caller routes on the class or on
;;;;     GOAL-TOOL-ERROR-CODE exactly as it routes on HARNESS-ERROR-CODE.
;;;;   The config refusal has no upstream code, and gets one
;;;;     `resolveConfig' throws a bare `TypeError', which carries no code at all.
;;;;     Giving it GOAL_TOOL_CONFIG_ERROR keeps every refusal in this module
;;;;     routable the same way, and the message, which is what a caller reads, is
;;;;     upstream's verbatim.
;;;;   The refusal is selected by class, not by code string
;;;;     Upstream's `reject' takes a code string and looks up nothing.  Here the
;;;;     helper takes the class the throw site already names, which removes a
;;;;     string-keyed lookup whose only failure mode would be an unroutable error
;;;;     for an invariant that cannot be violated.

(in-package #:eikonal.harness.goal.tool-goal)

;;; ---------------------------------------------------------------------------
;;; The domain refusals
;;; ---------------------------------------------------------------------------

(define-condition goal-tool-error (harness-error)
  ()
  (:default-initargs :message nil)
  (:documentation
   "Base for every refusal the model-facing goal tools reach a caller with.

CODE, inherited from HARNESS-ERROR, is the stable machine-readable tag
(`GOAL_TOOL_AGENT_REQUIRED', `GOAL_TOOL_INVALID_UPDATE', …).  MESSAGE defaults to
NIL so a class that names the refusal through its code alone reports the code; the
throw sites always supply one.")
  (:report (lambda (condition stream)
             (let ((message (harness-error-message condition)))
               (if message
                   (write-string message stream)
                   (write-string (harness-error-code condition) stream))))))

(defun goal-tool-error-code (condition)
  "CONDITION's stable machine-readable code.

The slot and its reader are HARNESS-ERROR's; this is the exported spelling this
module and its consumers use."
  (harness-error-code condition))

(defun %refuse (message &optional (class 'goal-tool-authority-required-error))
  "Signal one tool-policy refusal CLASS carrying MESSAGE.

Upstream's `reject' defaults its code to GOAL_TOOL_AUTHORITY_REQUIRED, which is
the class defaulted to here."
  (error class :message message))

(define-condition goal-tool-agent-required-error (goal-tool-error)
  ()
  (:default-initargs :code "GOAL_TOOL_AGENT_REQUIRED")
  (:documentation
   "The execution carried no agent, so there is no session whose goal could be
read or changed."))

(define-condition goal-tool-driver-required-error (goal-tool-error)
  ()
  (:default-initargs :code "GOAL_TOOL_DRIVER_REQUIRED")
  (:documentation
   "The calling agent is not the exact live registry instance inside its active
driver, or the session has no open model turn, so no authority cut exists."))

(define-condition goal-tool-authority-required-error (goal-tool-error)
  ()
  (:default-initargs :code "GOAL_TOOL_AUTHORITY_REQUIRED")
  (:documentation
   "The operation needs a direct human turn on a top-level agent, or the exact
admitted goal round, and neither was present."))

(define-condition goal-tool-invalid-update-error (goal-tool-error)
  ()
  (:default-initargs :code "GOAL_TOOL_INVALID_UPDATE")
  (:documentation
   "The compare-and-set ref is malformed, or an argument was supplied that the
selected action does not admit."))

(define-condition goal-tool-resume-paused-error (goal-tool-error)
  ()
  (:default-initargs :code "GOAL_TOOL_RESUME_PAUSED")
  (:documentation
   "The model asked to resume a goal the user paused, which only the user may
undo."))

(define-condition goal-tool-block-threshold-error (goal-tool-error)
  ()
  (:default-initargs :code "GOAL_TOOL_BLOCK_THRESHOLD")
  (:documentation
   "The model reported `blocked' before the configured minimum number of
consecutive goal rounds had elapsed."))

(define-condition goal-tool-config-error (goal-tool-error)
  ()
  (:default-initargs :code "GOAL_TOOL_CONFIG_ERROR")
  (:documentation
   "The deployment's blocked threshold is not a positive safe integer, so the
policy has no lower bound the model can be held to."))