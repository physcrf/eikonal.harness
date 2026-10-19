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
;;;; Two differences from the original:
;;;;
;;;;   A mode is a keyword
;;;;     Every closed union tag in this port is a keyword, because `case' dispatches
;;;;     by EQL; the JSON writer spells one as the name it carries, so the durable
;;;;     event still reads `{"mode":"workspace-write"}' on the wire.  The upstream
;;;;     `SessionEventMap' augmentation for `sandbox/mode' is a declaration with no
;;;;     runtime counterpart, so nothing is ported for it; the event's payload shape
;;;;     is recorded on SET-SANDBOX-MODE.
;;;;
;;;;   The vocabulary is a list and a predicate
;;;;     `SANDBOX_MODES.includes(mode)' is how a consumer validates an untrusted
;;;;     mode string.  A Common Lisp list answers the membership test and the
;;;;     predicate names it, which is the same pairing EIKONAL.HARNESS.PTC-RUNTIME.PTC-RUNTIME
;;;;     uses for its four exclusion tables.

(in-package #:eikonal.harness.sandbox.sandbox-policy)

(defparameter +sandbox-modes+ '(:read-only :workspace-write :danger-full-access)
  "Every sandbox mode, for option advertisement and validation of untrusted input.

A parameter rather than a constant: SBCL compares a constant's new value with the
old one by EQL when it reloads a fasl, and a list built by the reader is a fresh
cons each time, so a list constant cannot be reloaded.")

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
transcript — and carries `(:MODE MODE)', the `:SOURCE' of a delegation-seeded
override being its only other member."
  (session-append session :sandbox/mode (list :mode mode)))
