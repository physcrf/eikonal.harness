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
;;;; The closed vocabulary itself is not re-authored.  +SANDBOX-MODES+ is imported
;;;; from the legacy anchor and re-exported, so `sandbox-mode-p', the config
;;;; schema, and every consumer compare the same list object.  The two functions
;;;; below are this package's port of the source API; a legacy consumer keeps its
;;;; own spelling, and both append the same event through CORE.SESSION.
;;;;
;;;; A mode is a keyword.  Every closed union tag in this port is a keyword,
;;;; because `case' dispatches by EQL; the JSON writer spells one as the name it
;;;; carries, so the durable event still reads `{"mode":"workspace-write"}' on the
;;;; wire.

(in-package #:eikonal.harness.native.sandbox-policy)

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
