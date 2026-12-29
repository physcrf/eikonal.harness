;;;; index.lisp --- the model-facing goal tools and their policy section
;;;;
;;;; Port of `goal/tool-goal/src/index.ts'.  Three Codex-shaped tools over the
;;;; persisted same-session goal domain — `get_goal', `create_goal', and
;;;; `update_goal' — plus the `tool:goal' prompt section that carries their
;;;; guidance.  Every state-changing call is authenticated before it runs (see
;;;; AUTHORITY.LISP), and a terminal update inside an autonomous goal round defers
;;;; one wrap-up instruction (see WRAPUP.LISP).
;;;;
;;;; Differences from the original:
;;;;
;;;;   The configuration is a DEFCONFIG object, resolved again as a plist
;;;;     Upstream's `Config' is a schema object; the port's `defplugin :config'
;;;;     validates through TOOL-GOAL-CONFIG, whose native projection carries the
;;;;     same shape and default.  RESOLVE-TOOL-GOAL-CONFIG still materializes the
;;;;     one threshold from a raw plist, so a direct caller keeps the same path.
;;;;   The action is read as a string, and the value keys are the wire names
;;;;     `args.action === "edit"' is a string comparison against the argument the
;;;;     model sent.  `GoalToolValue''s members keep their camelCase wire names
;;;;     because a value schema's property names are strings; the reader that
;;;;     produces them reads the goal view's hyphenated keywords.
;;;;   The value schema is the author DSL, not a raw schema object
;;;;     `GOAL_VALUE_SCHEMA' is a raw JSON Schema literal.  The port compiles the
;;;;     same shape through the author vocabulary, so the union, the closed
;;;;     objects, and the two enums are checked at compile time.
;;;;   `inject' is a list, and a list is what the inject resolver accepts
;;;;     A service list must be a list of names; a vector would be read as an
;;;;     invalid declaration.

