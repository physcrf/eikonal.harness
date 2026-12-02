;;;; index.lisp --- the plan projection, the controller service, and the exit tool
;;;;
;;;; Port of `plan/plan-mode/src/index.ts' (with the pure types of `types.ts'
;;;; folded in).  Plan mode is logged per-agent collaboration state: while active
;;;; a deployment-owned guidance section joins each model request, and
;;;; `exit_plan_mode` presents the completed plan for user review.  The `plan'
;;;; projection folds the session log, so resume and fork restore the state.
;;;; User selections stay pending until the next accepted in-turn pre-step; the
;;;; service includes the selected state in the proposed step assembly, then
;;;; appends `plan/mode' from `agent/pre-step' only when the step is accepted.
;;;; The exit tool remains registered while plan mode is inactive, so entering or
;;;; leaving plan mode changes only the prompt section, never the request tool
;;;; catalog.
;;;;
;;;; Differences from the original:
;;;;
;;;;   A mode value is a keyword, and an absent selection is the symbol NULL
;;;;     Upstream's string literals become keywords, as everywhere in this port.
;;;;     The stated null of `wanted', `running', and `activeAtLastHeader' is the
;;;;     symbol `NULL' — the port's JSON null — because NIL is JSON false here, so
;;;;     a selection targeting "off" and no selection at all would otherwise be
;;;;     one value.  `active' and `wanted' are therefore T/NIL, and the four
;;;;     state fields are hyphenated keywords, the port's spelling for a fold's
;;;;     own vocabulary.
;;;;   The projection's state is a plist, and the schema is schemastery
;;;;     `zod.object' is `SCHEMA-OBJECT' and `.strict()' has no counterpart: the
;;;;     resolver keeps an undeclared key rather than refusing it, and the port's
;;;;     fold never produces one.  `CommandId' is a branded string upstream and a
;;;;     plain string here, brands being dropped repository-wide.
;;;;   The controller is a native DEFINE-SERVICE class
;;;;     `super(ctx, 'planMode')' names the service `plan-mode' and `static
;;;;     inject' is the plugin's declared dependencies, so a deployment without
;;;;     the projection registry never activates it.  Here CONTEXT, TOOLS,
;;;;     PROMPTS, PROJECTIONS, and the optional AGENTS registry are constructor
;;;;     arguments, so no body resolves a service through `cordis:context-get'.
;;;;     ACTIVATE registers the pre-step listener, the prompt section, the
;;;;     projection unit, and the exit tool and keeps every disposer; DEACTIVATE
;;;;     runs them in reverse.  A missing mandatory argument refuses activation,
;;;;     which is the deployment failure the injection list produced.
;;;;   The `/plan' command is NOT ported
;;;;     It registers inside `ctx.inject(['commands'], …)' against the
;;;;     `@deepseek-ai/dsh-commands' registry, which this repository does not
;;;;     have.  The controller still reads command lifecycle events through the
;;;;     `plan' projection — a log written by such a registry folds correctly —
;;;;     but it contributes no command of its own.
;;;;   The review path stops at the missing user-questions channel
;;;;     Upstream asks `ctx.get('userQuestions')' to present the plan and reads
;;;;     the answer; `@deepseek-ai/dsh-user-questions' is not ported, so the seam
;;;;     is never composed and the call degrades through upstream's own absence
;;;;     refusal.  The ask, the dismissal handling, the approval test, the
;;;;     keep-planning errors, and the reloaded-service guard are therefore not
;;;;     ported; the test file header records each unported case.
;;;;   The disposal flag has no counterpart
;;;;     Upstream's `disposed' flag is read only by the reloaded-service guard
;;;;     above, which is unreachable here, so the lifetime effect exists only to
;;;;     own the registrations — which the fiber already does — and is omitted.
;;;;   The pre-step listener takes the payload plist and the `next' thunk
;;;;     Upstream destructures `{ agent, signal }' and awaits `next()'; here the
;;;;     fused payload carries `:AGENT' and `:SIGNAL' and `NEXT' is a thunk whose
;;;;     answer is the composed decision.
;;;;   `Object.keys(config)' is the config plist's own keys
;;;;     An empty configuration is +EMPTY-OBJECT+ here, not a plist, so the two
;;;;     spellings of "no configuration" are folded before the walk.  A keyword
;;;;     key renders as its lowercase name, which is how the diagnostic names the
;;;;     upstream field.

(in-package #:eikonal.harness.native.plan-mode)

;;; ---------------------------------------------------------------------------
;;; Names this module owns
;;; ---------------------------------------------------------------------------

(defconstant +plan-mode-service-name+ 'plan-mode
  "The name the controller registers under, as a context key.

Upstream spells it `planMode'; a context resolves a service by whatever key it was
provided under, and EQUAL keeps a symbol and a string apart, so the name is one
exported symbol every consumer imports rather than one string each spells.")

