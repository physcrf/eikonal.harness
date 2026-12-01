;;;; types.lisp --- client-safe payloads and declarations of the agent-preset domain
;;;;
;;;; Port of packages/preset/agent-preset-registry/src/types.ts.
;;;;
;;;; The domain owns four client payloads (one row per declared preset, the
;;;; roster, one rendered composition document, and the public `AgentPreset'
;;;; record a consumer reads), the remote error codes the service answers with,
;;;; and the event name a committed selection emits.  None of them carries
;;;; behavior; validation lives with the registry that admits them.
;;;;
;;;; Differences from the original:
;;;;
;;;;   Payloads are plists
;;;;     An `AgentPresetRow' is `(:id … :is-default … [:name …] [:description …]
;;;;     [:broken …])'; an absent optional member is absent, which is how the
;;;;     original's `undefined' optional fields read.
;;;;   `isDefault' is a stated boolean
;;;;     The row always states :IS-DEFAULT, true or false, because the original's
;;;;     field is required and a caller reads it with `.isDefault'.

(in-package #:eikonal.harness.preset.agent-preset-registry)

(alexandria:define-constant +agent-preset-selected-event+ :agent-preset/selected
  :test #'equalp
  :documentation "The durable event a committed selection appends; log-only and replayable.")

(alexandria:define-constant +agent-preset-not-found-code+ "agent-preset/not-found"
  :test #'equalp
  :documentation "Remote error detail code: no declaration supplies the requested identity.")

(alexandria:define-constant +agent-preset-invalid-code+ "agent-preset/invalid"
  :test #'equalp
  :documentation "Remote error detail code: the id is unusable, taken, or cannot be installed.")

(alexandria:define-constant +agent-preset-locked-code+ "agent-preset/locked"
  :test #'equalp
  :documentation "Remote error detail code: the conversation started, so its composition is fixed.")

(defun %agent-preset-id (value)
  "VALUE admitted as a preset identity: one nonempty string."
  (unless (and (stringp value) (plusp (length value)))
    (error "agent preset identity requires a nonempty string"))
  value)

(defun %agent-preset-optional-string (value member)
  "Refuse VALUE unless it is NIL or a string, naming MEMBER."
  (unless (or (null value) (stringp value))
    (error "~a requires a string" member))
  value)

(defun make-agent-preset-row (&key id is-default name description broken)
  "One declared preset as a client reads it.

IS-DEFAULT is stated as a boolean and answers whether a session naming no preset
composes this one.  NAME and DESCRIPTION are absent when the declaration does not
state them; BROKEN is present exactly when the declaration cannot compose a
session."
  (%agent-preset-optional-string name "agent preset name")
  (%agent-preset-optional-string description "agent preset description")
  (%agent-preset-optional-string broken "agent preset broken reason")
  (append (list :id (%agent-preset-id id)
                :is-default (and is-default t))
          (when (stringp name) (list :name name))
          (when (stringp description) (list :description description))
          (when (stringp broken) (list :broken broken))))

(defun agent-preset-row-id (row) (getf row :id))
(defun agent-preset-row-default-p (row) (getf row :is-default))
(defun agent-preset-row-name (row) (getf row :name))
(defun agent-preset-row-description (row) (getf row :description))
(defun agent-preset-row-broken (row) (getf row :broken))

(defun make-agent-preset-roster (presets)
  "The roster one deployment currently supplies, including activation failures."
  (unless (and (vectorp presets) (not (stringp presets)))
    (error "agent preset roster requires an array"))
  (list :presets presets))

(defun agent-preset-roster-presets (roster) (getf roster :presets))

(defun make-agent-preset-document (&key agent-preset content name description)
  "One preset's declared composition, rendered for reading.

CONTENT is the declared child plugin list as entry-list YAML, `!!js' expressions
included; NAME and DESCRIPTION repeat what the preset published."
  (%agent-preset-optional-string name "agent preset name")
  (%agent-preset-optional-string description "agent preset description")
  (unless (stringp content) (error "agent preset document requires content"))
  (append (list :agent-preset (%agent-preset-id agent-preset)
                :content content)
          (when (stringp name) (list :name name))
          (when (stringp description) (list :description description))))

(defun agent-preset-document-agent-preset (document) (getf document :agent-preset))
(defun agent-preset-document-content (document) (getf document :content))

(defun make-agent-preset (&key id name description order broken)
  "One declared preset and its current activation failure, if any.

ORDER is a number when stated; the registry sorts by it with the identity as the
tie-breaker."
  (%agent-preset-optional-string name "agent preset name")
  (%agent-preset-optional-string description "agent preset description")
  (%agent-preset-optional-string broken "agent preset broken reason")
  (when (and order (not (numberp order)))
    (error "agent preset order requires a number"))
  (append (list :id (%agent-preset-id id))
          (when (stringp name) (list :name name))
          (when (stringp description) (list :description description))
          (when order (list :order order))
          (when (stringp broken) (list :broken broken))))

(defun agent-preset-id (preset) (getf preset :id))
(defun agent-preset-name (preset) (getf preset :name))
(defun agent-preset-description (preset) (getf preset :description))
(defun agent-preset-order (preset) (getf preset :order))
(defun agent-preset-broken (preset) (getf preset :broken))