(in-package #:eikonal.harness.native.tool-goal)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(alexandria:define-constant +tool-goal-name+ "tool-goal"
  :test #'equalp
  :documentation "The plugin's registered name.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test answers the old value when
the new one is equal, so a reload replaces the equal string without the EQL
mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +tool-goal-inject+ (list +agents-service-name+ +goal-service-name+
        +tool-runtime-service-name+ +system-prompt-service-name+
        +session-projections-service-name+)
  :test #'equalp
  :documentation "The services the plugin reads: the live agents, the goal service, the tool
registry, the prompt registry, and the projection registry.

A list rather than a vector: the inject resolver reads a list as service names
and refuses anything else.")

(alexandria:define-constant +default-blocked-after-consecutive-rounds+ 3
  :test #'equalp
  :documentation "The minimum admitted goal rounds before the model may self-report `blocked'.")

;;; The typed field accepts any number; RESOLVE-TOOL-GOAL-CONFIG owns the positive
;;; safe integer sentence and GOAL_TOOL_CONFIG_ERROR, because the schema states the
;;; shape only.

(defconfig tool-goal-config
  ((blocked-after-consecutive-rounds
    :type :number
    :default 3
    :schema (schema-default
             (schema-min (schema-step (schema-number) 1) 1)
             +default-blocked-after-consecutive-rounds+)
    :documentation
    "The minimum admitted goal rounds before the model may self-report blocked.")))

;;; ---------------------------------------------------------------------------
;;; Reading arguments
;;; ---------------------------------------------------------------------------

(defun %field (object name)
  "NAME's value in OBJECT, or NIL.  NAME is a wire field name, a string."
  (json-object-field object name))

(defun %stated-p (object name)
  "Whether OBJECT carries NAME at all.

A member that is JSON false arrives NIL here, so presence is a separate question
from value — which is what `!== undefined' asks upstream."
  (nth-value 1 (json-object-field object name)))

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page #\Vt)
  :test #'equalp
  :documentation "The characters `String.prototype.trim' strips on the ASCII side.")

(defun %trim (text)
  "TEXT without leading or trailing whitespace, the original's `.trim()'."
  (string-trim +whitespace+ text))

(defun %safe-integer-p (value)
  "Whether VALUE is an integer JavaScript represents exactly.

The lower bound is the negated upper one, which is the same symmetric range and
avoids a second imported constant for one comparison."
  (and (integerp value) (<= (- +max-safe-integer+) value +max-safe-integer+)))

(defun %has-text-p (value)
  "Whether optional text is meaningful rather than a strict-schema empty filler."
  (and (stringp value) (plusp (length value))))

(defun %has-round-cap-p (value)
  "Whether an optional round cap is meaningful rather than a zero filler."
  (and (numberp value) (not (zerop value))))

(defun %blank-p (text)
  "Whether TEXT is empty once trimmed."
  (zerop (length (%trim text))))

(defun %enum-text (value)
  "VALUE as the lower-case name text a wire enum spells."
  (if (stringp value) value (string-downcase (symbol-name value))))

;;; ---------------------------------------------------------------------------
;;; The deployment policy
;;; ---------------------------------------------------------------------------

(defun resolve-tool-goal-config (config)
  "Validate a deployment configuration and materialize its default.

Missing, NIL, and explicit values are all accepted; only a value that is not a
positive safe integer is refused.  Answers a detached plist holding the one
resolved field."
  (let* ((configuration
           (if (typep config 'tool-goal-config)
               (let ((blocked
                       (tool-goal-config-blocked-after-consecutive-rounds config)))
                 (when blocked
                   (list :blocked-after-consecutive-rounds blocked)))
               config))
         (entries (if (listp configuration) configuration '()))
         (value (getf entries :blocked-after-consecutive-rounds))
         (blocked (if (null value) +default-blocked-after-consecutive-rounds+ value)))
    (unless (and (%safe-integer-p blocked) (>= blocked 1))
      (error 'goal-tool-config-error
             :message "blockedAfterConsecutiveRounds must be a positive safe integer"))
    (list :blocked-after-consecutive-rounds blocked)))

(defun goal-tool-guidance (blocked-after)
  "Render policy guidance with its deployment-selected blocked threshold."
  (concatenate 'string
               "Use goal tools for one long-running completion objective in the current session. "
               "create_goal may infer goal intent from a direct human request in any language; do not "
               "create a goal for routine single-turn work. Call get_goal before update_goal and copy its "
               "exact goal_id and revision. After session resume or fork, an active goal is disarmed: when "
               "a human asks to continue or resume in any wording or language, use update_goal action "
               "resume to rearm it. Mark complete only when the objective is actually achieved. Mark "
               (format nil "blocked only after the same blocking condition persists for at least ~d "
                       blocked-after)
               "consecutive goal rounds, and report that concrete condition in blocked_reason; difficulty, uncertainty, "
               "or useful remaining work is not blocked."))

;;; ---------------------------------------------------------------------------
;;; The compare-and-set ref and the canonical value
;;; ---------------------------------------------------------------------------

(defun goal-ref (goal-id revision)
  "Build the exact compare-and-set ref from model arguments, or refuse it.

An empty id, an id that is not already trimmed, or a revision that is not a
positive safe integer cannot name a revision, so the model is told to read the
goal again rather than being handed a stale-revision failure from the service."
  (when (or (zerop (length goal-id))
            (not (string= goal-id (%trim goal-id)))
            (not (%safe-integer-p revision))
            (< revision 1))
    (error 'goal-tool-invalid-update-error
           :message "goal_id must be non-empty and revision must be a positive safe integer"))
  (list :id goal-id :revision revision))

(defun goal-value (goal)
  "The stable compact model result for GOAL, or the stated null when there is none.

Activation is an observation of process-local state, not replay state, so it
rides the top level rather than the durable goal snapshot."
  (if (null goal)
      (list "goal" 'null)
      (list* "goal"
             (append (list "id" (getf goal :id)
                           "revision" (getf goal :revision)
                           "objective" (getf goal :objective)
                           "phase" (%enum-text (getf goal :phase))
                           "roundsStarted" (getf goal :rounds-started)
                           "maxGoalRounds" (getf goal :max-goal-rounds))
                     (let ((reason (getf goal :blocked-reason)))
                       (when reason
                         (list "blockedReason"
                               (list "code" (getf reason :code)
                                     "message" (getf reason :message))))))
             (list "activation" (%enum-text (getf goal :activation))))))

;;; ---------------------------------------------------------------------------
;;; The output contract
;;; ---------------------------------------------------------------------------

(defun %phase-enum ()
  "The four durable lifecycle phases as a wire enum array."
  (vector "active" "paused" "blocked" "complete"))

(defun %goal-value-schema ()
  "The reusable canonical output declaration for all three goal controls.

One exact-one union: either a stated null goal, or a closed goal snapshot with
its activation observation.  A fresh node each call, because the compiler walks
the author tree."
  (list "oneOf"
        (vector
         (list "type" "object" "additionalProperties" nil
               "properties" (list "goal" (list "type" "null" "required" t)))
         (list "type" "object" "additionalProperties" nil
               "properties"
               (list "goal"
                     (list "type" "object" "additionalProperties" nil "required" t
                           "properties"
                           (list "id" (list "type" "string" "required" t)
                                 "revision" (list "type" "integer" "required" t)
                                 "objective" (list "type" "string" "required" t)
                                 "phase" (list "type" "string" "required" t
                                               "enum" (%phase-enum))
                                 "roundsStarted" (list "type" "integer" "required" t)
                                 "maxGoalRounds" (list "type" "integer" "required" t)
                                 "blockedReason"
                                 (list "type" "object" "additionalProperties" nil
                                       "properties"
                                       (list "code" (list "type" "string" "required" t)
                                             "message" (list "type" "string" "required" t)))))
                     "activation" (list "type" "string" "required" t
                                        "enum" (vector "armed" "disarmed")))))))

(defun %goal-tool-output ()
  "The shared output declaration: the canonical value's schema and its renderer."
  (list :schema (%goal-value-schema)
        :render (lambda (args value)
                  (declare (ignore args))
                  (vector (list :type :text :text (json-stringify value))))))

;;; ---------------------------------------------------------------------------
;;; Presentation
;;; ---------------------------------------------------------------------------

(defun %present (title kind &optional (raw-input nil raw-input-p))
  "A generic, args-only pending presentation shared by the goal tools.

RAW-INPUT-P is what keeps a stated NIL — a raw input of JSON false — from
collapsing into an absent one."
  (append (list :card :generic :title title :kind kind)
          (when raw-input-p (list :raw-input raw-input))))

(defun %action-title (action)
  "The pending card's title for ACTION, upstream's capitalized verb plus `goal'."
  (concatenate 'string
               (if (equal action "blocked")
                   "Mark"
                   (concatenate 'string
                                (string-upcase (subseq action 0 1))
                                (subseq action 1)))
               " goal"))

;;; ---------------------------------------------------------------------------
;;; The three tools
;;; ---------------------------------------------------------------------------

(defparameter +get-goal-description+
  (concatenate 'string
               "Read the current same-session goal, including its exact id/revision, objective, phase, completed "
               "continuation rounds, round limit, blocker reason when present, and whether another continuation is armed. "
               "Call this before updating a goal.")
  "The `get_goal' description, verbatim.")

(defparameter +create-goal-description+
  (concatenate 'string
               "Create one persisted same-session completion goal when the current direct human request "
               "is a long-running objective that should continue across autonomous goal rounds. You may "
               "infer that intent without requiring the user to say \"create a goal\". Do not use this for "
               "trivial single-turn work. Execution rejects non-human and subagent authority.")
  "The `create_goal' description, verbatim.")

(defparameter +update-goal-description+
  (concatenate 'string
               "Update the exact current goal revision. edit, pause, and resume require a direct "
               "top-level human request. During an automatic continuation of the current goal, complete "
               "and blocked are also allowed. blocked is rejected before the configured minimum round count; the model remains "
               "responsible for judging that the same condition persisted across those rounds and must explain it in blocked_reason.")
  "The `update_goal' description, verbatim.")

(alexandria:define-constant +update-actions+ (vector "edit" "pause" "resume" "complete" "blocked")
  :test #'equalp
  :documentation "Every action `update_goal' accepts, in enum order.")

(define-tool get-goal
    (:name "get_goal" :safety :read
     :slots ((ctx)))
  ()
  (declare (ignore args))
  (let ((execution (goal-tool-execution (get-goal-tool-ctx tool) exec)))
    (goal-value (goal-service-get (%goal-service (get-goal-tool-ctx tool))
                                  (goal-tool-run-agent execution)))))

(defun %get-goal-tool (ctx services)
  "Build the registry-ready `get_goal' tool bound to CTX."
  (tool-definition-plist
   (make-get-goal-tool
    :ctx services
    :name "get_goal" :safety :read
    :description +get-goal-description+
    :parameters +empty-object+
    :output (%goal-tool-output)
    :present-call (lambda (args)
                    (declare (ignore args))
                    (%present "Read current goal" :read)))))


(define-tool create-goal
    (:name "create_goal" :safety :session
     :slots ((ctx)))
  ()
  (let ((args (tool-argument-raw args))
        (ctx (create-goal-tool-ctx tool)))
    (let ((execution (goal-tool-execution ctx exec)))
      (require-direct-human ctx execution)
      (let ((agent (goal-tool-run-agent execution)))
        (goal-value
         (goal-service-create
          (%goal-service ctx) agent
          (list* :objective (%field args "objective")
                 (when (%stated-p args "max_goal_rounds")
                   (list :max-goal-rounds (%field args "max_goal_rounds"))))))))))

(defun %create-goal-tool (ctx services)
  "Build the registry-ready `create_goal' tool bound to CTX."
  (tool-definition-plist
   (make-create-goal-tool
    :ctx services
    :name "create_goal" :safety :session
    :description +create-goal-description+
    :parameters
    (list "objective"
          (list "type" "string" "required" t
                "description" "The concrete completion objective inferred from the direct human request.")
          "max_goal_rounds"
          (list "type" "number"
                "description" "Optional positive safe-integer limit on automatic continuation rounds."))
    :output (%goal-tool-output)
    :present-call (lambda (args)
                    (%present "Create goal" :other (%field args "objective"))))))


(defun %update-goal-section (ctx execution args action ref)
  "Run one `pause' or `resume' action under direct human authority.

Both actions carry no replacements, so any supplied one is refused; a resume of
the exact paused revision is refused because only the user may undo a pause."
  (require-direct-human ctx execution)
  (let ((objective (%field args "objective"))
        (rounds (%field args "max_goal_rounds"))
        (reason (%field args "blocked_reason")))
    (when (or (%has-text-p objective) (%has-round-cap-p rounds) (%has-text-p reason))
      (error 'goal-tool-invalid-update-error
             :message "objective and max_goal_rounds are valid only with action edit; blocked_reason is valid only with action blocked")))
  (let ((agent (goal-tool-run-agent execution))
        (current (goal-service-get (%goal-service ctx) (goal-tool-run-agent execution))))
    (when (and (equal action "resume")
               current
               (equal (getf current :id) (getf ref :id))
               (eql (getf current :revision) (getf ref :revision))
               (eq (getf current :phase) :paused))
      (error 'goal-tool-resume-paused-error
             :message "the model cannot resume a paused goal; the user must resume it"))
    (goal-value (if (equal action "pause")
                    (goal-service-pause (%goal-service ctx) agent ref)
                    (goal-service-resume (%goal-service ctx) agent ref)))))

(defun %update-goal-terminal (ctx exec execution args action ref blocked-after)
  "Run one `complete' or `blocked' action under completion authority.

A `blocked' report is refused before the configured minimum round count only when
the authority is the goal round itself; a direct human turn may block at once.
An autonomous terminal update defers the wrap-up instruction."
  (let ((authority (completion-authority ctx execution))
        (objective (%field args "objective"))
        (rounds (%field args "max_goal_rounds"))
        (reason (%field args "blocked_reason")))
    (when (or (%has-text-p objective) (%has-round-cap-p rounds))
      (error 'goal-tool-invalid-update-error
             :message "objective and max_goal_rounds are valid only with action edit"))
    (when (and (equal action "complete") (%has-text-p reason))
      (error 'goal-tool-invalid-update-error
             :message "blocked_reason is valid only with action blocked"))
    (when (and (equal action "blocked")
               (or (not (%stated-p args "blocked_reason")) (%blank-p reason)))
      (error 'goal-tool-invalid-update-error
             :message "blocked_reason is required with action blocked"))
    (when (and (equal action "blocked")
               (eq (getf authority :kind) :goal-round)
               (< (getf (getf authority :goal) :rounds-started) blocked-after))
      (error 'goal-tool-block-threshold-error
             :message (format nil "blocked requires at least ~d consecutive goal rounds; current round is ~d"
                              blocked-after (getf (getf authority :goal) :rounds-started))))
    (let* ((agent (goal-tool-run-agent execution))
           (goal (if (equal action "complete")
                     (goal-service-complete (%goal-service ctx) agent ref)
                     (goal-service-block (%goal-service ctx) agent ref
                                         (list :code "model-reported" :message reason)))))
      (when (eq (getf authority :kind) :goal-round)
        (funcall (execution-defer-context exec)
                 (create-user-message
                  (if (equal action "complete")
                      (render-wrapup-context (getf goal :objective))
                      (render-wrapup-context (getf goal :objective) reason))
                  (list :kind :tool-goal :form :notice
                        :summary (bound-context-summary
                                  (format nil "~a: ~a" action (getf goal :objective)))))))
      (goal-value goal))))

(define-tool update-goal
    (:name "update_goal" :safety :session
     :slots ((ctx) (blocked-after)))
  ()
  (let* ((args (tool-argument-raw args))
         (ctx (update-goal-tool-ctx tool))
         (blocked-after (update-goal-tool-blocked-after tool))
         (execution (goal-tool-execution ctx exec))
         (ref (goal-ref (%field args "goal_id") (%field args "revision")))
         (action (%field args "action")))
    (cond
      ((equal action "edit")
       (require-direct-human ctx execution)
       (when (%has-text-p (%field args "blocked_reason"))
         (error 'goal-tool-invalid-update-error
                :message "blocked_reason is valid only with action blocked"))
       (goal-value
        (goal-service-edit
         (%goal-service ctx) (goal-tool-run-agent execution) ref
         (append (when (%has-text-p (%field args "objective"))
                   (list :objective (%field args "objective")))
                 (when (%has-round-cap-p (%field args "max_goal_rounds"))
                   (list :max-goal-rounds (%field args "max_goal_rounds")))))))
      ((or (equal action "pause") (equal action "resume"))
       (%update-goal-section ctx execution args action ref))
      (t (%update-goal-terminal ctx exec execution args action ref blocked-after)))))

(defun %update-goal-tool (ctx services blocked-after)
  "Build the registry-ready `update_goal' tool bound to CTX."
  (tool-definition-plist
   (make-update-goal-tool
    :ctx services
    :blocked-after blocked-after
    :name "update_goal" :safety :session
    :description +update-goal-description+
    :parameters
    (list "goal_id"
          (list "type" "string" "required" t
                "description" "Exact id returned by get_goal.")
          "revision"
          (list "type" "number" "required" t
                "description" "Exact positive revision returned by get_goal.")
          "action"
          (list "type" "string" "required" t
                "enum" +update-actions+
                "description" "edit | pause | resume | complete | blocked")
          "objective"
          (list "type" "string"
                "description" "Replacement objective; valid only with action edit.")
          "max_goal_rounds"
          (list "type" "number"
                "description" "Replacement cap; valid only with action edit.")
          "blocked_reason"
          (list "type" "string"
                "description" "Concrete blocking condition; required only with action blocked."))
    :output (%goal-tool-output)
    :present-call
    (lambda (args)
      (%present
       (%action-title (%field args "action"))
       :other
       (let ((reason (%field args "blocked_reason"))
             (objective (%field args "objective"))
             (rounds (%field args "max_goal_rounds")))
         (cond ((%has-text-p reason) reason)
               ((%has-text-p objective) objective)
               ((%has-round-cap-p rounds) rounds)
               (t (%field args "goal_id")))))))))


;;; ---------------------------------------------------------------------------
;;; Registration
;;; ---------------------------------------------------------------------------

(defun register-tool-goal (ctx services config)
  "Register the three goal tools and their shared policy section in CTX.

The configuration is validated first, so a deployment with an unusable threshold
registers nothing at all."
  (dolist (key '(:agents :goal :projections :prompts :tools))
    (unless (getf services key)
      (error "goal tools: the ~a service was not supplied" key)))
  (let* ((resolved (resolve-tool-goal-config config))
         (blocked-after (getf resolved :blocked-after-consecutive-rounds))
         (prompts (getf services :prompts))
         (tools (getf services :tools)))
    (list
     (system-prompt-section
      prompts ctx
      (list :name "tool:goal"
            :order (system-prompt-get-section-order prompts :tool-goal)
            :text (goal-tool-guidance blocked-after)))
     (tool-runtime-register tools ctx (%get-goal-tool ctx services))
     (tool-runtime-register tools ctx (%create-goal-tool ctx services))
     (tool-runtime-register tools ctx (%update-goal-tool ctx services blocked-after)))))

(define-service goal-tool-service
    (:requires
     (list eikonal.harness.native.tools:+tool-runtime-service-name+
           eikonal.harness.native.system-prompt:+system-prompt-service-name+
           eikonal.harness.native.agent:+agents-service-name+
           eikonal.harness.native.goal:+goal-service-name+
           eikonal.harness.native.session-projection:+session-projections-service-name+)
     :mixins disposable-service-mixin
     :documentation
     "The model-facing goal tools and their policy section.

CTX is the registration context; the five services the tools read are the row's
`:inject` dependencies.  ACTIVATE registers the section and the three tools and
keeps their disposers; DEACTIVATE withdraws them in reverse order.")
  ((context :initarg :context :reader goal-tool-service-context)
   (services :initarg :services :reader goal-tool-service-services)
   (configuration :initarg :configuration :reader goal-tool-service-configuration)))

(defmethod activate ((service goal-tool-service))
  (service-add-disposers
   service
   (register-tool-goal (goal-tool-service-context service)
                       (goal-tool-service-services service)
                       (goal-tool-service-configuration service)))
  service)
