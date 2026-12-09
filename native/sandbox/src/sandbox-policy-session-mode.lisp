;;;; session-mode.lisp --- the mode vocabulary and its one write path
;;;;
;;;; Port of @deepseek-ai/dsh-sandbox-policy/session-mode (src/session-mode.ts).
;;;;
;;;; Per-session sandbox-mode override: the session log as the store.  A runtime
;;;; switch is recorded as one `sandbox/mode' event on the session it applies to,
;;;; and `effective = projection state ?? the deployment default', so an override
;;;; survives restart by replay, two sessions can never see each other's state, and
;;;; there is no external config store.  The event is log-only (the `approval/*'
;;;; precedent): the policy owner projects the fold into each model request, while
;;;; enforcing tools report operation-specific boundary markers.
;;;;
;;;; A mode is a keyword.  Every closed union tag in this port is a keyword,
;;;; because `case' dispatches by EQL; the JSON writer spells one as the name it
;;;; carries, so the durable event still reads `{"mode":"workspace-write"}' on the
;;;; wire.

(in-package #:eikonal.harness.native.sandbox-policy)

(alexandria:define-constant +sandbox-modes+ '(:read-only :workspace-write :danger-full-access)
  :test #'equalp
  :documentation "Every sandbox mode, for option advertisement and validation of untrusted input.

The single list object the config schema, `sandbox-mode-p', permission presets,
and every consumer compare against.  A constant rather than a DEFPARAMETER
because it is a closed vocabulary: the set of modes is part of the contract, not
deployment state.  ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal
value on reload without the EQL mismatch DEFCONSTANT would signal.")

(defun sandbox-mode-p (mode)
  "Whether MODE is one of +SANDBOX-MODES+."
  (and (member mode +sandbox-modes+) t))

(defun set-sandbox-mode (session mode)
  "Append SESSION's sandbox-mode override as one `sandbox/mode' event.

This is THE write path: the switch IS its event, and nothing mutates mode state
out of band.  It takes effect on the session's next confined call, because
consumers read the shared projection state.

MODE is the mode every subsequent confined call in SESSION runs under, until the
next switch.  The event is log-only — durable and replayable, never in the model
transcript — and carries `(:MODE MODE)'."
  (session-append session :sandbox/mode (list :mode mode)))
