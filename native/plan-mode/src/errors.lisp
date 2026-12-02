;;;; errors.lisp --- the refusals the plan-mode module authors itself
;;;;
;;;; Port of the `throw new Error(…)' sites in `plan/plan-mode/src/index.ts'.
;;;; Upstream writes every one of them as a bare `Error'; the classes here are new
;;;; information rather than a ported shape.  Three families reach the model as
;;;; tool errors (the exit tool's agent-less, inactive, and plan-shape refusals),
;;;; one is the guidance configuration failing at service activation, and the rest
;;;; are the required-projection and unavailable-review refusals.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal family, on a root of its own
;;;;     Every refusal is a bare `Error' upstream.  PLAN-MODE-ERROR-CODE is the
;;;;     programmatic tag and no caller parses a report.
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value keeps it in a slot and computes the report
;;;;     from it: one place a message can be wrong.  Two guidance refusals name
;;;;     nothing, so their reports are the upstream sentences verbatim.
;;;;   The recorded-but-unreachable refusals have no classes
;;;;     Upstream's review path throws again for a dismissed review, a
;;;;     keep-planning answer, and a reloaded service.  That path needs the
;;;;     user-questions seam, which this port does not compose, so its first
;;;;     refusal is terminal here and the later three are unreachable; a class
;;;;     for dead code would be dead code.

(in-package #:eikonal.harness.native.plan-mode)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition plan-mode-error (error)
  ((code :initarg :code :reader plan-mode-error-code))
  (:documentation
   "Base for every refusal the plan-mode module authors itself.

CODE is the stable machine-readable tag; the tool-result channel reports the
class name through the shared error vocabulary.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (plan-mode-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; The deployment guidance configuration
;;; ---------------------------------------------------------------------------

(define-condition plan-mode-config-string-error (plan-mode-error)
  ()
  (:default-initargs :code :plan-mode-config-string)
  (:documentation
   "The deployment configuration states no string `section', so there is no guidance
to render while plan mode is active.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "PlanModeConfig needs a string `section`" stream))))

(define-condition plan-mode-config-blank-error (plan-mode-error)
  ()
  (:default-initargs :code :plan-mode-config-blank)
  (:documentation
   "The deployment configuration's `section' is blank, which would render an empty
policy section rather than the guidance a deployment meant to state.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "PlanModeConfig needs a non-empty `section`" stream))))

(define-condition plan-mode-config-unknown-key-error (plan-mode-error)
  ((keys :initarg :keys :reader plan-mode-config-unknown-key-error-keys))
  (:default-initargs :code :plan-mode-config-unknown)
  (:documentation
   "The deployment configuration carries a key outside `section', which upstream
refuses rather than ignoring, so a misspelled field fails at activation.")
  (:report (lambda (condition stream)
             (format stream "PlanModeConfig has unknown key(s) ~{~a~^, ~} — config is { section }"
                     (plan-mode-config-unknown-key-error-keys condition)))))

;;; ---------------------------------------------------------------------------
;;; The required projections
;;; ---------------------------------------------------------------------------

(define-condition plan-mode-projection-missing-error (plan-mode-error)
  ((projection :initarg :projection
               :reader plan-mode-projection-missing-error-projection))
  (:default-initargs :code :plan-mode-projection-missing)
  (:documentation
   "A required session projection is not registered, so the controller has no
state to read.  The `plan' unit folds the mode log and `turnBoundary' supplies
the open-turn signal the selection logic reads.")
  (:report (lambda (condition stream)
             (format stream "plan-mode requires the ~a session projection"
                     (plan-mode-projection-missing-error-projection condition)))))

;;; ---------------------------------------------------------------------------
;;; The model-facing exit-tool refusals
;;; ---------------------------------------------------------------------------

(define-condition exit-plan-mode-agent-required-error (plan-mode-error)
  ()
  (:default-initargs :code :exit-plan-mode-agent-required)
  (:documentation
   "The exit tool was called with no calling agent, so there is no session whose
mode could change.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "exit_plan_mode requires a calling agent (no session to switch)"
                           stream))))

(define-condition exit-plan-mode-inactive-error (plan-mode-error)
  ()
  (:default-initargs :code :exit-plan-mode-inactive)
  (:documentation
   "The exit tool was called while plan mode was not in force.  It stays
registered then so the request tool catalog is stable, so this is a reachable
call rather than an unknown tool.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "exit_plan_mode is only available in plan mode" stream))))

(define-condition exit-plan-mode-plan-shape-error (plan-mode-error)
  ()
  (:default-initargs :code :exit-plan-mode-plan-shape)
  (:documentation
   "The submitted plan is empty or does not open with a markdown `# heading',
which is the shape a reviewer is presented.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "exit_plan_mode requires a non-empty markdown plan starting with a # heading"
                           stream))))

;;; ---------------------------------------------------------------------------
;;; The review channel
;;; ---------------------------------------------------------------------------

(define-condition plan-review-unavailable-error (plan-mode-error)
  ()
  (:default-initargs :code :plan-review-unavailable)
  (:documentation
   "No user-questions channel is composed, so the completed plan cannot be
presented for review.  The sentence is upstream's own absence refusal: a
deployment without the seam cannot review a plan and says so.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (write-string "no user-questions channel is available to review the plan; ask the user to switch the session mode instead"
                           stream))))
