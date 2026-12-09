;;;; plan.lisp --- the orchestration plan a run executes
;;;;
;;;; The original executes a JavaScript orchestration script in a VM realm: the script calls
;;;; `agent()', `parallel()', `pipeline()', `phase()', and `log()', and its `return' value is the
;;;; run's result.  This port has no JavaScript engine, and evaluating model-authored code in
;;;; the harness process would be a sandbox hole rather than a feature, so the orchestration is
;;;; a **declarative plan**: the same capabilities, expressed as JSON data the engine walks.
;;;;
;;;; Differences from the original:
;;;;   The plan is data, not code
;;;;     `agent()' becomes a step `{"agent": {...}}', `parallel()' a step `{"parallel": [...]}', and
;;;;     `pipeline()' `{"pipeline": {"items": [...], "stages": [...]}}'.  Nothing in the plan can
;;;;     run host code, so the plan is safe to accept from a model.
;;;;   `pipeline` hands each stage the current item as context
;;;;     The original's stage receives `(item, index)` and builds its own prompt.  A plan cannot
;;;;     compute a prompt, so the engine appends the item's JSON to the stage's prompt — the
;;;;     convention this port documents in the tool description.
;;;;   Every call runs in order
;;;;     The original fans out concurrently.  This port's agent loop and session state are
;;;;     single-threaded (see log.md §4.4), so a `parallel' step runs its calls in plan order and
;;;;     answers the array: the shape is the same, the wall-clock overlap is the composition's
;;;;     decision, not this engine's.

(in-package #:eikonal.harness.native.workflow-ptc)

;;; ---------------------------------------------------------------------------
;;; Reading the plan
;;;;

(alexandria:define-constant +plan-step-kinds+ '("agent" "parallel" "pipeline" "phase" "log")
  :test #'equalp
  :documentation "The step kinds a plan may state, one per step object.")

(eikonal.harness.util.closed-set:define-closed-set +plan-step-kind-keywords+
    plan-step-kind-p
  (:agent :parallel :pipeline :phase :log))

(defun %plan-fail (control &rest arguments)
  (apply #'workflow-fail "INVALID_ARGUMENT" control arguments))

(defun %member-p (object name)
  "Whether the plist OBJECT states NAME at all, separate from a JSON false/NIL value."
  (loop for (key nil) on object by #'cddr
        thereis (equal key name)))

(defun plan-call-from-json (value label)
  "VALUE validated as one agent call, answering `(:prompt … [:label] [:schema] [:provider] [:model])'.

LABEL names the member in a refusal, so a model reading the failure knows which call to fix."
  (unless (consp value)
    (%plan-fail "~a must be an object" label))
  (dolist (key (loop for (key nil) on value by #'cddr collect key))
    (unless (member key '("prompt" "label" "schema" "provider" "model") :test #'equal)
      (apply #'workflow-fail "UNSUPPORTED_OPTION"
             "~a states \"~a\", which this engine does not support (supported: prompt, label, schema, provider, model)"
             (list label key))))
  (let ((prompt (json-object-field value "prompt")))
    (unless (and (stringp prompt) (plusp (length prompt)))
      (%plan-fail "~a.prompt must be a non-empty string" label))
    (dolist (key '("label" "provider" "model"))
      (let ((member (json-object-field value key)))
        (when (and member (not (stringp member)))
          (%plan-fail "~a.~a must be a string when present" label key))))
    (let ((schema (json-object-field value "schema")))
      (when (and schema (not (consp schema)))
        (%plan-fail "~a.schema must be an object" label))
      (append (list :prompt prompt)
              (when (json-object-field value "label")
                (list :label (json-object-field value "label")))
              (when schema (list :schema schema))
              (when (json-object-field value "provider")
                (list :provider (json-object-field value "provider")))
              (when (json-object-field value "model")
                (list :model (json-object-field value "model")))))))

(eikonal.harness.util.closed-set:define-closed-dispatch %plan-step-body
    (kind member index) +plan-step-kind-keywords+
  (:phase
   (check-phase member)
   (list :kind :phase :title member))
  (:log
   (check-log member)
   (list :kind :log :message member))
  (:agent
   (list :kind :agent
         :call (plan-call-from-json member (format nil "plan.steps[~a].agent" index))))
  (:parallel
   (unless (vectorp member)
     (%plan-fail "plan.steps[~a].parallel must be an array of agent calls" index))
   (when (zerop (length member))
     (%plan-fail "plan.steps[~a].parallel must not be empty" index))
   (list :kind :parallel
         :calls (loop for call across member
                      for inner from 0
                      collect (plan-call-from-json
                               call (format nil "plan.steps[~a].parallel[~a]" index inner)))))
  (:pipeline
   (unless (consp member)
     (%plan-fail "plan.steps[~a].pipeline must be an object with items and stages" index))
   (let ((items (json-object-field member "items"))
         (stages (json-object-field member "stages")))
     (unless (vectorp items)
       (%plan-fail "plan.steps[~a].pipeline.items must be an array" index))
     (unless (and (vectorp stages) (plusp (length stages)))
       (%plan-fail "plan.steps[~a].pipeline.stages must be a non-empty array of agent calls" index))
     (list :kind :pipeline
           :items (coerce items 'list)
           :calls (loop for call across stages
                        for inner from 0
                        collect (plan-call-from-json
                                 call (format nil "plan.steps[~a].pipeline.stages[~a]" index inner)))))))

(defun %plan-step (value index)
  "VALUE validated as one plan step, answering the normalized step plist."
  (unless (consp value)
    (%plan-fail "plan.steps[~a] must be an object" index))
  (let ((stated (loop for (key nil) on value by #'cddr
                      when (member key +plan-step-kinds+ :test #'equal)
                        collect key)))
    (unless (= 1 (length stated))
      (%plan-fail "plan.steps[~a] must state exactly one of agent, parallel, pipeline, phase, log" index))
    (dolist (key (loop for (key nil) on value by #'cddr collect key))
      (unless (member key +plan-step-kinds+ :test #'equal)
        (%plan-fail "plan.steps[~a] states the unsupported member \"~a\"" index key)))
    (let ((kind (intern (string-upcase (first stated)) :keyword))
          (member (json-object-field value (first stated))))
      (%plan-step-body kind member index))))

(defun plan-from-json (value)
  "VALUE validated as a plan, answering `(:steps STEP…)'."
  (unless (and (consp value) (%member-p value "steps"))
    (%plan-fail "the plan must be an object with a steps array"))
  (let ((steps (json-object-field value "steps")))
    (unless (vectorp steps)
      (%plan-fail "plan.steps must be an array"))
    (when (zerop (length steps))
      (%plan-fail "plan.steps must not be empty"))
    (list :steps (loop for step across steps
                       for index from 0
                       collect (%plan-step step index)))))
