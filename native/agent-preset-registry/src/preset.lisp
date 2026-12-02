;;;; preset.lisp --- the public preset record and its registry selection policy
;;;;
;;;; Port of the `AgentPreset' and `Config' declarations of
;;;; packages/preset/agent-preset-registry/src/preset.ts.
;;;;
;;;; The record itself is built by TYPES.LISP's MAKE-AGENT-PRESET; this file owns
;;;; the one thing the registry folds from it: which declaration composes a
;;;; session that names no preset.  The deployment default is configuration, the
;;;; user default is a volatile selection edited through Settings, and the two are
;;;; not the same fact — a deployment upgrade changes the first without touching
;;;; the second.
;;;;
;;;; Differences from the original:
;;;;
;;;;   The policy is a plist
;;;;     `{ default, selectedDefault }' is `(:default "standard" :selected-default
;;;;     nil)'; a NIL selection is the original's absent volatile value.

(in-package #:eikonal.harness.native.agent-preset-registry)

(alexandria:define-constant +agent-presets-service-name+ 'agent-presets
  :test #'equalp
  :documentation "The service name the preset registry registers under.

A symbol like the port's other service names; the child-composition glue in
EIKONAL.HARNESS.SUBAGENT.SUBAGENT and the tree rows look it up by this spelling.")

(defun make-agent-preset-policy (&key default selected-default)
  "One registry selection policy.

DEFAULT is the deployment default used when the caller omits a preset;
SELECTED-DEFAULT is the user-selected default, present only when Settings has one."
  (unless (and (stringp default) (plusp (length default)))
    (error "agent preset policy requires a default id"))
  (when (and selected-default (not (stringp selected-default)))
    (error "agent preset selected default requires a string"))
  (append (list :default default)
          (when selected-default (list :selected-default selected-default))))

(defun agent-preset-policy-default (policy) (getf policy :default))
(defun agent-preset-policy-selected-default (policy)
  (getf policy :selected-default))
