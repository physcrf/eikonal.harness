;;;; preset-selection.lisp --- deployment-owned preset choices for one delegation tool
;;;;
;;;; Port of `packages/subagent/tool-subagent/src/preset-selection.ts'.
;;;;
;;;; A delegation tool may name one default agent preset and an allowlist that
;;;; exposes `agent_preset' to the model.  The selections are validated when the
;;;; tool is published — a configured id must exist in the roster and its
;;;; declaration must be readable — and the model's input is checked against the
;;;; allowlist at call time.  A provider that inherits its parent's context cannot
;;;; honour an independent preset, so that pair is refused before delegation.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A structure instead of a class
;;;;     The selection is a value: configuration plus the descriptions read from
;;;;     the roster.  A defstruct keeps it ordinary data, like the other request
;;;;     and descriptor records in this port.
;;;;   The roster is passed to VALIDATE
;;;;     `ctx.get("agentPresets")' is the port's optional root-context read; the
;;;;     caller supplies the registry so the module itself does not decide where
;;;;     a service lives.  A missing registry still raises the same refusal.
;;;;   Requests are plists with kebab keys
;;;;     `request.agent_preset' is `:AGENT-PRESET' here, like every other tool
;;;;     argument this port models.

(in-package #:eikonal.harness.subagent.tool-subagent)

(defstruct (subagent-preset-selection
            (:constructor %make-subagent-preset-selection
                (agent-preset allowed-agent-presets descriptions)))
  "Deployment-owned preset choices for one delegation tool.

AGENT-PRESET is the default independent preset (NIL inherits the parent when the
model selects nothing), ALLOWED-AGENT-PRESETS the non-empty allowlist exposing
`agent_preset' to the model (NIL disables model selection), and DESCRIPTIONS the
roster copy VALIDATE read for the offered ids."
  (agent-preset nil :read-only t)
  (allowed-agent-presets nil :read-only t)
  (descriptions '()))

(defun make-subagent-preset-selection (&key agent-preset allowed-agent-presets)
  "Build one selection from the tool configuration.

Signals when the allowlist repeats an id, or when the configured default is not
in the allowlist it offers to the model."
  (when allowed-agent-presets
    (let ((seen (make-hash-table :test #'equal)))
      (dolist (id allowed-agent-presets)
        (when (gethash id seen)
          (error "tool-subagent: allowedAgentPresets contains duplicate preset ids"))
        (setf (gethash id seen) t)))
    (when (and agent-preset (not (member agent-preset allowed-agent-presets :test #'equal)))
      (error "tool-subagent: agentPreset must be included in allowedAgentPresets")))
  (%make-subagent-preset-selection agent-preset
                                   (and allowed-agent-presets (copy-list allowed-agent-presets))
                                   '()))

(defun subagent-preset-selection-configured-p (selection)
  "Whether this tool requires the roster and an independently composing provider."
  (or (not (null (subagent-preset-selection-agent-preset selection)))
      (not (null (subagent-preset-selection-allowed-agent-presets selection)))))

(defun subagent-preset-selection-choices (selection)
  "The preset ids advertised in the model parameter, or NIL when disabled."
  (subagent-preset-selection-allowed-agent-presets selection))

(defun subagent-preset-selection-description (selection)
  "Model-visible selection guidance, including the roster copy VALIDATE read."
  (let* ((default (subagent-preset-selection-agent-preset selection))
         (fallback (if default
                       (format nil "Omit to use ~a." default)
                       "Omit to inherit the parent agent's current preset."))
         (descriptions (subagent-preset-selection-descriptions selection)))
    (format nil "Agent preset for this child. ~a~@[ Available presets: ~{~a~^; ~}.~]"
            fallback descriptions)))

(defun subagent-preset-selection-assert-provider (selection provider)
  "Refuse independent selection for a provider that cannot honour it.

A provider must declare `agentPreset'; one that inherits its parent's context has
no independent composition to select into."
  (when (subagent-preset-selection-configured-p selection)
    (when (or (not (subagent-capabilities-agent-preset-p
                    (subagent-provider-capabilities provider)))
              (subagent-provider-inherits-parent-context-p provider))
      (error "tool-subagent: provider \"~a\" does not support independent agent preset selection"
             (subagent-provider-name provider)))))

(defun subagent-preset-selection-validate (selection registry)
  "Read the configured declarations before the tool is published.

REGISTRY is the `agentPresets' service.  Every stated id must exist and be
readable; its description is collected for the ids the model may choose, which is
what the model-visible guidance quotes."
  (unless (subagent-preset-selection-configured-p selection)
    (return-from subagent-preset-selection-validate nil))
  (unless registry
    (error "tool-subagent: agent preset selection requires the agent-presets service"))
  (let* ((default (subagent-preset-selection-agent-preset selection))
         (choices (subagent-preset-selection-choices selection))
         (ids (remove-duplicates
               (append (when default (list default)) (copy-list choices))
               :test #'equal))
         (descriptions '()))
    (dolist (id ids)
      (let ((document (agent-preset-registry-document registry id)))
        (when (and choices (member id choices :test #'equal)
                   (getf document :description))
          (push (format nil "~a: ~a" id (getf document :description)) descriptions))))
    (setf (subagent-preset-selection-descriptions selection) (nreverse descriptions))
    nil))

(defun subagent-preset-selection-resolve (selection request)
  "Validate the model's REQUEST and apply the deployment default.

Answers the selected preset id, or NIL to inherit the parent's."
  (let ((id (getf request :agent-preset)))
    (if (null id)
        (subagent-preset-selection-agent-preset selection)
        (let ((choices (subagent-preset-selection-choices selection)))
          (unless choices
            (error "agent_preset selection is disabled for this tool instance"))
          (unless (and (stringp id) (member id choices :test #'equal))
            (error "agent_preset must be one of: ~{~a~^, ~}" choices))
          id))))
