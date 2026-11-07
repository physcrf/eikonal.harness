;;;; errors.lisp --- the refusals the process-sandbox seam authors on its own behalf
;;;;
;;;; Port of the plain `throw new Error("…")' sites in
;;;; packages/sandbox/sandbox/src.  The original throws an undifferentiated
;;;; `Error' at every one of them, so the only thing a caller can match is the
;;;; wording.  Each refusal therefore gets a condition class here, the collection
;;;; CORE/SESSION, CORE/AGENT-LOOP, CORE/SYSTEM-PROMPT, CORE/TOOLS, LLM/DEEPSEEK,
;;;; LLM/LLM, the two boot modules, SETTINGS, CORDIS, CORE/SCOPE, CORE/AGENT,
;;;; SESSION, and UTIL already performed for their own modules, and the reports
;;;; reproduce that wording exactly: the text is what a surface renders and what
;;;; every test in this module matches with `search'.
;;;;
;;;; This file does not touch the class that predates it —
;;;; SANDBOX-UNAVAILABLE-ERROR.  It is already a typed refusal that travels with
;;;; its SANDBOX_UNAVAILABLE code on a HARNESS.ERROR through the tool-result
;;;; channel, so it answers "what kind of refusal is this" on its own; what is
;;;; here is the refusals that had no type at all.  A host without usable
;;;; confinement is not one of them.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A class and a code per refusal, on a root of its own
;;;;     `throw new Error("…")' carries no type, so the classes are new
;;;;     information rather than a ported shape.  SANDBOX-ERROR-CODE is the
;;;;     programmatic tag, on the pattern SETTINGS-ERROR-CODE already set; no
;;;;     caller parses a report.  The base inherits the bare `error' rather than
;;;;     SANDBOX-UNAVAILABLE-ERROR, because a refusal is not a missing backend
;;;;     and that pre-existing class is a HARNESS.ERROR; it is named for the
;;;;     module, as every sibling module's base is.
;;;;
;;;;   A report is derived from the condition's own slots
;;;;     A refusal that names a value the caller needs — the class that
;;;;     implements nothing, the mode an escalation named — keeps that value in a
;;;;     slot and computes the report from it, which is SESSION-PERSISTENCE's
;;;;     reading: one place a message can be wrong instead of two.  A mode's
;;;;     lowercase spelling is rendered through %MODE-NAME at the CALL SITE
;;;;     rather than in the report, because that helper is defined in index.lisp,
;;;;     which loads after this file.
;;;;
;;;;   Every sentence stays its own class
;;;;     The sentences here are each their own wording — the three approval
;;;;     failures of APPROVE-ESCALATION differ by a fixed clause, not by a name —
;;;;     and a sentence that changes a fixed word is a different thing a caller
;;;;     reads, not the same template with another name.  So no two sites merge.

(in-package #:eikonal.harness.sandbox.sandbox)

;;; ---------------------------------------------------------------------------
;;; The base condition
;;; ---------------------------------------------------------------------------

(define-condition sandbox-error (error)
  ((code :initarg :code :reader sandbox-error-code))
  (:documentation
   "Base for every refusal the sandbox seam authors itself, other than the
fail-closed SANDBOX-UNAVAILABLE-ERROR.

CODE is the stable machine-readable tag — `:unimplemented-operation',
`:escalation-not-wider' — and is what a caller routes on.  Every subclass reports
the wording the original threw, so a surface that renders this family renders what
it rendered before.")
  (:report (lambda (condition stream)
             (format stream "~(~a~)" (sandbox-error-code condition)))))

;;; ---------------------------------------------------------------------------
;;; An unimplemented hook
;;; ---------------------------------------------------------------------------

(define-condition unimplemented-operation-error (sandbox-error)
  ((object-class :initarg :object-class
                 :reader unimplemented-operation-error-object-class)
   (operation :initarg :operation
              :reader unimplemented-operation-error-operation))
  (:default-initargs :code :unimplemented-operation)
  (:documentation
   "A provider hook was called on a provider that implements nothing for it.

OBJECT-CLASS is the class the call reached and OPERATION is the hook's name, each
interpolated exactly as the original interpolated it.")
  (:report (lambda (condition stream)
             (format stream "~a does not implement ~a"
                     (unimplemented-operation-error-object-class condition)
                     (unimplemented-operation-error-operation condition)))))

;;; ---------------------------------------------------------------------------
;;; The escalation argument pairing
;;; ---------------------------------------------------------------------------

(define-condition escalation-missing-justification-error (sandbox-error)
  ()
  (:default-initargs :code :escalation-missing-justification)
  (:documentation
   "`sandbox_permissions' arrived without the justification that must travel with
it: an approval prompt without a reason is a malformed ask.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "invalid escalation: sandbox_permissions requires a justification"))))

