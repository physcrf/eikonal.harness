;;;; session.lisp --- the durable preset selection as a session projection
;;;;
;;;; Port of packages/preset/agent-preset-registry/src/session.ts.
;;;;
;;;; The creation header names the preset a session STARTED with, frozen because
;;;; it is a creation fact.  A session may still change preset while blank, and
;;;; that change outlives the blank window: the first turn and every turn after it
;;;; run under the newly mounted composition, so the change is recorded as a
;;;; log-only `agent-preset/selected' event and reconstructed through this
;;;; projection rather than from the header alone.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The state schema is a predicate
;;;;     `z.union([z.string(), z.null()])' becomes AGENT-PRESET-OR-NULL-P, which
;;;;     the registry calls before seeding a fold or serving a client snapshot.
;;;;   The header read goes through the Session package
;;;;     `header.agentPreset' is SESSION-HEADER-AGENT-PRESET, so a header whose
;;;;     preset is absent answers NIL, the collapse the original's `?? null' makes.

(in-package #:eikonal.harness.native.agent-preset-registry)

(alexandria:define-constant +agent-preset-projection-key+ "agentPreset"
  :test #'equalp
  :documentation "The projection key the session's preset is served under.

A string, because it is an object key on the wire and a column in the durable
projection cache; the port keeps the original's spelling.")

(defun agent-preset-or-null-p (value)
  "Answer VALUE when it is a nonempty string or NIL, else signal.

Used as the unit's state and wire-view schema."
  (unless (or (null value) (and (stringp value) (plusp (length value))))
    (error "agent preset projection state requires a nonempty string or null"))
  value)

(defun agent-preset-projection-definition ()
  "A fresh projection unit for the session's agent preset.

INIT reads the immutable header; APPLY folds exactly one event type and answers
the same state reference for every other event."
  (make-projection-definition
   :key +agent-preset-projection-key+
   :state-schema #'agent-preset-or-null-p
   :init (lambda (header inherited-event-count)
           (declare (ignore inherited-event-count))
           (session-header-agent-preset header))
   :apply (lambda (state event)
            (if (eq (event-type event) +agent-preset-selected-event+)
                (agent-preset-selected-event-agent-preset event)
                state))
   :wire-view-schema #'agent-preset-or-null-p
   :wire-view #'identity
   :state-version 1))
