;;;; engine.lisp --- the mountable workflow engine that executes a plan
;;;;
;;;; The plugin a composition mounts as `workflow-ptc'; it provides the seam's `workflow-engine'
;;;; service.  Execution walks the plan serially (see plan.lisp for why), starts one child per
;;;; `agent' call through the subagent seam, and settles the run with a JSON result.
;;;;
;;;; Differences from the original:
;;;;   The run settles synchronously
;;;;     `start' returns a settled run rather than a live handle whose promise resolves later.
;;;;     The port has no event loop; the caller that started the run is the caller that awaits
;;;;     it, so the answer is already final and `dispose' has nothing left to wait for.
;;;;   The child runner is a slot
;;;;     The original starts children through `ctx.subagents' inside the PTC host.  Here the
;;;;     runner is a function a deployment may replace (tests do), defaulting to the subagent
;;;;     seam; the engine's caps and event discipline are independent of it.

(in-package #:eikonal.harness.workflow.workflow-ptc)

;;; ---------------------------------------------------------------------------
;;; Configuration
;;;;

(defparameter +config-schema+
  (schemastery:schema-object
   (list :provider
         (schemastery:schema-default (schemastery:schema-string) "spawn")
         :max-total-agents
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-number) 1) 1000)
         :max-items-per-call
         (schemastery:schema-default
          (schemastery:schema-min (schemastery:schema-number) 1) 4096)))
  "The engine's configuration: the child provider and the two runaway backstops.")