(define-condition escalation-orphan-justification-error (sandbox-error)
  ()
  (:default-initargs :code :escalation-orphan-justification)
  (:documentation
   "A justification arrived without `sandbox_permissions': a reason driving nothing
is the mirror of the missing one and refused the same way.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "invalid escalation: justification is only valid together with sandbox_permissions"))))

(define-condition escalation-blank-justification-error (sandbox-error)
  ()
  (:default-initargs :code :escalation-blank-justification)
  (:documentation
   "The justification is present but is not a sentence: only whitespace survives
STRING-TRIM, which is `trim()' over this port's ASCII set.  See index.lisp's
+WHITESPACE+.")
  (:report (lambda (condition stream)
             (declare (ignore condition))
             (format stream "invalid justification: expected a non-empty sentence"))))

;;; ---------------------------------------------------------------------------
;;; The escalation choreography
;;; ---------------------------------------------------------------------------

(define-condition escalation-not-wider-error (sandbox-error)
  ((target-name :initarg :target-name
                :reader escalation-not-wider-error-target-name)
   (effective-name :initarg :effective-name
                   :reader escalation-not-wider-error-effective-name))
  (:default-initargs :code :escalation-not-wider)
  (:documentation
   "A requested escalation target is not strictly wider than the call's current
mode, or is outside the ladder entirely.

TARGET-NAME and EFFECTIVE-NAME are the two modes in their lowercase model-facing
spelling.  The check is an execution one against the call's effective mode, never
a schema constraint.")
  (:report (lambda (condition stream)
             (format stream "sandbox escalation to \"~a\" is not strictly wider than this call's current \"~a\" mode"
                     (escalation-not-wider-error-target-name condition)
                     (escalation-not-wider-error-effective-name condition)))))

(define-condition escalation-without-approval-service-error (sandbox-error)
  ((mode-name :initarg :mode-name
              :reader escalation-without-approval-service-error-mode-name))
  (:default-initargs :code :escalation-without-approval-service)
  (:documentation
   "A strictly wider escalation needs approval, but the composition supplied no
approval service to ask.  MODE-NAME is the target in its lowercase spelling.")
  (:report (lambda (condition stream)
             (format stream "sandbox escalation to \"~a\" requires approval, but no approval service is composed"
                     (escalation-without-approval-service-error-mode-name condition)))))

(define-condition escalation-without-agent-error (sandbox-error)
  ((mode-name :initarg :mode-name
              :reader escalation-without-agent-error-mode-name))
  (:default-initargs :code :escalation-without-agent)
  (:documentation
   "A strictly wider escalation has approval service but no agent to route the ask
through, so the request could not be attributed.  MODE-NAME is the target in its
lowercase spelling.")
  (:report (lambda (condition stream)
             (format stream "sandbox escalation to \"~a\" requires approval, but the call has no agent to route it through"
                     (escalation-without-agent-error-mode-name condition)))))

(define-condition escalation-unavailable-channel-error (sandbox-error)
  ((mode-name :initarg :mode-name
              :reader escalation-unavailable-channel-error-mode-name))
  (:default-initargs :code :escalation-unavailable-channel)
  (:documentation
   "A strictly wider escalation reached an approval channel that answered
:UNAVAILABLE — nobody could be asked.  MODE-NAME is the target in its lowercase
spelling.")
  (:report (lambda (condition stream)
             (format stream "sandbox escalation to \"~a\" requires approval, but no approval channel is available"
                     (escalation-unavailable-channel-error-mode-name condition)))))

(define-condition escalation-rejected-error (sandbox-error)
  ((subject :initarg :subject :reader escalation-rejected-error-subject)
   (mode-name :initarg :mode-name :reader escalation-rejected-error-mode-name))
  (:default-initargs :code :escalation-rejected)
  (:documentation
   "The user was asked and refused.

SUBJECT is the family's noun for the denied action (`command' for bash, `operation'
for a filesystem mutation) and MODE-NAME the target in its lowercase spelling.")
  (:report (lambda (condition stream)
             (format stream "the user rejected escalating this ~a to \"~a\""
                     (escalation-rejected-error-subject condition)
                     (escalation-rejected-error-mode-name condition)))))

(define-condition escalation-cancelled-error (sandbox-error)
  ((mode-name :initarg :mode-name
              :reader escalation-cancelled-error-mode-name))
  (:default-initargs :code :escalation-cancelled)
  (:documentation
   "The ask for a strictly wider escalation was cancelled before it was answered.
MODE-NAME is the target in its lowercase spelling.")
  (:report (lambda (condition stream)
             (format stream "approval for escalating to \"~a\" was cancelled"
                     (escalation-cancelled-error-mode-name condition)))))