(alexandria:define-constant +exit-plan-mode-name+ "exit_plan_mode"
  :test #'equalp
  :documentation "The model-facing exit tool's name.  It stays registered while plan mode is
inactive so the request tool catalog is stable across transitions.

A constant: ALEXANDRIA:DEFINE-CONSTANT's EQUALP test replaces the equal value on reload without the EQL mismatch DEFCONSTANT would signal.")

(alexandria:define-constant +plan-policy-section-name+ "plan:policy"
  :test #'equalp
  :documentation "The prompt section the deployment's plan guidance renders into.

A string, because it is the name a model-facing prompt shows and the name a
composition would shadow.")

(alexandria:define-constant +whitespace+ '(#\Space #\Tab #\Newline #\Return #\Page #\Vt)
  :test #'equalp
  :documentation "The characters `String.prototype.trim' strips on the ASCII side.

The Unicode spaces it also strips never appear in a plan or a mode argument, and a
char bag is what STRING-TRIM takes.")

(defun %trim (text)
  "TEXT without leading or trailing whitespace, the original's `.trim()'."
  (string-trim +whitespace+ text))

;;; ---------------------------------------------------------------------------
;;; The plan projection
;;; ---------------------------------------------------------------------------

(defparameter +plan-state-schema+
  (schemastery:schema-object
   (list :active (schemastery:schema-boolean)
         :wanted (schemastery:schema-union
                  (list (schemastery:schema-boolean) (schemastery:schema-const 'null)))
         :running (schemastery:schema-union
                   (list (schemastery:schema-object
                          (list :command-id (schemastery:schema-string)
                                :wanted (schemastery:schema-boolean)))
                         (schemastery:schema-const 'null)))
         :active-at-last-header (schemastery:schema-union
                                 (list (schemastery:schema-boolean)
                                       (schemastery:schema-const 'null)))))
  "The host projection's state: the logged mode and the selection in flight.

`ACTIVE' is the logged mode in force; `WANTED' is a selection's target mode, or
the symbol `NULL' when none is outstanding; `RUNNING' is the latest plan command
awaiting its paired settlement, or `NULL'; and `ACTIVE-AT-LAST-HEADER' is the mode
the latest `request/header' recorded, or `NULL' before one.

The schema is not a strict object, the one place the port cannot follow zod's
`.strict()': the resolver keeps an undeclared key instead of refusing it, and the
fold never produces one.")

(defparameter +plan-view-schema+
  (schemastery:schema-object
   (list :active (schemastery:schema-boolean)
         :pending (schemastery:schema-boolean)))
  "The wire payload schema of the `plan' projection: the cropped client view.")

(defun %plan-state-ref (state)
  "STATE rebuilt in the field order the state schema declares."
  (list :active (getf state :active)
        :wanted (getf state :wanted)
        :running (getf state :running)
        :active-at-last-header (getf state :active-at-last-header)))

(defun %plan-running (state)
  "STATE's running selection command, or NIL when none is outstanding."
  (let ((running (getf state :running)))
    (if (json-null-p running) nil running)))

(defun %plan-apply (state event)
  "The plan fold: the latest plan selection, committed mode, and header snapshot.

An event that is not one of the four the unit reads answers STATE itself, which is
what produces no downstream work."
  (let ((type (event-type event))
        (data (event-data event)))
    (cond
      ((and (eq type :command/run) (equal (getf data :name) "plan"))
       ;; A command lifecycle with omitted input carries no plan selection.
       (if (not (member :args data))
           state
           (let ((wanted (not (equal (%trim (getf data :args)) "off"))))
             (%plan-state-ref
              (list :active (getf state :active)
                    :wanted (getf state :wanted)
                    :running (list :command-id (getf data :command-id)
                                   :wanted wanted)
                    :active-at-last-header (getf state :active-at-last-header))))))
      ((and (eq type :command/done)
            (let ((running (%plan-running state)))
              (and running
                   (equal (getf data :command-id) (getf running :command-id)))))
       ;; A settlement only records the selection when the command succeeded AND
       ;; it targets a state other than the logged one; selecting the mode already
       ;; in force nets to no selection.
       (let ((running (%plan-running state)))
         (%plan-state-ref
          (list :active (getf state :active)
                :wanted (if (and (eq (getf data :kind) :success)
                                 (not (eql (getf running :wanted) (getf state :active))))
                            (getf running :wanted)
                            'null)
                :running 'null
                :active-at-last-header (getf state :active-at-last-header)))))
      ((eq type :plan/mode)
       (%plan-state-ref
        (list :active (getf data :active)
              :wanted 'null
              :running (getf state :running)
              :active-at-last-header (getf state :active-at-last-header))))
      ((eq type :request/header)
       (%plan-state-ref
        (list :active (getf state :active)
              :wanted (getf state :wanted)
              :running (getf state :running)
              :active-at-last-header (getf state :active))))
      (t state))))

(defun %plan-view (state)
  "The cropped client view of STATE: the mode in force and whether a selection is
still pending.

A selection is pending when its target differs from the logged mode and no later
`plan/mode' event has recorded that state."
  (let* ((running (%plan-running state))
         (wanted (if running (getf running :wanted) (getf state :wanted)))
         (active (getf state :active)))
    (list :active active
          :pending (and (not (json-null-p wanted))
                        (not (eql wanted active))))))

(defparameter +plan-projection-definition+
  (make-projection-definition
   :key "plan"
   :state-schema +plan-state-schema+
   :init (lambda (header inherited)
           (declare (ignore header inherited))
           (list :active nil :wanted 'null :running 'null
                 :active-at-last-header 'null))
   :apply #'%plan-apply
   :wire-view-schema +plan-view-schema+
   :wire-view #'%plan-view
   :state-version 3)
  "Projection of logged plan selections and committed mode.

The state version is 3, as upstream's is: it is the persisted-cache invalidation
version, so a row written by an older fold is discarded rather than forward-applied
into garbage.")

(defun %plan-state (controller session)
  "Read the required plan projection state for SESSION, or fail.

CONTROLLER owns the projection registry instance the composition injected, so a
reading helper never looks a service up."
  (let ((registry (plan-mode-controller-projections controller)))
    (multiple-value-bind (state present)
        (session-projection-registry-state-of registry session "plan")
      (unless present
        (error 'plan-mode-projection-missing-error :projection "plan"))
      state)))

(defun %logged-active (controller session)
  "The mode SESSION's log records, as the projection folds it."
  (getf (%plan-state controller session) :active))

(defun %logged-active-at-last-header (controller session)
  "The mode the latest `request/header' recorded, T/NIL, or the symbol NULL
before the first header.

Upstream collapses null to `undefined' with `??'; the port keeps JSON null, which
is a value no truth test confuses with the false it must be told apart from."
  (getf (%plan-state controller session) :active-at-last-header))

(defun %exit-disclosed-p (controller context)
  "Whether this step may call `exit_plan_mode', and the latch that keeps it so.

The condition runs once per proposed step before prompt assembly, so the first step
of a Session that selects plan mode declares the tool together with the guidance,
and every later step keeps it even after plan mode is left.  The latch is per
Session and weakly held: plan mode is durable state, and so is having offered the
way out of it."
  (let* ((agent (getf context :agent))
         (session (and agent (agent-session agent))))
    (when session
      (unless (gethash session (%disclosed controller))
        (when (getf (%plan-state controller session) :active)
          (setf (gethash session (%disclosed controller)) t)))
      (not (null (gethash session (%disclosed controller)))))))

(defun %has-open-turn (controller session)
  "Whether SESSION has an open turn, read from the required turnBoundary fold.

The open-turn fold is the idle signal: agent status stays `running' through
post-turn checkpointing, when no further in-turn pre-step runs."
  ;; The agent registry owns turn state; a composition without it falls back to
  ;; the projection registry's deprecated read, which is what lets a bare
  ;; controller mount keep working while consumers migrate.
  (let ((agents (plan-mode-controller-agents controller)))
    (if agents
        (let ((state (agent-registry-turn-boundary-of agents session)))
          (unless state
            (error 'plan-mode-projection-missing-error :projection "turnBoundary"))
          (not (null (getf state :open-turn-start-seq))))
        (let ((registry (plan-mode-controller-projections controller)))
          (multiple-value-bind (state present)
              (session-projection-registry-state-of registry session "turnBoundary")
            (unless present
              (error 'plan-mode-projection-missing-error :projection "turnBoundary"))
            (not (null (getf state :open-turn-start-seq))))))))

;;; ---------------------------------------------------------------------------
;;; The deployment guidance configuration
;;; ---------------------------------------------------------------------------

(defun %config-key-name (key)
  "KEY as the upstream field name a diagnostic spells."
  (if (keywordp key)
      (string-downcase (symbol-name key))
      (princ-to-string key)))

(defun resolve-config (config)
  "Validate deployment-owned plan guidance.

Missing, blank, non-string, or unknown fields fail at service activation rather than
being ignored.  Answers a detached config: a fresh plist holding the one validated
field."
  (let ((entries (if (listp config) config '())))
    (let ((section (getf entries :section)))
      (unless (stringp section)
        (error 'plan-mode-config-string-error))
      (when (zerop (length (%trim section)))
        (error 'plan-mode-config-blank-error))
      (let ((unknown (loop for (key) on entries by #'cddr
                           unless (eq key :section)
                             collect (%config-key-name key))))
        (when unknown
          (error 'plan-mode-config-unknown-key-error :keys unknown)))
      (list :section section))))

;;; ---------------------------------------------------------------------------
;;; The controller
;;; ---------------------------------------------------------------------------

(define-service plan-mode-controller
    (:documentation
     "The plan-mode controller, published as the `plan-mode' service.

Owns logged plan state, applies and narrates the selected state at step start, the
`plan:policy' section, and the stable exit tool.  Client carriers expose the
projection's cropped `(active pending)' view.

CONTEXT is the registration context that owns every effect; TOOLS, PROMPTS, and
PROJECTIONS are the three mandatory registries as constructor arguments, because
both the fold and the exit tool are installed at activation: without the registry
there is no state to read, and without a prompt registry there is no guidance to
render.  AGENTS is the optional live agent registry whose turn-boundary fold the
selection logic reads first; a composition without one falls back to the
projection registry's deprecated read.  CONFIGURATION is the row's own config
plist.  The command registry upstream also injects is not ported, so no command
contribution is installed.

ACTIVATE keeps every registration's disposer and DEACTIVATE runs them in reverse,
so unloading the service withdraws the pre-step listener, the prompt section, the
projection unit, and the tool together.")
  ((context :initarg :context :reader plan-mode-controller-context)
   (tools :initarg :tools :reader plan-mode-controller-tools)
   (prompts :initarg :prompts :reader plan-mode-controller-prompts)
   (projections :initarg :projections :reader plan-mode-controller-projections)
   (agents :initarg :agents :initform nil :reader plan-mode-controller-agents)
   (configuration :initarg :configuration :initarg :config :initform nil
                  :reader plan-mode-controller-configuration)
   (section :initform nil :accessor plan-mode-controller-section)
   (pending :initform (make-hash-table :test #'eq :weakness :key)
            :accessor %pending)
   (disclosed :initform (make-hash-table :test #'eq :weakness :key)
              :accessor %disclosed)
   (disposers :initform '() :accessor plan-mode-controller-disposers)))

(defmethod activate ((controller plan-mode-controller))
  "Validate the guidance, then install the listener, section, fold, and exit tool.

Every registration's disposer is kept the moment it lands, so a later failure is
withdrawn through DEACTIVATE and the context's rollback never leaves a handler
naming a dead service."
  (let ((context (plan-mode-controller-context controller))
        (tools (plan-mode-controller-tools controller))
        (prompts (plan-mode-controller-prompts controller))
        (registry (plan-mode-controller-projections controller)))
    (unless context
      (error "plan-mode-controller requires a :CONTEXT context"))
    (unless tools
      (error "plan-mode-controller requires a :TOOLS registry"))
    (unless prompts
      (error "plan-mode-controller requires a :PROMPTS registry"))
    (unless registry
      (error "plan-mode-controller requires a :PROJECTIONS registry"))
    (setf (plan-mode-controller-section controller)
          (getf (resolve-config (plan-mode-controller-configuration controller))
                :section)
          (%pending controller) (make-hash-table :test #'eq :weakness :key)
          (%disclosed controller) (make-hash-table :test #'eq :weakness :key)
          (plan-mode-controller-disposers controller) '())
    (let ((disposers '()))
      (labels ((keep (dispose)
                 (setf disposers (append disposers (list dispose))
                       (plan-mode-controller-disposers controller) disposers)))
        (handler-case
            (progn
              ;; Pre-step is outside Session.append publication, so it can append
              ;; the log-only mode event inside an open turn without re-entering
              ;; the session.  A failed append remains pending for a later
              ;; accepted in-turn pre-step, and policy cannot block the step.
              (keep (cordis:context-on
                     context 'agent/pre-step
                     (lambda (payload next)
                       (%pre-step controller payload next))))
              (keep (system-prompt-section
                     prompts context
                     (list :name +plan-policy-section-name+
                           :order (system-prompt-get-section-order
                                   prompts :plan-policy)
                           :text (lambda (assemble-context)
                                   (%plan-policy-text controller assemble-context)))))
              (let ((handle (session-projection-registry-register
                             registry context +plan-projection-definition+)))
                (keep (lambda () (projection-handle-dispose handle))))
              ;; Conditional disclosure, as 0.2.1-rc.2 states it: the exit tool
              ;; is declared from the first step whose selected plan state is
              ;; active and stays declared for the rest of the Session, so a
              ;; Session that never entered plan mode does not offer a way out of
              ;; it.  Registration stays unconditional — the condition decides
              ;; what the request lists, and a direct call while inactive still
              ;; fails with the ordinary refusal.
              (keep (tool-runtime-register
                     tools context (%exit-plan-mode-tool controller)
                     (list :when (lambda (assemble-context)
                                   (%exit-disclosed-p controller assemble-context)))))
              controller)
          (error (condition)
            (deactivate controller)
            (error condition)))))))

(defmethod deactivate ((controller plan-mode-controller))
  "Run every registration's disposer, in reverse registration order.

A failed ACTIVATE calls this too, so every step is safe after a partial start: an
empty disposer list is a no-op, and a released projection handle is already
disposed."
  (dolist (dispose (reverse (plan-mode-controller-disposers controller)))
    (funcall dispose))
  (setf (plan-mode-controller-disposers controller) '()
        (%pending controller) (make-hash-table :test #'eq :weakness :key)
        (%disclosed controller) (make-hash-table :test #'eq :weakness :key))
  (values))

(defun %plan-policy-text (controller context)
  "The plan guidance a request assembly renders, or the empty string.

While a selection is pending its target decides, because the picker's optimistic
state is what the model should be told; otherwise the logged mode decides.  An
agent-less assembly contributes the empty string."
  (let ((agent (getf context :agent)))
    (if (null agent)
        ""
        (let* ((session (agent-session agent))
               (pending (gethash session (%pending controller))))
          (if (if pending
                  (getf pending :active)
                  (%logged-active controller session))
              (plan-mode-controller-section controller)
              "")))))

(defun %narration (controller session target)
  "Build a user-switch notice when the last logged header described the other
mode, or NIL when there is nothing to narrate.

The narration is already one sentence, so it is its own summary; the `:form' is
`notice' because a carrier presents it as one."
  (let ((told (%logged-active-at-last-header controller session)))
    (if (or (json-null-p told) (eql told target))
        nil
        (let ((text (if target
                        "The user switched this session to plan mode."
                        "The user switched this session back to the default mode.")))
          (create-user-message
           (vector (list :type :text :text text))
           (list :kind :plan-mode :form :notice :summary text))))))

(defun %on-boundary (controller session)
  "Append one pending selection before the next request assembly.

An append that fails propagates: the pending intent is deleted only after a landed
append, so a failed durable write leaves the selection retryable rather than
dropped, and the caller contains the failure instead of blocking the prompt."
  (let ((pending (gethash session (%pending controller))))
    (when pending
      (let ((target (getf pending :active)))
        (if (eql target (%logged-active controller session))
            (remhash session (%pending controller))
            (progn
              (session-append session :plan/mode (list :active target))
              (remhash session (%pending controller))))))
    (values)))

(defun %with-narration (decision narration)
  "DECISION with NARRATION appended to its message batch, other keys preserved."
  (let* ((messages (getf decision :messages))
         (count (length messages))
         (extended (make-array (1+ count))))
    (loop for index from 0 below count
          do (setf (aref extended index) (aref messages index)))
    (setf (aref extended count) narration)
    (list* :messages extended
           (loop for (key value) on decision by #'cddr
                 unless (eq key :messages) append (list key value)))))

(defun %pre-step (controller payload next)
  "The `agent/pre-step' listener that flushes a selection and narrates it.

It declines for a rejected step, an aborted signal, and no pending selection; the
narration is computed before the flush, because the flush is what records the new
mode and clears the pending intent."
  (let* ((decision (funcall next))
         (agent (getf payload :agent))
         (signal (getf payload :signal))
         (session (and agent (agent-session agent)))
         (pending (and session (gethash session (%pending controller)))))
    (if (or (eq (getf decision :kind) :reject)
            (and signal (abort-signal-aborted-p signal))
            (null pending))
        decision
        (let ((narration (%narration controller session (getf pending :active))))
          (handler-case (%on-boundary controller session)
            (error (condition)
              (cordis:logger-warn
               (cordis:context-logger (plan-mode-controller-context controller)) "~a"
               (format nil "dsh-plan-mode: failed to append selected plan mode at step start: ~a"
                       (princ-to-string condition)))
              (return-from %pre-step decision)))
          (if (or (not (getf pending :narrate)) (null narration))
              decision
              (%with-narration decision narration))))))

(defun plan-mode-controller-get (controller agent)
  "Read the logged plan state and any selection awaiting the next accepted pre-step.

Answers `(:ACTIVE MODE [:PENDING MODE])'; the `:PENDING' key is present only while
a selection is in flight, so a consumer can tell no selection from a selection
whose target is false."
  (let* ((session (agent-session agent))
         (active (%logged-active controller session))
         (pending (gethash session (%pending controller))))
    (if pending
        (list :active active :pending (getf pending :active))
        (list :active active))))

(defun plan-mode-controller-set (controller agent active)
  "Select whether plan mode should be active for AGENT.

Between turns the change is appended immediately, because no in-turn pre-step will
run until another prompt starts a turn.  During an open turn the selection stays
pending until the next accepted in-turn pre-step.  Repeated selection of the
current or already-pending state is a no-op.

Answers what happened: `:COMMITTED' (logged now), `:QUEUED' (awaiting the next
accepted in-turn pre-step), `:CANCELLED' (an opposite pending selection was
cleared; the logged state already matches), or `:NOOP' (already in that state)."
  (let* ((session (agent-session agent))
         (pending (gethash session (%pending controller)))
         (target (if pending (getf pending :active) (%logged-active controller session))))
    (cond
      ((eql active target) :noop)
      ((%has-open-turn controller session)
       (setf (gethash session (%pending controller))
             (list :active active :narrate t))
       (if (eql (%logged-active controller session) active) :cancelled :queued))
      ;; No open turn: commit now.  The pending intent is deleted only after
      ;; append succeeds, so a failed durable write leaves the selection
      ;; retryable rather than dropped.
      ((eql active (%logged-active controller session))
       (remhash session (%pending controller))
       :cancelled)
      (t
       (session-append session :plan/mode (list :active active))
       (remhash session (%pending controller))
       (let ((narration (%narration controller session active)))
         (when narration (agent-inject agent narration)))
       :committed))))

;;; ---------------------------------------------------------------------------
;;; The exit tool
;;; ---------------------------------------------------------------------------

(defparameter +exit-plan-mode-description+
  (concatenate 'string
               "Use only in plan mode. Present your plan for the user's review and, on approval, leave plan mode. "
               "Send the COMPLETE plan as markdown, starting with a # heading that names it. "
               "The user may approve (carry out the plan from your next step) or keep "
               "planning — their feedback comes back in the tool result; revise and present again.")
  "The exit tool's model-facing description, verbatim.")

(alexandria:define-constant +exit-plan-mode-approval-text+ "Plan approved — plan mode exited; carry out the plan starting with your next step."
  :test #'equalp
  :documentation "The one text block an approved plan renders.")

(defparameter +exit-plan-mode-output-schema+
  (list "type" "object" "additionalProperties" nil
        "properties" (list "approved" (list "type" "boolean" "const" t
                                            "required" t)))
  "The exit tool's output contract: one `approved' flag that is always true.")

(defparameter +heading-scanner+ (cl-ppcre:create-scanner "^#{1,6}\\s+(.+?)\\s*$")
  "A markdown heading line of any level, capturing its text without trailing
whitespace.")

(defparameter +plan-open-scanner+ (cl-ppcre:create-scanner "^#\\s+\\S")
  "A plan that opens with a `# heading' and a non-space character after it.")

(defun first-heading (plan)
  "The plan's first markdown heading text (any level), or NIL when it has none."
  (loop with length = (length plan)
        for start = 0 then (1+ end)
        for end = (or (position #\Newline plan :start start) length)
        do (let ((line (subseq plan start end)))
             (multiple-value-bind (match-start match-end reg-starts reg-ends)
                 (cl-ppcre:scan +heading-scanner+ line)
               (declare (ignore match-end))
               (when match-start
                 (return (subseq line (aref reg-starts 0) (aref reg-ends 0))))))
        while (< end length)
        finally (return nil)))

(defun %execute-exit-plan-mode (controller args exec)
  "Run one exit call: refuse the unreachable cases, then fail on the missing seam.

The agent-less, inactive, and plan-shape refusals are upstream's own, in upstream's
order, before the review channel is consulted.  The channel
(`@deepseek-ai/dsh-user-questions') is not ported and so is never composed; the
call therefore degrades through upstream's own absence refusal rather than
pretending a plan was reviewed."
  (let ((agent (execution-agent exec)))
    (unless agent
      (error 'exit-plan-mode-agent-required-error))
    (let ((plan (json-object-field args "plan")))
      (unless (%logged-active controller (agent-session agent))
        (error 'exit-plan-mode-inactive-error))
      (unless (cl-ppcre:scan +plan-open-scanner+ (%trim plan))
        (error 'exit-plan-mode-plan-shape-error))
      (error 'plan-review-unavailable-error))))

(defun %present-exit-plan-mode-call (args)
  "Present one pending exit call as a generic card titled by the plan's heading."
  (let ((plan (json-object-field args "plan")))
    (list :card :generic
          :title (or (first-heading plan) "Plan")
          :kind :other
          :content (vector (list :type :text :text plan)))))

(defun %present-exit-plan-mode-result (args result)
  "Present one completed exit call as a generic review card."
  (declare (ignore args))
  (list :card :generic
        :title "Plan review"
        :content (getf result :content)))

(defun %exit-plan-mode-tool (controller)
  "Build the registry-ready exit tool bound to CONTROLLER."
  (define-tool
   (list :name +exit-plan-mode-name+
         :description +exit-plan-mode-description+
         :parameters
         (list "plan" (list "type" "string" "required" t
                            "description" "The complete plan, as markdown, starting with a # heading that names it."))
         :output
         (list :schema +exit-plan-mode-output-schema+
               :render (lambda (args value)
                         (declare (ignore args value))
                         (vector (list :type :text
                                       :text +exit-plan-mode-approval-text+))))
         :execute (lambda (args exec)
                    (%execute-exit-plan-mode controller args exec))
         :present-call #'%present-exit-plan-mode-call
         :present-result #'%present-exit-plan-mode-result)))