(defun resolve-engine-config (config)
  "CONFIG validated and defaulted, as a plist."
  (let ((resolved (schemastery:schema-validate +config-schema+ (or config '()))))
    (list :provider (getf resolved :provider)
          :max-total-agents (getf resolved :max-total-agents)
          :max-items-per-call (getf resolved :max-items-per-call))))

;;; ---------------------------------------------------------------------------
;;; The default child runner
;;;;

(defun subagent-child-runner (engine)
  "A runner that starts one child through the subagent seam.

Answers `(VALUES VALUE NIL)' on a completed child and `(VALUES NIL TEXT)' when the child
failed, which is the plan's per-item null.  Infrastructure failures (no runtime, no provider,
a refused start) signal instead, because those are fatal to the run rather than to the item."
  (lambda (request)
    (let* ((ctx (cordis:service-ctx engine))
           (runtime (cordis:context-get ctx +subagents-service-name+ :strict nil)))
      (unless runtime
        (workflow-fail "AGENT_START" "no subagent runtime is mounted; mount `subagent` to run agent calls"))
      (let* ((provider (or (getf request :provider) (getf (engine-config engine) :provider)))
             (run (handler-case
                      (subagent-runtime-start
                       runtime provider
                       (append (list :parent (getf request :parent)
                                     :label (getf request :label)
                                     :prompt (vector (list :type :text :text (getf request :prompt))))
                               (when (getf request :schema)
                                 (list :output-schema (getf request :schema)))))
                    (workflow-error (condition) (error condition))
                    (error (condition)
                      (workflow-fail "AGENT_START" "agent call could not start: ~a" condition)))))
        (unwind-protect
             (multiple-value-bind (result result-error)
                 (job-completion-await (subagent-run-result run))
               (cond
                 (result-error (values nil (princ-to-string result-error)))
                 ((subagent-result-structured-p result) (values (subagent-result-structured result) nil))
                 (t (values (output-text (subagent-result-output result)) nil))))
          (ignore-errors (funcall (subagent-run-dispose run))))))))

;;; ---------------------------------------------------------------------------
;;; The service
;;;;

(cordis:defservice workflow-ptc (workflow-engine-base)
    ((config :initform nil :accessor engine-config)
     (runner :initform nil :accessor engine-runner))
  :provide +workflow-engine-service-name+
  :config +config-schema+
  :documentation
  "Executes an orchestration plan by fanning out subagents, registered as `workflow-engine'.

The service is the seam's `workflow-engine': `start' validates the request, publishes the six
`workflow/*' events, and answers a settled run.  Mounting it is the composition's choice; the
standard profile cuts the workflow family, and a deployment that wants it adds the row.")

(defmethod initialize-instance :after ((engine workflow-ptc) &key &allow-other-keys)
  (setf (engine-config engine) (resolve-engine-config (cordis:service-config engine)))
  nil)

(defun %workflow-aborted-p (signal)
  (and signal (eikonal.harness.util.timeout:abort-signal-aborted-p signal)))

(defun %call-agent (engine parent call signal)
  "Run one plan CALL, answering `(VALUES VALUE FAILED-P)' and counting it."
  (when (%workflow-aborted-p signal)
    (workflow-fail "CANCELLED" "the workflow run was cancelled"))
  (let ((runner (or (engine-runner engine) (subagent-child-runner engine))))
    (multiple-value-bind (value failure)
        (funcall runner (append call (list :parent parent :signal signal)))
      (if failure
          (values :null t)
          (values value nil)))))

(defun %plan-result-value (value)
  "VALUE as the run's JSON result: the port's `:null' marker reads as JSON null."
  (if (eq value :null) :null value))

(defun execute-plan (engine run plan parent signal)
  "Walk PLAN, answering `(VALUES RESULT-VALUE AGENTS-STARTED)'.

A fatal workflow failure propagates; a cancelled signal ends the walk with CANCELLED."
  (let* ((config (engine-config engine))
         (max-agents (getf config :max-total-agents))
         (max-items (getf config :max-items-per-call))
         (started 0)
         (results '()))
    (labels ((call-one (call)
               (assert-agent-cap started max-agents)
               (incf started)
               (%call-agent engine parent call signal)))
      (dolist (step (getf plan :steps))
        (push (ecase (getf step :kind)
                (:phase
                 (workflow-emit-event engine "workflow/phase"
                                      (workflow-run-into-json run)
                                      (getf step :title))
                 :null)
                (:log
                 (workflow-emit-event engine "workflow/log"
                                      (workflow-run-into-json run)
                                      (getf step :message))
                 :null)
                (:agent (%plan-result-value (call-one (getf step :call))))
                (:parallel
                 (let ((calls (getf step :calls)))
                   (assert-item-cap (length calls) max-items "parallel()")
                   (coerce (loop for call in calls
                                 collect (%plan-result-value (call-one call)))
                           'vector)))
                (:pipeline
                 (let ((items (getf step :items))
                       (calls (getf step :calls)))
                   (assert-item-cap (length items) max-items "pipeline()")
                   (coerce
                    (loop for item in items
                          collect (coerce
                                   (loop for call in calls
                                         for stage from 0
                                         for prompt = (format nil "~a~%~%Input (JSON): ~a"
                                                              (getf call :prompt)
                                                              (json-stringify item))
                                         collect (%plan-result-value
                                                  (call-one (list* :prompt prompt (cddr call)))))
                                   'vector))
                    'vector))))
              results))
      (values (coerce (nreverse results) 'vector) started))))

;;; ---------------------------------------------------------------------------
;;; start
;;;;

(defun workflow-run-into-json (run)
  "RUN's identity as an event payload: its id and its meta block."
  (list :id (workflow-run-id run)
        :meta (workflow-meta-to-json (workflow-run-meta run))))

(defmethod workflow-engine-start ((engine workflow-ptc) request)
  "Validate REQUEST and execute it, answering a settled run.

META and PLAN are plain JSON data.  A refusal before the body runs signals the seam's
WORKFLOW-ERROR and publishes no `workflow/start'; a run that starts publishes one `workflow/start'
and exactly one `workflow/end', whatever settles it."
  (let* ((meta (workflow-meta-from-json (getf request :meta)))
         (plan (plan-from-json (getf request :plan)))
         (run (make-workflow-run :id (eikonal.harness.util.crypto:random-uuid) :meta meta))
         (info (workflow-run-into-json run)))
    (workflow-emit-event engine "workflow/start" info)
    (handler-case
        (multiple-value-bind (value started)
            (execute-plan engine run plan (getf request :parent) (getf request :signal))
          (setf (workflow-run-agents-started run) started)
          (setf (workflow-run-status run) :completed
                (workflow-run-value run) value)
          (workflow-emit-event engine "workflow/end" info
                               (list :stop-reason :completed
                                     :agents-started (workflow-run-agents-started run)))
          run)
      (workflow-error (condition)
        (let ((cancelled (equal "CANCELLED" (workflow-error-code condition))))
          (setf (workflow-run-status run) (if cancelled :cancelled :error)
                (workflow-run-error run) (workflow-error-message condition))
          (workflow-emit-event engine "workflow/end" info
                               (list :stop-reason (if cancelled :cancelled :error)
                                     :error (workflow-error-message condition)
                                     :agents-started (workflow-run-agents-started run)))
          run))
      (error (condition)
        (setf (workflow-run-status run) :error
              (workflow-run-error run) (princ-to-string condition))
        (workflow-emit-event engine "workflow/end" info
                             (list :stop-reason :error
                                   :error (princ-to-string condition)
                                   :agents-started (workflow-run-agents-started run)))
        run))))
